import { timingSafeEqual, createHash } from 'node:crypto';
import { admin, bad, email, validPass, validUser } from '@/lib/server';
const hash = (s: string) => createHash('sha256').update(s).digest();
/** İlk yönetici. SETUP_TOKEN bilinmeden ve sistemde yönetici varken çalışmaz. */
export async function POST(req: Request) {
  const token = process.env.SETUP_TOKEN ?? '';
  if (token.length < 16) return bad('Sunucuda SETUP_TOKEN tanımlı değil (en az 16 karakter).', 503);
  const b = await req.json().catch(() => null);
  if (!b || typeof b.token !== 'string' || !timingSafeEqual(hash(b.token.trim()), hash(token))) { await new Promise((r) => setTimeout(r, 800)); return bad('Kurulum kodu hatalı.', 403); }
  if (typeof b.name !== 'string' || b.name.trim().length < 2) return bad('Ad soyad girin.');
  if (!validUser(b.username)) return bad('Kullanıcı adı 3–30 karakter; küçük harf, rakam, nokta, tire olabilir.');
  if (!validPass(b.password)) return bad('Şifre en az 8 karakter olmalı.');
  const sb = admin(); const { data: need } = await sb.rpc('needs_setup'); if (!need) return bad('Kurulum daha önce tamamlanmış.', 409);
  const { data, error } = await sb.auth.admin.createUser({ email: email(b.username), password: b.password, email_confirm: true });
  if (error || !data.user) return bad(error?.message ?? 'Hesap açılamadı.');
  const r = await sb.rpc('bootstrap_admin', { p_user: data.user.id, p_name: b.name.trim(), p_username: b.username });
  if (r.error) { await sb.auth.admin.deleteUser(data.user.id); return bad(r.error.message, 409); }
  return Response.json({ ok: true });
}
