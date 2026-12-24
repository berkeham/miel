-- MIEL COFFEE MANAGEMENT · 4/5 · RLS, yetkiler, denetim tetikleyicileri, realtime, dosya alanları
do $$ declare t record; begin
  for t in select tablename from pg_tables where schemaname = 'public' loop
    execute format('alter table public.%I enable row level security', t.tablename);
    execute format('revoke all on public.%I from anon, authenticated', t.tablename);
    execute format('grant select on public.%I to authenticated', t.tablename);
    execute format('grant all on public.%I to service_role', t.tablename);
  end loop; end $$;
revoke all on all sequences in schema public from anon;
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on all functions in schema public to authenticated, service_role;
revoke execute on function public.bootstrap_admin(uuid, text, text), public.staff_can_manage(uuid), public.end_sessions(uuid) from authenticated;
grant execute on function public.needs_setup() to anon;
revoke all on schema app from public, anon;
revoke execute on all functions in schema app from public;
grant usage on schema app to authenticated;
grant execute on function app.has_perm(text), app.is_staff(), app.is_admin(), app.me() to authenticated;
alter default privileges in schema public revoke execute on functions from public, anon;
alter default privileges in schema public revoke all on tables from anon;

-- Okuma: (tablo, gereken yetki). NULL = giriş yapmış her aktif personel
do $$ declare r record; begin
  for r in select * from (values
    ('business_settings',null),('permissions',null),('roles',null),('role_permissions',null),('table_groups',null),('tables',null),('stations',null),('categories',null),('products',null),
    ('option_groups',null),('product_options',null),('product_option_groups',null),('payment_methods',null),('meal_card_brands',null),('cash_registers',null),('change_feed',null),
    ('campaigns',null),('campaign_products',null),('campaign_categories',null),
    ('orders','floor.view'),('order_batches','floor.view'),('order_items','floor.view'),('order_item_options','floor.view'),('order_discounts','floor.view'),
    ('order_item_costs','cost.view'),('product_costs','cost.view'),('price_history','catalog.manage'),
    ('payments','revenue.view'),('payment_transactions','revenue.view'),('payment_allocations','revenue.view'),('cash_sessions','revenue.view'),('cash_transactions','revenue.view'),('cash_corrections','revenue.view'),
    ('expenses','finance.view'),('expense_categories','finance.view'),('income_transactions','finance.view'),
    ('suppliers','supplier.manage'),('supplier_purchases','supplier.manage'),('supplier_purchase_items','supplier.manage'),('supplier_payments','supplier.manage'),
    ('inventory','stock.view'),('inventory_movements','stock.view'),('product_recipes','stock.view'),
    ('customers','customer.manage'),('audit_logs','audit.view'),('fiscal_documents','finance.view'),('employee_salaries','staff.salary')) v(t, p) loop
    if r.p is null then execute format('create policy read_staff on public.%I for select to authenticated using ((select app.is_staff()))', r.t);
    else execute format('create policy read_perm on public.%I for select to authenticated using ((select app.has_perm(%L)))', r.t, r.p); end if;
  end loop; end $$;
create policy read_staff on public.employees for select to authenticated using ((select app.has_perm('staff.view')) or user_id = (select auth.uid()));
create policy read_shifts on public.shifts for select to authenticated using ((select app.has_perm('staff.view')) or employee_id = (select (app.me()).id));

-- Doğrudan yazma yalnızca tanım tablolarında. Sipariş, ödeme, kasa, stok miktarı ve defterlere hiçbir istemci doğrudan yazamaz.
do $$ declare r record; begin
  for r in select * from (values
    ('categories','catalog.manage','iud'),('products','catalog.manage','iu'),('option_groups','catalog.manage','iud'),('product_options','catalog.manage','iud'),('product_option_groups','catalog.manage','iud'),('stations','catalog.manage','iu'),
    ('product_costs','cost.view','iud'),('product_recipes','stock.manage','iud'),
    ('table_groups','settings.manage','iud'),('tables','settings.manage','iu'),('business_settings','settings.manage','u'),('payment_methods','settings.manage','u'),('meal_card_brands','settings.manage','iu'),
    ('suppliers','supplier.manage','iu'),('customers','customer.manage','iu'),('expense_categories','finance.manage','iu'),
    ('campaigns','campaign.manage','iud'),('campaign_products','campaign.manage','iud'),('campaign_categories','campaign.manage','iud'),
    ('employee_salaries','staff.salary','iud')) v(t, p, ops) loop
    if position('i' in r.ops) > 0 then execute format('grant insert on public.%I to authenticated', r.t); execute format('create policy ins on public.%I for insert to authenticated with check ((select app.has_perm(%L)))', r.t, r.p); end if;
    if position('u' in r.ops) > 0 then execute format('grant update on public.%I to authenticated', r.t); execute format('create policy upd on public.%I for update to authenticated using ((select app.has_perm(%L))) with check ((select app.has_perm(%L)))', r.t, r.p, r.p); end if;
    if position('d' in r.ops) > 0 then execute format('grant delete on public.%I to authenticated', r.t); execute format('create policy del on public.%I for delete to authenticated using ((select app.has_perm(%L)))', r.t, r.p); end if;
  end loop; end $$;
-- Stok kartı: miktar ve maliyet sütunları istemciye kapalı, yalnızca hareketle değişir
grant insert (name, unit, min_qty, supplier_id, active), update (name, unit, min_qty, supplier_id, active) on public.inventory to authenticated;
create policy ins on public.inventory for insert to authenticated with check ((select app.has_perm('stock.manage')));
create policy upd on public.inventory for update to authenticated using ((select app.has_perm('stock.manage')));
-- Personel: hesap açma sunucudan yapılır; rol yetkilerini yalnızca yönetici değiştirir
grant update (full_name, phone, role_id, start_date, active, notes) on public.employees to authenticated;
create policy upd on public.employees for update to authenticated using ((select app.has_perm('staff.manage')));
grant insert, delete on public.role_permissions to authenticated; grant insert, update, delete on public.roles to authenticated;
create policy ins on public.role_permissions for insert to authenticated with check ((select app.is_admin()));
create policy del on public.role_permissions for delete to authenticated using ((select app.is_admin()));
create policy ins on public.roles for insert to authenticated with check ((select app.is_admin()) and not is_admin);
create policy upd on public.roles for update to authenticated using ((select app.is_admin())) with check ((select app.is_admin()));
create policy del on public.roles for delete to authenticated using ((select app.is_admin()) and not is_admin);
create policy read_perms on public.employee_permissions for select to authenticated using ((select app.has_perm('staff.view')) or employee_id = (select (app.me()).id));
grant insert, update, delete on public.employee_permissions to authenticated;
create policy ins on public.employee_permissions for insert to authenticated with check ((select app.is_admin()));
create policy upd on public.employee_permissions for update to authenticated using ((select app.is_admin())) with check ((select app.is_admin()));
create policy del on public.employee_permissions for delete to authenticated using ((select app.is_admin()));
grant usage on all sequences in schema public to authenticated;

-- ───────── Koruma tetikleyicileri
create function app.guard_employee() returns trigger language plpgsql security definer set search_path = '' as $$
declare v_old boolean := (select is_admin from public.roles where id = old.role_id); v_new boolean := (select is_admin from public.roles where id = new.role_id);
begin
  if auth.uid() is not null and (v_old or v_new) and not app.is_admin() then raise exception 'Yönetici hesaplarını yalnızca yönetici değiştirebilir.' using errcode = '42501'; end if;
  if auth.uid() is not null and new.role_id <> old.role_id and not app.is_admin() then raise exception 'Personelin rolünü yalnızca yönetici değiştirebilir.' using errcode = '42501'; end if;
  if v_old and old.active and (not v_new or not new.active) and (select count(*) from public.employees e join public.roles r on r.id = e.role_id where r.is_admin and e.active) <= 1 then raise exception 'Son yönetici hesabı kapatılamaz.'; end if;
  return new;
end $$;
create trigger guard before update on public.employees for each row execute function app.guard_employee();

create function app.guard_role() returns trigger language plpgsql set search_path = '' as $$ begin if new.is_admin <> old.is_admin or new.id <> old.id then raise exception 'Bu rol alanı değiştirilemez.'; end if; return new; end $$;
create trigger guard before update on public.roles for each row execute function app.guard_role();

create function app.guard_table() returns trigger language plpgsql security definer set search_path = '' as $$
begin if old.active and not new.active and exists (select 1 from public.orders where table_id = old.id and status = 'open') then raise exception '% masasında açık hesap var, silinemez.', old.name; end if; return new; end $$;
create trigger guard before update on public.tables for each row execute function app.guard_table();

-- Fiyat değiştirme ve ürün silme ayrı yetkilerdir
create function app.guard_product() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then return new; end if;
  if new.price <> old.price and not app.has_perm('catalog.price') then raise exception 'Fiyat değiştirme yetkiniz yok.' using errcode = '42501'; end if;
  if new.deleted_at is distinct from old.deleted_at and not app.has_perm('catalog.delete') then raise exception 'Ürün silme yetkiniz yok.' using errcode = '42501'; end if;
  return new;
end $$;
create trigger guard before update on public.products for each row execute function app.guard_product();

create function app.price_changed() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then insert into public.price_history (product_id, new_price, changed_by) values (new.id, new.price, (app.me()).id);
  elsif new.price <> old.price then insert into public.price_history (product_id, old_price, new_price, changed_by) values (new.id, old.price, new.price, (app.me()).id); end if;
  return new;
end $$;
create trigger price_history after insert or update of price on public.products for each row execute function app.price_changed();

-- Defterler değiştirilemez / silinemez
create function app.immutable() returns trigger language plpgsql set search_path = '' as $$ begin raise exception '% kayıtları değiştirilemez veya silinemez.', tg_table_name; end $$;
create trigger immutable before update or delete on public.audit_logs for each row execute function app.immutable();
create trigger immutable before update or delete on public.cash_corrections for each row execute function app.immutable();
create trigger immutable before delete on public.cash_transactions for each row execute function app.immutable();
create trigger immutable before delete on public.payments for each row execute function app.immutable();
create trigger immutable before delete on public.payment_transactions for each row execute function app.immutable();
create trigger immutable before delete on public.orders for each row execute function app.immutable();
create trigger immutable before delete on public.order_items for each row execute function app.immutable();
create trigger immutable before update or delete on public.inventory_movements for each row execute function app.immutable();
-- Ödemede değişebilecek tek alan, masa birleştirmede bağlı olduğu hesaptır
create function app.guard_payment() returns trigger language plpgsql set search_path = '' as $$ begin if (to_jsonb(new) - 'order_id') is distinct from (to_jsonb(old) - 'order_id') then raise exception 'Ödeme kaydı değiştirilemez.'; end if; return new; end $$;
create trigger guard before update on public.payments for each row execute function app.guard_payment();
create trigger guard before update on public.cash_transactions for each row execute function app.guard_payment();
create function app.guard_session() returns trigger language plpgsql set search_path = '' as $$ begin if old.status = 'closed' or tg_op = 'DELETE' then raise exception 'Kapanmış kasa değiştirilemez. Düzeltme kaydı ekleyin.'; end if; return new; end $$;
create trigger guard before update or delete on public.cash_sessions for each row execute function app.guard_session();

-- Tanım değişikliklerinin denetim kaydı (yalnızca değişen alanlar)
create function app.audit_row() returns trigger language plpgsql security definer set search_path = '' as $$
declare o jsonb := case when tg_op <> 'INSERT' then to_jsonb(old) end; n jsonb := case when tg_op <> 'DELETE' then to_jsonb(new) end; v_o jsonb; v_n jsonb; r jsonb := coalesce(n, o);
begin
  if auth.uid() is null then return null; end if;
  if tg_op = 'UPDATE' then
    select jsonb_object_agg(k, o->k), jsonb_object_agg(k, n->k) into v_o, v_n from jsonb_object_keys(n) k where n->k is distinct from o->k and k <> 'updated_at';
    if v_n is null then return null; end if;
  else v_o := o; v_n := n; end if;
  perform app.log(tg_table_name || '.' || lower(tg_op), tg_table_name, coalesce(r->>'id', r->>'product_id', r->>'role_id', r->>'employee_id'), coalesce(r->>'name', r->>'full_name', (select name from public.products where id::text = r->>'product_id'), (select name from public.permissions where id = r->>'permission_id')), v_o, v_n);
  return null;
end $$;
do $$ declare t text; begin
  foreach t in array array['products','categories','option_groups','product_options','product_costs','product_recipes','tables','table_groups','business_settings','payment_methods','meal_card_brands','suppliers','expense_categories','campaigns','employees','employee_permissions','employee_salaries','roles','role_permissions','customers','stations'] loop
    execute format('create trigger audit after insert or update or delete on public.%I for each row execute function app.audit_row()', t);
  end loop; end $$;
create trigger audit after insert or update of name, unit, min_qty, active on public.inventory for each row execute function app.audit_row();

create function app.emit_stmt() returns trigger language plpgsql security definer set search_path = '' as $$ begin perform app.emit(tg_argv[0], tg_table_name); return null; end $$;
do $$ declare t text; begin
  foreach t in array array['products','categories','option_groups','product_options','product_option_groups','stations'] loop execute format('create trigger feed after insert or update or delete on public.%I for each statement execute function app.emit_stmt(''catalog'')', t); end loop;
  foreach t in array array['tables','table_groups','business_settings','payment_methods','meal_card_brands'] loop execute format('create trigger feed after insert or update or delete on public.%I for each statement execute function app.emit_stmt(''settings'')', t); end loop;
  foreach t in array array['employees','roles','role_permissions','employee_permissions'] loop execute format('create trigger feed after insert or update or delete on public.%I for each statement execute function app.emit_stmt(''staff'')', t); end loop;
end $$;

alter publication supabase_realtime add table public.change_feed;

-- ───────── Dosya alanları
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('media', 'media', true, 5242880, array['image/png','image/jpeg','image/webp']),
  ('documents', 'documents', false, 10485760, array['image/png','image/jpeg','image/webp','application/pdf']) on conflict (id) do nothing;
create policy media_read on storage.objects for select to authenticated using (bucket_id = 'media' and (select app.is_staff()));
create policy media_write on storage.objects for insert to authenticated with check (bucket_id = 'media' and ((select app.has_perm('catalog.manage')) or (select app.has_perm('settings.manage'))));
create policy docs_read on storage.objects for select to authenticated using (bucket_id = 'documents' and ((select app.has_perm('finance.view')) or (select app.has_perm('supplier.manage'))));
create policy docs_write on storage.objects for insert to authenticated with check (bucket_id = 'documents' and ((select app.has_perm('finance.manage')) or (select app.has_perm('supplier.manage'))));
