-- Yalnızca YENİ ve BOŞ projede, kurulum.sql'den sonra, yedeği yüklemeden hemen önce çalıştırın.
-- Kurulumun getirdiği başlangıç verilerini temizler; yerine yedekteki gerçek veriler gelir.
do $$ declare l text; begin
  if exists (select 1 from public.payments) then raise exception 'Bu projede gerçek ödeme kayıtları var. Güvenlik için durduruldu.'; end if;
  select string_agg(format('%I.%I', schemaname, tablename), ', ') into l from pg_tables where schemaname in ('public', 'app');
  execute 'truncate ' || l || ' restart identity cascade';
end $$;
