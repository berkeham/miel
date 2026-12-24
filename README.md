# Miel Coffee Management
Adisyon, kasa ve işletme yönetimi. Kurulum için **KURULUM.md**.

## Mimari
- **Next.js 16 + TypeScript + Tailwind 4**: tek kabuklu PWA. Sayfa geçişleri sunucuya gitmez, çevrimdışı açılır.
- **Supabase (PostgreSQL 17, Auth, Realtime, Storage)**. İş kuralları veritabanı fonksiyonlarındadır; sipariş, ödeme, kasa ve stok tablolarına istemci doğrudan yazamaz.
- Para kuruş cinsinden tam sayıdır. `paid_total <= total` veritabanı kısıtıdır.
- Mükerrer kayıt: her sipariş ve ödemenin kimliği cihazda üretilir (`order_batches.id`, `payment_transactions.id`).
- Eşzamanlılık: masa ve hesap satır kilidi; masa başına tek açık hesap benzersiz dizini.
- Canlı güncelleme: cihazlar yalnızca `change_feed` tablosunu dinler, değişen hesabı çeker. Kanal koparsa 5 sn'de bir yoklar.
- Yetki: rol yetkisi (`role_permissions`) + kişiye özel istisna (`employee_permissions`). RLS ve her fonksiyon `app.has_perm` ile denetler.

## Klasörler
`supabase/migrations` şema, fonksiyonlar, RLS, başlangıç verisi · `src/lib` veri katmanı · `src/ui` bileşenler · `src/screens` ekranlar · `tests` uçtan uca testler

## Geliştirme
```
npm install
npx supabase start        # Docker gerekir; adres ve anahtarları .env.local'e yazın (.env.example)
npm run dev
```
Test (yalnızca yerel, boş veritabanı): `npx supabase db reset`, `npm run build`, `npm start`, ayrı pencerede `npx playwright install chromium` ve `npm test`.

Şemayı değiştirirken yeni migration ekleyin; `supabase/kurulum.sql` migration dosyalarının birleşimidir.
