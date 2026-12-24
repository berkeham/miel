-- MIEL COFFEE MANAGEMENT · 6 · Ortak kasada PIN ile hızlı hesap değiştirme
-- PIN ile giriş yalnızca yöneticinin "ortak kasa" olarak tanıttığı cihazlarda çalışır. Cihaz anahtarının ve PIN'in yalnızca özeti saklanır.
create table app.trusted_devices (id uuid primary key default gen_random_uuid(), name text not null, token_hash text not null unique, created_by uuid references public.employees, created_at timestamptz not null default now(), last_used_at timestamptz, revoked_at timestamptz);
create table app.switch_attempts (id bigserial primary key, device_id uuid not null references app.trusted_devices on delete cascade, employee_id uuid not null, ok boolean not null, at timestamptz not null default now());
create index switch_attempts_at on app.switch_attempts (at);

create function app.save_pin(p_emp uuid, p_pin text) returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_pin is null or p_pin !~ '^[0-9]{6}$' then raise exception 'PIN 6 haneli rakam olmalı.'; end if;
  if p_pin ~ '^(\d)\1{5}$' or position(p_pin in '01234567890') > 0 or position(p_pin in '09876543210') > 0 then raise exception 'Bu PIN çok kolay tahmin edilir. Başka bir PIN seçin.'; end if;
  insert into app.employee_pins values (p_emp, extensions.crypt(p_pin, extensions.gen_salt('bf', 10)), now()) on conflict (employee_id) do update set pin_hash = excluded.pin_hash, updated_at = now();
  perform app.log('pin.set', 'employees', p_emp::text, app.emp_name(p_emp));
end $$;
create or replace function public.set_my_pin(p_pin text) returns void language plpgsql security definer set search_path = '' as $$
declare v uuid := (app.me()).id; begin if v is null then raise exception 'Oturum yok.' using errcode = '42501'; end if; perform app.save_pin(v, p_pin); end $$;
-- Başkasının PIN'ini belirleyen onun yerine girebilir; bu yüzden yalnızca yönetici yapabilir.
create function public.set_employee_pin(p_employee uuid, p_pin text) returns void language plpgsql security definer set search_path = '' as $$
begin if not app.is_admin() then raise exception 'Personelin PIN''ini yalnızca yönetici belirleyebilir.' using errcode = '42501'; end if;
  if not exists (select 1 from public.employees where id = p_employee) then raise exception 'Personel bulunamadı.'; end if; perform app.save_pin(p_employee, p_pin); end $$;
create function public.employees_with_pin() returns uuid[] language sql stable security definer set search_path = '' as $$ select case when app.has_perm('staff.view') then coalesce((select array_agg(employee_id) from app.employee_pins), '{}') else '{}' end $$;

create function public.register_device(p_name text) returns text language plpgsql security definer set search_path = '' as $$
declare v_me uuid; v_token text := encode(extensions.gen_random_bytes(32), 'hex'); v_id uuid;
begin
  v_me := app.require('settings.manage'); if length(trim(coalesce(p_name, ''))) < 2 then raise exception 'Cihaza bir ad verin.'; end if;
  insert into app.trusted_devices (name, token_hash, created_by) values (trim(p_name), encode(extensions.digest(v_token, 'sha256'), 'hex'), v_me) returning id into v_id;
  perform app.log('device.add', 'devices', v_id::text, trim(p_name)); return v_token;
end $$;
create function public.list_devices() returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin perform app.require('settings.manage'); return (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'created_at', created_at, 'last_used_at', last_used_at) order by created_at), '[]'::jsonb) from app.trusted_devices where revoked_at is null); end $$;
create function public.revoke_device(p_id uuid) returns void language plpgsql security definer set search_path = '' as $$
declare v text; begin perform app.require('settings.manage'); update app.trusted_devices set revoked_at = now() where id = p_id and revoked_at is null returning name into v; if v is null then raise exception 'Cihaz bulunamadı.'; end if; perform app.log('device.remove', 'devices', p_id::text, v); end $$;

-- Aşağıdaki iki fonksiyonu yalnızca sunucu (service_role) çağırabilir.
create function app.device(p_token text) returns uuid language sql stable security definer set search_path = '' as $$ select id from app.trusted_devices where token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex') and revoked_at is null $$;
create function public.switch_list(p_token text) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin if app.device(p_token) is null then return null; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'name', e.full_name, 'role', r.name, 'has_pin', exists (select 1 from app.employee_pins p where p.employee_id = e.id)) order by e.full_name), '[]'::jsonb) from public.employees e join public.roles r on r.id = e.role_id where e.active and e.user_id is not null); end $$;
create function public.switch_verify(p_token text, p_employee uuid, p_pin text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare d uuid := app.device(p_token); e public.employees; v_ok boolean;
begin
  if d is null then return jsonb_build_object('ok', false, 'device', false, 'message', 'Bu cihaz ortak kasa olarak tanımlı değil.'); end if;
  perform pg_advisory_xact_lock(hashtext('switch' || d::text));
  if (select count(*) filter (where employee_id = p_employee) >= 5 or count(*) >= 20 from app.switch_attempts where device_id = d and not ok and at > now() - interval '10 minutes') then
    return jsonb_build_object('ok', false, 'message', 'Çok fazla hatalı PIN. 10 dakika bekleyin veya şifreyle girin.'); end if;
  select x.* into e from public.employees x where x.id = p_employee and x.active;
  v_ok := e.id is not null and exists (select 1 from app.employee_pins p where p.employee_id = e.id and p.pin_hash = extensions.crypt(coalesce(p_pin, ''), p.pin_hash));
  insert into app.switch_attempts (device_id, employee_id, ok) values (d, p_employee, v_ok);
  if not v_ok then return jsonb_build_object('ok', false, 'message', 'PIN hatalı.'); end if;
  delete from app.switch_attempts where at < now() - interval '7 days';
  update app.trusted_devices set last_used_at = now() where id = d;
  insert into public.audit_logs (actor_id, actor_name, action, entity, entity_id, label) select e.id, e.full_name, 'session.switch', 'devices', d::text, t.name from app.trusted_devices t where t.id = d;
  return jsonb_build_object('ok', true, 'username', e.username);
end $$;

revoke execute on all functions in schema app from public;
grant execute on function app.has_perm(text), app.is_staff(), app.is_admin(), app.me() to authenticated;
revoke execute on function public.set_employee_pin(uuid, text), public.employees_with_pin(), public.register_device(text), public.list_devices(), public.revoke_device(uuid), public.switch_list(text), public.switch_verify(text, uuid, text) from public, anon, authenticated;
grant execute on function public.set_employee_pin(uuid, text), public.employees_with_pin(), public.register_device(text), public.list_devices(), public.revoke_device(uuid) to authenticated;
grant execute on function public.switch_list(text), public.switch_verify(text, uuid, text) to service_role;
