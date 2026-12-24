-- MIEL COFFEE MANAGEMENT · 2/5 · İş kuralları: sipariş, iptal, indirim, ödeme, kasa
-- Bütün para ve sipariş yazma işlemleri bu fonksiyonlardan geçer; her fonksiyon tek bir transaction'dır.

-- ───────── Yardımcılar
create function app.me() returns public.employees language sql stable security definer set search_path = '' as
$$ select e from public.employees e where e.user_id = auth.uid() and e.active $$;

create function app.employee_has(p_emp uuid, p_perm text) returns boolean language sql stable security definer set search_path = '' as
$$ select exists (select 1 from public.employees e join public.roles r on r.id = e.role_id
     where e.id = p_emp and e.active and (r.is_admin or coalesce(
       (select x.allowed from public.employee_permissions x where x.employee_id = e.id and x.permission_id = p_perm),
       exists (select 1 from public.role_permissions rp where rp.role_id = r.id and rp.permission_id = p_perm)))) $$;

create function app.has_perm(p_perm text) returns boolean language sql stable security definer set search_path = '' as
$$ select exists (select 1 from public.employees e where e.user_id = auth.uid() and app.employee_has(e.id, p_perm)) $$;

create function app.is_admin() returns boolean language sql stable security definer set search_path = '' as
$$ select exists (select 1 from public.employees e join public.roles r on r.id = e.role_id where e.user_id = auth.uid() and e.active and r.is_admin) $$;

create function app.is_staff() returns boolean language sql stable security definer set search_path = '' as
$$ select exists (select 1 from public.employees e where e.user_id = auth.uid() and e.active) $$;

-- Yetki yoksa hata verir. Onay kodu varsa (yönetici PIN'i ile alınmış, tek kullanımlık) onaylayanı döndürür.
create function app.require(p_perm text, p_approval uuid default null) returns uuid language plpgsql security definer set search_path = '' as $$
declare v_me public.employees := app.me(); v_by uuid;
begin
  if v_me.id is null then raise exception 'Oturumunuz geçerli değil. Lütfen yeniden giriş yapın.' using errcode = '42501'; end if;
  if app.employee_has(v_me.id, p_perm) then return v_me.id; end if;
  if p_approval is not null then
    update app.approvals set used_at = now() where id = p_approval and requester = v_me.id and permission_id = p_perm and used_at is null and created_at > now() - interval '3 minutes' returning approver into v_by;
    if v_by is not null and app.employee_has(v_by, p_perm) then return v_by; end if;
  end if;
  raise exception 'Bu işlem için yetkiniz yok.' using errcode = '42501', hint = p_perm;
end $$;

create function app.business_day(p_at timestamptz default now()) returns date language sql stable security definer set search_path = '' as
$$ select ((p_at at time zone s.timezone) - make_interval(hours => s.day_start_hour))::date from public.business_settings s where s.id = 1 $$;

create function app.tl(p bigint) returns text language sql immutable set search_path = '' as $$ select to_char(p / 100.0, 'FM999999990.00') || ' TL' $$;

create function app.log(p_action text, p_entity text, p_id text, p_label text, p_old jsonb default null, p_new jsonb default null, p_note text default null) returns void language plpgsql security definer set search_path = '' as $$
declare v_me public.employees := app.me();
begin
  insert into public.audit_logs (actor_id, actor_name, action, entity, entity_id, label, old_value, new_value, note)
  values (v_me.id, coalesce(v_me.full_name, 'Sistem'), p_action, p_entity, p_id, p_label, p_old, p_new, p_note);
end $$;

create function app.emit(p_topic text, p_kind text, p_ref uuid default null, p_label text default null, p_detail text default null) returns void language plpgsql security definer set search_path = '' as $$
declare v_me public.employees := app.me();
begin
  insert into public.change_feed (topic, kind, ref, label, actor, actor_name, detail) values (p_topic, p_kind, p_ref, p_label, v_me.id, v_me.full_name, p_detail);
end $$;

create function app.emp_name(p uuid) returns text language sql stable security definer set search_path = '' as $$ select full_name from public.employees where id = p $$;

create function app.order_label(p_order public.orders) returns text language sql stable security definer set search_path = '' as
$$ select case p_order.type when 'table' then (select name from public.tables where id = p_order.table_id) when 'self' then 'Self ' || right(p_order.order_no, 4) else 'Paket ' || right(p_order.order_no, 4) end $$;

create function app.lock_order(p_id uuid, p_open boolean default true) returns public.orders language plpgsql security definer set search_path = '' as $$
declare v public.orders;
begin
  select * into v from public.orders where id = p_id for update;
  if v.id is null then raise exception 'Hesap bulunamadı.'; end if;
  if p_open and v.status <> 'open' then raise exception 'Bu hesap artık açık değil (kapatılmış veya taşınmış).' using hint = 'order_closed'; end if;
  return v;
end $$;

create function app.open_session() returns public.cash_sessions language plpgsql security definer set search_path = '' as $$
declare v public.cash_sessions;
begin
  select * into v from public.cash_sessions where status = 'open' order by opened_at limit 1 for share;
  if v.id is null then raise exception 'Kasa açık değil. Önce kasa açılışı yapın.' using hint = 'register_closed'; end if;
  return v;
end $$;

-- ───────── Yönetici onayı (PIN)
create function public.set_my_pin(p_pin text) returns void language plpgsql security definer set search_path = '' as $$
declare v_me public.employees := app.me();
begin
  if v_me.id is null then raise exception 'Oturum yok.' using errcode = '42501'; end if;
  if p_pin !~ '^[0-9]{6}$' then raise exception 'PIN 6 haneli rakam olmalı.'; end if;
  insert into app.employee_pins values (v_me.id, extensions.crypt(p_pin, extensions.gen_salt('bf', 10)), now())
  on conflict (employee_id) do update set pin_hash = excluded.pin_hash, updated_at = now();
  perform app.log('pin.set', 'employees', v_me.id::text, v_me.full_name);
end $$;

create function public.request_approval(p_perm text, p_pin text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_me public.employees := app.me(); v_by public.employees; v_id uuid;
begin
  if v_me.id is null then raise exception 'Oturum yok.' using errcode = '42501'; end if;
  perform pg_advisory_xact_lock(hashtext('pin' || v_me.id::text));
  if (select count(*) from app.pin_attempts where requester = v_me.id and not ok and at > now() - interval '10 minutes') >= 5 then
    return jsonb_build_object('ok', false, 'message', 'Çok fazla hatalı PIN denendi. 10 dakika sonra yeniden deneyin.');
  end if;
  select e.* into v_by from public.employees e join app.employee_pins p on p.employee_id = e.id
   where app.employee_has(e.id, p_perm) and p.pin_hash = extensions.crypt(p_pin, p.pin_hash) limit 1;
  insert into app.pin_attempts (requester, ok) values (v_me.id, v_by.id is not null);
  if v_by.id is null then
    perform app.log('approval.denied', 'approvals', null, p_perm);
    return jsonb_build_object('ok', false, 'message', 'PIN hatalı veya bu PIN''in sahibinin yetkisi yok.');
  end if;
  insert into app.approvals (permission_id, requester, approver) values (p_perm, v_me.id, v_by.id) returning id into v_id;
  perform app.log('approval.granted', 'approvals', v_id::text, p_perm, null, jsonb_build_object('onaylayan', v_by.full_name));
  return jsonb_build_object('ok', true, 'approval', v_id, 'approver', v_by.full_name);
end $$;

-- ───────── Kampanya hesaplama
create function app.campaign_live(c public.campaigns, p_at timestamptz) returns boolean language plpgsql stable security definer set search_path = '' as $$
declare v_local timestamp := p_at at time zone (select timezone from public.business_settings); t time := v_local::time;
begin
  return (c.starts_on is null or v_local::date >= c.starts_on) and (c.ends_on is null or v_local::date <= c.ends_on)
    and extract(isodow from v_local)::int = any (c.days)
    and (c.start_time is null or c.end_time is null or (case when c.start_time <= c.end_time then t >= c.start_time and t < c.end_time else t >= c.start_time or t < c.end_time end));
end $$;

create function app.campaign_amount(p_order uuid, p_campaign uuid) returns bigint language plpgsql stable security definer set search_path = '' as $$
declare c public.campaigns; v bigint := 0; v_qty int;
begin
  select * into c from public.campaigns where id = p_campaign;
  if c.id is null then return 0; end if;
  if c.type = 'combo' then
    with units as (
      select s.side, i.unit_price, row_number() over (partition by s.side order by i.unit_price desc, i.id, n) rn
      from public.order_items i join public.order_batches b on b.id = i.batch_id
      cross join (values (1),(2)) s(side) cross join lateral generate_series(1, i.qty) n
      where i.order_id = p_order and i.status <> 'cancelled' and app.campaign_live(c, b.created_at)
        and (exists (select 1 from public.campaign_products x where x.campaign_id = c.id and x.product_id = i.product_id and x.side = s.side)
          or exists (select 1 from public.campaign_categories x where x.campaign_id = c.id and x.category_id = i.category_id and x.side = s.side)))
    select coalesce(sum(greatest(0, a.unit_price + z.unit_price - c.value)), 0) into v from units a join units z on z.rn = a.rn and z.side = 2 where a.side = 1;
    return v;
  end if;
  select coalesce(sum(i.line_total), 0), coalesce(sum(i.qty), 0) into v, v_qty
  from public.order_items i join public.order_batches b on b.id = i.batch_id
  where i.order_id = p_order and i.status <> 'cancelled' and app.campaign_live(c, b.created_at)
    and ((not exists (select 1 from public.campaign_products x where x.campaign_id = c.id) and not exists (select 1 from public.campaign_categories x where x.campaign_id = c.id))
      or exists (select 1 from public.campaign_products x where x.campaign_id = c.id and x.product_id = i.product_id)
      or exists (select 1 from public.campaign_categories x where x.campaign_id = c.id and x.category_id = i.category_id));
  if v_qty < c.min_qty then return 0; end if;
  return case c.type when 'amount' then least(v, c.value * v_qty) else round(v * c.value / 100.0)::bigint end;
end $$;

-- Hesabı kalemlerden yeniden hesaplar. Ödenmiş tutarın altına inen her değişiklik reddedilir.
create function app.recalc(p_order uuid) returns public.orders language plpgsql security definer set search_path = '' as $$
declare v public.orders; d record; v_sub bigint; v_left bigint; v_amt bigint; v_disc bigint := 0;
begin
  select * into v from public.orders where id = p_order for update;
  select coalesce(sum(line_total), 0) into v_sub from public.order_items where order_id = p_order and status <> 'cancelled';
  v_left := v_sub;
  for d in select * from public.order_discounts where order_id = p_order and removed_at is null order by (kind = 'campaign') desc, created_at, id loop
    v_amt := least(v_left, case d.kind when 'percent' then round(v_sub * d.value / 100)::bigint when 'amount' then d.value::bigint else app.campaign_amount(p_order, d.campaign_id) end);
    update public.order_discounts set amount = v_amt where id = d.id and amount <> v_amt;
    v_disc := v_disc + v_amt; v_left := v_left - v_amt;
  end loop;
  if v_sub - v_disc < v.paid_total then raise exception 'Bu değişiklik hesabı ödenmiş tutarın altına düşürüyor. Önce ilgili ödemeyi iade edin.'; end if;
  update public.orders set subtotal = v_sub, discount_total = v_disc, total = v_sub - v_disc, last_activity_at = now(), version = version + 1 where id = p_order returning * into v;
  return v;
end $$;

-- ───────── Hesabın ekrana giden tam hali
create function app.order_json(p_id uuid) returns jsonb language sql stable security definer set search_path = '' as $$
select jsonb_build_object(
  'id', o.id, 'no', o.order_no, 'type', o.type, 'table_id', o.table_id, 'label', app.order_label(o), 'status', o.status, 'version', o.version,
  'opened_by', o.opened_by, 'waiter', app.emp_name(o.opened_by), 'opened_at', o.opened_at, 'last_at', o.last_activity_at, 'closed_at', o.closed_at,
  'bill', o.bill_requested, 'note', o.note, 'address', o.delivery_address, 'day', o.business_day,
  'customer', (select jsonb_build_object('id', c.id, 'name', c.full_name, 'phone', c.phone, 'address', c.address) from public.customers c where c.id = o.customer_id),
  'subtotal', o.subtotal, 'discount', o.discount_total, 'total', o.total, 'paid', o.paid_total, 'refunded', o.refunded_total,
  'remaining', case when o.status = 'open' then o.total - o.paid_total else 0 end,
  'batches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'at', b.created_at, 'client_at', b.client_created_at, 'by', app.emp_name(b.created_by), 'items', (
      select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'product_id', i.product_id, 'name', i.product_name, 'qty', i.qty, 'price', i.unit_price, 'total', i.line_total,
        'paid_qty', i.paid_qty, 'note', i.note, 'status', i.status, 'station_id', i.station_id, 'cancel_reason', i.cancel_reason, 'category_id', i.category_id,
        'options', coalesce((select jsonb_agg(jsonb_build_object('id', op.option_id, 'name', op.option_name, 'price', op.price_delta) order by op.id) from public.order_item_options op where op.order_item_id = i.id), '[]'::jsonb)
      ) order by i.sort, i.created_at, i.id), '[]'::jsonb) from public.order_items i where i.batch_id = b.id)) order by b.created_at)
      from public.order_batches b where b.order_id = o.id), '[]'::jsonb),
  'discounts', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'label', d.label, 'amount', d.amount, 'campaign_id', d.campaign_id, 'by', app.emp_name(d.applied_by)) order by d.created_at)
      from public.order_discounts d where d.order_id = o.id and d.removed_at is null), '[]'::jsonb),
  'payments', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'kind', p.kind, 'method', p.method_id, 'method_name', m.name, 'brand', br.name, 'amount', p.amount, 'at', p.created_at, 'by', app.emp_name(p.created_by), 'refund_of', p.refund_of, 'reason', p.reason, 'correction', p.correction) order by p.created_at, p.id)
      from public.payments p join public.payment_methods m on m.id = p.method_id left join public.meal_card_brands br on br.id = p.brand_id where p.order_id = o.id), '[]'::jsonb))
from public.orders o where o.id = p_id $$;

create function public.get_orders(p_ids uuid[]) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.has_perm('floor.view') then raise exception 'Yetkiniz yok.' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(app.order_json(o.id)), '[]'::jsonb) from public.orders o where o.id = any (p_ids[1:50]));
end $$;

create function public.open_orders() returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.has_perm('floor.view') then raise exception 'Yetkiniz yok.' using errcode = '42501'; end if;
  -- Açık hesaplar + ödemesi alınmış olsa bile hâlâ hazırlanan siparişler
  return (select coalesce(jsonb_agg(app.order_json(o.id)), '[]'::jsonb) from public.orders o where o.status = 'open'
    or (o.status = 'closed' and o.closed_at > now() - interval '6 hours' and exists (select 1 from public.order_items i where i.order_id = o.id and i.status in ('new','preparing','ready'))));
end $$;

-- ───────── Stok düşümü: yalnızca reçetesi tanımlı ürünlerde
create function app.move_stock(p_inv uuid, p_type text, p_qty numeric, p_item uuid default null, p_purchase uuid default null, p_note text default null, p_cost bigint default null) returns void language plpgsql security definer set search_path = '' as $$
declare v public.inventory; v_me public.employees := app.me();
begin
  update public.inventory set qty = qty + p_qty where id = p_inv returning * into v;
  if v.id is null then raise exception 'Stok kalemi bulunamadı.'; end if;
  insert into public.inventory_movements (inventory_id, type, qty, unit_cost, balance, order_item_id, purchase_id, note, created_by)
  values (p_inv, p_type, p_qty, coalesce(p_cost, v.unit_cost), v.qty, p_item, p_purchase, p_note, v_me.id);
  if v.min_qty > 0 and v.qty <= v.min_qty and v.qty - p_qty > v.min_qty then perform app.emit('stock', 'low', v.id, v.name, v.qty::text || ' ' || v.unit); end if;
end $$;

-- ───────── Sipariş gönderme (tekrar gönderime karşı güvenli)
create function public.send_order(p_batch_id uuid, p_items jsonb, p_table_id uuid default null, p_order_id uuid default null, p_type text default 'table',
  p_client_at timestamptz default null, p_customer_id uuid default null, p_address text default null, p_note text default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_me uuid; v_ord public.orders; v_tbl public.tables; v_day date := app.business_day(); v_no int; it jsonb; v_p public.products; v_opts uuid[]; v_qty int; v_delta bigint; v_item uuid; v_n int := 0; g record; v_cnt int; v_names text[] := '{}';
begin
  v_me := app.require(case when p_type = 'self' then 'selfsale.use' else 'order.create' end);
  if p_batch_id is null then raise exception 'Sipariş anahtarı eksik.'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_batch_id::text, 0));
  if exists (select 1 from public.order_batches where id = p_batch_id) then
    return jsonb_build_object('duplicate', true, 'order', app.order_json((select order_id from public.order_batches where id = p_batch_id)));
  end if;
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) = 0 then raise exception 'Sepet boş.'; end if;
  if jsonb_array_length(p_items) > 100 then raise exception 'Tek seferde en fazla 100 satır gönderilebilir.'; end if;

  if p_order_id is not null then
    v_ord := app.lock_order(p_order_id);
  elsif p_type = 'table' then
    select * into v_tbl from public.tables where id = p_table_id for update;   -- aynı masaya aynı anda gelen siparişler sıraya girer
    if v_tbl.id is null or not v_tbl.active then raise exception 'Masa bulunamadı.'; end if;
    select * into v_ord from public.orders where table_id = p_table_id and status = 'open' and type = 'table' for update;
  elsif p_type not in ('self','delivery') then raise exception 'Geçersiz satış türü.';
  end if;

  if v_ord.id is null then
    insert into app.day_counters as dc (day, last_no) values (v_day, 1) on conflict (day) do update set last_no = dc.last_no + 1 returning last_no into v_no;
    insert into public.orders (order_no, type, table_id, customer_id, delivery_address, note, opened_by, business_day)
    values (to_char(v_day, 'YYMMDD') || '-' || lpad(v_no::text, 4, '0'), p_type, case when p_type = 'table' then p_table_id end, p_customer_id, nullif(trim(p_address), ''), nullif(trim(p_note), ''), v_me, v_day) returning * into v_ord;
    perform app.log('order.open', 'orders', v_ord.id::text, app.order_label(v_ord));
  end if;

  insert into public.order_batches (id, order_id, created_by, client_created_at) values (p_batch_id, v_ord.id, v_me, least(p_client_at, now()));

  for it in select * from jsonb_array_elements(p_items) loop
    v_n := v_n + 1; v_qty := (it->>'qty')::int;
    if v_qty is null or v_qty < 1 or v_qty > 99 then raise exception 'Adet 1 ile 99 arasında olmalı.'; end if;
    select * into v_p from public.products where id = (it->>'product_id')::uuid and deleted_at is null;
    if v_p.id is null or not v_p.active then raise exception 'Ürün artık satışta değil: %', coalesce(v_p.name, 'bilinmeyen ürün') using hint = 'unavailable'; end if;
    if not v_p.in_stock then raise exception '% stokta yok.', v_p.name using hint = 'unavailable'; end if;
    select coalesce(array_agg(distinct x::uuid), '{}') into v_opts from jsonb_array_elements_text(coalesce(it->'options', '[]'::jsonb)) x;
    select count(*) into v_cnt from public.product_options o join public.option_groups og on og.id = o.group_id and og.active join public.product_option_groups pg on pg.group_id = og.id and pg.product_id = v_p.id where o.id = any (v_opts) and o.active;
    if v_cnt <> cardinality(v_opts) then raise exception '%: seçeneklerden biri artık geçerli değil.', v_p.name using hint = 'unavailable'; end if;
    for g in select og.name, og.min_select, og.max_select, (select count(*) from public.product_options o where o.group_id = og.id and o.id = any (v_opts)) c
             from public.product_option_groups pg join public.option_groups og on og.id = pg.group_id and og.active where pg.product_id = v_p.id loop
      if g.c < g.min_select or g.c > g.max_select then raise exception '% için "%" seçimini kontrol edin.', v_p.name, g.name using hint = 'unavailable'; end if;
    end loop;
    select coalesce(sum(price_delta), 0) into v_delta from public.product_options where id = any (v_opts);
    insert into public.order_items (order_id, batch_id, product_id, product_name, category_id, station_id, qty, unit_price, note, sort)
    values (v_ord.id, p_batch_id, v_p.id, v_p.name, v_p.category_id, v_p.station_id, v_qty, greatest(0, v_p.price + v_delta), nullif(left(trim(it->>'note'), 200), ''), v_n) returning id into v_item;
    insert into public.order_item_options (order_item_id, option_id, group_name, option_name, price_delta)
      select v_item, o.id, og.name, o.name, o.price_delta from public.product_options o join public.option_groups og on og.id = o.group_id where o.id = any (v_opts) order by og.sort, o.sort;
    insert into public.order_item_costs select v_item, cost from public.product_costs where product_id = v_p.id;
    perform app.move_stock(r.inventory_id, 'sale', -r.qty * v_qty, v_item) from public.product_recipes r where r.product_id = v_p.id;
    v_names := v_names || (v_qty || 'x ' || v_p.name);
  end loop;

  update public.orders set bill_requested = false where id = v_ord.id and bill_requested;
  v_ord := app.recalc(v_ord.id);
  perform app.log('order.items_added', 'orders', v_ord.id::text, app.order_label(v_ord), null, to_jsonb(v_names));
  perform app.emit('order', 'new_batch', v_ord.id, app.order_label(v_ord), array_to_string(v_names, ', '));
  return jsonb_build_object('duplicate', false, 'order', app.order_json(v_ord.id));
end $$;

-- ───────── Hazırlama durumu
create function public.set_item_status(p_items uuid[], p_status text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_me uuid; v_ids uuid[]; x uuid;
begin
  if p_status not in ('new','preparing','ready','delivered') then raise exception 'Geçersiz durum.'; end if;
  v_me := app.require(case when p_status = 'delivered' and app.has_perm('order.create') then 'order.create' else 'kitchen.update' end);
  perform 1 from public.orders where id in (select order_id from public.order_items where id = any (p_items)) order by id for update;
  with u as (update public.order_items set status = p_status, status_at = now(), status_by = v_me where id = any (p_items) and status not in ('cancelled', p_status) returning order_id)
  select array_agg(distinct order_id) into v_ids from u;
  foreach x in array coalesce(v_ids, '{}') loop
    update public.orders set version = version + 1, last_activity_at = case when status = 'open' then now() else last_activity_at end where id = x;
    perform app.emit('order', 'status_' || p_status, x, (select app.order_label(o) from public.orders o where o.id = x));
  end loop;
  return (select coalesce(jsonb_agg(app.order_json(i)), '[]'::jsonb) from unnest(coalesce(v_ids, '{}')) i);
end $$;

create function public.set_item_note(p_item uuid, p_note text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_i public.order_items; v_o public.orders;
begin
  perform app.require('order.create');
  select * into v_i from public.order_items where id = p_item; v_o := app.lock_order(v_i.order_id);
  update public.order_items set note = nullif(left(trim(p_note), 200), '') where id = p_item;
  update public.orders set version = version + 1, last_activity_at = now() where id = v_o.id;
  perform app.log('item.note', 'order_items', p_item::text, app.order_label(v_o) || ' · ' || v_i.product_name, to_jsonb(v_i.note), to_jsonb(p_note));
  perform app.emit('order', 'updated', v_o.id, app.order_label(v_o));
  return app.order_json(v_o.id);
end $$;

create function public.request_bill(p_order uuid, p_on boolean default true) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.orders;
begin
  perform app.require('order.create'); v := app.lock_order(p_order);
  update public.orders set bill_requested = p_on, version = version + 1, last_activity_at = now() where id = p_order;
  perform app.log(case when p_on then 'order.bill_requested' else 'order.bill_cleared' end, 'orders', p_order::text, app.order_label(v));
  perform app.emit('order', case when p_on then 'bill' else 'updated' end, p_order, app.order_label(v));
  return app.order_json(p_order);
end $$;

-- ───────── İptal (satır silinmez, "iptal edildi" olarak kalır)
create function public.cancel_item(p_item uuid, p_qty int, p_reason text, p_approval uuid default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_by uuid; v_i public.order_items; v_o public.orders; v_c uuid; v_me uuid := (app.me()).id; r record;
begin
  v_by := app.require('order.cancel', p_approval);
  if length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'İptal nedeni zorunlu.'; end if;
  select * into v_i from public.order_items where id = p_item; if v_i.id is null then raise exception 'Kalem bulunamadı.'; end if;
  v_o := app.lock_order(v_i.order_id);
  select * into v_i from public.order_items where id = p_item for update;
  if v_i.status = 'cancelled' then raise exception 'Bu kalem zaten iptal edilmiş.'; end if;
  if p_qty is null or p_qty < 1 or p_qty > v_i.qty - v_i.paid_qty then raise exception 'En fazla % adet iptal edilebilir (ödenmiş adetler iptal edilemez).', v_i.qty - v_i.paid_qty; end if;
  -- Henüz hazırlanmaya başlanmadıysa, satışta düşülen malzeme oranında stoğa geri döner
  if v_i.status = 'new' then
    for r in select inventory_id, sum(qty) q from public.inventory_movements where order_item_id = p_item group by inventory_id having sum(qty) <> 0 order by inventory_id loop
      perform app.move_stock(r.inventory_id, 'sale_cancel', -r.q * p_qty / v_i.qty, p_item, null, 'Sipariş iptali');
    end loop;
  end if;
  if p_qty = v_i.qty then
    update public.order_items set status = 'cancelled', cancel_reason = trim(p_reason), cancelled_by = v_me, status_at = now(), status_by = v_me where id = p_item; v_c := p_item;
  else
    update public.order_items set qty = qty - p_qty where id = p_item;
    insert into public.order_items (order_id, batch_id, product_id, product_name, category_id, station_id, qty, unit_price, note, status, cancel_reason, cancelled_by, status_by, created_at, sort)
    values (v_i.order_id, v_i.batch_id, v_i.product_id, v_i.product_name, v_i.category_id, v_i.station_id, p_qty, v_i.unit_price, v_i.note, 'cancelled', trim(p_reason), v_me, v_me, v_i.created_at, v_i.sort) returning id into v_c;
    insert into public.order_item_options (order_item_id, option_id, group_name, option_name, price_delta) select v_c, option_id, group_name, option_name, price_delta from public.order_item_options where order_item_id = p_item;
  end if;
  v_o := app.recalc(v_o.id);
  perform app.log('item.cancel', 'order_items', v_c::text, app.order_label(v_o) || ' · ' || v_i.product_name, jsonb_build_object('adet', v_i.qty, 'tutar', v_i.line_total), jsonb_build_object('iptal_adet', p_qty, 'onaylayan', app.emp_name(v_by)), trim(p_reason));
  perform app.emit('order', 'item_cancelled', v_o.id, app.order_label(v_o), p_qty || 'x ' || v_i.product_name);
  -- Hiç kalem kalmadıysa boş hesap masayı meşgul etmesin
  if v_o.subtotal = 0 and v_o.paid_total = 0 and not exists (select 1 from public.order_items where order_id = v_o.id and status <> 'cancelled') then
    update public.orders set status = 'cancelled', cancel_reason = 'Bütün ürünler iptal edildi', closed_by = v_me, closed_at = now(), version = version + 1 where id = v_o.id;
    perform app.emit('order', 'cancelled', v_o.id, app.order_label(v_o));
  end if;
  return app.order_json(v_o.id);
end $$;

create function public.cancel_order(p_order uuid, p_reason text, p_approval uuid default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_by uuid; v public.orders; v_me uuid := (app.me()).id; r record;
begin
  v_by := app.require('order.cancel', p_approval);
  if length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'İptal nedeni zorunlu.'; end if;
  v := app.lock_order(p_order);
  if v.paid_total > 0 then raise exception 'Bu hesapta ödeme var. Önce ödemeleri iade edin.'; end if;
  for r in select m.inventory_id, i.id, sum(m.qty) q from public.order_items i join public.inventory_movements m on m.order_item_id = i.id where i.order_id = p_order and i.status = 'new' group by m.inventory_id, i.id having sum(m.qty) <> 0 order by m.inventory_id loop
    perform app.move_stock(r.inventory_id, 'sale_cancel', -r.q, r.id, null, 'Hesap iptali');
  end loop;
  update public.order_items set status = 'cancelled', cancel_reason = trim(p_reason), cancelled_by = v_me, status_at = now(), status_by = v_me where order_id = p_order and status <> 'cancelled';
  perform app.recalc(p_order);
  update public.orders set status = 'cancelled', cancel_reason = trim(p_reason), closed_by = v_me, closed_at = now() where id = p_order;
  perform app.log('order.cancel', 'orders', p_order::text, app.order_label(v), jsonb_build_object('tutar', v.total), jsonb_build_object('onaylayan', app.emp_name(v_by)), trim(p_reason));
  perform app.emit('order', 'cancelled', p_order, app.order_label(v));
  return app.order_json(p_order);
end $$;

-- ───────── İndirim ve kampanya
create function public.apply_discount(p_order uuid, p_kind text, p_value numeric, p_reason text, p_approval uuid default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_me public.employees := app.me(); v_by uuid; v public.orders; v_amt bigint; v_max numeric; v_man bigint;
begin
  perform app.require('order.discount'); v := app.lock_order(p_order);
  if p_kind not in ('percent','amount') or p_value is null or p_value <= 0 or (p_kind = 'percent' and p_value > 100) then raise exception 'İndirim değeri geçersiz.'; end if;
  if length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'İndirim nedeni zorunlu.'; end if;
  v_amt := case p_kind when 'percent' then round(v.subtotal * p_value / 100) else p_value end;
  select coalesce(sum(amount), 0) into v_man from public.order_discounts where order_id = p_order and removed_at is null and kind <> 'campaign';
  select max_discount_pct into v_max from public.roles where id = v_me.role_id;
  v_by := v_me.id;
  if (v_man + v_amt) * 100.0 > v.subtotal * v_max then v_by := app.require('order.discount_unlimited', p_approval); end if;
  insert into public.order_discounts (order_id, kind, value, label, reason, applied_by, approved_by)
  values (p_order, p_kind, p_value, case p_kind when 'percent' then 'İndirim %' || rtrim(rtrim(to_char(p_value, 'FM999990.00'), '0'), '.') else 'İndirim' end, trim(p_reason), v_me.id, v_by);
  v := app.recalc(p_order);
  perform app.log('order.discount', 'orders', p_order::text, app.order_label(v), null, jsonb_build_object('tür', p_kind, 'değer', p_value, 'tutar', v_amt, 'onaylayan', app.emp_name(v_by)), trim(p_reason));
  perform app.emit('order', 'updated', p_order, app.order_label(v));
  return app.order_json(p_order);
end $$;

create function public.apply_campaign(p_order uuid, p_campaign uuid default null, p_coupon text default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_me uuid; v public.orders; c public.campaigns; v_amt bigint;
begin
  v_me := app.require('order.discount'); v := app.lock_order(p_order);
  if nullif(trim(p_coupon), '') is not null then select * into c from public.campaigns where upper(coupon_code) = upper(trim(p_coupon)); else select * into c from public.campaigns where id = p_campaign and coupon_code is null; end if;
  if c.id is null or not c.active then raise exception 'Kampanya bulunamadı veya aktif değil.'; end if;
  if exists (select 1 from public.order_discounts where order_id = p_order and kind = 'campaign' and removed_at is null) then raise exception 'Bir hesaba tek kampanya uygulanabilir. Önce mevcut kampanyayı kaldırın.'; end if;
  v_amt := app.campaign_amount(p_order, c.id);
  if v_amt <= 0 then raise exception 'Bu hesap kampanya koşullarını sağlamıyor.'; end if;
  insert into public.order_discounts (order_id, kind, campaign_id, label, applied_by) values (p_order, 'campaign', c.id, c.name, v_me);
  v := app.recalc(p_order);
  perform app.log('order.campaign', 'orders', p_order::text, app.order_label(v), null, jsonb_build_object('kampanya', c.name, 'tutar', v_amt));
  perform app.emit('order', 'updated', p_order, app.order_label(v));
  return app.order_json(p_order);
end $$;

create function public.eligible_campaigns(p_order uuid) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.has_perm('order.discount') then return '[]'::jsonb; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'amount', x.a) order by x.a desc), '[]'::jsonb) from (select c.id, c.name, app.campaign_amount(p_order, c.id) a from public.campaigns c where c.active and c.coupon_code is null) x where x.a > 0);
end $$;

create function public.remove_discount(p_discount uuid) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_me uuid; d public.order_discounts; v public.orders;
begin
  v_me := app.require('order.discount'); select * into d from public.order_discounts where id = p_discount; v := app.lock_order(d.order_id);
  update public.order_discounts set removed_at = now(), removed_by = v_me where id = p_discount and removed_at is null;
  v := app.recalc(d.order_id);
  perform app.log('order.discount_removed', 'orders', v.id::text, app.order_label(v), jsonb_build_object('indirim', d.label, 'tutar', d.amount));
  perform app.emit('order', 'updated', v.id, app.order_label(v));
  return app.order_json(v.id);
end $$;

-- ───────── Masa taşıma / birleştirme
create function public.move_order(p_order uuid, p_table uuid) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_me uuid; v public.orders; t public.orders; v_old text; v_new text; v_paid bigint;
begin
  v_me := app.require('order.move');
  perform 1 from public.tables where id in (p_table, (select table_id from public.orders where id = p_order)) order by id for update;
  v := app.lock_order(p_order); v_old := app.order_label(v);
  if v.table_id = p_table then raise exception 'Hesap zaten bu masada.'; end if;
  select name into v_new from public.tables where id = p_table and active; if v_new is null then raise exception 'Hedef masa bulunamadı.'; end if;
  select * into t from public.orders where table_id = p_table and status = 'open' and type = 'table' for update;
  if t.id is null then
    update public.orders set table_id = p_table, type = 'table', version = version + 1, last_activity_at = now() where id = p_order;
    perform app.log('order.move', 'orders', p_order::text, v_new, to_jsonb(v_old), to_jsonb(v_new));
    perform app.emit('order', 'moved', p_order, v_new, v_old || ' → ' || v_new);
    return app.order_json(p_order);
  end if;
  v_paid := v.paid_total;
  update public.order_batches set order_id = t.id where order_id = p_order;
  update public.order_items set order_id = t.id where order_id = p_order;
  update public.payment_transactions set order_id = t.id where order_id = p_order;
  update public.payments set order_id = t.id where order_id = p_order;
  update public.cash_transactions set order_id = t.id where order_id = p_order;
  -- Hesaba uygulanmış indirimler birleşmede tutara çevrilerek aynen korunur
  update public.order_discounts set kind = 'amount', value = amount where order_id in (p_order, t.id) and removed_at is null and kind = 'percent';
  update public.order_discounts set kind = 'amount', value = amount where order_id = p_order and removed_at is null and kind = 'campaign';
  update public.order_discounts set order_id = t.id where order_id = p_order and removed_at is null;
  update public.orders set status = 'merged', merged_into = t.id, closed_at = now(), closed_by = v_me, subtotal = 0, discount_total = 0, total = 0, paid_total = 0, version = version + 1 where id = p_order;
  perform app.recalc(t.id);
  update public.orders set paid_total = paid_total + v_paid where id = t.id;
  perform app.log('order.merge', 'orders', t.id::text, v_new, to_jsonb(v_old), to_jsonb(v_new));
  perform app.emit('order', 'merged', p_order, v_old); perform app.emit('order', 'moved', t.id, v_new, v_old || ' + ' || v_new);
  return app.order_json(t.id);
end $$;

-- ───────── Ödeme
create function app.close_if_paid(p_order uuid) returns void language plpgsql security definer set search_path = '' as $$
declare v public.orders; v_me uuid := (app.me()).id;
begin
  select * into v from public.orders where id = p_order;
  if v.status = 'open' and v.paid_total = v.total and v.subtotal > 0 then
    update public.orders set status = 'closed', closed_at = now(), closed_by = v_me, bill_requested = false, business_day = app.business_day(), version = version + 1 where id = p_order returning * into v;
    insert into public.income_transactions (source, order_id, name, amount, business_day, created_by) values ('sale', p_order, 'Satış ' || v.order_no, v.total, v.business_day, v_me);
    perform app.log('order.close', 'orders', p_order::text, app.order_label(v), null, jsonb_build_object('toplam', v.total));
  end if;
end $$;

-- p_lines: [{method, brand?, amount, tendered?}]   p_items: [{item_id, qty}] (ürün bazında ödeme)
-- p_overpay: hesabı aşan kısım; yalnızca payment.overpay yetkisi/onayıyla, satıştan ayrı "fazla tahsilat" olarak kaydedilir.
create function public.take_payment(p_txn_id uuid, p_order uuid, p_lines jsonb, p_items jsonb default null, p_overpay bigint default 0, p_approval uuid default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_me uuid; v public.orders; s public.cash_sessions; l jsonb; v_sum bigint := 0; v_amt bigint; v_rem bigint; v_day date := app.business_day(); v_pay uuid; v_m public.payment_methods; x record; v_gross bigint := 0; v_expect bigint; v_open int; v_sel int := 0; v_over_by uuid; v_over_left bigint; v_o bigint;
begin
  v_me := app.require('payment.take');
  if p_txn_id is null then raise exception 'Ödeme anahtarı eksik.'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_txn_id::text, 1));
  if exists (select 1 from public.payment_transactions where id = p_txn_id) then
    return jsonb_build_object('duplicate', true, 'order', app.order_json((select order_id from public.payment_transactions where id = p_txn_id)));
  end if;
  v := app.lock_order(p_order); s := app.open_session();
  v_rem := v.total - v.paid_total; p_overpay := coalesce(p_overpay, 0);
  if p_overpay < 0 then raise exception 'Fazla ödeme tutarı geçersiz.'; end if;
  if jsonb_typeof(p_lines) is distinct from 'array' then raise exception 'Ödeme satırı eksik.'; end if;
  for l in select * from jsonb_array_elements(p_lines) loop
    if coalesce((l->>'amount')::bigint, 0) <= 0 then raise exception 'Ödeme tutarı sıfırdan büyük olmalı.'; end if;
    v_sum := v_sum + (l->>'amount')::bigint;
  end loop;
  v_sum := v_sum - p_overpay;
  -- Tamamı indirimli hesap: tahsilat olmadan kapanır
  if v_sum = 0 and v_rem = 0 and jsonb_array_length(p_lines) = 0 and v.subtotal > 0 then
    insert into public.payment_transactions values (p_txn_id, p_order, 0, v_me, now());
    perform app.close_if_paid(p_order); perform app.emit('order', 'closed', p_order, app.order_label(v));
    return jsonb_build_object('duplicate', false, 'order', app.order_json(p_order));
  end if;
  if v_sum <= 0 then raise exception 'Ödeme tutarı girin.'; end if;
  if v_sum > v_rem then raise exception 'Ödeme kalan tutarı aşıyor. Kalan: %', app.tl(v_rem) using hint = 'overpay'; end if;
  if p_overpay > 0 then
    if v_sum <> v_rem then raise exception 'Fazla ödeme ancak hesabın tamamı ödenirken alınabilir.'; end if;
    v_over_by := app.require('payment.overpay', p_approval);
  end if;

  insert into public.payment_transactions values (p_txn_id, p_order, v_sum, v_me, now());

  if p_items is not null and jsonb_array_length(p_items) > 0 then
    if (select count(distinct i->>'item_id') from jsonb_array_elements(p_items) i) <> jsonb_array_length(p_items) then raise exception 'Aynı kalem iki kez seçilmiş.'; end if;
    select coalesce(sum(qty - paid_qty), 0) into v_open from public.order_items where order_id = p_order and status <> 'cancelled';
    for x in select oi.*, (i->>'qty')::int sel from jsonb_array_elements(p_items) i left join public.order_items oi on oi.id = (i->>'item_id')::uuid and oi.order_id = p_order loop
      if x.id is null or x.status = 'cancelled' or x.sel is null or x.sel < 1 or x.sel > x.qty - x.paid_qty then raise exception 'Seçilen ürünlerden biri zaten ödenmiş veya değişmiş. Ekranı kontrol edin.'; end if;
      v_gross := v_gross + x.unit_price * x.sel; v_sel := v_sel + x.sel;
    end loop;
    v_expect := case when v_sel = v_open then v_rem else least(v_rem, round(v_gross::numeric * v.total / nullif(v.subtotal, 0))::bigint) end;
    if v_expect <> v_sum then raise exception 'Seçilen ürünlerin tutarı değişti (%). Lütfen yeniden seçin.', app.tl(v_expect); end if;
    insert into public.payment_allocations (txn_id, order_item_id, qty, amount)
      select p_txn_id, oi.id, (i->>'qty')::int, case when v_gross = 0 then 0 else round(oi.unit_price::numeric * (i->>'qty')::int * v_sum / v_gross)::bigint end from jsonb_array_elements(p_items) i join public.order_items oi on oi.id = (i->>'item_id')::uuid;
    update public.order_items oi set paid_qty = oi.paid_qty + (i->>'qty')::int from jsonb_array_elements(p_items) i where oi.id = (i->>'item_id')::uuid;
  end if;

  v_over_left := p_overpay;
  for l in select * from jsonb_array_elements(p_lines) loop
    select * into v_m from public.payment_methods where id = l->>'method' and active; if v_m.id is null then raise exception 'Ödeme yöntemi aktif değil.'; end if;
    v_amt := (l->>'amount')::bigint; v_o := least(v_over_left, v_amt);
    if v_o > 0 then
      v_amt := v_amt - v_o; v_over_left := v_over_left - v_o;
      insert into public.income_transactions (source, order_id, name, amount, method_id, business_day, from_register, created_by, description)
        values ('overpayment', p_order, 'Fazla tahsilat ' || v.order_no, v_o, v_m.id, v_day, true, v_me, 'Onaylayan: ' || app.emp_name(v_over_by));
      insert into public.cash_transactions (session_id, type, method_id, amount, order_id, note, created_by) values (s.id, 'income', v_m.id, v_o, p_order, 'Fazla tahsilat', v_me);
    end if;
    if v_amt > 0 then
      insert into public.payments (txn_id, order_id, session_id, method_id, brand_id, amount, tendered, created_by, business_day)
        values (p_txn_id, p_order, s.id, v_m.id, case when v_m.kind = 'meal_card' then nullif(l->>'brand', '')::uuid end, v_amt, (l->>'tendered')::bigint, v_me, v_day) returning id into v_pay;
      insert into public.cash_transactions (session_id, type, method_id, amount, payment_id, order_id, created_by) values (s.id, 'sale', v_m.id, v_amt, v_pay, p_order, v_me);
    end if;
  end loop;

  update public.orders set paid_total = paid_total + v_sum, last_activity_at = now(), version = version + 1 where id = p_order returning * into v;
  perform app.log('payment.take', 'payments', p_txn_id::text, app.order_label(v), jsonb_build_object('kalan', v_rem), jsonb_build_object('alınan', v_sum, 'kalan', v_rem - v_sum, 'yöntemler', p_lines, 'fazla_tahsilat', p_overpay));
  perform app.close_if_paid(p_order);
  perform app.emit('order', case when v_rem = v_sum then 'closed' else 'payment' end, p_order, app.order_label(v), v_sum::text);
  return jsonb_build_object('duplicate', false, 'order', app.order_json(p_order));
end $$;

-- Self satış / paket: sipariş + indirim + ödeme tek transaction. Ödeme başarısız olursa satış da oluşmaz.
create function public.quick_sale(p_batch_id uuid, p_txn_id uuid, p_items jsonb, p_lines jsonb, p_type text default 'self', p_customer_id uuid default null, p_address text default null,
  p_discount_kind text default null, p_discount_value numeric default null, p_discount_reason text default null, p_campaign uuid default null, p_coupon text default null, p_discount_approval uuid default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare r jsonb; v_id uuid; v_n int := jsonb_array_length(coalesce(p_lines, '[]'::jsonb));
begin
  if p_type not in ('self','delivery') then raise exception 'Geçersiz satış türü.'; end if;
  r := public.send_order(p_batch_id, p_items, null, null, p_type, now(), p_customer_id, p_address);
  if (r->>'duplicate')::boolean then return r; end if;
  v_id := (r->'order'->>'id')::uuid;
  if p_campaign is not null or nullif(trim(p_coupon), '') is not null then perform public.apply_campaign(v_id, p_campaign, p_coupon); end if;
  if p_discount_kind is not null then perform public.apply_discount(v_id, p_discount_kind, p_discount_value, p_discount_reason, p_discount_approval); end if;
  if v_n > 0 or (select total from public.orders where id = v_id) = 0 then return public.take_payment(p_txn_id, v_id, coalesce(p_lines, '[]'::jsonb)); end if;
  if p_type = 'self' then raise exception 'Ödeme alınmadan self satış tamamlanamaz.'; end if;
  return jsonb_build_object('duplicate', false, 'order', app.order_json(v_id));
end $$;

-- Sepeti kaydetmeden kampanya önizlemesi: fiyatı sunucu hesaplar, sonra işlemi geri alır.
create function public.preview_sale(p_items jsonb, p_campaign uuid default null, p_coupon text default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v jsonb; v_id uuid; v_msg text; v_el jsonb;
begin
  perform app.require('selfsale.use');
  begin
    v_id := (public.send_order(gen_random_uuid(), p_items, null, null, 'self')->'order'->>'id')::uuid; v_el := public.eligible_campaigns(v_id);
    if p_campaign is not null or nullif(trim(p_coupon), '') is not null then perform public.apply_campaign(v_id, p_campaign, p_coupon); end if;
    v := app.order_json(v_id) || jsonb_build_object('eligible', v_el);
    raise exception using errcode = 'MC001', message = v::text;
  exception when sqlstate 'MC001' then get stacked diagnostics v_msg = message_text; return v_msg::jsonb; end;
end $$;

create function app.refund_core(p_payment uuid, p_amount bigint, p_reason text, p_by uuid, p_correction boolean) returns public.orders language plpgsql security definer set search_path = '' as $$
declare p public.payments; v public.orders; s public.cash_sessions; v_done bigint; v_id uuid; v_me uuid := (app.me()).id; v_day date := app.business_day();
begin
  if length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'Açıklama zorunlu.'; end if;
  select * into p from public.payments where id = p_payment and kind = 'payment'; if p.id is null then raise exception 'Ödeme bulunamadı.'; end if;
  v := app.lock_order(p.order_id, false); s := app.open_session();
  if v.status not in ('open','closed') then raise exception 'Bu hesapta iade yapılamaz.'; end if;
  select coalesce(sum(amount), 0) into v_done from public.payments where refund_of = p.id;
  if p_amount is null or p_amount <= 0 or p_amount > p.amount - v_done then raise exception 'İade tutarı en fazla % olabilir.', app.tl(p.amount - v_done); end if;
  insert into public.payments (order_id, session_id, kind, method_id, brand_id, amount, refund_of, correction, reason, created_by, approved_by, business_day)
    values (p.order_id, s.id, 'refund', p.method_id, p.brand_id, p_amount, p.id, p_correction, trim(p_reason), v_me, p_by, v_day) returning id into v_id;
  insert into public.cash_transactions (session_id, type, method_id, amount, payment_id, order_id, note, created_by) values (s.id, 'refund', p.method_id, -p_amount, v_id, p.order_id, trim(p_reason), v_me);
  if not p_correction then
    if p.txn_id is not null and v.status = 'open' then
      update public.order_items oi set paid_qty = greatest(0, oi.paid_qty - a.q) from (select order_item_id, sum(qty) q from public.payment_allocations where txn_id = p.txn_id and reversed_at is null group by 1) a where a.order_item_id = oi.id;
      update public.payment_allocations set reversed_at = now() where txn_id = p.txn_id and reversed_at is null;
    end if;
    -- Kapanmış hesapta iade cirodan düşer; hesap kapalı kalır. Açık hesapta kalan tutar yeniden yükselir.
    update public.orders set paid_total = paid_total - p_amount, refunded_total = refunded_total + case when status = 'closed' then p_amount else 0 end, version = version + 1, last_activity_at = now() where id = v.id returning * into v;
    if v.status = 'closed' then insert into public.income_transactions (source, order_id, name, amount, method_id, business_day, description, created_by) values ('refund', v.id, 'İade ' || v.order_no, -p_amount, p.method_id, v_day, trim(p_reason), v_me); end if;
  end if;
  return v;
end $$;

create function public.refund_payment(p_payment uuid, p_amount bigint, p_reason text, p_approval uuid default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_by uuid; v public.orders;
begin
  v_by := app.require('payment.refund', p_approval);
  v := app.refund_core(p_payment, p_amount, p_reason, v_by, false);
  perform app.log('payment.refund', 'payments', p_payment::text, app.order_label(v), null, jsonb_build_object('iade', p_amount, 'onaylayan', app.emp_name(v_by)), trim(p_reason));
  perform app.emit('order', 'refund', v.id, app.order_label(v), p_amount::text);
  return app.order_json(v.id);
end $$;

-- Yanlış yöntem seçildiyse: eski yöntemden çıkış + yeni yöntemden giriş (satış tutarı değişmez)
create function public.correct_payment_method(p_payment uuid, p_method text, p_brand uuid, p_reason text, p_approval uuid default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_by uuid; v public.orders; p public.payments; s public.cash_sessions; v_amt bigint; v_id uuid; v_me uuid := (app.me()).id;
begin
  v_by := app.require('payment.refund', p_approval);
  select * into p from public.payments where id = p_payment and kind = 'payment';
  if p.id is null then raise exception 'Ödeme bulunamadı.'; end if;
  if p.method_id = p_method and p.brand_id is not distinct from p_brand then raise exception 'Yeni yöntem eskisiyle aynı.'; end if;
  if not exists (select 1 from public.payment_methods where id = p_method and active) then raise exception 'Ödeme yöntemi aktif değil.'; end if;
  perform app.lock_order(p.order_id, false);
  select p.amount - coalesce(sum(amount), 0) into v_amt from public.payments where refund_of = p.id;
  v := app.refund_core(p_payment, v_amt, p_reason, v_by, true); s := app.open_session();
  insert into public.payments (txn_id, order_id, session_id, method_id, brand_id, amount, correction, reason, created_by, approved_by, business_day)
    values (p.txn_id, p.order_id, s.id, p_method, p_brand, v_amt, true, trim(p_reason), v_me, v_by, app.business_day()) returning id into v_id;
  insert into public.cash_transactions (session_id, type, method_id, amount, payment_id, order_id, note, created_by) values (s.id, 'sale', p_method, v_amt, v_id, p.order_id, 'Yöntem düzeltmesi', v_me);
  update public.orders set version = version + 1 where id = v.id;
  perform app.log('payment.correct_method', 'payments', p_payment::text, app.order_label(v), to_jsonb(p.method_id), to_jsonb(p_method), trim(p_reason));
  perform app.emit('order', 'payment', v.id, app.order_label(v));
  return app.order_json(v.id);
end $$;

-- ───────── Kasa açılış / kapanış
create function app.session_json(s public.cash_sessions) returns jsonb language sql stable security definer set search_path = '' as $$
select jsonb_build_object('id', s.id, 'status', s.status, 'business_day', s.business_day, 'opened_at', s.opened_at, 'opened_by', app.emp_name(s.opened_by), 'opening_cash', s.opening_cash,
  'closed_at', s.closed_at, 'closed_by', app.emp_name(s.closed_by), 'counted_cash', s.counted_cash, 'difference', s.difference, 'difference_reason', s.difference_reason,
  'expected_cash', coalesce(s.expected_cash, t.cash), 'cash_sales', coalesce(s.cash_sales, t.cash_sales), 'card_total', coalesce(s.card_total, t.card), 'meal_total', coalesce(s.meal_total, t.meal),
  'refund_total', coalesce(s.refund_total, t.refunds), 'cash_out', t.cash_out, 'cash_in', t.cash_in,
  'sales_total', coalesce(s.sales_total, t.sales), 'cancel_total', coalesce(s.cancel_total, (select coalesce(sum(line_total), 0) from public.order_items where status = 'cancelled' and status_at >= s.opened_at and status_at <= coalesce(s.closed_at, now()))),
  'corrections', (select coalesce(jsonb_agg(jsonb_build_object('amount', c.amount, 'reason', c.reason, 'at', c.created_at, 'by', app.emp_name(c.created_by)) order by c.created_at), '[]'::jsonb) from public.cash_corrections c where c.session_id = s.id))
from (select coalesce(sum(c.amount) filter (where m.kind = 'cash'), 0) cash,
  coalesce(sum(c.amount) filter (where m.kind = 'cash' and c.type in ('sale','refund')), 0) cash_sales,
  coalesce(sum(c.amount) filter (where m.kind = 'card'), 0) card, coalesce(sum(c.amount) filter (where m.kind = 'meal_card'), 0) meal,
  coalesce(sum(c.amount) filter (where c.type in ('sale','refund')), 0) sales,
  coalesce((select sum(p.amount) from public.payments p where p.session_id = s.id and p.kind = 'refund' and not p.correction), 0) refunds,
  coalesce(-sum(c.amount) filter (where m.kind = 'cash' and c.type in ('expense','expense_void','supplier','withdraw')), 0) cash_out,
  coalesce(sum(c.amount) filter (where m.kind = 'cash' and c.type in ('income','income_void','deposit')), 0) cash_in
  from public.cash_transactions c join public.payment_methods m on m.id = c.method_id where c.session_id = s.id) t $$;

-- Ciro yetkisi olmayan personele tutarlar gönderilmez (kör sayım)
create function app.session_view(j jsonb) returns jsonb language sql stable security definer set search_path = '' as
$$ select case when app.has_perm('revenue.view') then j else (j - array['expected_cash','cash_sales','card_total','meal_total','refund_total','sales_total','cancel_total','cash_in','cash_out','difference','difference_reason','corrections']) || '{"blind": true}' end $$;

create function public.open_register(p_opening bigint, p_note text default null) returns uuid language plpgsql security definer set search_path = '' as $$
declare v_me uuid; v_reg uuid; v_id uuid;
begin
  v_me := app.require('register.manage');
  if p_opening is null or p_opening < 0 then raise exception 'Başlangıç nakdi geçersiz.'; end if;
  select id into v_reg from public.cash_registers where active order by name limit 1 for update;
  if exists (select 1 from public.cash_sessions where register_id = v_reg and status = 'open') then raise exception 'Kasa zaten açık.'; end if;
  insert into public.cash_sessions (register_id, business_day, opened_by, opening_cash, opening_note) values (v_reg, app.business_day(), v_me, p_opening, nullif(trim(p_note), '')) returning id into v_id;
  insert into public.cash_transactions (session_id, type, method_id, amount, created_by) values (v_id, 'opening', 'cash', p_opening, v_me);
  delete from public.change_feed where at < now() - interval '2 days';
  delete from app.pin_attempts where at < now() - interval '30 days';
  perform app.log('register.open', 'cash_sessions', v_id::text, 'Kasa', null, jsonb_build_object('açılış', p_opening)); perform app.emit('register', 'open', v_id);
  return v_id;
end $$;

create function public.close_register(p_counted bigint, p_reason text default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_me uuid; s public.cash_sessions; j jsonb; v_diff bigint;
begin
  v_me := app.require('register.manage');
  select * into s from public.cash_sessions where status = 'open' order by opened_at limit 1 for update;
  if s.id is null then raise exception 'Açık kasa yok.'; end if;
  if p_counted is null or p_counted < 0 then raise exception 'Sayılan nakdi girin.'; end if;
  j := app.session_json(s); v_diff := p_counted - (j->>'expected_cash')::bigint;
  if v_diff <> 0 and not app.has_perm('revenue.view') and length(trim(coalesce(p_reason, ''))) < 3 then p_reason := 'Kör sayım: personel ciroyu görmüyor'; end if;
  if v_diff <> 0 and length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'Kasa farkı var (%). Nedenini yazın.', app.tl(v_diff) using hint = 'difference'; end if;
  update public.cash_sessions set status = 'closed', closed_by = v_me, closed_at = now(), expected_cash = (j->>'expected_cash')::bigint, counted_cash = p_counted, difference = v_diff, difference_reason = nullif(trim(p_reason), ''),
    card_total = (j->>'card_total')::bigint, meal_total = (j->>'meal_total')::bigint, cash_sales = (j->>'cash_sales')::bigint, sales_total = (j->>'sales_total')::bigint, refund_total = (j->>'refund_total')::bigint, cancel_total = (j->>'cancel_total')::bigint where id = s.id returning * into s;
  j := app.session_json(s);
  perform app.log('register.close', 'cash_sessions', s.id::text, 'Kasa', null, jsonb_build_object('beklenen', s.expected_cash, 'sayılan', s.counted_cash, 'fark', s.difference), p_reason); perform app.emit('register', 'close', s.id);
  return app.session_view(j);
end $$;

create function public.register_status() returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.cash_sessions;
begin
  if not app.is_staff() then raise exception 'Yetkiniz yok.' using errcode = '42501'; end if;
  select * into s from public.cash_sessions where status = 'open' order by opened_at limit 1;
  if s.id is null then return jsonb_build_object('open', false); end if;
  if not (app.has_perm('register.view') or app.has_perm('register.manage')) then return jsonb_build_object('open', true); end if;
  return jsonb_build_object('open', true, 'session', app.session_view(app.session_json(s)));
end $$;

create function public.register_sessions(p_from date, p_to date) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not app.has_perm('register.view') then raise exception 'Yetkiniz yok.' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(app.session_view(app.session_json(s)) order by s.opened_at desc), '[]'::jsonb) from public.cash_sessions s where s.business_day between p_from and p_to);
end $$;

create function public.register_movement(p_direction text, p_amount bigint, p_note text) returns void language plpgsql security definer set search_path = '' as $$
declare v_me uuid; s public.cash_sessions;
begin
  v_me := app.require('register.manage'); s := app.open_session();
  if p_direction not in ('deposit','withdraw') or p_amount is null or p_amount <= 0 then raise exception 'Tutar geçersiz.'; end if;
  if length(trim(coalesce(p_note, ''))) < 3 then raise exception 'Açıklama zorunlu.'; end if;
  insert into public.cash_transactions (session_id, type, method_id, amount, note, created_by) values (s.id, p_direction, 'cash', case p_direction when 'deposit' then p_amount else -p_amount end, trim(p_note), v_me);
  perform app.log('register.' || p_direction, 'cash_transactions', s.id::text, 'Kasa', null, jsonb_build_object('tutar', p_amount), trim(p_note)); perform app.emit('register', 'movement', s.id);
end $$;

create function public.correct_session(p_session uuid, p_amount bigint, p_reason text) returns void language plpgsql security definer set search_path = '' as $$
declare v_me uuid;
begin
  v_me := app.require('register.correct');
  if p_amount is null or p_amount = 0 then raise exception 'Tutar geçersiz.'; end if;
  if not exists (select 1 from public.cash_sessions where id = p_session and status = 'closed') then raise exception 'Yalnızca kapanmış kasaya düzeltme eklenir.'; end if;
  insert into public.cash_corrections (session_id, amount, reason, created_by) values (p_session, p_amount, p_reason, v_me);
  perform app.log('register.correct', 'cash_sessions', p_session::text, 'Kasa', null, jsonb_build_object('düzeltme', p_amount), p_reason);
end $$;
