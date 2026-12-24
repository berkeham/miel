import { admin, bad, email } from '@/lib/server';
/** Ortak kasada hesap değiştirme. Cihaz anahtarı + PIN doğrulanınca o kişi için tek kullanımlık oturum kodu üretilir. */
export async function POST(req: Request) {
  const b = await req.json().catch(() => null); if (!b || typeof b.token !== 'string' || b.token.length !== 64) return bad('Bu cihaz ortak kasa olarak tanımlı değil.', 403);
  const sb = admin();
  if (b.action === 'list') { const { data, error } = await sb.rpc('switch_list', { p_token: b.token }); if (error) return bad('Liste alınamadı.', 500); return data ? Response.json({ staff: data }) : bad('Bu cihaz ortak kasa olarak tanımlı değil.', 403); }
  if (typeof b.employee !== 'string' || !/^[0-9a-f-]{36}$/.test(b.employee) || typeof b.pin !== 'string' || !/^\d{6}$/.test(b.pin)) return bad('PIN 6 haneli olmalı.');
  const { data, error } = await sb.rpc('switch_verify', { p_token: b.token, p_employee: b.employee, p_pin: b.pin }); if (error) return bad('Hesap değiştirilemedi.', 500);
  if (!data.ok) return bad(data.message, data.device === false ? 403 : 401);
  const l = await sb.auth.admin.generateLink({ type: 'magiclink', email: email(data.username) }); if (l.error || !l.data.properties) return bad('Oturum açılamadı.', 500);
  return Response.json({ code: l.data.properties.hashed_token });
}
