import { createClient } from '@supabase/supabase-js';
const url = process.env.NEXT_PUBLIC_SUPABASE_URL ?? '';
const key = process.env.NEXT_PUBLIC_SUPABASE_KEY ?? '';
export const configured = Boolean(url && key);
export const sb = createClient(url || 'http://localhost', key || 'missing', { auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: false, storageKey: 'miel-auth' }, realtime: { params: { eventsPerSecond: 20 } } });
/** Personel e-posta kullanmaz; kullanıcı adı sistem içi bir adrese çevrilir. Bu adrese posta gönderilmez. */
export const loginEmail = (username: string) => `${username.trim().toLowerCase()}@personel.mielcoffee.com.tr`;

export class AppError extends Error { constructor(message: string, public hint?: string, public network = false) { super(message); } }
type Res = { data: unknown; error: { message: string; hint?: string; code?: string; details?: string } | null; status: number };
export function check<T>(r: Res): T {
  if (!r.error) return r.data as T;
  const { message, hint, code } = r.error;
  if (r.status === 0 || r.status >= 502 || /fetch|network|abort|timed? ?out|load failed/i.test(message)) throw new AppError('Bağlantı yok veya çok yavaş.', undefined, true);
  if (code === '42501' && /permission denied|row-level security/.test(message)) throw new AppError('Bu işlem için yetkiniz yok.', 'forbidden');
  if (code === '23505') throw new AppError('Bu ad veya numara zaten kayıtlı.');
  if (code === '23503') throw new AppError('Bu kayıt başka yerde kullanıldığı için silinemez. Pasif yapabilirsiniz.');
  if (code === '23514') throw new AppError('Girilen değerlerden biri geçersiz.');
  if (/JWT/.test(message)) throw new AppError('Oturumunuzun süresi doldu. Yeniden giriş yapın.', 'auth');
  throw new AppError(message, hint);
}
export async function rpc<T = unknown>(fn: string, args: Record<string, unknown> = {}, timeout = 12000): Promise<T> {
  return check<T>((await sb.rpc(fn, args).abortSignal(AbortSignal.timeout(timeout))) as Res);
}
/** Tablo sorgusu: yetki veya satır yoksa sessizce geçmez, hata verir. */
export async function q<T = unknown>(p: PromiseLike<unknown>): Promise<T> { return check<T>((await p) as Res); }
/** Güncelleme/silme: RLS engellerse Postgres 0 satır döndürür; bunu yetki hatasına çevirir. */
export async function mutate(p: { select: (c?: string) => PromiseLike<unknown> }): Promise<void> {
  const rows = check<unknown[]>((await p.select()) as Res);
  if (!rows || rows.length === 0) throw new AppError('Kayıt değiştirilemedi: yetkiniz yok veya kayıt bulunamadı.', 'forbidden');
}
export async function serverCall(path: string, body: unknown) {
  const { data } = await sb.auth.getSession();
  const r = await fetch(path, { method: 'POST', headers: { 'Content-Type': 'application/json', ...(data.session ? { Authorization: `Bearer ${data.session.access_token}` } : {}) }, body: JSON.stringify(body) });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new AppError(j.message ?? 'Sunucu hatası.');
  return j;
}
export async function upload(bucket: 'media' | 'documents', file: File): Promise<string> {
  let f: Blob = file, ext = file.name.split('.').pop()?.toLowerCase() ?? 'jpg';
  if (file.type.startsWith('image/')) {
    const bmp = await createImageBitmap(file); const max = bucket === 'media' ? 900 : 1800; const k = Math.min(1, max / Math.max(bmp.width, bmp.height));
    const c = document.createElement('canvas'); c.width = Math.round(bmp.width * k); c.height = Math.round(bmp.height * k); c.getContext('2d')!.drawImage(bmp, 0, 0, c.width, c.height);
    f = await new Promise<Blob>((ok, no) => c.toBlob((b) => (b ? ok(b) : no(new AppError('Görsel okunamadı.'))), 'image/webp', 0.85)); ext = f.type === 'image/webp' ? 'webp' : 'png';
  }
  const path = `${new Date().toISOString().slice(0, 7)}/${crypto.randomUUID()}.${ext}`;
  const { error } = await sb.storage.from(bucket).upload(path, f, { contentType: f.type || file.type });
  if (error) throw new AppError('Dosya yüklenemedi: ' + error.message);
  return bucket === 'media' ? sb.storage.from('media').getPublicUrl(path).data.publicUrl : path;
}
export async function openDocument(path: string) {
  const w = window.open('', '_blank'); const { data, error } = await sb.storage.from('documents').createSignedUrl(path, 300);
  if (error || !data) { w?.close(); throw new AppError('Belge açılamadı.'); }
  if (w) w.location.href = data.signedUrl; else location.href = data.signedUrl;
}
