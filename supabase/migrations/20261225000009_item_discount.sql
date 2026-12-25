-- MIEL COFFEE MANAGEMENT · 9 · Ürün bazında indirim
-- İndirim, hesabın geneline değil satırın kendisine bağlanır. Aynı satırdaki adetlerin bir kısmı indirilecekse satır ikiye ayrılır;
-- böylece her satırın adet başı indirimi tektir ve "ürün seçerek" ödemede herkes kendi ürününün fiyatını öder.
alter table public.order_items add column if not exists line_discount bigint not null default 0 check (line_discount >= 0);
alter table public.orders add column if not exists item_discount bigint not null default 0;
alter table public.order_discounts add column if not exists order_item_id uuid references public.order_items on delete restrict;
create unique index if not exists discounts_one_per_item on public.order_discounts (order_item_id) where order_item_id is not null and removed_at is null;

create or replace function app.campaign_amount(p_order uuid, p_campaign uuid) returns bigint language plpgsql stable security definer set search_path = '' as $$
declare c public.campaigns; v bigint := 0; v_qty int;
begin
  select * into c from public.campaigns where id = p_campaign;
  if c.id is null then return 0; end if;
  if c.type = 'combo' then
    with units as (
      select s.side, i.unit_price - i.line_discount / i.qty unit_price, row_number() over (partition by s.side order by i.unit_price - i.line_discount / i.qty desc, i.id, n) rn
      from public.order_items i join public.order_batches b on b.id = i.batch_id
      cross join (values (1),(2)) s(side) cross join lateral generate_series(1, i.qty) n
      where i.order_id = p_order and i.status <> 'cancelled' and app.campaign_live(c, b.created_at)
        and (exists (select 1 from public.campaign_products x where x.campaign_id = c.id and x.product_id = i.product_id and x.side = s.side)
          or exists (select 1 from public.campaign_categories x where x.campaign_id = c.id and x.category_id = i.category_id and x.side = s.side)))
    select coalesce(sum(greatest(0, a.unit_price + z.unit_price - c.value)), 0) into v from units a join units z on z.rn = a.rn and z.side = 2 where a.side = 1;
    return v;
  end if;
  select coalesce(sum(i.line_total - i.line_discount), 0), coalesce(sum(i.qty), 0) into v, v_qty
  from public.order_items i join public.order_batches b on b.id = i.batch_id
  where i.order_id = p_order and i.status <> 'cancelled' and app.campaign_live(c, b.created_at)
    and ((not exists (select 1 from public.campaign_products x where x.campaign_id = c.id) and not exists (select 1 from public.campaign_categories x where x.campaign_id = c.id))
      or exists (select 1 from public.campaign_products x where x.campaign_id = c.id and x.product_id = i.product_id)
      or exists (select 1 from public.campaign_categories x where x.campaign_id = c.id and x.category_id = i.category_id));
  if v_qty < c.min_qty then return 0; end if;
  return case c.type when 'amount' then least(v, c.value * v_qty) else round(v * c.value / 100.0)::bigint end;
end $$;
create or replace function app.recalc(p_order uuid) returns public.orders language plpgsql security definer set search_path = '' as $$
declare v public.orders; d record; v_sub bigint; v_left bigint; v_amt bigint; v_disc bigint := 0; v_item bigint; v_net bigint;
begin
  select * into v from public.orders where id = p_order for update;
  select coalesce(sum(line_total), 0) into v_sub from public.order_items where order_id = p_order and status <> 'cancelled';
  -- 1) Ürün indirimleri: adet başı hesaplanır, ürünün fiyatını aşamaz. İptal edilen ürünün indirimi de düşer.
  update public.order_discounts x set removed_at = now() from public.order_items i where x.order_id = p_order and x.order_item_id = i.id and x.removed_at is null and i.status = 'cancelled';
  update public.order_items i set line_discount = z.a from (
    select i2.id, case when x.id is null then 0 else i2.qty * least(i2.unit_price, case x.kind when 'percent' then round(i2.unit_price * x.value / 100)::bigint else x.value::bigint end) end a
    from public.order_items i2 left join public.order_discounts x on x.order_item_id = i2.id and x.removed_at is null where i2.order_id = p_order) z
  where i.id = z.id and i.line_discount <> z.a;
  update public.order_discounts x set amount = i.line_discount from public.order_items i where x.order_id = p_order and x.order_item_id = i.id and x.removed_at is null and x.amount <> i.line_discount;
  select coalesce(sum(line_discount), 0) into v_item from public.order_items where order_id = p_order and status <> 'cancelled';
  -- 2) Hesap indirimi ve kampanya, ürün indirimlerinden sonra kalan tutara uygulanır.
  v_net := v_sub - v_item; v_left := v_net; v_disc := v_item;
  for d in select * from public.order_discounts where order_id = p_order and removed_at is null and order_item_id is null order by (kind = 'campaign') desc, created_at, id loop
    v_amt := least(v_left, case d.kind when 'percent' then round(v_net * d.value / 100)::bigint when 'amount' then d.value::bigint else app.campaign_amount(p_order, d.campaign_id) end);
    update public.order_discounts set amount = v_amt where id = d.id and amount <> v_amt;
    v_disc := v_disc + v_amt; v_left := v_left - v_amt;
  end loop;
  if v_sub - v_disc < v.paid_total then raise exception 'Bu değişiklik hesabı ödenmiş tutarın altına düşürüyor. Önce ilgili ödemeyi iade edin.'; end if;
  update public.orders set subtotal = v_sub, item_discount = v_item, discount_total = v_disc, total = v_sub - v_disc, last_activity_at = now(), version = version + 1 where id = p_order returning * into v;
  return v;
end $$;
create or replace function app.order_json(p_id uuid) returns jsonb language sql stable security definer set search_path = '' as $$
select jsonb_build_object(
  'id', o.id, 'no', o.order_no, 'type', o.type, 'table_id', o.table_id, 'label', app.order_label(o), 'status', o.status, 'version', o.version,
  'opened_by', o.opened_by, 'waiter', app.emp_name(o.opened_by), 'opened_at', o.opened_at, 'last_at', o.last_activity_at, 'closed_at', o.closed_at,
  'bill', o.bill_requested, 'note', o.note, 'address', o.delivery_address, 'day', o.business_day,
  'customer', (select jsonb_build_object('id', c.id, 'name', c.full_name, 'phone', c.phone, 'address', c.address) from public.customers c where c.id = o.customer_id),
  'subtotal', o.subtotal, 'discount', o.discount_total, 'item_discount', o.item_discount, 'total', o.total, 'paid', o.paid_total, 'refunded', o.refunded_total,
  'remaining', case when o.status = 'open' then o.total - o.paid_total else 0 end,
  'batches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'at', b.created_at, 'client_at', b.client_created_at, 'by', app.emp_name(b.created_by), 'items', (
      select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'product_id', i.product_id, 'name', i.product_name, 'qty', i.qty, 'price', i.unit_price, 'total', i.line_total, 'disc', i.line_discount,
        'paid_qty', i.paid_qty, 'note', i.note, 'status', i.status, 'station_id', i.station_id, 'cancel_reason', i.cancel_reason, 'category_id', i.category_id,
        'options', coalesce((select jsonb_agg(jsonb_build_object('id', op.option_id, 'name', op.option_name, 'price', op.price_delta) order by op.id) from public.order_item_options op where op.order_item_id = i.id), '[]'::jsonb)
      ) order by i.sort, i.created_at, i.id), '[]'::jsonb) from public.order_items i where i.batch_id = b.id)) order by b.created_at)
      from public.order_batches b where b.order_id = o.id), '[]'::jsonb),
  'discounts', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'label', d.label, 'amount', d.amount, 'campaign_id', d.campaign_id, 'item_id', d.order_item_id, 'by', app.emp_name(d.applied_by)) order by d.created_at)
      from public.order_discounts d where d.order_id = o.id and d.removed_at is null), '[]'::jsonb),
  'payments', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'kind', p.kind, 'method', p.method_id, 'method_name', m.name, 'brand', br.name, 'amount', p.amount, 'at', p.created_at, 'by', app.emp_name(p.created_by), 'refund_of', p.refund_of, 'reason', p.reason, 'correction', p.correction) order by p.created_at, p.id)
      from public.payments p join public.payment_methods m on m.id = p.method_id left join public.meal_card_brands br on br.id = p.brand_id where p.order_id = o.id), '[]'::jsonb))
from public.orders o where o.id = p_id $$;
create or replace function public.apply_discount(p_order uuid, p_kind text, p_value numeric, p_reason text, p_approval uuid default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_me public.employees := app.me(); v_by uuid; v public.orders; v_amt bigint; v_max numeric; v_man bigint;
begin
  perform app.require('order.discount'); v := app.lock_order(p_order);
  if p_kind not in ('percent','amount') or p_value is null or p_value <= 0 or (p_kind = 'percent' and p_value > 100) then raise exception 'İndirim değeri geçersiz.'; end if;
  if length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'İndirim nedeni zorunlu.'; end if;
  v_amt := case p_kind when 'percent' then round((v.subtotal - v.item_discount) * p_value / 100) else p_value end;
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
-- Tek satırın indirimi (yetki ve sınır denetimi çağıranda)
create or replace function app.discount_item(p_order uuid, p_item uuid, p_qty int, p_kind text, p_value numeric, p_reason text, p_by uuid) returns uuid language plpgsql security definer set search_path = '' as $$
declare i public.order_items; v_id uuid := p_item; v_me uuid := (app.me()).id; r record; v_q numeric; v_bal numeric;
begin
  select * into i from public.order_items where id = p_item and order_id = p_order for update;
  if i.id is null or i.status = 'cancelled' then raise exception 'Ürün bulunamadı veya iptal edilmiş. Ekranı kontrol edin.'; end if;
  if p_qty is null or p_qty < 1 or p_qty > i.qty - i.paid_qty then raise exception '%: en fazla % adede indirim yapılabilir (ödenmiş adetler hariç).', i.product_name, i.qty - i.paid_qty; end if;
  if p_qty < i.qty then
    insert into public.order_items (order_id, batch_id, product_id, product_name, category_id, station_id, qty, unit_price, note, status, created_at, status_at, status_by, sort)
      values (i.order_id, i.batch_id, i.product_id, i.product_name, i.category_id, i.station_id, p_qty, i.unit_price, i.note, i.status, i.created_at, i.status_at, i.status_by, i.sort) returning id into v_id;
    insert into public.order_item_options (order_item_id, option_id, group_name, option_name, price_delta) select v_id, option_id, group_name, option_name, price_delta from public.order_item_options where order_item_id = i.id order by id;
    insert into public.order_item_costs select v_id, unit_cost from public.order_item_costs where order_item_id = i.id;
    -- Stok miktarı değişmez; satışta düşülen malzeme yalnızca ayrılan satıra aktarılır (sonradan iptal doğru iade etsin)
    for r in select inventory_id, sum(qty) q from public.inventory_movements where order_item_id = i.id group by inventory_id having sum(qty) <> 0 order by inventory_id loop
      select qty into v_bal from public.inventory where id = r.inventory_id for update; v_q := round(r.q * p_qty / i.qty, 3);
      if v_q <> 0 then insert into public.inventory_movements (inventory_id, type, qty, balance, order_item_id, note, created_by) values
        (r.inventory_id, 'sale_cancel', -v_q, v_bal - v_q, i.id, 'İndirim için satır ayrıldı', v_me), (r.inventory_id, 'sale', v_q, v_bal, v_id, 'İndirim için satır ayrıldı', v_me); end if;
    end loop;
    update public.order_items set qty = qty - p_qty where id = i.id;
  else
    update public.order_discounts set removed_at = now(), removed_by = v_me where order_item_id = i.id and removed_at is null;
  end if;
  insert into public.order_discounts (order_id, order_item_id, kind, value, label, reason, applied_by, approved_by)
    values (p_order, v_id, p_kind, p_value, i.product_name || case p_kind when 'percent' then ' %' || rtrim(rtrim(to_char(p_value, 'FM999990.00'), '0'), '.') else '' end || ' indirim', trim(p_reason), v_me, p_by);
  return v_id;
end $$;

create or replace function app.check_discount(p_kind text, p_value numeric, p_reason text) returns void language plpgsql immutable set search_path = '' as $$
begin
  if p_kind is null or p_kind not in ('percent','amount') or p_value is null or p_value <= 0 or (p_kind = 'percent' and p_value > 100) then raise exception 'İndirim değeri geçersiz.'; end if;
  if length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'İndirim nedeni zorunlu.'; end if;
end $$;

-- p_items: [{item_id, qty}]. Tutar indirimi ADET BAŞINADIR.
create or replace function public.apply_item_discount(p_order uuid, p_items jsonb, p_kind text, p_value numeric, p_reason text, p_approval uuid default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_me public.employees := app.me(); v_by uuid := v_me.id; v public.orders; x jsonb; v_man bigint; v_max numeric; v_names text[] := '{}'; v_old bigint;
begin
  perform app.require('order.discount'); v := app.lock_order(p_order); perform app.check_discount(p_kind, p_value, p_reason); v_old := v.discount_total;
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) = 0 then raise exception 'İndirim yapılacak ürünü seçin.'; end if;
  if (select count(distinct i->>'item_id') from jsonb_array_elements(p_items) i) <> jsonb_array_length(p_items) then raise exception 'Aynı ürün iki kez seçilmiş.'; end if;
  for x in select * from jsonb_array_elements(p_items) loop
    perform app.discount_item(p_order, (x->>'item_id')::uuid, (x->>'qty')::int, p_kind, p_value, p_reason, v_me.id);
    v_names := v_names || ((x->>'qty') || 'x ' || (select product_name from public.order_items where id = (x->>'item_id')::uuid));
  end loop;
  v := app.recalc(p_order);
  -- Onaysız sınır, hesaptaki bütün elle indirimlerin toplamına bakar
  select coalesce(sum(amount), 0) into v_man from public.order_discounts where order_id = p_order and removed_at is null and kind <> 'campaign';
  select max_discount_pct into v_max from public.roles where id = v_me.role_id;
  if v_man * 100.0 > v.subtotal * v_max then
    v_by := app.require('order.discount_unlimited', p_approval);
    update public.order_discounts set approved_by = v_by where order_id = p_order and order_item_id is not null and removed_at is null and created_at = now();
  end if;
  perform app.log('order.item_discount', 'orders', p_order::text, app.order_label(v), null, jsonb_build_object('ürünler', to_jsonb(v_names), 'tür', p_kind, 'değer', case p_kind when 'amount' then p_value / 100 else p_value end, 'indirim', v.discount_total - v_old, 'onaylayan', app.emp_name(v_by)), trim(p_reason));
  perform app.emit('order', 'updated', p_order, app.order_label(v));
  return app.order_json(p_order);
end $$;

create or replace function public.remove_discount(p_discount uuid) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_me uuid; d public.order_discounts; v public.orders;
begin
  v_me := app.require('order.discount'); select * into d from public.order_discounts where id = p_discount; v := app.lock_order(d.order_id);
  if d.order_item_id is not null and (select paid_qty from public.order_items where id = d.order_item_id) > 0 then raise exception 'Bu ürün indirimli fiyattan ödenmiş. Önce ödemeyi iade edin.'; end if;
  update public.order_discounts set removed_at = now(), removed_by = v_me where id = p_discount and removed_at is null;
  v := app.recalc(d.order_id);
  perform app.log('order.discount_removed', 'orders', v.id::text, app.order_label(v), jsonb_build_object('indirim', d.label, 'tutar', d.amount));
  perform app.emit('order', 'updated', v.id, app.order_label(v));
  return app.order_json(v.id);
end $$;
create or replace function public.move_order(p_order uuid, p_table uuid) returns jsonb language plpgsql security definer set search_path = '' as $$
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
  update public.order_discounts set kind = 'amount', value = amount where order_id in (p_order, t.id) and removed_at is null and kind = 'percent' and order_item_id is null;
  update public.order_discounts set kind = 'amount', value = amount where order_id = p_order and removed_at is null and kind = 'campaign';
  update public.order_discounts set order_id = t.id where order_id = p_order and removed_at is null;
  update public.orders set status = 'merged', merged_into = t.id, closed_at = now(), closed_by = v_me, subtotal = 0, discount_total = 0, item_discount = 0, total = 0, paid_total = 0, version = version + 1 where id = p_order;
  perform app.recalc(t.id);
  update public.orders set paid_total = paid_total + v_paid where id = t.id;
  perform app.log('order.merge', 'orders', t.id::text, v_new, to_jsonb(v_old), to_jsonb(v_new));
  perform app.emit('order', 'merged', p_order, v_old); perform app.emit('order', 'moved', t.id, v_new, v_old || ' + ' || v_new);
  return app.order_json(t.id);
end $$;
create or replace function public.take_payment(p_txn_id uuid, p_order uuid, p_lines jsonb, p_items jsonb default null, p_overpay bigint default 0, p_approval uuid default null) returns jsonb language plpgsql security definer set search_path = '' as $$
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
      v_gross := v_gross + (x.unit_price - x.line_discount / x.qty) * x.sel; v_sel := v_sel + x.sel;
    end loop;
    v_expect := case when v_sel = v_open then v_rem else least(v_rem, round(v_gross::numeric * v.total / nullif(v.subtotal - v.item_discount, 0))::bigint) end;
    if v_expect <> v_sum then raise exception 'Seçilen ürünlerin tutarı değişti (%). Lütfen yeniden seçin.', app.tl(v_expect); end if;
    insert into public.payment_allocations (txn_id, order_item_id, qty, amount)
      select p_txn_id, oi.id, (i->>'qty')::int, case when v_gross = 0 then 0 else round((oi.unit_price - oi.line_discount / oi.qty)::numeric * (i->>'qty')::int * v_sum / v_gross)::bigint end from jsonb_array_elements(p_items) i join public.order_items oi on oi.id = (i->>'item_id')::uuid;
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
-- Sepetteki satırların indirimleri: [{..., disc: {k, v, r}}]
create or replace function app.discount_cart(p_order uuid, p_batch uuid, p_items jsonb) returns void language plpgsql security definer set search_path = '' as $$
declare r record; v_me uuid := (app.me()).id;
begin
  if not exists (select 1 from jsonb_array_elements(p_items) e where jsonb_typeof(e->'disc') = 'object') then return; end if;
  perform app.require('order.discount');
  for r in select i.id, i.qty, e.v->'disc' d from jsonb_array_elements(p_items) with ordinality e(v, n) join public.order_items i on i.batch_id = p_batch and i.sort = e.n where jsonb_typeof(e.v->'disc') = 'object' order by e.n loop
    perform app.check_discount(r.d->>'k', (r.d->>'v')::numeric, r.d->>'r');
    perform app.discount_item(p_order, r.id, r.qty, r.d->>'k', (r.d->>'v')::numeric, r.d->>'r', v_me);
  end loop;
  perform app.recalc(p_order);
end $$;

create or replace function public.quick_sale(p_batch_id uuid, p_txn_id uuid, p_items jsonb, p_lines jsonb, p_type text default 'self', p_customer_id uuid default null, p_address text default null,
  p_discount_kind text default null, p_discount_value numeric default null, p_discount_reason text default null, p_campaign uuid default null, p_coupon text default null, p_discount_approval uuid default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_by uuid; v_o public.orders; r jsonb; v_id uuid; v_n int := jsonb_array_length(coalesce(p_lines, '[]'::jsonb));
begin
  if p_type not in ('self','delivery') then raise exception 'Geçersiz satış türü.'; end if;
  r := public.send_order(p_batch_id, p_items, null, null, p_type, now(), p_customer_id, p_address);
  if (r->>'duplicate')::boolean then return r; end if;
  v_id := (r->'order'->>'id')::uuid; perform app.discount_cart(v_id, p_batch_id, p_items);
  if p_campaign is not null or nullif(trim(p_coupon), '') is not null then perform public.apply_campaign(v_id, p_campaign, p_coupon); end if;
  if p_discount_kind is not null then perform public.apply_discount(v_id, p_discount_kind, p_discount_value, p_discount_reason, p_discount_approval);
  else
    select * into v_o from public.orders where id = v_id;
    if v_o.item_discount * 100.0 > v_o.subtotal * (select max_discount_pct from public.roles where id = (app.me()).role_id) then
      v_by := app.require('order.discount_unlimited', p_discount_approval);
      update public.order_discounts set approved_by = v_by where order_id = v_id and order_item_id is not null;
    end if;
  end if;
  select * into v_o from public.orders where id = v_id;
  if v_o.item_discount > 0 then perform app.log('order.item_discount', 'orders', v_id::text, app.order_label(v_o), null, jsonb_build_object('ürünler', (select jsonb_agg(label) from public.order_discounts where order_id = v_id and order_item_id is not null and removed_at is null), 'indirim', v_o.item_discount), (select string_agg(distinct reason, ', ') from public.order_discounts where order_id = v_id and order_item_id is not null)); end if;
  if v_n > 0 or (select total from public.orders where id = v_id) = 0 then return public.take_payment(p_txn_id, v_id, coalesce(p_lines, '[]'::jsonb)); end if;
  if p_type = 'self' then raise exception 'Ödeme alınmadan self satış tamamlanamaz.'; end if;
  return jsonb_build_object('duplicate', false, 'order', app.order_json(v_id));
end $$;
create or replace function public.preview_sale(p_items jsonb, p_campaign uuid default null, p_coupon text default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_b uuid := gen_random_uuid(); v jsonb; v_id uuid; v_msg text; v_el jsonb;
begin
  perform app.require('selfsale.use');
  begin
    v_id := (public.send_order(v_b, p_items, null, null, 'self')->'order'->>'id')::uuid; perform app.discount_cart(v_id, v_b, p_items); v_el := public.eligible_campaigns(v_id);
    if p_campaign is not null or nullif(trim(p_coupon), '') is not null then perform public.apply_campaign(v_id, p_campaign, p_coupon); end if;
    v := app.order_json(v_id) || jsonb_build_object('eligible', v_el);
    raise exception using errcode = 'MC001', message = v::text;
  exception when sqlstate 'MC001' then get stacked diagnostics v_msg = message_text; return v_msg::jsonb; end;
end $$;
create or replace function public.sales_breakdown(p_from date, p_to date) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.report_guard(p_from, p_to);
  -- Ürün cirosu: ürün indirimi kendi ürününden düşer, hesap indirimi kalanlara oransal dağıtılır.
  return (with li as (select i.product_id, i.product_name, i.category_id, i.qty, coalesce((i.line_total - i.line_discount)::numeric * o.total / nullif(o.subtotal - o.item_discount, 0), 0) net, c.unit_cost
      from public.order_items i join public.orders o on o.id = i.order_id left join public.order_item_costs c on c.order_item_id = i.id where o.status = 'closed' and o.business_day between p_from and p_to and i.status <> 'cancelled'),
    pr as (select product_id, max(product_name) n, sum(qty) q, round(sum(net)) r, case when bool_and(unit_cost is not null) and app.has_perm('cost.view') then sum(unit_cost * qty) end cost from li group by product_id)
  select jsonb_build_object(
    'products', (select coalesce(jsonb_agg(jsonb_build_object('id', product_id, 'name', n, 'qty', q, 'revenue', r, 'cost', cost) order by q desc, r desc), '[]'::jsonb) from pr),
    'unsold', (select coalesce(jsonb_agg(p.name order by p.name), '[]'::jsonb) from public.products p where p.deleted_at is null and p.active and not exists (select 1 from pr where pr.product_id = p.id)),
    'categories', (select coalesce(jsonb_agg(jsonb_build_object('name', n, 'qty', q, 'revenue', r) order by r desc), '[]'::jsonb) from (select coalesce(c.name, 'Kategorisiz') n, sum(li.qty) q, round(sum(li.net)) r from li left join public.categories c on c.id = li.category_id group by 1) z),
    'types', (select coalesce(jsonb_agg(jsonb_build_object('type', type, 'orders', c, 'revenue', r)), '[]'::jsonb) from (select type, count(*) c, sum(total - refunded_total) r from public.orders where status = 'closed' and business_day between p_from and p_to group by type) z),
    'brands', (select coalesce(jsonb_agg(jsonb_build_object('name', n, 'amount', a) order by a desc), '[]'::jsonb) from (select coalesce(b.name, 'Marka belirtilmedi') n, sum(case p.kind when 'payment' then p.amount else -p.amount end) a from public.payments p join public.payment_methods m on m.id = p.method_id and m.kind = 'meal_card' left join public.meal_card_brands b on b.id = p.brand_id where p.business_day between p_from and p_to group by 1) z)));
end $$;
revoke all on function app.discount_item(uuid, uuid, int, text, numeric, text, uuid), app.check_discount(text, numeric, text), app.discount_cart(uuid, uuid, jsonb) from public, anon, authenticated;
revoke all on function public.apply_item_discount(uuid, jsonb, text, numeric, text, uuid) from public, anon;
grant execute on function public.apply_item_discount(uuid, jsonb, text, numeric, text, uuid) to authenticated;
