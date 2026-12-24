import { admin, bad, email, validPass, validUser } from '@/lib/server';
/** Personel hesabı açma ve şifre yenileme. Çağıranın yetkisi her istekte veritabanından doğrulanır. */
export async function POST(req: Request) {
  const jwt = req.headers.get('authorization')?.replace(/^Bearer /, ''); if (!jwt) return bad('Oturum yok.', 401);
  const sb = admin(); const { data: u } = await sb.auth.getUser(jwt); if (!u.user) return bad('Oturum geçersiz.', 401);
  const { data: me } = await sb.from('employees').select('id, full_name, active, role_id, roles(is_admin)').eq('user_id', u.user.id).single();
  if (!me?.active) return bad('Yetkiniz yok.', 403);
  const isAdmin = Boolean((me.roles as unknown as { is_admin: boolean })?.is_admin);
  const { data: ok } = await sb.schema('public').rpc('staff_can_manage', { p_emp: me.id }); if (!ok) return bad('Personel yönetme yetkiniz yok.', 403);
  const b = await req.json().catch(() => null); if (!b) return bad('Geçersiz istek.');
  const log = (action: string, id: string, label: string) => sb.from('audit_logs').insert({ actor_id: me.id, actor_name: me.full_name, action, entity: 'employees', entity_id: id, label });
  if (b.action === 'create') {
    if (typeof b.full_name !== 'string' || b.full_name.trim().length < 2) return bad('Ad soyad girin.');
    if (!validUser(b.username)) return bad('Kullanıcı adı 3–30 karakter; küçük harf, rakam, nokta, tire olabilir.');
    if (!validPass(b.password)) return bad('Şifre en az 8 karakter olmalı.');
    if (!isAdmin && !['waiter', 'barista', 'kitchen'].includes(b.role_id)) return bad('Bu rolü yalnızca yönetici verebilir.', 403);
    const { data, error } = await sb.auth.admin.createUser({ email: email(b.username), password: b.password, email_confirm: true });
    if (error || !data.user) return bad(/already/.test(error?.message ?? '') ? 'Bu kullanıcı adı kullanılıyor.' : error?.message ?? 'Hesap açılamadı.');
    const r = await sb.from('employees').insert({ user_id: data.user.id, full_name: b.full_name.trim(), username: b.username, phone: b.phone || null, role_id: b.role_id, start_date: b.start_date || null, notes: b.notes || null }).select('id').single();
    if (r.error) { await sb.auth.admin.deleteUser(data.user.id); return bad('Personel kaydedilemedi: ' + r.error.message); }
    await log('employees.insert', r.data.id, b.full_name.trim()); return Response.json({ id: r.data.id });
  }
  if (b.action === 'password') {
    if (!validPass(b.password)) return bad('Şifre en az 8 karakter olmalı.');
    const { data: e } = await sb.from('employees').select('id, user_id, full_name, roles(is_admin)').eq('id', b.id).single(); if (!e?.user_id) return bad('Personel bulunamadı.');
    if ((e.roles as unknown as { is_admin: boolean }).is_admin && !isAdmin) return bad('Yönetici şifresini yalnızca yönetici değiştirebilir.', 403);
    const { error } = await sb.auth.admin.updateUserById(e.user_id, { password: b.password }); if (error) return bad(error.message);
    await sb.rpc('end_sessions', { p_user: e.user_id }); await log('employees.password_reset', e.id, e.full_name); return Response.json({ ok: true });
  }
  return bad('Geçersiz istek.');
}
