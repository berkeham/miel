import webpush from 'web-push';
import { admin, bad } from '@/lib/server';
export const runtime = 'nodejs'; export const maxDuration = 30;
type Keys = { public: string | null; private: string | null; secret: string; url: string | null }; type Job = { endpoint: string; p256dh: string; auth: string; title: string; body: string; url: string; tag: string | null };
/** Bildirim anahtarları ilk kullanımda üretilir ve yalnızca veritabanında saklanır; elle ayar gerekmez. */
async function keys(sb: ReturnType<typeof admin>): Promise<Keys> {
  let { data, error } = await sb.rpc('push_keys'); if (error) throw error;
  if (!data.public) { const k = webpush.generateVAPIDKeys(); ({ data, error } = await sb.rpc('push_keys', { p_public: k.publicKey, p_private: k.privateKey })); if (error) throw error; }
  return data as Keys;
}
export async function GET() { try { return Response.json({ key: (await keys(admin())).public }); } catch { return bad('Bildirim hazır değil.', 500); } }
/** Kuyruktaki bildirimleri gönderir. Çağıran ya veritabanı zamanlayıcısıdır (gizli anahtar) ya da giriş yapmış personeldir. */
export async function POST(req: Request) {
  const sb = admin(); let k: Keys; try { k = await keys(sb); } catch { return bad('Bildirim hazır değil.', 500); }
  const jwt = req.headers.get('authorization')?.replace(/^Bearer /, ''); let origin: string | null = null;
  if (req.headers.get('x-miel-push') !== k.secret) {
    if (!jwt) return bad('Yetkiniz yok.', 401); const { data: u } = await sb.auth.getUser(jwt); if (!u.user) return bad('Yetkiniz yok.', 401);
    const { data: me } = await sb.from('employees').select('active').eq('user_id', u.user.id).single(); if (!me?.active) return bad('Yetkiniz yok.', 403); origin = new URL(req.url).origin;
  }
  const { data, error } = await sb.rpc('push_take', { p_url: origin }); if (error) return bad('Bildirim gönderilemedi.', 500);
  const details = { subject: 'https://mielcoffee.com.tr', publicKey: k.public!, privateKey: k.private! };
  const r = await Promise.allSettled((data as Job[]).map((j) => webpush.sendNotification({ endpoint: j.endpoint, keys: { p256dh: j.p256dh, auth: j.auth } }, JSON.stringify({ title: j.title, body: j.body, url: j.url, tag: j.tag }), { vapidDetails: details, TTL: 3600, urgency: 'high', timeout: 9000 })
    .catch(async (e: { statusCode?: number }) => { if (e.statusCode === 404 || e.statusCode === 410) await sb.rpc('push_drop', { p_endpoint: j.endpoint }); throw e; })));
  return Response.json({ sent: r.filter((x) => x.status === 'fulfilled').length, failed: r.filter((x) => x.status === 'rejected').length });
}
