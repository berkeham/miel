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
