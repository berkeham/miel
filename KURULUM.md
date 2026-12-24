# Miel Coffee Management: kurulum kılavuzu

Program bir kez internete kurulur. Kasa ve telefonlar aynı adresi açar; cihazlara ayrıca program kurulmaz.

## 1. Veritabanı (Supabase)
1. https://supabase.com adresinde hesap açın, **New project** deyin. Region: **Central EU (Frankfurt)**. Veritabanı şifresini güvenli bir yere yazın.
2. Sol menüden **SQL Editor** > yeni sorgu. `supabase/kurulum.sql` dosyasını Not Defteri ile açın, tamamını yapıştırın, **Run**. "Success" yazmalı. 23 masa, 135 ürün ve bütün ayarlar gelir. Hata olursa hiçbir şey değişmez.
3. **Authentication > Sign In / Providers** bölümünde **Allow new users to sign up** seçeneğini kapatın. (Personel hesaplarını yalnızca siz açacaksınız. Açık kalsa da yabancı biri veri göremez.)
4. **Project Settings > API Keys** sayfasını açık bırakın; Project URL, Publishable key ve Secret key 3. adımda lazım.

## 2. Kodları GitHub'a koyma
1. https://github.com hesabı açın, https://desktop.github.com programını kurup giriş yapın.
2. Zip'i bir klasöre çıkarın. GitHub Desktop > **File > Add local repository** > klasörü seçin > "create a repository" > **Create repository**.
3. **Publish repository**. **Keep this code private** işaretli kalsın.

(Site üzerinden sürükle-bırak yüklemeyin; tek seferde 100 dosya sınırı ürün görsellerini eksik bırakır.)

## 3. Yayına alma (Vercel)
1. https://vercel.com adresine GitHub ile girin. **Add New > Project** > depoyu **Import** edin.
2. **Environment Variables** bölümüne dört değeri girin:

| Ad | Değer |
|---|---|
| `NEXT_PUBLIC_SUPABASE_URL` | Project URL |
| `NEXT_PUBLIC_SUPABASE_KEY` | Publishable key (`sb_publishable_...`) |
| `SUPABASE_SECRET_KEY` | Secret key (`sb_secret_...`). Kimseyle paylaşmayın |
| `SETUP_TOKEN` | Kendi uyduracağınız en az 16 karakterlik kurulum kodu |

3. **Deploy**. Bitince **Project Settings > Functions > Region** için **Frankfurt (fra1)** seçin.
4. Kendi alan adınızı isterseniz **Settings > Domains**: örneğin `kasa.mielcoffee.com.tr`.

## 4. İlk açılış
1. Adresi açın. Kurulum kodunu girip yönetici hesabınızı oluşturun. Bu ekran bir daha açılmaz.
2. Sağ üstteki adınız > **PIN belirle**. Personelin cihazında iptal, iade ve büyük indirimleri bu PIN ile onaylarsınız.
3. **Personel > Yeni personel**: kullanıcı adı, şifre, rol. Kişinin kartında yetkileri tek tek açıp kapatabilirsiniz.
4. **Ayarlar > Ödeme yöntemleri**: çalıştığınız yemek kartı markalarını ekleyin.
5. **Stok**: gerçek miktarları "Sayım" ile girin, minimum miktarları yazın.
6. **Kasa ve Ödemeler > Kasa açılışı yap**. Kasa açılmadan ödeme alınamaz.

## 5. Cihazlar
- **Kasa bilgisayarı:** Chrome'da adresi açın, girin, adres çubuğundaki yükle simgesine basın.
- **Android:** Chrome > ⋮ > Ana ekrana ekle / Uygulamayı yükle.
- **iPhone / iPad:** Safari > Paylaş > Ana Ekrana Ekle.
- Her cihazı kullanmadan önce internet varken bir kez açıp giriş yapın; çevrimdışı çalışma bundan sonra devreye girer.

### Fiş yazıcısı (80 mm)
1. Yazıcıyı Windows'ta varsayılan yazıcı yapın, kâğıt boyutunu 80 mm seçin.
2. Yazdırma penceresinde kenar boşluğu "Yok", üstbilgi/altbilgi kapalı olsun.
3. Pencere çıkmadan yazdırmak için Chrome kısayolunun hedefinin sonuna ` --kiosk-printing` ekleyin ve Chrome'u tamamen kapatıp o kısayolla açın.
4. Her siparişte adisyon, ortak kasa yaptığınız bilgisayardan kendiliğinden çıkar. Kapatmak veya içeriğini değiştirmek için **Ayarlar > Yazıcı**.

### Ortak kasa (birkaç kişi aynı bilgisayarı kullanıyorsa)
1. **Personel** kartından herkese **PIN ver**.
2. Kasa bilgisayarında yönetici hesabıyla **Ayarlar > Ortak kasa > Bu cihazı ortak kasa yap**.
3. Artık üstteki **Hesap değiştir** ile isme dokunup PIN girilir. Ekran dokunulmazsa kendiliğinden kilitlenir; süresini aynı sayfadan seçin.

### Gün sonu
**Kasa ve Ödemeler** > Kasa kapanışı: Z raporu, kilitli kasaya konulan ve kasada duran nakdi yazın. Kapatınca WhatsApp metni hazır gelir. Aylık döküm ve Excel: **Kasa defteri** sekmesi. Kilitli kasada şu an duran parayı ilk gün aynı sekmeden **Para koy** ile girin.

## 6. Yedekleme ve geri yükleme
Supabase Pro planı günlük yedek alır ve 7 gün saklar (Dashboard > Database > Backups). Ücretsiz planda otomatik yedek yoktur. Her iki durumda da haftada bir kendi yedeğinizi alın (Node.js ve Docker Desktop gerekir):

```
npx supabase db dump --db-url "BAGLANTI_ADRESI" --data-only -s public,app,auth -f miel-yedek.sql
```
Bağlantı adresi: Supabase > Connect > Session pooler. Dosyada müşteri ve satış verisi vardır; şifreli bir yerde saklayın.

**Geri yükleme** (her zaman yeni ve boş bir projeye):
1. Yeni projede `supabase/kurulum.sql` dosyasını çalıştırın.
2. `supabase/geri-yukleme-oncesi.sql` dosyasını çalıştırın.
3. `psql "YENI_BAGLANTI" -v ON_ERROR_STOP=1 --single-transaction -f miel-yedek.sql`
4. Vercel'deki üç Supabase değerini yeni projeninkilerle değiştirip yeniden yayınlayın.

Personel hesapları ve şifreleri de geri gelir. Sonradan yüklenen ürün görselleri ve fatura fotoğrafları bu yedeğe dahil değildir; Supabase > Storage'dan ayrıca indirin.

## 7. Maliyet (Aralık 2026)
| | Ücretsiz plan | Ücretli |
|---|---|---|
| Supabase | 500 MB veritabanı, 1 GB dosya, ayda 5 GB trafik ve 2 milyon canlı mesaj; yedek yok; 1 hafta kullanılmazsa durur | Pro: 25 $/ay; 8 GB, günlük yedek |
| Vercel | Yalnızca kişisel, ticari olmayan kullanım. İşletmede kullanılamaz | Pro: 20 $/ay'dan başlar |

Gerçek kullanım için öngörülen toplam yaklaşık 45 $/ay artı vergidir. Güncel fiyatı üyelikte kontrol edin.

## 8. Bilmeniz gerekenler
- **Mali belge değildir.** Yazdırılan döküm bilgi amaçlıdır. Yazarkasa / POS'tan fiş kesmeye devam edin. ÖKC ve e-belge bağlantısı yoktur; yeri hazırdır.
- **POS cihazıyla konuşmaz.** Kart tutarını POS'a elle girersiniz.
- **İnternet kesilince** sipariş girilir ve cihazda bekler. Ödeme alınmaz: iki kasanın aynı hesabı iki kez tahsil etmesini önlemek için. Kesinti sık oluyorsa kasaya yedek mobil internet bağlayın.
- **Gün 05:00'te değişir.** Gece 00:30 satışı önceki güne yazılır. Ayarlar'dan değiştirilir.
- İlk hafta Kardo ile yan yana kullanıp gün sonu rakamlarını karşılaştırın.
