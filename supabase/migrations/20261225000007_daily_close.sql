-- MIEL COFFEE MANAGEMENT · 7 · Gün sonu şablonu, kilitli kasa, kasa defteri, kısa süreli sipariş ekranı
alter table public.business_settings add column auto_print_mode text not null default 'new' check (auto_print_mode in ('new','full')), add column order_show_minutes int not null default 10 check (order_show_minutes between 1 and 60);
alter table public.business_settings alter column auto_print_kitchen set default true;
update public.business_settings set auto_print_kitchen = true;
alter table public.cash_sessions add column z_total bigint check (z_total >= 0), add column drawer_left bigint check (drawer_left >= 0), add column safe_drop bigint not null default 0 check (safe_drop >= 0);

-- Kilitli kasa: yalnızca ekleme yapılır
create table public.safe_movements (id uuid primary key default gen_random_uuid(), session_id uuid references public.cash_sessions, amount bigint not null check (amount <> 0), note text not null, business_day date not null, created_by uuid not null references public.employees, created_at timestamptz not null default now());
alter table public.safe_movements enable row level security;
revoke all on public.safe_movements from anon, authenticated; grant select on public.safe_movements to authenticated; grant all on public.safe_movements to service_role;
create policy read_perm on public.safe_movements for select to authenticated using ((select app.has_perm('finance.view')));
create trigger immutable before update or delete on public.safe_movements for each row execute function app.immutable();
create policy read_register on public.expense_categories for select to authenticated using ((select app.has_perm('register.manage')));

create or replace function public.open_orders() returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_min int := (select order_show_minutes from public.business_settings);
begin
  if not app.has_perm('floor.view') then raise exception 'Yetkiniz yok.' using errcode = '42501'; end if;
  -- Açık hesaplar + sipariş ekranında hâlâ görünen, yeni kapanmış satışlar
  return (select coalesce(jsonb_agg(app.order_json(o.id)), '[]'::jsonb) from public.orders o where o.status = 'open' or (o.status = 'closed' and o.closed_at > now() - make_interval(mins => v_min + 1)));
end $$;

create or replace function public.register_status() returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.cash_sessions; v_money boolean := app.has_perm('register.view') or app.has_perm('register.manage');
begin
  if not app.is_staff() then raise exception 'Yetkiniz yok.' using errcode = '42501'; end if;
  select * into s from public.cash_sessions where status = 'open' order by opened_at limit 1;
  if s.id is null then return jsonb_build_object('open', false, 'last_drawer', case when v_money then (select drawer_left from public.cash_sessions where status = 'closed' order by closed_at desc limit 1) end); end if;
  if not v_money then return jsonb_build_object('open', true); end if;
  return jsonb_build_object('open', true, 'session', app.session_view(app.session_json(s)));
end $$;

-- Kapanış: p_counted = çekmecede kalan + kilitli kasaya konulan
drop function public.close_register(bigint, text);
create function public.close_register(p_counted bigint, p_reason text default null, p_safe bigint default 0, p_z bigint default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_me uuid; s public.cash_sessions; j jsonb; v_diff bigint;
begin
  v_me := app.require('register.manage'); p_safe := coalesce(p_safe, 0);
  select * into s from public.cash_sessions where status = 'open' order by opened_at limit 1 for update;
  if s.id is null then raise exception 'Açık kasa yok.'; end if;
  if p_counted is null or p_counted < 0 then raise exception 'Kasada duran nakdi girin.'; end if;
  if p_safe < 0 or p_safe > p_counted then raise exception 'Kilitli kasaya konulan tutar geçersiz.'; end if;
  if p_z < 0 then raise exception 'Z raporu tutarı geçersiz.'; end if;
  j := app.session_json(s); v_diff := p_counted - (j->>'expected_cash')::bigint;
  if v_diff <> 0 and not app.has_perm('revenue.view') and length(trim(coalesce(p_reason, ''))) < 3 then p_reason := 'Kör sayım: personel ciroyu görmüyor'; end if;
  if v_diff <> 0 and length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'Kasa farkı var (%). Nedenini yazın.', app.tl(v_diff) using hint = 'difference'; end if;
  update public.cash_sessions set status = 'closed', closed_by = v_me, closed_at = now(), expected_cash = (j->>'expected_cash')::bigint, counted_cash = p_counted, difference = v_diff, difference_reason = nullif(trim(p_reason), ''),
    card_total = (j->>'card_total')::bigint, meal_total = (j->>'meal_total')::bigint, cash_sales = (j->>'cash_sales')::bigint, sales_total = (j->>'sales_total')::bigint, refund_total = (j->>'refund_total')::bigint, cancel_total = (j->>'cancel_total')::bigint,
    z_total = coalesce(p_z, (j->>'sales_total')::bigint), safe_drop = p_safe, drawer_left = p_counted - p_safe where id = s.id returning * into s;
  if p_safe > 0 then insert into public.safe_movements (session_id, amount, note, business_day, created_by) values (s.id, p_safe, 'Gün sonu', s.business_day, v_me); end if;
  perform app.log('register.close', 'cash_sessions', s.id::text, 'Kasa', null, jsonb_build_object('beklenen', s.expected_cash, 'sayılan', s.counted_cash, 'fark', s.difference, 'kilitli_kasa', p_safe), p_reason); perform app.emit('register', 'close', s.id);
  return app.session_view(app.session_json(s));
end $$;

-- Kasayı yöneten personel, finans ekranını görmeden kasadan gider yazabilir
create function public.register_expense(p_id uuid, p_name text, p_amount bigint, p_category uuid default null, p_note text default null) returns void language plpgsql security definer set search_path = '' as $$
declare v_me uuid; v_s uuid; v_cat uuid;
begin
  v_me := app.require('register.manage'); if exists (select 1 from public.expenses where id = p_id) then return; end if;
  if p_amount is null or p_amount <= 0 or length(trim(coalesce(p_name, ''))) < 2 then raise exception 'Ne alındığını ve tutarı yazın.'; end if;
  v_s := (app.open_session()).id;
  v_cat := coalesce(p_category, (select id from public.expense_categories where name = 'Diğer giderler'), (select id from public.expense_categories where active order by sort desc limit 1));
  insert into public.expenses (id, name, category_id, amount, paid_on, method_id, from_register, session_id, paid_by, description, created_by) values (p_id, trim(p_name), v_cat, p_amount, app.business_day(), 'cash', true, v_s, v_me, nullif(trim(p_note), ''), v_me);
  insert into public.cash_transactions (session_id, type, method_id, amount, ref_id, note, created_by) values (v_s, 'expense', 'cash', -p_amount, p_id, trim(p_name), v_me);
  perform app.log('expense.add', 'expenses', p_id::text, trim(p_name), null, jsonb_build_object('tutar', p_amount)); perform app.emit('finance', 'expense', p_id);
end $$;

create function public.safe_move(p_id uuid, p_amount bigint, p_note text) returns void language plpgsql security definer set search_path = '' as $$
declare v_me uuid;
begin
  v_me := app.require('finance.manage'); perform pg_advisory_xact_lock(hashtext('safe')); if exists (select 1 from public.safe_movements where id = p_id) then return; end if;
  if p_amount is null or p_amount = 0 then raise exception 'Tutar geçersiz.'; end if; if length(trim(coalesce(p_note, ''))) < 3 then raise exception 'Açıklama zorunlu.'; end if;
  if (select coalesce(sum(amount), 0) from public.safe_movements) + p_amount < 0 then raise exception 'Kilitli kasada bu kadar para yok.'; end if;
  insert into public.safe_movements (id, amount, note, business_day, created_by) values (p_id, p_amount, trim(p_note), app.business_day(), v_me);
  perform app.log(case when p_amount > 0 then 'safe.in' else 'safe.out' end, 'safe_movements', p_id::text, 'Kilitli kasa', null, jsonb_build_object('tutar', abs(p_amount)), trim(p_note)); perform app.emit('register', 'safe', p_id);
end $$;

create function app.close_json(s public.cash_sessions) returns jsonb language sql stable security definer set search_path = '' as $$
select jsonb_build_object('id', s.id, 'day', s.business_day, 'closed_at', s.closed_at, 'closed_by', app.emp_name(s.closed_by), 'z_total', coalesce(s.z_total, s.sales_total), 'system_total', s.sales_total, 'card', s.card_total, 'meal', s.meal_total, 'cash', s.cash_sales, 'opening', s.opening_cash,
  'drawer', coalesce(s.drawer_left, s.counted_cash), 'safe', s.safe_drop, 'difference', s.difference, 'reason', s.difference_reason,
  'spent', (select coalesce(-sum(amount), 0) from public.cash_transactions where session_id = s.id and method_id = 'cash' and type in ('expense','expense_void','supplier')),
  'expenses', (select coalesce(jsonb_agg(jsonb_build_object('name', n, 'amount', a, 'how', h) order by t), '[]'::jsonb) from (
     select e.name n, e.amount a, null::text h, e.created_at t from public.expenses e where e.session_id = s.id and e.from_register and e.voided_at is null
     union all select e.name, e.amount, m.name, e.created_at from public.expenses e join public.payment_methods m on m.id = e.method_id where not e.from_register and e.voided_at is null and e.created_at >= s.opened_at and e.created_at <= s.closed_at
     union all select su.name, p.amount, case when p.from_register then null else m.name end, p.created_at from public.supplier_payments p join public.supplier_purchases pu on pu.id = p.purchase_id join public.suppliers su on su.id = pu.supplier_id join public.payment_methods m on m.id = p.method_id where p.session_id = s.id or (p.session_id is null and p.created_at >= s.opened_at and p.created_at <= s.closed_at)) q)) $$;

create function public.close_report(p_session uuid) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not (app.has_perm('revenue.view') and (app.has_perm('register.view') or app.has_perm('register.manage'))) then raise exception 'Yetkiniz yok.' using errcode = '42501'; end if;
  return (select app.close_json(s) from public.cash_sessions s where s.id = p_session and s.status = 'closed');
end $$;

create function public.cash_book(p_from date, p_to date) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_fin boolean := app.has_perm('finance.view');
begin
  if not (app.has_perm('revenue.view') and app.has_perm('register.view')) then raise exception 'Yetkiniz yok.' using errcode = '42501'; end if;
  return jsonb_build_object('days', (select coalesce(jsonb_agg(app.close_json(s) order by s.closed_at), '[]'::jsonb) from public.cash_sessions s where s.status = 'closed' and s.business_day between p_from and p_to),
    'drawer', coalesce((select (app.session_json(s)->>'expected_cash')::bigint from public.cash_sessions s where s.status = 'open' limit 1), (select coalesce(drawer_left, counted_cash) from public.cash_sessions where status = 'closed' order by closed_at desc limit 1), 0),
    'safe_balance', case when v_fin then (select coalesce(sum(amount), 0) from public.safe_movements) end,
    'safe', case when v_fin then (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'day', m.business_day, 'amount', m.amount, 'note', m.note, 'by', app.emp_name(m.created_by)) order by m.created_at), '[]'::jsonb) from public.safe_movements m where m.business_day between p_from and p_to) end,
    'expenses', case when v_fin then (select coalesce(jsonb_agg(jsonb_build_object('day', e.paid_on, 'name', e.name, 'category', c.name, 'method', m.name, 'register', e.from_register, 'amount', e.amount) order by e.paid_on, e.created_at), '[]'::jsonb) from public.expenses e join public.expense_categories c on c.id = e.category_id join public.payment_methods m on m.id = e.method_id where e.voided_at is null and e.paid_on between p_from and p_to) end);
end $$;

revoke execute on all functions in schema app from public;
grant execute on function app.has_perm(text), app.is_staff(), app.is_admin(), app.me() to authenticated;
revoke execute on function public.close_register(bigint, text, bigint, bigint), public.register_expense(uuid, text, bigint, uuid, text), public.safe_move(uuid, bigint, text), public.close_report(uuid), public.cash_book(date, date) from public, anon;
grant execute on function public.close_register(bigint, text, bigint, bigint), public.register_expense(uuid, text, bigint, uuid, text), public.safe_move(uuid, bigint, text), public.close_report(uuid), public.cash_book(date, date) to authenticated, service_role;
