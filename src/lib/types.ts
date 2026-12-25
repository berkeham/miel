export type Id = string;
export type Status = 'new' | 'preparing' | 'ready' | 'delivered' | 'cancelled';
export interface Item { id: Id; product_id: Id; name: string; qty: number; price: number; total: number; /** satırın toplam indirimi */ disc?: number; paid_qty: number; note: string | null; status: Status; station_id: Id | null; category_id: Id | null; cancel_reason: string | null; options: { id: Id | null; name: string; price: number }[] }
export interface Batch { id: Id; at: string; client_at: string | null; by: string; items: Item[] }
export interface Payment { id: Id; kind: 'payment' | 'refund'; method: string; method_name: string; brand: string | null; amount: number; at: string; by: string; refund_of: Id | null; reason: string | null; correction: boolean }
export interface Order {
  id: Id; no: string; type: 'table' | 'self' | 'delivery'; table_id: Id | null; label: string; status: 'open' | 'closed' | 'cancelled' | 'merged'; version: number;
  opened_by: Id; waiter: string; opened_at: string; last_at: string; closed_at: string | null; bill: boolean; note: string | null; address: string | null; day: string;
  customer: { id: Id; name: string; phone: string | null; address: string | null } | null;
  subtotal: number; discount: number; item_discount?: number; total: number; paid: number; refunded: number; remaining: number;
  batches: Batch[]; discounts: { id: Id; label: string; amount: number; campaign_id: Id | null; item_id?: Id | null; by: string }[]; payments: Payment[];
}
export interface Table { id: Id; group_id: Id; name: string; sort: number; active: boolean }
export interface Group { id: Id; name: string; sort: number }
export interface Category { id: Id; name: string; slug: string; sort: number; active: boolean; kind: 'normal' | 'new' | 'popular' }
export interface Product {
  id: Id; category_id: Id; station_id: Id | null; name: string; slug: string | null; subgroup: string | null; description: string | null; image_url: string | null; price: number; serving: string | null; calories: number | null; allergens: string | null;
  in_stock: boolean; active: boolean; is_new: boolean; is_popular: boolean; sort: number; source_url: string | null; source_updated_at: string | null; source_synced_at: string | null; groups: Id[]; search: string;
}
export interface OptionGroup { id: Id; name: string; min_select: number; max_select: number; sort: number; active: boolean; options: { id: Id; group_id: Id; name: string; price_delta: number; sort: number; active: boolean }[] }
export interface Station { id: Id; name: string; sort: number; active: boolean }
export interface Method { id: string; name: string; kind: 'cash' | 'card' | 'meal_card'; active: boolean; sort: number }
export interface Brand { id: Id; name: string; active: boolean; sort: number }
export interface Settings {
  name: string; logo_url: string | null; address: string | null; phone: string | null; email: string | null; hours: string | null; currency: string; timezone: string; day_start_hour: number; prices_include_tax: boolean; tax_rate: number | null;
  long_open_minutes: number; receipt_footer: string; receipt_width_mm: number; auto_print_kitchen: boolean; auto_print_receipt: boolean; notify_sound: boolean; notify_toast: boolean; accent: string; density: 'normal' | 'compact'; auto_print_mode: 'new' | 'full'; order_show_minutes: number;
}
export interface Profile { id: Id; name: string; username: string; role: string; role_name: string; is_admin: boolean; max_discount_pct: number; has_pin: boolean; on_shift: string | null; perms: string[] }
export interface Session {
  id: Id; status: 'open' | 'closed'; business_day: string; opened_at: string; opened_by: string; opening_cash: number; closed_at: string | null; closed_by: string | null; counted_cash: number | null; safe_drop?: number; drawer_left?: number | null; blind?: boolean;
  difference?: number | null; difference_reason?: string | null; expected_cash: number; cash_sales: number; card_total: number; meal_total: number; refund_total: number; cash_out: number; cash_in: number; sales_total: number; cancel_total: number;
  corrections?: { amount: number; reason: string; at: string; by: string }[];
}
export interface CartLine { key: string; product_id: Id; name: string; qty: number; price: number; options: { id: Id; name: string; price: number }[]; note: string; disc?: { k: 'percent' | 'amount'; v: number; r: string } }
export interface Pending { id: Id; table_id: Id | null; order_id: Id | null; label: string; items: CartLine[]; at: string; user: Id; by: string; error?: string }
export interface PayLine { method: string; brand?: Id | null; amount: number; tendered?: number }
