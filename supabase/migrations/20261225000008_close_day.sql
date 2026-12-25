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
