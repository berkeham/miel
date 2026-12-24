-- MIEL COFFEE MANAGEMENT · 3/5 · Gelir-gider, stok, vardiya, kurulum ve raporlar

-- ───────── Gider / gelir
create function public.add_expense(p_id uuid, p_name text, p_category uuid, p_amount bigint, p_paid_on date, p_method text, p_from_register boolean default false, p_paid_by uuid default null, p_supplier uuid default null, p_description text default null, p_attachment text default null, p_recurring text default 'none') returns uuid language plpgsql security definer set search_path = '' as $$
declare v_me uuid; v_s uuid;
begin
  v_me := app.require('finance.manage');
  if exists (select 1 from public.expenses where id = p_id) then return p_id; end if;
  if p_amount is null or p_amount <= 0 or length(trim(coalesce(p_name, ''))) < 2 or p_category is null then raise exception 'Gider adı, kategorisi ve tutarı zorunlu.'; end if;
  if p_from_register then
    if (select kind from public.payment_methods where id = p_method) <> 'cash' then raise exception 'Kasadan yalnızca nakit gider ödenir.'; end if;
    v_s := (app.open_session()).id;
  end if;
  insert into public.expenses (id, name, category_id, amount, paid_on, method_id, from_register, session_id, paid_by, supplier_id, description, attachment_path, recurring, next_due, created_by)
  values (p_id, trim(p_name), p_category, p_amount, p_paid_on, p_method, p_from_register, v_s, coalesce(p_paid_by, v_me), p_supplier, nullif(trim(p_description), ''), p_attachment, p_recurring,
    case p_recurring when 'weekly' then p_paid_on + 7 when 'monthly' then (p_paid_on + interval '1 month')::date when 'yearly' then (p_paid_on + interval '1 year')::date end, v_me);
  if v_s is not null then insert into public.cash_transactions (session_id, type, method_id, amount, ref_id, note, created_by) values (v_s, 'expense', p_method, -p_amount, p_id, trim(p_name), v_me); end if;
  perform app.log('expense.add', 'expenses', p_id::text, trim(p_name), null, jsonb_build_object('tutar', p_amount, 'tarih', p_paid_on)); perform app.emit('finance', 'expense', p_id);
  return p_id;
end $$;

create function public.void_expense(p_id uuid, p_reason text) returns void language plpgsql security definer set search_path = '' as $$
declare v_me uuid; x public.expenses; s uuid;
begin
  v_me := app.require('finance.manage'); if length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'İptal nedeni zorunlu.'; end if;
  select * into x from public.expenses where id = p_id for update; if x.id is null or x.voided_at is not null then raise exception 'Gider bulunamadı veya zaten iptal.'; end if;
  if x.from_register then s := (app.open_session()).id; insert into public.cash_transactions (session_id, type, method_id, amount, ref_id, note, created_by) values (s, 'expense_void', x.method_id, x.amount, p_id, 'Gider iptali: ' || x.name, v_me); end if;
  update public.expenses set voided_at = now(), voided_by = v_me, void_reason = trim(p_reason), next_due = null where id = p_id;
  perform app.log('expense.void', 'expenses', p_id::text, x.name, jsonb_build_object('tutar', x.amount), null, trim(p_reason)); perform app.emit('finance', 'expense', p_id);
end $$;

-- Tekrarlayan gider kendiliğinden kaydedilmez; vadesi gelince tek dokunuşla onaylanır.
create function public.repeat_expense(p_id uuid, p_new_id uuid, p_amount bigint, p_paid_on date) returns uuid language plpgsql security definer set search_path = '' as $$
declare x public.expenses;
begin
  perform app.require('finance.manage'); select * into x from public.expenses where id = p_id and voided_at is null for update; if x.id is null then raise exception 'Gider bulunamadı.'; end if;
  if x.next_due is null then return p_new_id; end if;
  perform public.add_expense(p_new_id, x.name, x.category_id, p_amount, p_paid_on, x.method_id, false, null, x.supplier_id, x.description, null, x.recurring);
  update public.expenses set next_due = case x.recurring when 'weekly' then x.next_due + 7 when 'monthly' then (x.next_due + interval '1 month')::date else (x.next_due + interval '1 year')::date end where id = p_new_id;
  update public.expenses set next_due = null where id = p_id;
  return p_new_id;
end $$;

create function public.add_income(p_id uuid, p_name text, p_amount bigint, p_day date, p_method text, p_from_register boolean default false, p_description text default null) returns uuid language plpgsql security definer set search_path = '' as $$
declare v_me uuid; s uuid;
begin
  v_me := app.require('finance.manage'); if exists (select 1 from public.income_transactions where id = p_id) then return p_id; end if;
  if p_amount is null or p_amount <= 0 or length(trim(coalesce(p_name, ''))) < 2 then raise exception 'Gelir adı ve tutarı zorunlu.'; end if;
  insert into public.income_transactions (id, source, name, amount, method_id, business_day, description, from_register, created_by) values (p_id, 'manual', trim(p_name), p_amount, p_method, p_day, nullif(trim(p_description), ''), p_from_register, v_me);
  if p_from_register then s := (app.open_session()).id; insert into public.cash_transactions (session_id, type, method_id, amount, ref_id, note, created_by) values (s, 'income', p_method, p_amount, p_id, trim(p_name), v_me); end if;
  perform app.log('income.add', 'income_transactions', p_id::text, trim(p_name), null, jsonb_build_object('tutar', p_amount)); perform app.emit('finance', 'income', p_id);
  return p_id;
end $$;

create function public.void_income(p_id uuid, p_reason text) returns void language plpgsql security definer set search_path = '' as $$
declare v_me uuid; x public.income_transactions; s uuid;
begin
  v_me := app.require('finance.manage'); if length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'İptal nedeni zorunlu.'; end if;
  select * into x from public.income_transactions where id = p_id and source = 'manual' and voided_at is null for update; if x.id is null then raise exception 'Yalnızca elle girilen gelirler iptal edilebilir.'; end if;
  if x.from_register then s := (app.open_session()).id; insert into public.cash_transactions (session_id, type, method_id, amount, ref_id, note, created_by) values (s, 'income_void', x.method_id, -x.amount, p_id, 'Gelir iptali: ' || x.name, v_me); end if;
  update public.income_transactions set voided_at = now(), voided_by = v_me, void_reason = trim(p_reason) where id = p_id;
  perform app.log('income.void', 'income_transactions', p_id::text, x.name, jsonb_build_object('tutar', x.amount), null, trim(p_reason)); perform app.emit('finance', 'income', p_id);
end $$;

-- ───────── Tedarikçi alımı ve stok
create function public.pay_purchase(p_id uuid, p_purchase uuid, p_amount bigint, p_method text, p_from_register boolean default false, p_paid_on date default null, p_note text default null) returns void language plpgsql security definer set search_path = '' as $$
declare v_me uuid; x public.supplier_purchases; s uuid; v_n text;
begin
  v_me := app.require('supplier.manage'); if exists (select 1 from public.supplier_payments where id = p_id) then return; end if;
  select * into x from public.supplier_purchases where id = p_purchase for update; if x.id is null then raise exception 'Alım bulunamadı.'; end if;
  select name into v_n from public.suppliers where id = x.supplier_id;
  if p_amount is null or p_amount <= 0 or p_amount > x.total - x.paid_total then raise exception 'Ödeme en fazla % olabilir.', app.tl(x.total - x.paid_total); end if;
  if p_from_register then if (select kind from public.payment_methods where id = p_method) <> 'cash' then raise exception 'Kasadan yalnızca nakit ödenir.'; end if; s := (app.open_session()).id; end if;
  insert into public.supplier_payments (id, purchase_id, amount, method_id, from_register, session_id, note, paid_on, created_by) values (p_id, p_purchase, p_amount, p_method, p_from_register, s, nullif(trim(p_note), ''), coalesce(p_paid_on, app.business_day()), v_me);
  if s is not null then insert into public.cash_transactions (session_id, type, method_id, amount, ref_id, note, created_by) values (s, 'supplier', p_method, -p_amount, p_id, v_n, v_me); end if;
  update public.supplier_purchases set paid_total = paid_total + p_amount where id = p_purchase;
  perform app.log('supplier.pay', 'supplier_purchases', p_purchase::text, v_n, jsonb_build_object('ödenen', x.paid_total), jsonb_build_object('ödenen', x.paid_total + p_amount, 'toplam', x.total)); perform app.emit('finance', 'supplier', p_purchase);
end $$;

-- p_items: [{inventory_id, qty, unit_price}]
create function public.add_purchase(p_id uuid, p_supplier uuid, p_date date, p_items jsonb, p_invoice_no text default null, p_description text default null, p_attachment text default null, p_paid bigint default 0, p_method text default 'cash', p_from_register boolean default false) returns uuid language plpgsql security definer set search_path = '' as $$
declare v_me uuid; v_total bigint; r record; v public.inventory; v_new bigint;
begin
  v_me := app.require('supplier.manage'); if exists (select 1 from public.supplier_purchases where id = p_id) then return p_id; end if;
  select sum(round((i->>'qty')::numeric * (i->>'unit_price')::bigint))::bigint into v_total from jsonb_array_elements(p_items) i;
  if coalesce(v_total, 0) <= 0 then raise exception 'En az bir kalem ve tutar girin.'; end if;
  insert into public.supplier_purchases (id, supplier_id, purchase_date, invoice_no, description, attachment_path, total, created_by) values (p_id, p_supplier, p_date, nullif(trim(p_invoice_no), ''), nullif(trim(p_description), ''), p_attachment, v_total, v_me);
  for r in select (i->>'inventory_id')::uuid inv, (i->>'qty')::numeric q, (i->>'unit_price')::bigint p from jsonb_array_elements(p_items) i order by 1 loop
    if r.q is null or r.q <= 0 or r.p is null or r.p < 0 then raise exception 'Miktar ve fiyatı kontrol edin.'; end if;
    insert into public.supplier_purchase_items (purchase_id, inventory_id, qty, unit_price, line_total) values (p_id, r.inv, r.q, r.p, round(r.q * r.p)::bigint);
    select * into v from public.inventory where id = r.inv for update; if v.id is null then raise exception 'Stok kalemi bulunamadı.'; end if;
    -- Ağırlıklı ortalama maliyet
    v_new := case when v.qty <= 0 then r.p else round((v.qty * v.unit_cost + r.q * r.p) / (v.qty + r.q))::bigint end;
    update public.inventory set unit_cost = v_new, last_price = r.p, last_in_at = now(), supplier_id = p_supplier where id = r.inv;
    perform app.move_stock(r.inv, 'purchase', r.q, null, p_id, null, r.p);
  end loop;
  perform app.log('supplier.purchase', 'supplier_purchases', p_id::text, (select name from public.suppliers where id = p_supplier), null, jsonb_build_object('toplam', v_total)); perform app.emit('stock', 'purchase', p_id);
  if coalesce(p_paid, 0) > 0 then perform public.pay_purchase(gen_random_uuid(), p_id, p_paid, p_method, p_from_register, p_date); end if;
  return p_id;
end $$;

create function public.adjust_stock(p_inventory uuid, p_type text, p_qty numeric, p_note text) returns void language plpgsql security definer set search_path = '' as $$
declare v public.inventory; v_delta numeric;
begin
  perform app.require('stock.manage');
  if p_type not in ('waste','spoilage','count','manual') then raise exception 'Geçersiz hareket türü.'; end if;
  if length(trim(coalesce(p_note, ''))) < 3 then raise exception 'Açıklama zorunlu.'; end if;
  select * into v from public.inventory where id = p_inventory for update;
  v_delta := case p_type when 'count' then p_qty - v.qty when 'manual' then p_qty else -abs(p_qty) end;
  if v_delta is null or v_delta = 0 then raise exception 'Miktar değişmiyor.'; end if;
  perform app.move_stock(p_inventory, p_type, v_delta, null, null, trim(p_note));
  perform app.log('stock.' || p_type, 'inventory', p_inventory::text, v.name, to_jsonb(v.qty), to_jsonb(v.qty + v_delta), trim(p_note)); perform app.emit('stock', p_type, p_inventory);
end $$;

-- ───────── Vardiya
create function public.clock(p_in boolean, p_employee uuid default null) returns void language plpgsql security definer set search_path = '' as $$
declare v_me public.employees := app.me(); v_e uuid := coalesce(p_employee, v_me.id);
begin
  if v_me.id is null then raise exception 'Oturum yok.' using errcode = '42501'; end if;
  if v_e <> v_me.id then perform app.require('shift.manage'); end if;
  if p_in then
    if exists (select 1 from public.shifts where employee_id = v_e and ended_at is null) then raise exception 'Mesai zaten başlamış.'; end if;
    insert into public.shifts (employee_id, edited_by) values (v_e, case when v_e <> v_me.id then v_me.id end);
  else
    update public.shifts set ended_at = now(), edited_by = case when v_e <> v_me.id then v_me.id else edited_by end where employee_id = v_e and ended_at is null;
    if not found then raise exception 'Açık mesai yok.'; end if;
  end if;
  perform app.log(case when p_in then 'shift.start' else 'shift.end' end, 'shifts', v_e::text, app.emp_name(v_e)); perform app.emit('shift', 'clock', v_e);
end $$;

create function public.edit_shift(p_id uuid, p_start timestamptz, p_end timestamptz, p_note text) returns void language plpgsql security definer set search_path = '' as $$
declare v_me uuid; s public.shifts;
begin
  v_me := app.require('shift.manage'); if length(trim(coalesce(p_note, ''))) < 3 then raise exception 'Düzeltme nedeni zorunlu.'; end if;
  if p_end is not null and p_end < p_start then raise exception 'Bitiş, başlangıçtan önce olamaz.'; end if;
  select * into s from public.shifts where id = p_id for update;
  update public.shifts set started_at = p_start, ended_at = p_end, note = trim(p_note), edited_by = v_me where id = p_id;
  perform app.log('shift.edit', 'shifts', p_id::text, app.emp_name(s.employee_id), jsonb_build_object('başlangıç', s.started_at, 'bitiş', s.ended_at), jsonb_build_object('başlangıç', p_start, 'bitiş', p_end), trim(p_note));
end $$;

-- ───────── Oturum bilgisi, ilk kurulum
create function public.my_profile() returns jsonb language sql stable security definer set search_path = '' as $$
select jsonb_build_object('id', e.id, 'name', e.full_name, 'username', e.username, 'role', r.id, 'role_name', r.name, 'is_admin', r.is_admin, 'max_discount_pct', r.max_discount_pct,
  'has_pin', exists (select 1 from app.employee_pins p where p.employee_id = e.id),
  'on_shift', (select started_at from public.shifts s where s.employee_id = e.id and s.ended_at is null),
  'perms', (select coalesce(jsonb_agg(p.id), '[]'::jsonb) from public.permissions p where app.employee_has(e.id, p.id)))
from public.employees e join public.roles r on r.id = e.role_id where e.user_id = auth.uid() and e.active $$;

create function public.needs_setup() returns boolean language sql stable security definer set search_path = '' as $$ select not exists (select 1 from public.employees e join public.roles r on r.id = e.role_id where r.is_admin) $$;

-- Yalnızca sunucu (service_role) çağırabilir; ikinci kez çalışmaz.
create function public.bootstrap_admin(p_user uuid, p_name text, p_username text) returns uuid language plpgsql security definer set search_path = '' as $$
declare v uuid;
begin
  perform pg_advisory_xact_lock(727272);
  if not public.needs_setup() then raise exception 'Kurulum daha önce tamamlanmış.'; end if;
  insert into public.employees (user_id, full_name, username, role_id, start_date) values (p_user, p_name, p_username, 'admin', current_date) returning id into v;
  perform app.log('setup.admin', 'employees', v::text, p_name); return v;
end $$;

create function public.staff_can_manage(p_emp uuid) returns boolean language sql stable security definer set search_path = '' as $$ select app.employee_has(p_emp, 'staff.manage') $$;
create function public.end_sessions(p_user uuid) returns void language sql security definer set search_path = '' as $$ delete from auth.sessions where user_id = p_user $$;

-- ───────── Raporlar
create function app.report_guard(p_from date, p_to date, p_perm text default 'report.view') returns void language plpgsql stable security definer set search_path = '' as $$
begin
  -- Rapor yetkisi olmayan ama ciro yetkisi olan personel yalnızca bugünü görebilir
  if app.has_perm('report.view') or app.has_perm(p_perm) or (app.has_perm('revenue.view') and p_from = p_to and p_from = app.business_day()) then return; end if;
  raise exception 'Rapor yetkiniz yok.' using errcode = '42501';
end $$;

create function public.finance_summary(p_from date, p_to date) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare j jsonb;
begin
  perform app.report_guard(p_from, p_to, 'finance.view');
  with inc as (select source, sum(amount) a from public.income_transactions where business_day between p_from and p_to and voided_at is null group by source),
  pay as (select m.kind, sum(case p.kind when 'payment' then p.amount else -p.amount end) a from public.payments p join public.payment_methods m on m.id = p.method_id where p.business_day between p_from and p_to group by m.kind),
  o as (select count(*) c, coalesce(sum(total), 0) t, coalesce(sum(discount_total), 0) d from public.orders where status = 'closed' and business_day between p_from and p_to),
  ex as (select coalesce(sum(amount), 0) a, coalesce(sum(amount) filter (where m.kind = 'cash'), 0) c from public.expenses e join public.payment_methods m on m.id = e.method_id where paid_on between p_from and p_to and voided_at is null),
  pu as (select coalesce(sum(total), 0) a from public.supplier_purchases where purchase_date between p_from and p_to),
  sp as (select coalesce(sum(amount), 0) a, coalesce(sum(amount) filter (where m.kind = 'cash'), 0) c from public.supplier_payments x join public.payment_methods m on m.id = x.method_id where paid_on between p_from and p_to),
  oi as (select coalesce(sum(i.amount) filter (where m.kind = 'cash'), 0) c from public.income_transactions i join public.payment_methods m on m.id = i.method_id where i.source in ('manual','overpayment') and i.voided_at is null and i.business_day between p_from and p_to),
  cx as (select count(*) c, coalesce(sum(line_total), 0) a from public.order_items where status = 'cancelled' and status_at >= p_from and status_at < p_to + 2 and app.business_day(status_at) between p_from and p_to),
  x as (select coalesce((select a from inc where source = 'sale'), 0) sale, -coalesce((select a from inc where source = 'refund'), 0) refund, coalesce((select sum(a) from inc where source in ('manual','overpayment')), 0) other,
    coalesce((select a from pay where kind = 'cash'), 0) cash, coalesce((select a from pay where kind = 'card'), 0) card, coalesce((select a from pay where kind = 'meal_card'), 0) meal)
  select jsonb_build_object('gross_sales', x.sale, 'refunds', x.refund, 'net_sales', x.sale - x.refund, 'orders', o.c, 'avg_order', case when o.c > 0 then round(o.t::numeric / o.c) else 0 end, 'discounts', o.d,
    'cash', x.cash, 'card', x.card, 'meal', x.meal, 'collected', x.cash + x.card + x.meal, 'other_income', x.other, 'expenses', ex.a, 'purchases', pu.a, 'cancel_count', cx.c, 'cancel_total', cx.a,
    'net_result', x.sale - x.refund + x.other - ex.a - pu.a,
    'cash_in', x.cash + oi.c, 'cash_out', ex.c + sp.c, 'cash_flow', x.cash + oi.c - ex.c - sp.c, 'supplier_paid', sp.a,
    'register_diff', (select coalesce(sum(difference), 0) from public.cash_sessions where status = 'closed' and business_day between p_from and p_to),
    'corrections', (select coalesce(sum(c.amount), 0) from public.cash_corrections c join public.cash_sessions s on s.id = c.session_id where s.business_day between p_from and p_to))
  into j from x, o, ex, pu, sp, oi, cx;
  return j;
end $$;

create function public.sales_breakdown(p_from date, p_to date) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.report_guard(p_from, p_to);
  -- Ürün cirosu: hesap indirimi kalemlere oransal dağıtılır.
  return (with li as (select i.product_id, i.product_name, i.category_id, i.qty, i.line_total::numeric * o.total / nullif(o.subtotal, 0) net, c.unit_cost
      from public.order_items i join public.orders o on o.id = i.order_id left join public.order_item_costs c on c.order_item_id = i.id where o.status = 'closed' and o.business_day between p_from and p_to and i.status <> 'cancelled'),
    pr as (select product_id, max(product_name) n, sum(qty) q, round(sum(net)) r, case when bool_and(unit_cost is not null) and app.has_perm('cost.view') then sum(unit_cost * qty) end cost from li group by product_id)
  select jsonb_build_object(
    'products', (select coalesce(jsonb_agg(jsonb_build_object('id', product_id, 'name', n, 'qty', q, 'revenue', r, 'cost', cost) order by q desc, r desc), '[]'::jsonb) from pr),
    'unsold', (select coalesce(jsonb_agg(p.name order by p.name), '[]'::jsonb) from public.products p where p.deleted_at is null and p.active and not exists (select 1 from pr where pr.product_id = p.id)),
    'categories', (select coalesce(jsonb_agg(jsonb_build_object('name', n, 'qty', q, 'revenue', r) order by r desc), '[]'::jsonb) from (select coalesce(c.name, 'Kategorisiz') n, sum(li.qty) q, round(sum(li.net)) r from li left join public.categories c on c.id = li.category_id group by 1) z),
    'types', (select coalesce(jsonb_agg(jsonb_build_object('type', type, 'orders', c, 'revenue', r)), '[]'::jsonb) from (select type, count(*) c, sum(total - refunded_total) r from public.orders where status = 'closed' and business_day between p_from and p_to group by type) z),
    'brands', (select coalesce(jsonb_agg(jsonb_build_object('name', n, 'amount', a) order by a desc), '[]'::jsonb) from (select coalesce(b.name, 'Marka belirtilmedi') n, sum(case p.kind when 'payment' then p.amount else -p.amount end) a from public.payments p join public.payment_methods m on m.id = p.method_id and m.kind = 'meal_card' left join public.meal_card_brands b on b.id = p.brand_id where p.business_day between p_from and p_to group by 1) z)));
end $$;

create function public.sales_series(p_from date, p_to date, p_grain text) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_tz text; v_start int;
begin
  perform app.report_guard(p_from, p_to, 'finance.view');
  select timezone, day_start_hour into v_tz, v_start from public.business_settings;
  if p_grain = 'hour' then
    return (select jsonb_agg(jsonb_build_object('key', lpad(((v_start + n) % 24)::text, 2, '0') || ':00', 'sales', coalesce(z.a, 0), 'orders', coalesce(z.c, 0), 'expenses', 0) order by n)
      from generate_series(0, 23) n left join (select extract(hour from b.created_at at time zone v_tz)::int h, sum(i.line_total) a, count(distinct b.id) c from public.order_batches b join public.order_items i on i.batch_id = b.id and i.status <> 'cancelled' join public.orders o on o.id = b.order_id and o.status in ('open','closed')
        where b.created_at >= p_from and b.created_at < p_to + 2 and app.business_day(b.created_at) between p_from and p_to group by 1) z on z.h = (v_start + n) % 24);
  end if;
  if p_grain not in ('day','week','month','year') then raise exception 'Geçersiz aralık.'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('key', d::date, 'sales', (select coalesce(sum(amount), 0) from public.income_transactions where source in ('sale','refund') and business_day >= greatest(d::date, p_from) and business_day < d + ('1 ' || p_grain)::interval and business_day <= p_to),
      'orders', (select count(*) from public.orders where status = 'closed' and business_day >= greatest(d::date, p_from) and business_day < d + ('1 ' || p_grain)::interval and business_day <= p_to),
      'expenses', (select coalesce(sum(amount), 0) from public.expenses where voided_at is null and paid_on >= greatest(d::date, p_from) and paid_on < d + ('1 ' || p_grain)::interval and paid_on <= p_to) + (select coalesce(sum(total), 0) from public.supplier_purchases where purchase_date >= greatest(d::date, p_from) and purchase_date < d + ('1 ' || p_grain)::interval and purchase_date <= p_to)) order by d), '[]'::jsonb)
    from generate_series(date_trunc(p_grain, p_from::timestamp), p_to::timestamp, ('1 ' || p_grain)::interval) d);
end $$;

create function public.staff_report(p_from date, p_to date) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not (app.has_perm('report.view') or app.has_perm('staff.view')) then raise exception 'Yetkiniz yok.' using errcode = '42501'; end if;
  return (with b as (select b.id, b.created_by, sum(i.qty) q, sum(i.line_total) a from public.order_batches b join public.order_items i on i.batch_id = b.id and i.status <> 'cancelled' where b.created_at >= p_from and b.created_at < p_to + 2 and app.business_day(b.created_at) between p_from and p_to group by b.id)
  select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'name', e.full_name, 'role', r.name, 'active', e.active,
    'batches', (select count(*) from b where b.created_by = e.id), 'items', (select coalesce(sum(q), 0) from b where b.created_by = e.id), 'amount', (select coalesce(sum(a), 0) from b where b.created_by = e.id),
    'tables', (select count(*) from public.orders o where o.opened_by = e.id and o.type = 'table' and o.status <> 'cancelled' and app.business_day(o.opened_at) between p_from and p_to),
    'collected', (select coalesce(sum(amount), 0) from public.payments p where p.created_by = e.id and p.kind = 'payment' and not p.correction and p.business_day between p_from and p_to),
    'cancels', (select count(*) from public.order_items i where i.cancelled_by = e.id and app.business_day(i.status_at) between p_from and p_to),
    'minutes', (select coalesce(round(sum(extract(epoch from coalesce(s.ended_at, now()) - s.started_at) / 60)), 0) from public.shifts s where s.employee_id = e.id and app.business_day(s.started_at) between p_from and p_to)) order by e.full_name), '[]'::jsonb)
    from public.employees e join public.roles r on r.id = e.role_id);
end $$;

create function public.refund_report(p_from date, p_to date) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.report_guard(p_from, p_to);
  return (select coalesce(jsonb_agg(z order by z->>'at' desc), '[]'::jsonb) from (
    select jsonb_build_object('kind', 'İptal', 'at', i.status_at, 'label', app.order_label(o), 'no', o.order_no, 'detail', i.qty || 'x ' || i.product_name, 'amount', i.line_total, 'reason', i.cancel_reason, 'by', app.emp_name(i.cancelled_by)) z
      from public.order_items i join public.orders o on o.id = i.order_id where i.status = 'cancelled' and app.business_day(i.status_at) between p_from and p_to
    union all select jsonb_build_object('kind', case when p.correction then 'Yöntem düzeltme' else 'İade' end, 'at', p.created_at, 'label', app.order_label(o), 'no', o.order_no, 'detail', m.name, 'amount', p.amount, 'reason', p.reason, 'by', app.emp_name(p.created_by))
      from public.payments p join public.orders o on o.id = p.order_id join public.payment_methods m on m.id = p.method_id where p.kind = 'refund' and p.business_day between p_from and p_to) q);
end $$;

create function public.dashboard() returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare d date := app.business_day(); v_t timestamptz := now() - interval '30 hours';
begin
  perform app.report_guard(d, d);
  return public.finance_summary(d, d) || jsonb_build_object('day', d,
    'open_count', (select count(*) from public.orders where status = 'open' and type = 'table'), 'open_total', (select coalesce(sum(total - paid_total), 0) from public.orders where status = 'open'),
    'pending_items', (select count(distinct batch_id) from public.order_items where status in ('new','preparing') and created_at > now() - interval '12 hours'),
    'batches', (select count(*) from public.order_batches b join public.orders o on o.id = b.order_id and o.status in ('open','closed') where b.created_at > v_t and app.business_day(b.created_at) = d),
    'top_product', (select jsonb_build_object('name', product_name, 'qty', sum(i.qty)) from public.order_items i join public.orders o on o.id = i.order_id where o.status in ('open','closed') and i.status <> 'cancelled' and i.created_at > v_t and app.business_day(i.created_at) = d group by product_name order by sum(i.qty) desc, product_name limit 1),
    'top_category', (select jsonb_build_object('name', c.name, 'amount', sum(i.line_total)) from public.order_items i join public.orders o on o.id = i.order_id join public.categories c on c.id = i.category_id where o.status in ('open','closed') and i.status <> 'cancelled' and i.created_at > v_t and app.business_day(i.created_at) = d group by c.name order by sum(i.line_total) desc limit 1),
    'hours', public.sales_series(d, d, 'hour'),
    'recent', (select coalesce(jsonb_agg(z), '[]'::jsonb) from (select l.id, l.at, l.actor_name "by", l.action, l.label from public.audit_logs l where l.action ~ '^(order|payment|item|register|expense)\.' order by l.at desc, l.id desc limit 12) z),
    'low_stock', (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'qty', qty, 'unit', unit) order by name), '[]'::jsonb) from public.inventory where active and min_qty > 0 and qty <= min_qty));
end $$;

create function public.customer_stats() returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.has_perm('customer.manage') then raise exception 'Yetkiniz yok.' using errcode = '42501'; end if;
  return (select coalesce(jsonb_object_agg(customer_id, jsonb_build_object('orders', c, 'spent', s, 'last', l)), '{}'::jsonb) from (select customer_id, count(*) c, sum(total - refunded_total) s, max(opened_at) l from public.orders where customer_id is not null and status = 'closed' group by 1) z);
end $$;
