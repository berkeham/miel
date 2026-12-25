-- MIEL COFFEE MANAGEMENT · Tek dosyada kurulum. Yalnızca BOŞ projede bir kez çalıştırılır; hata olursa hiçbir şey değişmez.
begin;
-- MIEL COFFEE MANAGEMENT · 1/5 · Tablolar
-- Kural: bütün para alanları KURUŞ cinsinden tam sayıdır (bigint). 100 = 1 TL.
create schema if not exists app;
create extension if not exists pgcrypto with schema extensions;

-- ───────── Ayarlar
create table public.business_settings (
  id int primary key default 1 check (id = 1),
  name text not null default 'Miel Coffee',
  logo_url text, address text, phone text, email text, hours text,
  currency text not null default 'TRY',
  timezone text not null default 'Europe/Istanbul',
  day_start_hour int not null default 5 check (day_start_hour between 0 and 12),
  prices_include_tax boolean not null default true,
  tax_rate numeric(5,2),
  long_open_minutes int not null default 120 check (long_open_minutes > 0),
  receipt_footer text not null default 'Bizi tercih ettiğiniz için teşekkür ederiz.',
  receipt_width_mm int not null default 80 check (receipt_width_mm in (58,80)),
  auto_print_kitchen boolean not null default false,
  auto_print_receipt boolean not null default false,
  notify_sound boolean not null default true,
  notify_toast boolean not null default true,
  accent text not null default '#D6AD62' check (accent ~ '^#[0-9A-Fa-f]{6}$'),
  density text not null default 'normal' check (density in ('normal','compact')),
  updated_at timestamptz not null default now()
);

-- ───────── Roller, yetkiler, personel  (users tablosunun karşılığı: auth.users)
create table public.permissions (id text primary key, name text not null, area text not null, sort int not null default 0);
create table public.roles (
  id text primary key, name text not null, sort int not null default 0,
  is_admin boolean not null default false,
  max_discount_pct numeric(5,2) not null default 0 check (max_discount_pct between 0 and 100)
);
create table public.role_permissions (
  role_id text not null references public.roles on delete cascade,
  permission_id text not null references public.permissions on delete cascade,
  primary key (role_id, permission_id)
);
create table public.employees (
  id uuid primary key default gen_random_uuid(),
  user_id uuid unique references auth.users on delete set null,
  full_name text not null check (length(trim(full_name)) > 1),
  username text not null unique check (username ~ '^[a-z0-9._-]{3,30}$'),
  phone text, role_id text not null references public.roles,
  start_date date, active boolean not null default true, notes text,
  created_at timestamptz not null default now()
);
-- Kişi bazında yetki: rolün verdiği yetkiyi tek bir personel için açar (true) veya kapatır (false)
create table public.employee_permissions (
  employee_id uuid not null references public.employees on delete cascade,
  permission_id text not null references public.permissions on delete cascade,
  allowed boolean not null, primary key (employee_id, permission_id)
);
create table public.employee_salaries (
  employee_id uuid primary key references public.employees on delete cascade,
  monthly_salary bigint not null check (monthly_salary >= 0), updated_at timestamptz not null default now()
);
-- Onay PIN'i: yalnızca özet (hash) saklanır, hiçbir kullanıcı okuyamaz.
create table app.employee_pins (
  employee_id uuid primary key references public.employees on delete cascade,
  pin_hash text not null, updated_at timestamptz not null default now()
);
create table app.pin_attempts (id bigserial primary key, requester uuid not null, ok boolean not null, at timestamptz not null default now());
create table app.approvals (
  id uuid primary key default gen_random_uuid(),
  permission_id text not null, requester uuid not null, approver uuid not null,
  created_at timestamptz not null default now(), used_at timestamptz
);

-- ───────── Masalar
create table public.table_groups (id uuid primary key default gen_random_uuid(), name text not null unique, sort int not null default 0);
create table public.tables (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references public.table_groups on delete restrict,
  name text not null, sort int not null default 0, active boolean not null default true
);
create unique index tables_name_active on public.tables (upper(name)) where active;

-- ───────── Menü
create table public.stations (id uuid primary key default gen_random_uuid(), name text not null unique, sort int not null default 0, active boolean not null default true);
create table public.categories (
  id uuid primary key default gen_random_uuid(), name text not null unique, slug text not null unique,
  sort int not null default 0, active boolean not null default true,
  -- 'new' ve 'popular' vitrin kategorileridir; ürünleri kopyalamaz, işaretli ürünleri gösterir.
  kind text not null default 'normal' check (kind in ('normal','new','popular'))
);
create table public.products (
  id uuid primary key default gen_random_uuid(),
  category_id uuid not null references public.categories on delete restrict,
  station_id uuid references public.stations on delete set null,
  name text not null check (length(trim(name)) > 0), slug text unique, subgroup text, description text, image_url text,
  price bigint not null check (price >= 0),
  serving text, calories int, allergens text,
  in_stock boolean not null default true, active boolean not null default true,
  is_new boolean not null default false, is_popular boolean not null default false,
  sort int not null default 0,
  source_url text, source_updated_at timestamptz, source_synced_at timestamptz,
  created_at timestamptz not null default now(), deleted_at timestamptz
);
create index products_category on public.products (category_id) where deleted_at is null;
create table public.product_costs (product_id uuid primary key references public.products on delete cascade, cost bigint not null check (cost >= 0), updated_at timestamptz not null default now());
create table public.price_history (
  id bigserial primary key, product_id uuid not null references public.products on delete cascade,
  old_price bigint, new_price bigint not null, changed_by uuid references public.employees, changed_at timestamptz not null default now()
);
create table public.option_groups (
  id uuid primary key default gen_random_uuid(), name text not null, min_select int not null default 0, max_select int not null default 1,
  sort int not null default 0, active boolean not null default true, check (min_select >= 0 and max_select >= greatest(min_select,1))
);
create table public.product_options (
  id uuid primary key default gen_random_uuid(), group_id uuid not null references public.option_groups on delete cascade,
  name text not null, price_delta bigint not null default 0, sort int not null default 0, active boolean not null default true
);
create table public.product_option_groups (
  product_id uuid not null references public.products on delete cascade,
  group_id uuid not null references public.option_groups on delete cascade, primary key (product_id, group_id)
);

-- ───────── Müşteriler
create table public.customers (
  id uuid primary key default gen_random_uuid(), full_name text not null, phone text unique, address text, notes text,
  created_at timestamptz not null default now()
);

-- ───────── Siparişler:  orders = adisyon (hesap) · order_batches = tek seferde gönderilen sipariş grubu
create table app.day_counters (day date primary key, last_no int not null default 0);
create table public.orders (
  id uuid primary key default gen_random_uuid(),
  order_no text not null unique,
  type text not null check (type in ('table','self','delivery')),
  table_id uuid references public.tables, customer_id uuid references public.customers, delivery_address text,
  status text not null default 'open' check (status in ('open','closed','cancelled','merged')),
  bill_requested boolean not null default false,
  subtotal bigint not null default 0, discount_total bigint not null default 0,
  total bigint not null default 0, paid_total bigint not null default 0, refunded_total bigint not null default 0,
  note text, cancel_reason text, merged_into uuid references public.orders,
  opened_by uuid not null references public.employees, opened_at timestamptz not null default now(),
  closed_by uuid references public.employees, closed_at timestamptz,
  last_activity_at timestamptz not null default now(), business_day date not null, version int not null default 1,
  check (type <> 'table' or table_id is not null),
  check (total = subtotal - discount_total and total >= 0),
  -- Toplam ödeme hiçbir koşulda hesap tutarını aşamaz.
  constraint paid_not_over_total check (paid_total >= 0 and paid_total <= total)
);
create unique index one_open_order_per_table on public.orders (table_id) where status = 'open' and type = 'table';
create index orders_open on public.orders (status) where status = 'open';
create index orders_day on public.orders (business_day);
create index orders_customer on public.orders (customer_id);
create table public.order_batches (
  id uuid primary key,                       -- istemcinin ürettiği tekil anahtar: aynı sipariş ikinci kez kaydedilemez
  order_id uuid not null references public.orders on delete restrict,
  created_by uuid not null references public.employees, created_at timestamptz not null default now(),
  client_created_at timestamptz
);
create index batches_order on public.order_batches (order_id);
create table public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders on delete restrict,
  batch_id uuid not null references public.order_batches on delete restrict,
  product_id uuid not null references public.products, product_name text not null, category_id uuid references public.categories on delete set null,
  station_id uuid references public.stations on delete set null,
  qty int not null check (qty > 0), unit_price bigint not null check (unit_price >= 0),
  line_total bigint generated always as (qty * unit_price) stored,
  paid_qty int not null default 0, note text,
  status text not null default 'new' check (status in ('new','preparing','ready','delivered','cancelled')),
  created_at timestamptz not null default now(), status_at timestamptz not null default now(), status_by uuid references public.employees,
  cancel_reason text, cancelled_by uuid references public.employees, sort int not null default 0,
  check (paid_qty >= 0 and paid_qty <= qty)
);
create index items_order on public.order_items (order_id);
create index items_kitchen on public.order_items (status, created_at) where status in ('new','preparing','ready');
create index items_created on public.order_items (created_at);
create table public.order_item_options (
  id bigserial primary key, order_item_id uuid not null references public.order_items on delete cascade,
  option_id uuid references public.product_options on delete set null, group_name text not null, option_name text not null, price_delta bigint not null default 0
);
create index item_options_item on public.order_item_options (order_item_id);
create table public.order_item_costs (order_item_id uuid primary key references public.order_items on delete cascade, unit_cost bigint not null);

-- ───────── Kampanyalar
create table public.campaigns (
  id uuid primary key default gen_random_uuid(), name text not null, description text,
  type text not null check (type in ('percent','amount','buy_n','combo')),
  value bigint not null check (value >= 0),   -- percent/buy_n: yüzde · amount: adet başı kuruş · combo: paket fiyatı (kuruş)
  min_qty int not null default 1 check (min_qty > 0),
  coupon_code text, days int[] not null default '{1,2,3,4,5,6,7}', start_time time, end_time time, starts_on date, ends_on date,
  active boolean not null default true, created_at timestamptz not null default now(),
  check (type not in ('percent','buy_n') or value <= 100)
);
create unique index campaigns_coupon on public.campaigns (upper(coupon_code)) where coupon_code is not null;
create table public.campaign_products (campaign_id uuid not null references public.campaigns on delete cascade, product_id uuid not null references public.products on delete cascade, side int not null default 1 check (side in (1,2)), primary key (campaign_id, product_id, side));
create table public.campaign_categories (campaign_id uuid not null references public.campaigns on delete cascade, category_id uuid not null references public.categories on delete cascade, side int not null default 1 check (side in (1,2)), primary key (campaign_id, category_id, side));
create table public.order_discounts (
  id uuid primary key default gen_random_uuid(), order_id uuid not null references public.orders on delete restrict,
  kind text not null check (kind in ('percent','amount','campaign')), value numeric(14,2), campaign_id uuid references public.campaigns on delete set null,
  label text not null, amount bigint not null default 0, reason text,
  applied_by uuid not null references public.employees, approved_by uuid references public.employees,
  created_at timestamptz not null default now(), removed_at timestamptz, removed_by uuid references public.employees
);
create index discounts_order on public.order_discounts (order_id);

-- ───────── Kasa
create table public.payment_methods (id text primary key, name text not null, kind text not null check (kind in ('cash','card','meal_card')), active boolean not null default true, sort int not null default 0);
create table public.meal_card_brands (id uuid primary key default gen_random_uuid(), name text not null unique, active boolean not null default true, sort int not null default 0);
create table public.cash_registers (id uuid primary key default gen_random_uuid(), name text not null unique, active boolean not null default true);
create table public.cash_sessions (
  id uuid primary key default gen_random_uuid(), register_id uuid not null references public.cash_registers,
  status text not null default 'open' check (status in ('open','closed')), business_day date not null,
  opened_by uuid not null references public.employees, opened_at timestamptz not null default now(), opening_cash bigint not null check (opening_cash >= 0), opening_note text,
  closed_by uuid references public.employees, closed_at timestamptz,
  expected_cash bigint, counted_cash bigint, difference bigint, difference_reason text,
  card_total bigint, meal_total bigint, cash_sales bigint, sales_total bigint, refund_total bigint, cancel_total bigint
);
create unique index one_open_session on public.cash_sessions (register_id) where status = 'open';
create table public.cash_corrections (
  id uuid primary key default gen_random_uuid(), session_id uuid not null references public.cash_sessions, amount bigint not null, reason text not null check (length(trim(reason)) > 2),
  created_by uuid not null references public.employees, created_at timestamptz not null default now()
);

-- ───────── Ödemeler (hiçbir satır silinmez veya değiştirilmez; düzeltme yeni satırdır)
create table public.payment_transactions (
  id uuid primary key,                       -- istemci anahtarı: aynı ödeme ikinci kez alınamaz
  order_id uuid not null references public.orders, amount bigint not null, created_by uuid not null references public.employees, created_at timestamptz not null default now()
);
create table public.payments (
  id uuid primary key default gen_random_uuid(), txn_id uuid references public.payment_transactions,
  order_id uuid not null references public.orders on delete restrict, session_id uuid not null references public.cash_sessions,
  kind text not null default 'payment' check (kind in ('payment','refund')),
  method_id text not null references public.payment_methods, brand_id uuid references public.meal_card_brands,
  amount bigint not null check (amount > 0), tendered bigint,
  refund_of uuid references public.payments, correction boolean not null default false, reason text,
  created_by uuid not null references public.employees, approved_by uuid references public.employees,
  created_at timestamptz not null default now(), business_day date not null,
  check (kind = 'payment' or (refund_of is not null and length(trim(reason)) > 2))
);
create index payments_order on public.payments (order_id);
create index payments_day on public.payments (business_day);
create table public.payment_allocations (
  id uuid primary key default gen_random_uuid(), txn_id uuid not null references public.payment_transactions,
  order_item_id uuid not null references public.order_items, qty int not null check (qty > 0), amount bigint not null, reversed_at timestamptz
);
create index allocations_txn on public.payment_allocations (txn_id);
create index allocations_item on public.payment_allocations (order_item_id);

-- ───────── Tedarikçi, stok
create table public.suppliers (id uuid primary key default gen_random_uuid(), name text not null unique, contact text, phone text, email text, address text, tax_office text, tax_no text, notes text, active boolean not null default true, created_at timestamptz not null default now());
create table public.inventory (
  id uuid primary key default gen_random_uuid(), name text not null unique, unit text not null,
  qty numeric(14,3) not null default 0, min_qty numeric(14,3) not null default 0 check (min_qty >= 0),
  unit_cost bigint not null default 0, last_price bigint, supplier_id uuid references public.suppliers on delete set null,
  last_in_at timestamptz, active boolean not null default true
);
create table public.inventory_movements (
  id bigserial primary key, inventory_id uuid not null references public.inventory,
  type text not null check (type in ('purchase','sale','sale_cancel','waste','spoilage','count','manual')),
  qty numeric(14,3) not null, unit_cost bigint, balance numeric(14,3) not null,
  order_item_id uuid references public.order_items, purchase_id uuid, note text,
  created_by uuid references public.employees, created_at timestamptz not null default now()
);
create index movements_item on public.inventory_movements (inventory_id, created_at desc);
create table public.product_recipes (product_id uuid not null references public.products on delete cascade, inventory_id uuid not null references public.inventory on delete restrict, qty numeric(14,3) not null check (qty > 0), primary key (product_id, inventory_id));
create table public.supplier_purchases (
  id uuid primary key, supplier_id uuid not null references public.suppliers, purchase_date date not null, invoice_no text, description text, attachment_path text,
  total bigint not null check (total > 0), paid_total bigint not null default 0,
  status text generated always as (case when paid_total >= total then 'paid' when paid_total > 0 then 'partial' else 'unpaid' end) stored,
  created_by uuid not null references public.employees, created_at timestamptz not null default now(), check (paid_total >= 0 and paid_total <= total)
);
create table public.supplier_purchase_items (id uuid primary key default gen_random_uuid(), purchase_id uuid not null references public.supplier_purchases on delete cascade, inventory_id uuid not null references public.inventory, qty numeric(14,3) not null check (qty > 0), unit_price bigint not null check (unit_price >= 0), line_total bigint not null);
create table public.supplier_payments (
  id uuid primary key, purchase_id uuid not null references public.supplier_purchases, amount bigint not null check (amount > 0), method_id text not null references public.payment_methods,
  from_register boolean not null default false, session_id uuid references public.cash_sessions, note text, paid_on date not null, created_by uuid not null references public.employees, created_at timestamptz not null default now()
);

-- ───────── Gelir / gider
create table public.expense_categories (id uuid primary key default gen_random_uuid(), name text not null unique, sort int not null default 0, active boolean not null default true);
create table public.expenses (
  id uuid primary key, name text not null, category_id uuid not null references public.expense_categories, amount bigint not null check (amount > 0),
  paid_on date not null, method_id text not null references public.payment_methods, paid_by uuid references public.employees, supplier_id uuid references public.suppliers,
  description text, attachment_path text, recurring text not null default 'none' check (recurring in ('none','weekly','monthly','yearly')), next_due date,
  from_register boolean not null default false, session_id uuid references public.cash_sessions,
  created_by uuid not null references public.employees, created_at timestamptz not null default now(),
  voided_at timestamptz, voided_by uuid references public.employees, void_reason text
);
create index expenses_day on public.expenses (paid_on);
create table public.income_transactions (
  id uuid primary key default gen_random_uuid(), source text not null check (source in ('sale','refund','manual','overpayment')),
  order_id uuid references public.orders, name text not null, amount bigint not null, method_id text references public.payment_methods,
  business_day date not null, description text, from_register boolean not null default false,
  created_by uuid not null references public.employees, created_at timestamptz not null default now(),
  voided_at timestamptz, voided_by uuid references public.employees, void_reason text
);
create index income_day on public.income_transactions (business_day);
-- Kasa defteri: yalnızca ekleme yapılır. amount işaretlidir (+ giriş, − çıkış).
create table public.cash_transactions (
  id bigserial primary key, session_id uuid not null references public.cash_sessions,
  type text not null check (type in ('opening','sale','refund','expense','expense_void','income','income_void','supplier','deposit','withdraw')),
  method_id text not null references public.payment_methods, amount bigint not null,
  payment_id uuid references public.payments, order_id uuid references public.orders, ref_id uuid, note text,
  created_by uuid not null references public.employees, created_at timestamptz not null default now()
);
create index cash_tx_session on public.cash_transactions (session_id);

-- ───────── Vardiya, denetim, değişiklik akışı, mali belge altyapısı
create table public.shifts (id uuid primary key default gen_random_uuid(), employee_id uuid not null references public.employees, started_at timestamptz not null default now(), ended_at timestamptz, note text, edited_by uuid references public.employees, check (ended_at is null or ended_at >= started_at));
create unique index one_open_shift on public.shifts (employee_id) where ended_at is null;
create table public.audit_logs (
  id bigserial primary key, at timestamptz not null default now(), actor_id uuid references public.employees, actor_name text not null,
  action text not null, entity text not null, entity_id text, label text, old_value jsonb, new_value jsonb, note text
);
create index audit_at on public.audit_logs (at desc);
-- Bütün cihazlar yalnızca bu tabloyu dinler: işlem başına tek mesaj, düşük trafik.
create table public.change_feed (id bigserial primary key, topic text not null, kind text not null, ref uuid, label text, actor uuid, actor_name text, detail text, at timestamptz not null default now());
-- Resmi mali belge entegrasyonu için ayrılmış tablo. Entegrasyon bağlanana kadar boştur.
create table public.fiscal_documents (id uuid primary key default gen_random_uuid(), order_id uuid not null references public.orders, provider text not null, doc_type text not null, status text not null default 'pending' check (status in ('pending','issued','failed','cancelled')), external_no text, payload jsonb, response jsonb, created_at timestamptz not null default now(), updated_at timestamptz not null default now());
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
-- MIEL COFFEE MANAGEMENT · 5/5 · Başlangıç verileri
insert into public.business_settings (id, name, address, phone, email, hours) values (1, 'Miel Coffee', 'Üsküp Cad. 116/1, Güneşli, Bağcılar, İstanbul', '0553 835 09 19', 'iletisim@mielcoffee.com.tr', 'Hafta içi 10:00–01:00 · Hafta sonu 12:00–01:00');

insert into public.permissions (id, name, area, sort) values
('floor.view','Masaları ve siparişleri görme','Servis',1),('order.create','Sipariş girme','Servis',2),('order.move','Masa taşıma ve birleştirme','Servis',3),('order.cancel','Ürün ve hesap iptali','Servis',4),
('order.discount','İndirim ve kampanya uygulama','Servis',5),('order.discount_unlimited','İndirim sınırını aşma / onaylama','Servis',6),('kitchen.update','Hazırlama durumunu değiştirme','Servis',7),
('payment.take','Ödeme alma','Kasa',10),('selfsale.use','Self satış','Kasa',11),('payment.refund','İade ve ödeme düzeltme','Kasa',12),('payment.overpay','Fazla ödeme onayı','Kasa',13),('revenue.view','Ciroyu ve satış toplamlarını görme','Kasa',14),('register.view','Kasa ekranını ve geçmiş kasaları görme','Kasa',14),('register.manage','Kasa açma ve kapatma','Kasa',15),('register.correct','Kapanmış kasaya düzeltme ekleme','Kasa',16),
('catalog.manage','Ürün ve kategori ekleme, düzenleme','Yönetim',20),('catalog.price','Fiyat değiştirme','Yönetim',20),('catalog.delete','Ürün silme','Yönetim',20),('cost.view','Ürün maliyetlerini görme','Yönetim',21),('campaign.manage','Kampanyaları yönetme','Yönetim',22),('customer.manage','Müşterileri yönetme','Yönetim',23),
('stock.view','Stokları görme','Yönetim',24),('stock.manage','Stokları yönetme','Yönetim',25),('supplier.manage','Tedarikçi ve alımlar','Yönetim',26),
('finance.view','Gelir ve giderleri görme','Yönetim',30),('finance.manage','Gelir ve gider girme','Yönetim',31),('report.view','Raporları görme','Yönetim',32),
('staff.view','Personeli görme','Yönetim',40),('staff.manage','Personel ekleme ve düzenleme','Yönetim',41),('staff.salary','Maaş bilgisi','Yönetim',42),('shift.manage','Vardiyaları düzenleme','Yönetim',43),('audit.view','İşlem geçmişi','Yönetim',44),('settings.manage','Sistem ayarları','Yönetim',45);

insert into public.roles (id, name, sort, is_admin, max_discount_pct) values ('admin','Yönetici',1,true,100),('cashier','Kasa personeli',2,false,10),('waiter','Garson',3,false,0),('barista','Barista',4,false,0),('kitchen','Mutfak personeli',5,false,0),('shift_lead','Vardiya sorumlusu',6,false,20);
insert into public.role_permissions (role_id, permission_id) select r, unnest(p) from (values
('cashier', array['floor.view','order.create','order.move','order.cancel','order.discount','kitchen.update','payment.take','selfsale.use','revenue.view','register.view','register.manage','customer.manage']),
('waiter', array['floor.view','order.create']),
('barista', array['floor.view','kitchen.update']),
('kitchen', array['floor.view','kitchen.update']),
('shift_lead', array['floor.view','order.create','order.move','order.cancel','order.discount','order.discount_unlimited','kitchen.update','payment.take','selfsale.use','payment.refund','payment.overpay','revenue.view','register.view','register.manage','customer.manage','stock.view','staff.view','shift.manage'])) v(r, p);

insert into public.table_groups (name, sort) values ('C',1),('K',2),('T',3),('B',4);
insert into public.tables (group_id, name, sort) select g.id, g.name || n, n from (values ('C',5),('K',7),('T',8),('B',3)) v(g, c) join public.table_groups g on g.name = v.g cross join lateral generate_series(1, v.c) n;

insert into public.payment_methods (id, name, kind, sort) values ('cash','Nakit','cash',1),('card','Banka / Kredi Kartı','card',2),('meal_card','Yemek Kartı','meal_card',3);
insert into public.cash_registers (name) values ('Ana Kasa');
insert into public.stations (name, sort) values ('Kahve barı',1),('Soğuk içecek',2),('Tatlı',3),('Mutfak',4);
insert into public.expense_categories (name, sort) select n, i from unnest(array['Personel maaşları','SGK ve personel giderleri','Kira','Elektrik','Su','Doğalgaz','İnternet','Telefon','Kahve çekirdeği','Süt ve süt ürünleri','Şuruplar ve soslar','Tatlı ve pastane ürünleri','Gıda ve mutfak malzemeleri','Ambalaj ve paketleme','Temizlik malzemeleri','Bakım ve onarım','Reklam ve pazarlama','Vergi ve muhasebe','Diğer giderler']) with ordinality x(n, i);
-- Stok kalemleri sıfır miktarla açılır; gerçek miktarları sayımla girin.
insert into public.inventory (name, unit) values ('Kahve çekirdeği','kg'),('Süt','lt'),('Laktozsuz süt','lt'),('Bitkisel süt','lt'),('Şuruplar','lt'),('Çikolata sosu','kg'),('Matcha','kg'),('Bardak','adet'),('Kapak','adet'),('Pipet','adet'),('Peçete','paket'),('Tatlı malzemeleri','kg'),('Paketleme malzemeleri','adet'),('Temizlik ürünleri','adet');

insert into public.categories (name, slug, kind, sort) values
('Yeni Ürünler','yeni','new',1),
('Popüler','populer','popular',2),
('Sıcak Kahveler','sicak-kahveler','normal',3),
('Sıcak İçecekler','sicak-icecekler','normal',4),
('Soğuk Kahveler','soguk-kahveler','normal',5),
('Matchalar','matcha','normal',6),
('Soğuk İçecekler','soguk-icecekler','normal',7),
('Not Just Americano','not-just-americano','normal',8),
('Tatlılar','tatlilar','normal',9),
('Sandviçler','sandvicler','normal',10),
('Atıştırmalıklar','atistirmaliklar','normal',11);

-- 135 ürün · kaynak: mielcoffee.com.tr/menu · siteden alınma: 24.12.2026 · source_updated_at = sitede ürünün son güncellenme zamanı
insert into public.products (category_id, station_id, name, slug, subgroup, description, image_url, price, serving, calories, allergens, is_new, is_popular, sort, source_updated_at, source_url, source_synced_at)
select c.id, s.id, v.name, v.slug, v.subgroup, v.description, v.image_url, v.price, v.serving, v.calories::int, v.allergens, v.is_new, v.is_popular, v.sort, v.upd::timestamptz, 'https://mielcoffee.com.tr/menu/urun/' || v.slug, '2026-12-24T16:45:00+03:00' from (values
('sicak-kahveler','Kahve barı','Americano','americano','Klasik','Espresso, su','/menu/americano.webp',18500,'Sıcak',15,null,false,true,0,'2026-10-26T18:31:38.55+00:00'),
('sicak-kahveler','Kahve barı','Antep Fıstığı Latte','antep-fistigi-latte','Aromalı Latte','Espresso, süt, Antep fıstığı sosu','/menu/antep-fistigi-latte.webp',22000,'Sıcak',270,null,false,false,1,'2026-07-25T12:44:17.680436+00:00'),
('sicak-kahveler','Kahve barı','Cappuccino','cappuccino','Klasik','Espresso, süt köpüğü','/menu/cappuccino.webp',20000,'Sıcak',170,null,false,false,3,'2026-07-14T21:50:42.228+00:00'),
('sicak-kahveler','Kahve barı','Cortado','cortado','Klasik','Espresso, az süt','/menu/cortado.webp',19000,'Sıcak',60,null,false,false,4,'2026-07-12T22:34:22.612232+00:00'),
('sicak-kahveler','Kahve barı','Espresso','espresso','Klasik','2 shot espresso','/menu/espresso.webp',17000,'Sıcak',5,null,false,false,5,'2026-09-05T15:22:51.999+00:00'),
('sicak-kahveler','Kahve barı','Fındık Latte','findik-latte','Aromalı Latte','Espresso, süt, fındık şurubu','/menu/findik-latte.webp',22000,'Sıcak',270,null,false,false,6,'2026-07-25T12:44:17.680436+00:00'),
('sicak-kahveler','Kahve barı','Filtre Kahve','filtre-kahve','Klasik','Sıcak servis edilen filtre kahve.','/menu/filtre-kahve.webp',17000,'Sıcak',5,null,false,false,7,'2026-08-28T19:07:06.120618+00:00'),
('sicak-kahveler','Kahve barı','Flat White','flat-white','Klasik','Espresso, süt','/menu/flat-white.webp',20000,'Sıcak',220,null,false,false,8,'2026-07-14T21:50:28.352+00:00'),
('sicak-kahveler','Kahve barı','Hindistan Cevizi Latte','hindistan-cevizi-latte','Aromalı Latte','Espresso, süt, Hindistan cevizi şurubu','/menu/hindistan-cevizi-latte.webp',22000,'Sıcak',270,null,false,false,9,'2026-07-25T12:44:17.680436+00:00'),
('sicak-kahveler','Kahve barı','Karamel Latte','karamel-latte','Aromalı Latte','Espresso, süt, karamel sosu','/menu/karamel-latte.webp',22000,'Sıcak',270,null,false,false,10,'2026-07-25T12:44:17.680436+00:00'),
('sicak-kahveler','Kahve barı','Kurabiye Latte','kurabiye-latte','Aromalı Latte','Espresso, süt, cookie şurubu','/menu/kurabiye-latte.webp',22000,'Sıcak',270,null,false,false,12,'2026-07-25T12:44:17.680436+00:00'),
('sicak-kahveler','Kahve barı','Latte','latte','Klasik','Espresso, süt','/menu/latte.webp',20000,'Sıcak',190,null,false,true,13,'2026-07-12T22:34:22.612232+00:00'),
('sicak-kahveler','Kahve barı','Lotus Latte','lotus-latte','Aromalı Latte','Espresso, süt, Lotus sosu','/menu/lotus-latte.webp',22000,'Sıcak',270,null,false,false,14,'2026-07-25T12:44:17.680436+00:00'),
('sicak-kahveler','Kahve barı','Miel Delight Latte','miel-delight-latte','Özel Latte','Espresso, süt, bal','/menu/miel-delight-latte.webp',23000,'Sıcak',300,null,false,false,15,'2026-07-12T22:34:22.612232+00:00'),
('sicak-kahveler','Kahve barı','Mocha','mocha','Özel Latte','Espresso, süt, mocha sosu','/menu/mocha.webp',22000,'Sıcak',300,null,false,false,16,'2026-07-14T21:53:19.818+00:00'),
('sicak-kahveler','Kahve barı','Nutella Latte','nutella-latte','Özel Latte','Espresso, süt, Nutella','/menu/nutella-latte.webp',23000,'Sıcak',350,null,false,false,17,'2026-07-14T21:50:15.313+00:00'),
('sicak-kahveler','Kahve barı','Pistachio Cream Latte','pistachio-cream-latte','Özel Latte','Espresso, süt, Antep fıstığı kreması','/menu/pistachio-cream-latte.webp',23000,'Sıcak',340,null,false,false,18,'2026-07-14T21:53:06.735+00:00'),
('sicak-kahveler','Kahve barı','Pumpkin Spice Latte','pumpkin-spice-latte','Özel Latte','Espresso, süt, bal kabağı sosu','/menu/pumpkin-spice-latte.webp',22000,'Sıcak',290,null,false,false,19,'2026-07-12T22:34:22.612232+00:00'),
('sicak-kahveler','Kahve barı','Spanish Latte','spanish-latte','Özel Latte','Espresso, süt, yoğunlaştırılmış süt','/menu/spanish-latte.webp',22000,'Sıcak',290,null,false,false,20,'2026-07-12T22:34:22.612232+00:00'),
('sicak-kahveler','Kahve barı','Toffee Nut Latte','toffee-nut-latte','Aromalı Latte','Espresso, süt, toffee nut şurubu','/menu/toffee-nut-latte.webp',22000,'Sıcak',270,null,false,false,21,'2026-07-25T12:44:17.680436+00:00'),
('sicak-kahveler','Kahve barı','Turtle Mocha','turtle-mocha','Özel Latte','Espresso, süt, karamel, çikolata sosu','/menu/turtle-mocha.webp',22000,'Sıcak',360,null,false,false,22,'2026-07-12T22:34:22.612232+00:00'),
('sicak-kahveler','Kahve barı','Vanilya Latte','vanilya-latte','Aromalı Latte','Espresso, süt, vanilya sosu','/menu/vanilya-latte.webp',22000,'Sıcak',270,null,false,false,23,'2026-07-25T12:44:17.680436+00:00'),
('sicak-kahveler','Kahve barı','White Chocolate Mocha','white-chocolate-mocha','Özel Latte','Espresso, süt, beyaz çikolata sosu','/menu/white-chocolate-mocha.webp',22000,'Sıcak',340,null,false,false,24,'2026-10-21T18:53:39.359+00:00'),
('sicak-kahveler','Kahve barı','Türk Kahvesi','turk-kahvesi','Türk Kahvesi','Geleneksel Türk kahvesi.','/menu/turk-kahvesi.webp',15000,'Sıcak',10,null,false,true,25,'2026-09-05T15:13:38.887+00:00'),
('sicak-kahveler','Kahve barı','Double Türk Kahvesi','double-turk-kahvesi','Türk Kahvesi','Double porsiyon Türk kahvesi.','/menu/double-turk-kahvesi.webp',18000,'Sıcak',10,null,false,false,26,'2026-09-04T23:21:31.205+00:00'),
('sicak-kahveler','Kahve barı','Menengiç Kahvesi','menengic-kahvesi',null,'Antep bölgesine özgü menengiç (çitlembik) çekirdeğinden, kafeinsiz, süt ile hazırlanan kremamsı ve hafif fıstıksı sıcak içecek.','/menu/menengic-kahvesi.webp',15000,'Sıcak',90,'Süt',false,false,902,'2026-11-21T15:59:15.861+00:00'),
('sicak-icecekler','Kahve barı','Salep','salep','Klasik','Sıcak salep.','/menu/salep.webp',20000,'Sıcak',180,null,false,false,28,'2026-11-13T12:22:57.177+00:00'),
('sicak-icecekler','Kahve barı','Çay','cay','Klasik','Sıcak çay.','/menu/cay.webp',8000,'Sıcak',null,null,false,false,29,'2026-10-07T11:34:03.965972+00:00'),
('sicak-icecekler','Kahve barı','Sıcak Çikolata','sicak-cikolata','Özel Latte','Sıcak çikolata.','/menu/sicak-cikolata.webp',22000,'Sıcak',320,null,false,true,30,'2026-11-15T18:21:18.047+00:00'),
('sicak-icecekler','Kahve barı','Chai Tea Latte','chai-tea-latte',null,'Sıcak servis edilen Chai Tea Latte.','/menu/chai-tea-latte.webp',20000,'Sıcak',220,null,false,false,31,'2026-11-15T18:32:07.426+00:00'),
('soguk-kahveler','Kahve barı','Affogato','affogato','Espresso Bazlı','Espresso, vanilyalı dondurma','/menu/affogato.webp',25000,'Tek Boy',260,null,true,true,32,'2026-07-30T14:56:39.313+00:00'),
('soguk-kahveler','Kahve barı','Ice Americano','ice-americano','Klasik','Espresso, su','/menu/ice-americano.webp',20000,'Soğuk',15,null,false,false,33,'2026-07-30T21:22:06.14133+00:00'),
('soguk-kahveler','Kahve barı','Ice Antep Fıstığı Latte','ice-antep-fistigi-latte','Aromalı Latte','Espresso, süt, Antep fıstığı sosu','/menu/ice-antep-fistigi-latte.webp',24000,'Soğuk',260,null,false,false,34,'2026-07-30T21:22:06.14133+00:00'),
('soguk-kahveler','Kahve barı','Ice Cappuccino','ice-cappuccino','Klasik','Espresso, süt köpüğü','/menu/ice-cappuccino.webp',22000,'Soğuk',150,null,false,false,37,'2026-07-30T21:22:06.14133+00:00'),
('soguk-kahveler','Kahve barı','Chocolate Brown Sugar Espresso','chocolate-brown-sugar-espresso','Espresso Bazlı','Espresso, süt, esmer şeker, çikolata sosu','/menu/chocolate-brown-sugar-espresso.webp',25000,'Soğuk',190,null,false,false,38,'2026-07-14T21:53:17.541+00:00'),
('soguk-kahveler','Kahve barı','Ice Fındık Latte','ice-findik-latte','Aromalı Latte','Espresso, süt, fındık şurubu','/menu/ice-findik-latte.webp',24000,'Soğuk',260,null,false,false,40,'2026-07-30T21:22:06.14133+00:00'),
('soguk-kahveler','Kahve barı','Ice Flat White','ice-flat-white','Klasik','Espresso, süt','/menu/ice-flat-white.webp',22000,'Soğuk',200,null,false,false,41,'2026-07-30T21:22:06.14133+00:00'),
('soguk-kahveler','Kahve barı','Ice Hindistan Cevizi Latte','ice-hindistan-cevizi-latte','Aromalı Latte','Espresso, süt, Hindistan cevizi şurubu','/menu/ice-hindistan-cevizi-latte.webp',24000,'Soğuk',260,null,false,false,42,'2026-07-30T21:22:06.14133+00:00'),
('soguk-kahveler','Kahve barı','Ice Karamel Latte','ice-karamel-latte','Aromalı Latte','Espresso, süt, karamel sosu','/menu/ice-karamel-latte.webp',24000,'Soğuk',260,null,false,false,43,'2026-07-30T21:22:06.14133+00:00'),
('soguk-kahveler','Kahve barı','Ice Kurabiye Latte','ice-kurabiye-latte','Aromalı Latte','Espresso, süt, cookie şurubu','/menu/ice-kurabiye-latte.webp',24000,'Soğuk',260,null,false,false,45,'2026-07-30T21:22:06.14133+00:00'),
('soguk-kahveler','Kahve barı','Ice Latte','ice-latte','Klasik','Espresso, süt','/menu/ice-latte.webp',22000,'Soğuk',180,null,false,false,46,'2026-07-30T21:22:06.14133+00:00'),
('soguk-kahveler','Kahve barı','Ice Lotus Latte','ice-lotus-latte','Aromalı Latte','Espresso, süt, Lotus sosu','/menu/ice-lotus-latte.webp',24000,'Soğuk',260,null,false,false,47,'2026-07-30T21:22:06.14133+00:00'),
('soguk-kahveler','Kahve barı','Magic Vanilla','magic-vanilla','Espresso Bazlı','Espresso, süt, vanilya sosu, dondurma','/menu/magic-vanilla.webp',25000,'Soğuk',270,null,false,false,48,'2026-07-14T21:50:01.377+00:00'),
('soguk-kahveler','Kahve barı','Ice Miel Delight Latte','ice-miel-delight-latte','Özel Latte','Espresso, süt, bal','/menu/ice-miel-delight-latte.webp',25000,'Soğuk',290,null,false,false,49,'2026-07-30T21:22:06.14133+00:00'),
('soguk-kahveler','Kahve barı','Ice Mocha','ice-mocha','Özel Latte','Espresso, süt, mocha sosu','/menu/ice-mocha.webp',24000,'Soğuk',290,null,false,false,50,'2026-07-30T21:22:06.14133+00:00'),
('soguk-kahveler','Kahve barı','Ice Nutella Latte','ice-nutella-latte','Özel Latte','Espresso, süt, Nutella','/menu/ice-nutella-latte.webp',25000,'Soğuk',330,null,false,false,51,'2026-07-30T21:22:06.14133+00:00'),
('soguk-kahveler','Kahve barı','Ice Pistachio Cream Latte','ice-pistachio-cream-latte','Özel Latte','Espresso, süt, Antep fıstığı kreması','/menu/ice-pistachio-cream-latte.webp',25000,'Soğuk',320,null,false,false,52,'2026-07-30T21:22:06.14133+00:00'),
('soguk-kahveler','Kahve barı','Ice Pumpkin Spice Latte','ice-pumpkin-spice-latte','Özel Latte','Espresso, süt, bal kabağı sosu','/menu/ice-pumpkin-spice-latte.webp',24000,'Soğuk',280,null,false,false,53,'2026-07-30T21:22:06.14133+00:00'),
('soguk-kahveler','Kahve barı','Shaken Double Espresso','shaken-double-espresso','Espresso Bazlı','Double espresso, buz','/menu/shaken-double-espresso.webp',25000,'Soğuk',40,null,false,false,54,'2026-12-10T00:51:54.916066+00:00'),
('soguk-kahveler','Kahve barı','Ice Spanish Latte','ice-spanish-latte','Özel Latte','Espresso, süt, yoğunlaştırılmış süt','/menu/ice-spanish-latte.webp',24000,'Soğuk',270,null,false,false,55,'2026-07-30T21:22:06.14133+00:00'),
('soguk-kahveler','Kahve barı','Ice Toffee Nut Latte','ice-toffee-nut-latte','Aromalı Latte','Espresso, süt, toffee nut şurubu','/menu/ice-toffee-nut-latte.webp',24000,'Soğuk',260,null,false,false,56,'2026-07-30T21:22:06.14133+00:00'),
('soguk-kahveler','Kahve barı','Ice Turtle Mocha','ice-turtle-mocha','Özel Latte','Espresso, süt, karamel, çikolata sosu','/menu/ice-turtle-mocha.webp',24000,'Soğuk',340,null,false,false,57,'2026-07-30T21:22:06.14133+00:00'),
('soguk-kahveler','Kahve barı','Ice Vanilya Latte','ice-vanilya-latte','Aromalı Latte','Espresso, süt, vanilya sosu','/menu/ice-vanilya-latte.webp',24000,'Soğuk',260,null,false,false,58,'2026-07-30T21:22:06.14133+00:00'),
('soguk-kahveler','Kahve barı','Ice White Chocolate Mocha','ice-white-chocolate-mocha','Özel Latte','Espresso, süt, beyaz çikolata sosu','/menu/ice-white-chocolate-mocha.webp',24000,'Soğuk',330,null,false,false,59,'2026-07-30T21:22:06.14133+00:00'),
('matcha','Kahve barı','Berry Matcha Latte','berry-matcha-latte',null,'Matcha, süt, orman meyveleri','/menu/berry-matcha-latte.webp',25000,'Sıcak',250,null,false,false,60,'2026-07-14T21:49:52.543+00:00'),
('matcha','Kahve barı','Ice Berry Matcha Latte','ice-berry-matcha-latte',null,'Matcha, süt, orman meyveleri','/menu/ice-berry-matcha-latte.webp',27500,'Soğuk',270,null,false,false,61,'2026-07-30T21:22:06.14133+00:00'),
('matcha','Kahve barı','Coconut Matcha Latte','coconut-matcha-latte',null,'Matcha, süt, Hindistan cevizi','/menu/coconut-matcha-latte.webp',25000,'Sıcak',260,null,false,false,62,'2026-07-14T21:49:50.309+00:00'),
('matcha','Kahve barı','Ice Coconut Matcha Latte','ice-coconut-matcha-latte',null,'Matcha, süt, Hindistan cevizi','/menu/ice-coconut-matcha-latte.webp',27500,'Soğuk',280,null,false,false,63,'2026-07-30T21:22:06.14133+00:00'),
('matcha','Kahve barı','Ice Mango Matcha Latte','ice-mango-matcha-latte',null,'Matcha, süt, mango','/menu/ice-mango-matcha-latte.webp',27500,'Soğuk',270,null,false,false,64,'2026-07-30T21:22:06.14133+00:00'),
('matcha','Kahve barı','Mango Matcha Latte','mango-matcha-latte',null,'Matcha, süt, mango','/menu/mango-matcha-latte.webp',25000,'Sıcak',250,null,false,false,65,'2026-07-14T21:50:37.707+00:00'),
('matcha','Kahve barı','Ice Matcha Latte','ice-matcha-latte',null,'Matcha, süt','/menu/ice-matcha-latte.webp',25000,'Soğuk',210,null,false,false,66,'2026-07-30T21:22:06.14133+00:00'),
('matcha','Kahve barı','Matcha Latte','matcha-latte',null,'Matcha, süt','/menu/matcha-latte.webp',23000,'Sıcak',190,null,false,false,67,'2026-07-14T21:53:13.306+00:00'),
('matcha','Kahve barı','Ice Strawberry Matcha Latte','ice-strawberry-matcha-latte',null,'Matcha, süt, çilek','/menu/ice-strawberry-matcha-latte.webp',27500,'Soğuk',270,null,false,false,68,'2026-07-30T21:22:06.14133+00:00'),
('matcha','Kahve barı','Strawberry Matcha Latte','strawberry-matcha-latte',null,'Matcha, süt, çilek','/menu/strawberry-matcha-latte.webp',25000,'Sıcak',250,null,false,false,69,'2026-07-14T21:50:32.886+00:00'),
('matcha','Kahve barı','Ice Vanilla Matcha Latte','ice-vanilla-matcha-latte',null,'Matcha, süt, vanilya','/menu/ice-vanilla-matcha-latte.webp',27500,'Soğuk',260,null,false,false,70,'2026-07-30T21:22:06.14133+00:00'),
('matcha','Kahve barı','Vanilla Matcha Latte','vanilla-matcha-latte',null,'Matcha, süt, vanilya','/menu/vanilla-matcha-latte.webp',25000,'Sıcak',240,null,false,false,71,'2026-07-14T21:50:03.524+00:00'),
('soguk-icecekler','Soğuk içecek','Ice Chai Tea Latte','ice-chai-tea-latte',null,'Soğuk servis edilen Chai Tea Latte.','/menu/ice-chai-tea-latte.webp',23000,'Soğuk',210,null,false,false,72,'2026-10-24T15:00:27.950285+00:00'),
('soguk-icecekler','Soğuk içecek','Banana Milkshake','banana-milkshake','Milkshake','Dondurma, süt, muz sosu, buz','/menu/banana-milkshake.webp',25000,'16oz',470,null,false,false,73,'2026-07-12T22:34:22.612232+00:00'),
('soguk-icecekler','Soğuk içecek','Green Apple Frozen','green-apple-frozen','Frozen','Yeşil elma püresi, buz','/menu/green-apple-frozen.webp',25000,'16oz',220,null,false,false,74,'2026-07-14T21:50:23.973+00:00'),
('soguk-icecekler','Soğuk içecek','Green Frozen','green-frozen','Frozen','Yeşil elma, kivi püresi, buz','/menu/green-frozen.webp',25000,'16oz',210,null,false,false,75,'2026-07-12T22:34:22.612232+00:00'),
('soguk-icecekler','Soğuk içecek','Hibiscus Berry Frozen','hibiscus-berry-frozen','Frozen','Hibiscus sosu, orman meyveleri püresi, buz','/menu/hibiscus-berry-frozen.webp',25000,'16oz',200,null,false,false,76,'2026-07-14T21:53:08.834+00:00'),
('soguk-icecekler','Soğuk içecek','Kiwi Lime Frozen','kiwi-lime-frozen','Frozen','Kivi, lime püresi, buz','/menu/kiwi-lime-frozen.webp',25000,'16oz',200,null,false,false,77,'2026-07-14T21:50:08.33+00:00'),
('soguk-icecekler','Soğuk içecek','Lemon Frozen','lemon-frozen','Frozen','Limon püresi, buz','/menu/lemon-frozen.webp',25000,'16oz',190,null,false,false,78,'2026-09-05T15:31:11.023+00:00'),
('soguk-icecekler','Soğuk içecek','Lemon Smoothie','lemon-smoothie','Smoothie','Limon püresi, yoğurt, buz','/menu/lemon-smoothie.webp',25000,'16oz',220,null,false,false,79,'2026-07-14T21:49:30.455+00:00'),
('soguk-icecekler','Soğuk içecek','Lotus Dream Milkshake','lotus-dream-milkshake','Milkshake','Dondurma, süt, Lotus sosu, buz','/menu/lotus-dream-milkshake.webp',25000,'16oz',570,null,false,false,80,'2026-07-12T22:34:22.612232+00:00'),
('soguk-icecekler','Soğuk içecek','Mango Pineapple Frozen','mango-pineapple-frozen','Frozen','Mango, ananas püresi, buz','/menu/mango-pineapple-frozen.webp',25000,'16oz',230,null,false,false,81,'2026-07-12T22:34:22.612232+00:00'),
('soguk-icecekler','Soğuk içecek','Nutella Milkshake','nutella-milkshake','Milkshake','Dondurma, süt, Nutella, buz','/menu/nutella-milkshake.webp',25000,'16oz',580,null,false,false,82,'2026-07-14T21:50:19.851+00:00'),
('soguk-icecekler','Soğuk içecek','Oreo Milkshake','oreo-milkshake','Milkshake','Dondurma, süt, Oreo, buz','/menu/oreo-milkshake.webp',25000,'16oz',560,null,false,false,83,'2026-07-14T21:50:17.426+00:00'),
('soguk-icecekler','Soğuk içecek','Red Forest Fruit Frozen','red-forest-fruit-frozen','Frozen','Orman meyveleri, buz','/menu/red-forest-fruit-frozen.webp',25000,'16oz',220,null,false,false,84,'2026-07-14T21:50:11.036+00:00'),
('soguk-icecekler','Soğuk içecek','Red Forest Milkshake','red-forest-milkshake','Milkshake','Dondurma, süt, kırmızı meyveler püresi, buz','/menu/red-forest-milkshake.webp',25000,'16oz',500,null,false,false,85,'2026-07-14T21:49:44.065+00:00'),
('soguk-icecekler','Soğuk içecek','Red Forest Smoothie','red-forest-smoothie','Smoothie','Orman meyveleri püresi, yoğurt, buz','/menu/red-forest-smoothie.webp',25000,'16oz',270,null,false,false,86,'2026-07-14T21:49:46.071+00:00'),
('soguk-icecekler','Soğuk içecek','Strawberry Milkshake','strawberry-milkshake','Milkshake','Dondurma, süt, çilek sosu, buz','/menu/strawberry-milkshake.webp',25000,'16oz',480,null,false,false,87,'2026-07-14T21:50:40.122+00:00'),
('soguk-icecekler','Soğuk içecek','Strawberry Smoothie','strawberry-smoothie','Smoothie','Çilek püresi, yoğurt, buz','/menu/strawberry-smoothie.webp',25000,'16oz',260,null,false,false,88,'2026-07-14T21:49:57.103+00:00'),
('soguk-icecekler','Soğuk içecek','Vanilla Milkshake','vanilla-milkshake','Milkshake','Vanilyalı milkshake.','/menu/vanilla-milkshake.webp',25000,'16oz',500,null,false,false,89,'2026-08-28T19:07:06.120618+00:00'),
('soguk-icecekler','Soğuk içecek','Berry Lime','berry-lime','Mocktails','Orman meyveleri, lime, buz','/menu/berry-lime.webp',24000,'16oz',160,null,false,false,90,'2026-07-14T21:50:05.91+00:00'),
('soguk-icecekler','Soğuk içecek','Biscoff Frappuccino','biscoff-frappuccino','Frappuccino','Frap tozu, süt, Biscoff sosu, buz','/menu/biscoff-frappuccino.webp',25000,'16oz',430,null,false,false,91,'2026-12-10T00:51:54.916066+00:00'),
('soguk-icecekler','Soğuk içecek','Caramel Frappuccino','caramel-frappuccino','Frappuccino','Frap tozu, süt, karamel sosu, buz','/menu/caramel-frappuccino.webp',25000,'16oz',400,null,false,false,92,'2026-07-14T21:50:26.117+00:00'),
('soguk-icecekler','Soğuk içecek','Deep Lime','deep-lime','Mocktails','Misket limonu, cool lime şurubu, nane, buz','/menu/deep-lime.webp',24000,'16oz',150,null,false,false,93,'2026-07-14T21:50:30.472+00:00'),
('soguk-icecekler','Soğuk içecek','Espresso Frappuccino','espresso-frappuccino','Frappuccino','Frap tozu, espresso, süt, buz','/menu/espresso-frappuccino.webp',23000,'16oz',270,null,false,false,95,'2026-07-14T21:49:48.277+00:00'),
('soguk-icecekler','Soğuk içecek','Frappuccino','frappuccino','Frappuccino','Frap tozu, süt, buz','/menu/frappuccino.webp',21000,'16oz',300,null,false,false,96,'2026-07-14T21:49:39.694+00:00'),
('soguk-icecekler','Soğuk içecek','Hibiscus Berry','hibiscus-berry','Mocktails','Hibiscus sosu, orman meyveleri püresi, buz','/menu/hibiscus-berry.webp',23000,'16oz',140,null,false,false,97,'2026-07-14T21:53:08.707+00:00'),
('soguk-icecekler','Soğuk içecek','Java Chip Frappuccino','java-chip-frappuccino','Frappuccino','Frap tozu, süt, çikolata parçaları, buz','/menu/java-chip-frappuccino.webp',25000,'16oz',420,null,false,false,98,'2026-12-10T00:51:54.916066+00:00'),
('soguk-icecekler','Soğuk içecek','Lemonade','lemonade','Mocktails','Limon suyu, buz','/menu/lemonade.webp',21000,'16oz',170,null,false,false,99,'2026-12-10T00:36:41.589+00:00'),
('soguk-icecekler','Soğuk içecek','Mocha Frappuccino','mocha-frappuccino','Frappuccino','Frap tozu, süt, mocha sosu, buz','/menu/mocha-frappuccino.webp',25000,'16oz',410,null,false,false,100,'2026-12-10T00:51:54.916066+00:00'),
('soguk-icecekler','Soğuk içecek','Nutella Frappuccino','nutella-frappuccino','Frappuccino','Frap tozu, süt, Nutella, buz','/menu/nutella-frappuccino.webp',25000,'16oz',450,null,false,false,101,'2026-07-14T21:50:35.366+00:00'),
('soguk-icecekler','Soğuk içecek','Orange Mango','orange-mango','Mocktails','Portakal suyu, mango püresi, buz','/menu/orange-mango.webp',23000,'16oz',170,null,false,true,102,'2026-09-16T13:28:13.782+00:00'),
('soguk-icecekler','Soğuk içecek','Oreo Frappuccino','oreo-frappuccino','Frappuccino','Frap tozu, süt, Oreo parçaları, buz','/menu/oreo-frappuccino.webp',25000,'16oz',440,null,false,false,103,'2026-12-10T00:51:54.916066+00:00'),
('soguk-icecekler','Soğuk içecek','Strawberry Lemonade','strawberry-lemonade','Mocktails','Limon suyu, çilek püresi, buz','/menu/strawberry-lemonade.webp',23000,'16oz',190,null,false,false,104,'2026-07-14T21:49:41.761+00:00'),
('soguk-icecekler','Soğuk içecek','Sultan Su Premium','su',null,'Sultan Uludağ doğal kaynak suyu, 0,4 L şişede sade ve ferah bir içecek seçeneği.','/menu/su.webp',3500,'Tek Boy',null,'Yok',false,false,105,'2026-12-21T13:39:04.352757+00:00'),
('soguk-icecekler','Soğuk içecek','Churchill','churchill','Mocktails','Maden suyu, taze limon suyu, tuz, buz','/menu/churchill.webp',18000,'Soğuk',null,null,false,false,106,'2026-12-10T00:51:54.916066+00:00'),
('not-just-americano','Kahve barı','Berry Americano','berry-americano','Americano','Espresso, orman meyvesi püresi, su, buz','/menu/berry-americano.webp',22000,'16oz',110,null,false,false,106,'2026-07-14T21:49:32.845+00:00'),
('not-just-americano','Kahve barı','Coconut Americano','coconut-americano','Americano','Espresso, Hindistan cevizi şurubu, buz','/menu/coconut-americano.webp',22000,'16oz',120,null,false,false,107,'2026-10-10T23:43:38.295838+00:00'),
('not-just-americano','Kahve barı','Honey Lemon Americano','honey-lemon-americano','Americano','Espresso, bal, limon suyu, buz','/menu/honey-lemon-americano.webp',22000,'16oz',130,null,false,false,108,'2026-07-14T21:53:15.558+00:00'),
('not-just-americano','Kahve barı','Lemon Americano','lemon-americano','Americano','Espresso, limon suyu, su, buz','/menu/lemon-americano.webp',22000,'16oz',90,null,false,false,109,'2026-07-14T21:53:15.436+00:00'),
('not-just-americano','Kahve barı','Orange Americano','orange-americano','Americano','Espresso, portakal suyu, su, buz','/menu/orange-americano.webp',22000,'16oz',100,null,false,false,110,'2026-07-14T21:49:35.143+00:00'),
('tatlilar','Tatlı','Magnolya','magnolya','Kaşıklık Tatlılar','Vanilyalı krema, muz ve çilek dilimleri, bisküvi kırıntıları ve çikolata katmanıyla hazırlanan hafif dokulu, kaşıklık bir tatlı.','/menu/magnolya.webp',28500,'Porsiyon',420,null,false,true,111,'2026-09-04T23:11:27.53+00:00'),
('tatlilar','Tatlı','Spoonful','spoonful','Kaşıklık Tatlılar','Yoğun çikolata ganajı, sütlü krema ve yumuşak kek katmanlarının kaşık kaşık birleştiği, çikolata sevenlere özel kremamsı bir tatlı.','/menu/spoonful.webp',28500,'Porsiyon',450,null,false,true,112,'2026-09-04T23:09:47.875+00:00'),
('tatlilar','Tatlı','Tiramisu','tiramisu','Kaşıklık Tatlılar','Kahveyle ıslatılmış yumuşak kek katmanları, hafif mascarpone kreması ve yoğun kakao dokunuşuyla hazırlanan İtalyan klasiği.','/menu/tiramisu.webp',28500,'Porsiyon',410,null,false,false,113,'2026-09-04T23:12:32.866+00:00'),
('tatlilar','Tatlı','Antep İncisi','antep-incisi','Mono Pasta','Antep fıstıklı yumuşak kubbe, çıtır kakaolu taban ve üzerinde fıstık parçaları.','/menu/antep-incisi.webp',28500,'Porsiyon',null,'Gluten, Süt, Antep fıstığı',false,false,114,'2026-12-10T00:25:49.868814+00:00'),
('tatlilar','Tatlı','Mango Cake','mango-cake','Cedric Grolet','Mango formunda, renk geçişli kaplamasıyla meyvemsi ve ferah bir mono pasta.','/menu/mango-cake.webp',30000,'Porsiyon',null,'Gluten, Süt',false,false,116,'2026-12-10T00:25:49.868814+00:00'),
('tatlilar','Tatlı','Fıstık Tanesi','fistik-tanesi','Cedric Grolet','Antep fıstığı formunda, parlak yeşil-kırmızı kaplamalı fıstıklı mono pasta.','/menu/fistik-tanesi.webp',30000,'Porsiyon',null,'Gluten, Süt, Antep fıstığı',false,false,117,'2026-12-10T00:25:49.868814+00:00'),
('tatlilar','Tatlı','Pistachio Crown','pistachio-crown','Crown','Antep fıstıklı glazür, ortasında fıstık kreması ve üzerinde fıstık tozu.','/menu/pistachio-crown.webp',28500,'Porsiyon',null,'Gluten, Süt, Antep fıstığı',false,false,118,'2026-12-10T00:25:49.868814+00:00'),
('tatlilar','Tatlı','Ruby Crown','ruby-crown','Crown','Pembe şekerli kaplama, kırmızı meyve sosu ve böğürtlenlerle hazırlanan ferah pasta.','/menu/ruby-crown.webp',28500,'Porsiyon',null,'Gluten, Süt',false,false,119,'2026-12-10T00:25:49.868814+00:00'),
('tatlilar','Tatlı','Vişneli Brownie','visneli-brownie','Brownie','Yoğun bitter çikolatalı, nemli brownie dokusunu vişnenin hafif ekşi aromasıyla dengeleyen; içi yumuşak, üstü ince kabuklu güçlü bir çikolata tatlısı. Sütlü çikolata ve beyaz Belçika çikolatası ile servis edilir.','/menu/visneli-brownie.webp',30000,'Dilim',470,null,false,true,122,'2026-12-10T00:25:49.868814+00:00'),
('tatlilar','Tatlı','Marlenka','marlenka','Marlenka','İnce ballı kek katmanları ve karamelli kremanın dengeli buluşması; kavrulmuş kuruyemiş dokunuşlarıyla tamamlanan yoğun ve yumuşak bir klasik.','/menu/marlenka.webp',28500,'Dilim',480,null,false,true,124,'2026-12-10T00:25:49.868814+00:00'),
('tatlilar','Tatlı','Antep Fıstıklı Marlenka','antep-fistikli-marlenka','Marlenka','İnce ballı kek katmanları, yumuşak krema ve bol Antep fıstığıyla hazırlanan; fıstığın aroması ve katmanlı dokusuyla öne çıkan özel bir dilim.','/menu/antep-fistikli-marlenka.webp',28500,'Dilim',520,null,false,true,125,'2026-12-10T00:25:49.868814+00:00'),
('tatlilar','Tatlı','San Sebastian Cheesecake','san-sebastian-cheesecake','Cheesecake','Yüksek ısıda pişirilerek karamelize edilmiş koyu yüzeyi, yumuşak ve yoğun kremamsı iç dokusuyla öne çıkan klasik San Sebastian cheesecake. Yoğun Belçika çikolatası ile servis edilir.','/menu/san-sebastian-cheesecake.webp',32500,'Dilim',520,null,false,true,127,'2026-12-10T00:25:49.868814+00:00'),
('sandvicler','Mutfak','Mozzarella Peynirli Focaccia','mozzarella-peynirli-focaccia',null,'Kabarık, çıtır focaccia ekmeğinde kalın mozzarella dilimleri, kuru domates ve pesto ile hazırlanır. Hafif, doyurucu ve vejetaryen bir seçenek. Yaklaşık 175 g.','/menu/mozzarella-peynirli-focaccia.webp',26000,'Porsiyon',null,'Gluten, Süt',false,false,1001,'2026-11-30T20:10:26.653181+00:00'),
('sandvicler','Mutfak','Tahıllı Kaşar Peynirli Panini','tahilli-kasar-peynirli-panini',null,'Yulaf ve tohum kaplı tahıllı ekmekte kaşar peyniri, közlenmiş kırmızı biber, patlıcan ve kabak ile sıcak servis edilir. Vejetaryen. Yaklaşık 180 g.','/menu/tahilli-kasar-peynirli-panini.webp',26000,'Porsiyon',null,'Gluten, Süt',false,false,1002,'2026-11-30T20:10:26.653181+00:00'),
('sandvicler','Mutfak','Panuozzo Teriyaki Soslu Tavuk Sandviç','panuozzo-teriyaki-soslu-tavuk-sandvic',null,'Fırınlanmış panuozzo ekmeğinde teriyaki soslu ızgara tavuk dilimleri ve bol erimiş peynir. Yaklaşık 260 g.','/menu/panuozzo-teriyaki-soslu-tavuk-sandvic.webp',26000,'Porsiyon',null,'Gluten, Süt',false,false,1003,'2026-11-30T20:10:26.653181+00:00'),
('sandvicler','Mutfak','Panuozzo Roastbeefli Cheddar Peynirli Sandviç','panuozzo-roastbeefli-cheddar-peynirli-sandvic',null,'Fırınlanmış panuozzo ekmeğinde dilimlenmiş roastbeef, cheddar peyniri ve közlenmiş kırmızı biber. Yaklaşık 230 g.','/menu/panuozzo-roastbeefli-cheddar-peynirli-sandvic.webp',26000,'Porsiyon',null,'Gluten, Süt',false,false,1004,'2026-11-30T20:10:26.653181+00:00'),
('sandvicler','Mutfak','Panuozzo Dana Jambonlu Cheddarlı Sandviç','panuozzo-dana-jambonlu-cheddarli-sandvic',null,'Fırınlanmış panuozzo ekmeğinde dana jambon, cheddar peyniri ve çıtır turşu dilimleri. Yaklaşık 215 g.','/menu/panuozzo-dana-jambonlu-cheddarli-sandvic.webp',26000,'Porsiyon',null,'Gluten, Süt',false,false,1005,'2026-11-30T20:10:26.653181+00:00'),
('atistirmaliklar','Tatlı','Karabuğdaylı Chialı Grissini','karabugdayli-chiali-grissini',null,'Karabuğday unu ve chia tohumu ile hazırlanan çıtır grissini. Kahvenin yanında ya da gün içinde atıştırmalık olarak. 80 g kavanoz.','/menu/karabugdayli-chiali-grissini.webp',16000,'Porsiyon',null,null,false,false,1101,'2026-12-09T22:50:19.627146+00:00'),
('atistirmaliklar','Tatlı','Karabuğdaylı Maydanoz Dereotlu Grissini','karabugdayli-maydanoz-dereotlu-grissini',null,'Karabuğday unu, maydanoz ve dereotu ile hazırlanan çıtır grissini. Kahvenin yanında ya da gün içinde atıştırmalık olarak. 80 g kavanoz.','/menu/karabugdayli-maydanoz-dereotlu-grissini.webp',16000,'Porsiyon',null,null,false,false,1102,'2026-12-09T22:50:19.627146+00:00'),
('atistirmaliklar','Tatlı','Karabuğdaylı Keten Tohumlu Grissini','karabugdayli-keten-tohumlu-grissini',null,'Karabuğday unu ve keten tohumu ile hazırlanan çıtır grissini. Kahvenin yanında ya da gün içinde atıştırmalık olarak. 80 g kavanoz.','/menu/karabugdayli-keten-tohumlu-grissini.webp',16000,'Porsiyon',null,null,false,false,1103,'2026-12-09T22:50:19.627146+00:00'),
('atistirmaliklar','Tatlı','Karabuğdaylı Zeytin Ezmeli Kapya Biberli Grissini','karabugdayli-zeytin-ezmeli-kapya-biberli-grissini',null,'Karabuğday unu, zeytin ezmesi ve kapya biber ile hazırlanan çıtır grissini. Kahvenin yanında ya da gün içinde atıştırmalık olarak. 80 g kavanoz.','/menu/karabugdayli-zeytin-ezmeli-kapya-biberli-grissini.webp',16000,'Porsiyon',null,null,false,false,1104,'2026-12-09T22:50:19.627146+00:00'),
('atistirmaliklar','Tatlı','Karabuğdaylı Çörek Otlu Grissini','karabugdayli-corek-otlu-grissini',null,'Karabuğday unu ve çörek otu ile hazırlanan çıtır grissini. Kahvenin yanında ya da gün içinde atıştırmalık olarak. 80 g kavanoz.','/menu/karabugdayli-corek-otlu-grissini.webp',16000,'Porsiyon',null,null,false,false,1105,'2026-12-09T22:50:19.627146+00:00'),
('atistirmaliklar','Tatlı','Karabuğdaylı Brokolili Grissini','karabugdayli-brokolili-grissini',null,'Karabuğday unu ve brokoli ile hazırlanan çıtır grissini. Kahvenin yanında ya da gün içinde atıştırmalık olarak. 80 g kavanoz.','/menu/karabugdayli-brokolili-grissini.webp',16000,'Porsiyon',null,null,false,false,1106,'2026-12-09T22:50:19.627146+00:00'),
('atistirmaliklar','Tatlı','Karabuğdaylı Haşhaşlı Grissini','karabugdayli-hashasli-grissini',null,'Karabuğday unu ve haşhaş ile hazırlanan çıtır grissini. Kahvenin yanında ya da gün içinde atıştırmalık olarak.','/menu/karabugdayli-hashasli-grissini.webp',16000,'Porsiyon',null,null,false,false,1107,'2026-12-09T22:50:19.627146+00:00'),
('atistirmaliklar','Tatlı','Karabuğdaylı Susamlı Grissini','karabugdayli-susamli-grissini',null,'Karabuğday unu ve susam ile hazırlanan çıtır grissini. Kahvenin yanında ya da gün içinde atıştırmalık olarak. 80 g kavanoz.','/menu/karabugdayli-susamli-grissini.webp',16000,'Porsiyon',null,'Susam',false,false,1108,'2026-12-09T22:50:19.627146+00:00'),
('atistirmaliklar','Tatlı','Limonlu Kurabiye','limonlu-kurabiye',null,'Limon aromalı, el yapımı kıtır kurabiyeler. Kahvenin yanına ferah bir eşlikçi.','/menu/limonlu-kurabiye.webp',16000,'Porsiyon',null,null,false,false,1109,'2026-12-09T22:50:19.627146+00:00'),
('atistirmaliklar','Tatlı','Çikolatalı Kurabiye','cikolatali-kurabiye',null,'Yoğun çikolata lezzetli, el yapımı kurabiyeler.','/menu/cikolatali-kurabiye.webp',16000,'Porsiyon',null,null,false,false,1110,'2026-12-09T22:50:19.627146+00:00'),
('atistirmaliklar','Tatlı','Çekirdekli Mini Baton Sale','cekirdekli-mini-baton-sale',null,'Bol ay çekirdeği kaplı, el yapımı tuzlu mini batonlar.','/menu/cekirdekli-mini-baton-sale.webp',16000,'Porsiyon',null,null,false,false,1111,'2026-12-09T22:50:19.627146+00:00'),
('atistirmaliklar','Tatlı','Susamlı Mini Simit','susamli-mini-simit',null,'Bol susamlı, el yapımı çıtır mini simitler.','/menu/susamli-mini-simit.webp',16000,'Porsiyon',null,'Gluten, Susam',false,false,1112,'2026-12-09T22:50:19.627146+00:00'),
('atistirmaliklar','Tatlı','Susamlı Kurabiye','susamli-kurabiye',null,'Susam kaplı, el yapımı kıtır kurabiyeler.','/menu/susamli-kurabiye.webp',16000,'Porsiyon',null,'Gluten, Susam',false,false,1113,'2026-12-09T22:56:56.379769+00:00')
) v(cat, st, name, slug, subgroup, description, image_url, price, serving, calories, allergens, is_new, is_popular, sort, upd) join public.categories c on c.slug = v.cat join public.stations s on s.name = v.st;

-- Ürün seçenekleri. Ücretsiz olanlar uygun ürünlere bağlı gelir. Ek ücretli olabilecekler (süt, shot, şurup, boy) sitede fiyatı olmadığı için KAPALI gelir;
-- yönetici fiyatlarını girip ürünlere bağladığında garson ekranında görünür.
with g as (insert into public.option_groups (name, min_select, max_select, sort, active) values ('Şeker',1,1,1,true),('Buz',0,1,2,true),('Tatlandırma',0,1,3,true),('Süt tercihi',0,1,4,false),('Ekstra shot',0,1,5,false),('Şurup',0,2,6,false),('Boy',0,1,7,false) returning id, name)
insert into public.product_options (group_id, name, sort) select g.id, v.n, v.s from g join (values ('Şeker','Sade',1),('Şeker','Az şekerli',2),('Şeker','Orta',3),('Şeker','Şekerli',4),('Buz','Az buzlu',1),('Buz','Buzsuz',2),('Tatlandırma','Şekersiz',1),('Süt tercihi','Laktozsuz süt',1),('Süt tercihi','Bitkisel süt',2),('Ekstra shot','+1 shot',1),('Şurup','Vanilya',1),('Şurup','Karamel',2),('Şurup','Fındık',3),('Boy','Küçük',1),('Boy','Orta',2),('Boy','Büyük',3)) v(g, n, s) on v.g = g.name;
insert into public.product_option_groups (product_id, group_id) select p.id, g.id from public.products p, public.option_groups g where g.name = 'Şeker' and p.slug in ('turk-kahvesi','double-turk-kahvesi');
insert into public.product_option_groups (product_id, group_id) select p.id, g.id from public.products p join public.categories c on c.id = p.category_id, public.option_groups g where g.name = 'Buz' and c.slug in ('soguk-kahveler','not-just-americano') and p.slug <> 'affogato';

-- Kampanyalar (sitedeki kampanya sayfasından)
insert into public.campaigns (name, description, type, value) values ('Cup Tatlı + Sıcak Kahve 420 TL', 'Magnolya, Spoonful veya Tiramisu cup tatlının yanında sıcak kahve 420 TL. Her gün, tüm gün geçerli.', 'combo', 42000);
insert into public.campaign_products (campaign_id, product_id, side) select c.id, p.id, 1 from public.campaigns c, public.products p where c.type = 'combo' and p.slug in ('magnolya','spoonful','tiramisu');
insert into public.campaign_categories (campaign_id, category_id, side) select c.id, k.id, 2 from public.campaigns c, public.categories k where c.type = 'combo' and k.slug = 'sicak-kahveler';
insert into public.campaigns (name, description, type, value, days, start_time, end_time, active) values ('Fırsatın Saati Belli: %15 İndirim', 'Hafta içi 10:00–15:00 arası %15. Sitede metin 10:00–15:00, saat etiketi 10:00–01:00 diyor; saati kontrol edip etkinleştirin.', 'percent', 15, '{1,2,3,4,5}', '10:00', '15:00', false);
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
-- MIEL COFFEE MANAGEMENT · 8 · Gece açılan kasanın gün sonu tarihi
create or replace function public.close_register(p_counted bigint, p_reason text default null, p_safe bigint default 0, p_z bigint default null) returns jsonb language plpgsql security definer set search_path = '' as $$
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
  update public.cash_sessions set status = 'closed',
    -- Kasa gece kapanıştan hemen sonra açılmış olabilir (02:15 gibi). Gün, son satışın iş günüdür; satış yoksa kapanış günü.
    business_day = coalesce((select max(p.business_day) from public.payments p where p.session_id = s.id), app.business_day()),
    closed_by = v_me, closed_at = now(), expected_cash = (j->>'expected_cash')::bigint, counted_cash = p_counted, difference = v_diff, difference_reason = nullif(trim(p_reason), ''),
    card_total = (j->>'card_total')::bigint, meal_total = (j->>'meal_total')::bigint, cash_sales = (j->>'cash_sales')::bigint, sales_total = (j->>'sales_total')::bigint, refund_total = (j->>'refund_total')::bigint, cancel_total = (j->>'cancel_total')::bigint,
    z_total = coalesce(p_z, (j->>'sales_total')::bigint), safe_drop = p_safe, drawer_left = p_counted - p_safe where id = s.id returning * into s;
  if p_safe > 0 then insert into public.safe_movements (session_id, amount, note, business_day, created_by) values (s.id, p_safe, 'Gün sonu', s.business_day, v_me); end if;
  perform app.log('register.close', 'cash_sessions', s.id::text, 'Kasa', null, jsonb_build_object('beklenen', s.expected_cash, 'sayılan', s.counted_cash, 'fark', s.difference, 'kilitli_kasa', p_safe), p_reason); perform app.emit('register', 'close', s.id);
  return app.session_view(app.session_json(s));
end $$;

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

-- MIEL COFFEE MANAGEMENT · 11 · Geçmiş kasalarda kilitli kasa ve ertesi güne devir
create or replace function app.session_json(s public.cash_sessions) returns jsonb language sql stable security definer set search_path = '' as $$
select jsonb_build_object('id', s.id, 'status', s.status, 'business_day', s.business_day, 'opened_at', s.opened_at, 'opened_by', app.emp_name(s.opened_by), 'opening_cash', s.opening_cash,
  'closed_at', s.closed_at, 'closed_by', app.emp_name(s.closed_by), 'counted_cash', s.counted_cash, 'safe_drop', s.safe_drop, 'drawer_left', s.drawer_left, 'difference', s.difference, 'difference_reason', s.difference_reason,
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

commit;
