/** Para: her yerde kuruş (tam sayı). Ondalık yalnızca ekrana yazarken oluşur. */
const nf0 = new Intl.NumberFormat('tr-TR', { maximumFractionDigits: 0 });
const nf2 = new Intl.NumberFormat('tr-TR', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
export const num = (k: number) => (k % 100 === 0 ? nf0.format(k / 100) : nf2.format(k / 100));
export const tl = (k: number | null | undefined) => (k == null ? '–' : `${num(k)} TL`);
export const plain = (k: number) => (k / 100).toFixed(k % 100 === 0 ? 0 : 2).replace('.', ',');
/** "1.250,50" · "1250.5" · "1250" → kuruş. Geçersizse null. */
export function parseTL(s: string): number | null {
  let t = s.replace(/\s|TL|₺/gi, '');
  if (!t) return null;
  if (t.includes(',')) t = t.replace(/\./g, '').replace(',', '.');
  else if (/^-?\d{1,3}(\.\d{3})+$/.test(t)) t = t.replace(/\./g, '');
  if (!/^-?\d*(\.\d{0,2})?$/.test(t) || !/\d/.test(t)) return null;
  const neg = t.startsWith('-'); const [a, b = ''] = t.replace('-', '').split('.');
  const v = Number(a || 0) * 100 + Number(b.padEnd(2, '0'));
  return neg ? -v : v;
}
export const parseNum = (s: string) => { const v = Number(String(s).trim().replace(',', '.')); return s === '' || Number.isNaN(v) ? null : v; };
const TZ = 'Europe/Istanbul';
const tf = new Intl.DateTimeFormat('tr-TR', { hour: '2-digit', minute: '2-digit', timeZone: TZ });
const df = new Intl.DateTimeFormat('tr-TR', { day: '2-digit', month: 'short', timeZone: TZ });
const dl = new Intl.DateTimeFormat('tr-TR', { day: 'numeric', month: 'long', year: 'numeric', timeZone: TZ });
export const time = (s?: string | null) => (s ? tf.format(new Date(s)) : '–');
export const day = (s?: string | null) => (s ? df.format(new Date(s.length === 10 ? s + 'T12:00:00+03:00' : s)) : '–');
export const dayLong = (s?: string | null) => (s ? dl.format(new Date(s.length === 10 ? s + 'T12:00:00+03:00' : s)) : '–');
export const dateTime = (s?: string | null) => (s ? `${day(s)} ${time(s)}` : '–');
export const isoDay = (d: Date) => new Intl.DateTimeFormat('en-CA', { timeZone: TZ }).format(d);
/** İşletme günü: gece kapanıştan sonraki satışlar önceki güne yazılır. */
export const today = (startHour = 5) => isoDay(new Date(Date.now() - startHour * 3600e3));
export const addDays = (iso: string, n: number) => { const d = new Date(iso + 'T12:00:00Z'); d.setUTCDate(d.getUTCDate() + n); return d.toISOString().slice(0, 10); };
export const minutesSince = (s: string, now = Date.now()) => Math.max(0, Math.floor((now - Date.parse(s)) / 60000));
export const dur = (m: number) => (m < 60 ? `${m} dk` : `${Math.floor(m / 60)} sa ${m % 60} dk`);
export const qty = (n: number | string) => new Intl.NumberFormat('tr-TR', { maximumFractionDigits: 3 }).format(Number(n));
/** Türkçe karakter duyarsız arama metni */
export const fold = (s: string) => s.toLocaleLowerCase('tr-TR').replace(/ı/g, 'i').normalize('NFD').replace(/[\u0300-\u036f]/g, '');
export const uuid = () => crypto.randomUUID();
export const slugify = (s: string) => fold(s).replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');
