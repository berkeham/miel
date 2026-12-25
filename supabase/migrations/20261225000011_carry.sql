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
