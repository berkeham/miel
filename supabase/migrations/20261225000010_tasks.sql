-- MIEL COFFEE MANAGEMENT · 10 · Personele görev, cevap, fotoğraf ve telefon bildirimi
-- Tablolara istemci doğrudan erişemez; her şey aşağıdaki fonksiyonlardan geçer. Bildirim anahtarları yalnızca app şemasında durur.
insert into public.permissions (id, name, area, sort) values ('task.manage', 'Personele görev gönderme', 'Yönetim', 28) on conflict (id) do nothing;

create table if not exists public.task_templates (
  id uuid primary key default gen_random_uuid(), text text not null, kind text not null check (kind in ('done','text','photo')), mode text not null check (mode in ('all','any')),
  people uuid[] not null, times time[] not null, days int[] not null, active boolean not null default true,
  created_by uuid not null references public.employees, updated_at timestamptz not null default now(), deleted_at timestamptz
);
create table if not exists public.tasks (
  id uuid primary key default gen_random_uuid(), text text not null, kind text not null check (kind in ('done','text','photo')), mode text not null check (mode in ('all','any')),
  minutes int not null default 20 check (minutes between 1 and 1440), template_id uuid references public.task_templates, created_by uuid not null references public.employees, created_at timestamptz not null default now(), cancelled_at timestamptz
);
create table if not exists public.task_people (
  id uuid primary key default gen_random_uuid(), task_id uuid not null references public.tasks on delete cascade, employee_id uuid not null references public.employees,
  status text not null default 'pending' check (status in ('pending','done','approved','declined','skipped','missed','cancelled')),
  sent_at timestamptz not null default now(), due_at timestamptz not null, seen_at timestamptz, claimed_at timestamptz, answered_at timestamptz, answer text, photo text, redo_note text, late boolean not null default false, reviewed_by uuid references public.employees, unique (task_id, employee_id)
);
create index if not exists task_people_open on public.task_people (employee_id) where status = 'pending';
create index if not exists tasks_recent on public.tasks (created_at desc);
create table if not exists app.task_runs (template_id uuid not null references public.task_templates on delete cascade, run_at timestamp not null, primary key (template_id, run_at));
create table if not exists app.push_subs (endpoint text primary key, employee_id uuid not null references public.employees on delete cascade, p256dh text not null, auth text not null, created_at timestamptz not null default now());
create table if not exists app.push_queue (id bigserial primary key, employee_id uuid not null references public.employees on delete cascade, title text not null, body text not null, url text not null default '/', tag text, created_at timestamptz not null default now());
create table if not exists app.push_config (id int primary key default 1 check (id = 1), public_key text, private_key text, secret text not null default replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''), url text);
insert into app.push_config (id) values (1) on conflict do nothing;
do $$ declare t text; begin foreach t in array array['public.task_templates','public.tasks','public.task_people','app.task_runs','app.push_subs','app.push_queue','app.push_config'] loop
  execute format('alter table %s enable row level security', t); execute format('revoke all on %s from anon, authenticated', t); end loop;
  foreach t in array array['public.task_templates','public.tasks','public.task_people'] loop execute format('grant all on %s to service_role', t); end loop; end $$;

-- ───────── Bildirim kuyruğu
create or replace function app.push_add(p_emp uuid, p_title text, p_body text, p_url text default '/', p_tag text default null) returns void language sql security definer set search_path = '' as
$$ insert into app.push_queue (employee_id, title, body, url, tag) select p_emp, left(p_title, 80), left(p_body, 300), p_url, p_tag where exists (select 1 from app.push_subs where employee_id = p_emp) $$;
-- Sunucuyu dürtür; bağlantı eklentisi yoksa sessizce geçer (uygulama da ayrıca gönderir)
create or replace function app.push_kick() returns void language plpgsql security definer set search_path = '' as $$
declare c app.push_config;
begin
  select * into c from app.push_config where id = 1;
  if c.url is null or not exists (select 1 from app.push_queue) then return; end if;
  begin execute 'select net.http_post(url := $1, headers := $2, body := $3)' using c.url || '/api/push', jsonb_build_object('Content-Type', 'application/json', 'x-miel-push', c.secret), '{}'::jsonb; exception when others then null; end;
end $$;

-- ───────── Görev oluşturma
create or replace function app.task_create(p_id uuid, p_text text, p_kind text, p_mode text, p_people uuid[], p_by uuid, p_template uuid default null) returns int language plpgsql security definer set search_path = '' as $$
declare v_n int; v_min int;
begin
  insert into public.tasks (id, text, kind, mode, template_id, created_by) values (p_id, p_text, p_kind, p_mode, p_template, p_by) returning minutes into v_min;
  insert into public.task_people (task_id, employee_id, due_at) select p_id, e.id, now() + make_interval(mins => v_min) from public.employees e where e.id = any (p_people) and e.active;
  get diagnostics v_n = row_count;
  if v_n > 0 then perform app.push_add(p.employee_id, 'Yeni görev', p_text || ' · ' || v_min || ' dakika içinde', '/', 'gorev-' || p_id) from public.task_people p where p.task_id = p_id; perform app.emit('task', 'new', p_id); end if;
  return v_n;
end $$;
create or replace function app.task_check(p_text text, p_kind text, p_mode text, p_people uuid[]) returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if length(trim(coalesce(p_text, ''))) < 3 or length(p_text) > 500 then raise exception 'Görevi yazın.'; end if;
  if p_kind is null or p_kind not in ('done','text','photo') or p_mode is null or p_mode not in ('all','any') then raise exception 'Görev türü geçersiz.'; end if;
  if not exists (select 1 from public.employees where id = any (p_people) and active) then raise exception 'En az bir personel seçin.'; end if;
end $$;
create or replace function public.task_send(p_id uuid, p_text text, p_kind text, p_mode text, p_people uuid[]) returns int language plpgsql security definer set search_path = '' as $$
declare v_me uuid; v_n int;
begin
  v_me := app.require('task.manage'); perform app.task_check(p_text, p_kind, p_mode, p_people); perform pg_advisory_xact_lock(hashtextextended(p_id::text, 3));
  if exists (select 1 from public.tasks where id = p_id) then return 0; end if;
  v_n := app.task_create(p_id, trim(p_text), p_kind, p_mode, p_people, v_me);
  perform app.log('task.send', 'tasks', p_id::text, trim(p_text), null, (select jsonb_build_object('kişiler', string_agg(app.emp_name(employee_id), ', ')) from public.task_people where task_id = p_id)); perform app.push_kick(); return v_n;
end $$;

-- ───────── Her dakika: tekrarlayan görevler, süresi dolanlar, günü geçenler
create or replace function app.task_tick() returns void language plpgsql security definer set search_path = '' as $$
declare v_now timestamp := now() at time zone (select timezone from public.business_settings where id = 1); r record; v_id uuid; v_q boolean := false;
begin
  if not pg_try_advisory_xact_lock(724210) then return; end if;
  for r in select t.*, (v_now::date + x.tm) at_local from public.task_templates t cross join lateral unnest(t.times) x(tm)
    where t.active and t.deleted_at is null and extract(isodow from v_now)::int = any (t.days) and (v_now::date + x.tm) <= v_now and (v_now::date + x.tm) > v_now - interval '60 minutes'
      and (v_now::date + x.tm) >= date_trunc('minute', t.updated_at at time zone (select timezone from public.business_settings where id = 1)) order by at_local loop
    insert into app.task_runs values (r.id, r.at_local) on conflict do nothing; if not found then continue; end if;
    -- Aynı görevin önceki turu cevapsız kaldıysa kapanır, kişi iki kez kilitlenmez
    update public.task_people p set status = 'missed' from public.tasks k where k.id = p.task_id and k.template_id = r.id and p.status = 'pending';
    v_id := gen_random_uuid(); perform app.task_create(v_id, r.text, r.kind, r.mode, r.people, r.created_by, r.id); v_q := true;
  end loop;
  -- Tekrarlayan görev ertesi iş gününe taşınmaz
  update public.task_people p set status = 'missed' from public.tasks k where k.id = p.task_id and k.template_id is not null and p.status = 'pending' and app.business_day(p.sent_at) < app.business_day();
  if found then perform app.emit('task', 'missed'); end if;
  for r in with l as (update public.task_people p set late = true from public.tasks k where k.id = p.task_id and p.status = 'pending' and not p.late and p.due_at <= now() returning p.task_id, p.employee_id, k.text, k.created_by)
    select task_id, text, created_by, string_agg(app.emp_name(employee_id), ', ' order by app.emp_name(employee_id)) names, array_agg(employee_id) emps from l group by 1, 2, 3 loop
    perform app.push_add(r.created_by, 'Süresi doldu: ' || r.names, r.text, '/gorevler', 'gec-' || r.task_id); perform app.push_add(e, 'Görevin süresi doldu', r.text || ' · Cevap verince Miel açılır.', '/', 'gorev-' || r.task_id) from unnest(r.emps) e;
    perform app.emit('task', 'late', r.task_id); v_q := true;
  end loop;
  delete from app.push_queue where created_at < now() - interval '1 hour';
  if v_q or exists (select 1 from app.push_queue) then perform app.push_kick(); end if;
end $$;

-- ───────── Personel tarafı
create or replace function public.my_tasks(p_seen boolean default false) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_me public.employees := app.me();
begin
  if v_me.id is null then return '[]'::jsonb; end if; perform app.task_tick();
  if p_seen then update public.task_people set seen_at = now() where employee_id = v_me.id and status = 'pending' and seen_at is null; if found then perform app.emit('task', 'seen'); end if; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'text', k.text, 'kind', k.kind, 'by', app.emp_name(k.created_by), 'sent_at', p.sent_at, 'left', extract(epoch from p.due_at - now())::int, 'redo_note', p.redo_note,
    'need_claim', k.mode = 'any' and p.claimed_at is null and (select count(*) from public.task_people x where x.task_id = k.id and x.status = 'pending') > 1) order by p.due_at), '[]'::jsonb)
    from public.task_people p join public.tasks k on k.id = p.task_id where p.employee_id = v_me.id and p.status = 'pending');
end $$;
create or replace function app.my_task(p_id uuid) returns public.task_people language plpgsql security definer set search_path = '' as $$
declare p public.task_people;
begin
  select * into p from public.task_people where id = p_id and employee_id = (app.me()).id; if p.id is null then raise exception 'Görev bulunamadı.'; end if;
  perform 1 from public.tasks where id = p.task_id for update; -- aynı görevi iki kişi aynı anda üstlenemez
  select * into p from public.task_people where id = p_id for update;
  if p.status = 'skipped' then raise exception 'Bu görevi başka biri üstlendi.' using hint = 'task_gone'; elsif p.status <> 'pending' then raise exception 'Bu görev artık beklemiyor.' using hint = 'task_gone'; end if;
  return p;
end $$;
create or replace function public.task_claim(p_id uuid) returns void language plpgsql security definer set search_path = '' as $$
declare p public.task_people := app.my_task(p_id);
begin
  update public.task_people set claimed_at = now(), due_at = greatest(due_at, now() + interval '10 minutes'), late = false where id = p.id;
  update public.task_people x set status = 'skipped' from public.tasks k where k.id = x.task_id and k.mode = 'any' and x.task_id = p.task_id and x.id <> p.id and x.status = 'pending';
  perform app.emit('task', 'claimed', p.task_id);
end $$;
create or replace function public.task_answer(p_id uuid, p_answer text default null, p_photo text default null) returns void language plpgsql security definer set search_path = '' as $$
declare p public.task_people := app.my_task(p_id); k public.tasks;
begin
  select * into k from public.tasks where id = p.task_id; p_answer := nullif(left(trim(p_answer), 1000), '');
  if k.kind = 'text' and p_answer is null then raise exception 'Cevabınızı yazın.'; end if;
  if k.kind = 'photo' then
    if p_photo is null or split_part(p_photo, '/', 1) <> p.employee_id::text or not exists (select 1 from storage.objects o where o.bucket_id = 'tasks' and o.name = p_photo and o.created_at > now() - interval '1 hour')
      or exists (select 1 from public.task_people x where x.photo = p_photo) then raise exception 'Fotoğraf çekmeniz gerekiyor.'; end if;
  else p_photo := null; end if;
  update public.task_people set status = 'done', answered_at = now(), answer = p_answer, photo = p_photo, seen_at = coalesce(seen_at, now()) where id = p.id;
  if k.mode = 'any' then update public.task_people set status = 'skipped' where task_id = k.id and status = 'pending'; end if;
  perform app.push_add(k.created_by, app.emp_name(p.employee_id) || ' yaptı', k.text || coalesce(' · ' || p_answer, '') || case when k.kind = 'photo' then ' · Fotoğrafı görün' else '' end, '/gorevler', 'cevap-' || p.id);
  perform app.emit('task', 'done', k.id); perform app.push_kick();
end $$;
create or replace function public.task_decline(p_id uuid, p_reason text) returns void language plpgsql security definer set search_path = '' as $$
declare p public.task_people := app.my_task(p_id); k public.tasks;
begin
  if length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'Neden yapamadığınızı yazın.'; end if; select * into k from public.tasks where id = p.task_id;
  update public.task_people set status = 'declined', answered_at = now(), answer = left(trim(p_reason), 1000), seen_at = coalesce(seen_at, now()) where id = p.id;
  perform app.push_add(k.created_by, app.emp_name(p.employee_id) || ' şu an yapamıyor', k.text || ' · ' || left(trim(p_reason), 150), '/gorevler', 'cevap-' || p.id);
  perform app.emit('task', 'declined', k.id); perform app.push_kick();
end $$;

-- ───────── Yönetici tarafı
create or replace function public.task_board() returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform app.require('task.manage'); perform app.task_tick();
  return jsonb_build_object(
    'staff', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'name', e.full_name, 'role', r.name, 'admin', r.is_admin, 'push', exists (select 1 from app.push_subs s where s.employee_id = e.id)) order by r.is_admin, e.full_name), '[]'::jsonb) from public.employees e join public.roles r on r.id = e.role_id where e.active),
    'templates', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'text', t.text, 'kind', t.kind, 'mode', t.mode, 'people', t.people, 'times', (select jsonb_agg(to_char(x, 'HH24:MI') order by x) from unnest(t.times) x), 'days', t.days, 'active', t.active) order by t.active desc, t.text), '[]'::jsonb) from public.task_templates t where t.deleted_at is null),
    'tasks', (select coalesce(jsonb_agg(j order by at desc), '[]'::jsonb) from (select k.created_at at, jsonb_build_object('id', k.id, 'text', k.text, 'kind', k.kind, 'mode', k.mode, 'at', k.created_at, 'by', app.emp_name(k.created_by), 'repeat', k.template_id is not null,
        'people', (select jsonb_agg(jsonb_build_object('id', p.id, 'name', app.emp_name(p.employee_id), 'status', p.status, 'sent_at', p.sent_at, 'seen', p.seen_at is not null, 'claimed', p.claimed_at is not null, 'late', p.late, 'answered_at', p.answered_at, 'answer', p.answer, 'photo', p.photo, 'redo_note', p.redo_note) order by p.status = 'skipped', app.emp_name(p.employee_id)) from public.task_people p where p.task_id = k.id)) j
      from public.tasks k where k.cancelled_at is null and (k.created_at > now() - interval '7 days' or exists (select 1 from public.task_people p where p.task_id = k.id and p.status = 'pending')) order by k.created_at desc limit 100) z));
end $$;
-- p_ok: onay. Değilse aynı kişiye yeniden gönderilir (süre baştan başlar).
create or replace function public.task_review(p_id uuid, p_ok boolean, p_note text default null) returns void language plpgsql security definer set search_path = '' as $$
declare v_me uuid; p public.task_people; k public.tasks;
begin
  v_me := app.require('task.manage'); select * into p from public.task_people where id = p_id; if p.id is null then raise exception 'Görev bulunamadı.'; end if;
  select * into k from public.tasks where id = p.task_id for update; select * into p from public.task_people where id = p_id for update; if k.cancelled_at is not null then raise exception 'Bu görev iptal edilmiş.'; end if;
  if p_ok then if p.status <> 'done' then raise exception 'Bu görev onay beklemiyor.'; end if; update public.task_people set status = 'approved', reviewed_by = v_me where id = p_id;
  else
    if p.status not in ('done','approved','declined','missed') then raise exception 'Bu görev zaten bekliyor.'; end if;
    update public.task_people set status = 'pending', sent_at = now(), due_at = now() + make_interval(mins => k.minutes), late = false, seen_at = null, claimed_at = case when k.mode = 'any' then now() end, answered_at = null, answer = null, photo = null, redo_note = nullif(left(trim(p_note), 300), ''), reviewed_by = v_me where id = p_id;
    perform app.push_add(p.employee_id, 'Görevi tekrar yapın', k.text || coalesce(' · ' || nullif(trim(p_note), ''), ''), '/', 'gorev-' || k.id);
  end if;
  perform app.log(case when p_ok then 'task.approve' else 'task.redo' end, 'tasks', k.id::text, k.text, null, jsonb_build_object('kişi', app.emp_name(p.employee_id)), p_note); perform app.emit('task', 'review', k.id); perform app.push_kick();
end $$;
create or replace function public.task_cancel(p_task uuid) returns void language plpgsql security definer set search_path = '' as $$
declare k public.tasks;
begin
  perform app.require('task.manage'); update public.tasks set cancelled_at = now() where id = p_task and cancelled_at is null returning * into k; if k.id is null then return; end if;
  update public.task_people set status = 'cancelled' where task_id = p_task and status = 'pending';
  perform app.log('task.cancel', 'tasks', k.id::text, k.text); perform app.emit('task', 'cancelled', p_task);
end $$;
create or replace function public.task_template_save(p_id uuid, p_text text, p_kind text, p_mode text, p_people uuid[], p_times text[], p_days int[], p_active boolean default true) returns void language plpgsql security definer set search_path = '' as $$
declare v_me uuid; v_t time[];
begin
  v_me := app.require('task.manage'); perform app.task_check(p_text, p_kind, p_mode, p_people); select array_agg(distinct x::time) into v_t from unnest(p_times) x;
  if coalesce(cardinality(v_t), 0) not between 1 and 12 then raise exception 'En az bir saat ekleyin.'; end if;
  if coalesce(cardinality(p_days), 0) = 0 or not p_days <@ array[1,2,3,4,5,6,7] then raise exception 'En az bir gün seçin.'; end if;
  insert into public.task_templates (id, text, kind, mode, people, times, days, active, created_by) values (p_id, trim(p_text), p_kind, p_mode, p_people, v_t, p_days, p_active, v_me)
    on conflict (id) do update set text = excluded.text, kind = excluded.kind, mode = excluded.mode, people = excluded.people, times = excluded.times, days = excluded.days, active = excluded.active, updated_at = now();
  perform app.log('task.template', 'task_templates', p_id::text, trim(p_text), null, jsonb_build_object('saatler', to_jsonb(p_times), 'aktif', p_active)); perform app.emit('task', 'template', p_id);
end $$;
create or replace function public.task_template_delete(p_id uuid) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform app.require('task.manage'); update public.task_templates set deleted_at = now(), active = false where id = p_id and deleted_at is null; if not found then return; end if;
  perform app.log('task.template_delete', 'task_templates', p_id::text, (select text from public.task_templates where id = p_id)); perform app.emit('task', 'template', p_id);
end $$;

-- ───────── Telefon bildirimi kaydı. Yalnızca tarayıcı firmalarının bildirim sunucuları kabul edilir.
create or replace function public.push_save(p_endpoint text, p_p256dh text, p_auth text) returns void language plpgsql security definer set search_path = '' as $$
declare v_me uuid := (app.me()).id;
begin
  if v_me is null then raise exception 'Oturumunuz geçerli değil.' using errcode = '42501'; end if;
  if p_endpoint !~ '^https://(fcm\.googleapis\.com|([a-z0-9-]+\.)*push\.apple\.com|([a-z0-9-]+\.)*push\.services\.mozilla\.com|([a-z0-9-]+\.)*notify\.windows\.com)/' or length(p_endpoint) > 1000 or length(p_p256dh) > 200 or length(p_auth) > 100 then raise exception 'Bu tarayıcının bildirimleri desteklenmiyor.'; end if;
  insert into app.push_subs (endpoint, employee_id, p256dh, auth) values (p_endpoint, v_me, p_p256dh, p_auth) on conflict (endpoint) do update set employee_id = v_me, p256dh = excluded.p256dh, auth = excluded.auth;
end $$;
create or replace function public.push_remove(p_endpoint text) returns void language sql security definer set search_path = '' as $$ delete from app.push_subs where endpoint = p_endpoint and employee_id = (app.me()).id $$;
-- Aşağıdakileri yalnızca sunucu (gizli anahtar) çağırabilir
create or replace function public.push_keys(p_public text default null, p_private text default null) returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if p_public is not null then update app.push_config set public_key = p_public, private_key = p_private where id = 1 and public_key is null; end if;
  return (select jsonb_build_object('public', public_key, 'private', private_key, 'secret', secret, 'url', url) from app.push_config where id = 1);
end $$;
create or replace function public.push_take(p_url text default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v jsonb;
begin
  if p_url like 'https://%' then update app.push_config set url = p_url where id = 1 and url is null; end if;
  with d as (delete from app.push_queue where id in (select id from app.push_queue order by id limit 200 for update skip locked) returning *)
  select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth, 'title', d.title, 'body', d.body, 'url', d.url, 'tag', d.tag) order by d.id), '[]'::jsonb) into v from d join app.push_subs s on s.employee_id = d.employee_id where d.created_at > now() - interval '1 hour';
  return v;
end $$;
create or replace function public.push_drop(p_endpoint text) returns void language sql security definer set search_path = '' as $$ delete from app.push_subs where endpoint = p_endpoint $$;

revoke execute on function app.push_add(uuid, text, text, text, text), app.push_kick(), app.task_create(uuid, text, text, text, uuid[], uuid, uuid), app.task_check(text, text, text, uuid[]), app.task_tick(), app.my_task(uuid) from public, anon, authenticated;
revoke execute on function public.push_keys(text, text), public.push_take(text), public.push_drop(text) from public, anon, authenticated;
grant execute on function public.push_keys(text, text), public.push_take(text), public.push_drop(text) to service_role;
do $$ declare f text; begin foreach f in array array['task_send(uuid, text, text, text, uuid[])','my_tasks(boolean)','task_claim(uuid)','task_answer(uuid, text, text)','task_decline(uuid, text)','task_board()','task_review(uuid, boolean, text)','task_cancel(uuid)','task_template_save(uuid, text, text, text, uuid[], text[], int[], boolean)','task_template_delete(uuid)','push_save(text, text, text)','push_remove(text)'] loop
  execute format('revoke execute on function public.%s from public, anon', f); execute format('grant execute on function public.%s to authenticated', f); end loop; end $$;

-- ───────── Görev fotoğrafları: kişi yalnızca kendi klasörüne yükler; yönetici hepsini, personel kendininkini görür
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values ('tasks', 'tasks', false, 5242880, array['image/jpeg']) on conflict (id) do nothing;
drop policy if exists tasks_read on storage.objects; drop policy if exists tasks_write on storage.objects;
create policy tasks_read on storage.objects for select to authenticated using (bucket_id = 'tasks' and ((select app.has_perm('task.manage')) or split_part(name, '/', 1) = (select (app.me()).id::text)));
create policy tasks_write on storage.objects for insert to authenticated with check (bucket_id = 'tasks' and split_part(name, '/', 1) = (select (app.me()).id::text));

-- ───────── Dakikalık zamanlayıcı. Eklentiler açılamazsa görevler yine çalışır; tekrarlayanlar uygulama açıkken oluşur.
do $$ begin create extension if not exists pg_net; exception when others then raise notice 'pg_net açılamadı: %', sqlerrm; end $$;
do $$ begin
  create extension if not exists pg_cron;
  perform cron.schedule('miel-gorev', '* * * * *', 'select app.task_tick()');
  perform cron.schedule('miel-gorev-temizlik', '17 4 * * *', $c$delete from cron.job_run_details where end_time < now() - interval '2 days'$c$);
exception when others then raise notice 'pg_cron açılamadı: %', sqlerrm; end $$;
