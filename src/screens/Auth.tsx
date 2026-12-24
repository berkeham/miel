'use client';
import { useState, type FormEvent, type ReactNode } from 'react';
import { loginEmail, sb, serverCall } from '@/lib/supabase';
import { boot, useStore } from '@/lib/store';
import { Btn } from '@/ui/kit';
export const Logo = ({ className }: { className?: string }) => { const l = useStore((s) => s.settings.logo_url); return <img src={l || '/miel-gold.svg'} alt="Miel Coffee" className={className} />; };
const Frame = ({ children, title, sub }: { children: ReactNode; title: string; sub: string }) => <div className="grid min-h-dvh md:grid-cols-[1.15fr_1fr]">
  <div className="relative hidden overflow-hidden md:block"><img src="/menu/latte.webp" alt="" className="absolute inset-0 h-full w-full object-cover opacity-80" /><div className="absolute inset-0 bg-gradient-to-r from-transparent to-[#101010]" /></div>
  <div className="flex flex-col justify-center px-6 py-10 sm:px-12"><div className="w-full max-w-sm"><img src="/miel-gold.svg" alt="Miel Coffee" className="mb-12 w-56" /><h1 className="text-2xl font-semibold">{title}</h1><p className="mt-1 mb-7 text-mute">{sub}</p>{children}</div></div></div>;
const F = ({ l, ...p }: { l: string } & React.InputHTMLAttributes<HTMLInputElement>) => <label className="mb-4 block"><span className="mb-1.5 block text-sm text-mute">{l}</span><input className="field !min-h-12" required {...p} /></label>;
const useSubmit = (run: (d: Record<string, string>) => Promise<void>) => { const [err, setErr] = useState(''), [busy, setBusy] = useState(false); return { err, busy, on: async (e: FormEvent<HTMLFormElement>) => { e.preventDefault(); if (busy) return; setBusy(true); setErr(''); try { await run(Object.fromEntries(new FormData(e.currentTarget)) as Record<string, string>); } catch (x) { setErr(x instanceof Error ? x.message : 'Hata'); } setBusy(false); } }; };
const signIn = async (u: string, p: string) => { const { error } = await sb.auth.signInWithPassword({ email: loginEmail(u), password: p }); if (error) throw new Error(/fetch|network/i.test(error.message) ? 'İnternet bağlantısı yok.' : error.status === 429 ? 'Çok fazla deneme yapıldı. Birkaç dakika bekleyin.' : 'Kullanıcı adı veya şifre hatalı.'); await boot(); };
const Err = ({ t }: { t: string }) => (t ? <p role="alert" className="mb-4 rounded-md bg-[#3a1d1a] px-3 py-2.5 text-[#ffb3a8]">{t}</p> : null);
export function Login() {
  const s = useSubmit((d) => signIn(d.u, d.p));
  return <Frame title="Giriş yapın" sub="Kullanıcı adınızı ve şifrenizi yöneticiniz verir."><form onSubmit={s.on}><F l="Kullanıcı adı" name="u" autoCapitalize="none" autoCorrect="off" autoComplete="username" autoFocus /><F l="Şifre" name="p" type="password" autoComplete="current-password" /><Err t={s.err} /><Btn v="primary" size="lg" type="submit" className="w-full" disabled={s.busy}>{s.busy ? 'Giriş yapılıyor…' : 'Giriş yap'}</Btn></form></Frame>;
}
export function Setup() {
  const s = useSubmit(async (d) => { if (d.password !== d.again) throw new Error('Şifreler aynı değil.'); await serverCall('/api/setup', { ...d, username: d.username.trim().toLowerCase() }); await signIn(d.username, d.password); });
  return <Frame title="İlk kurulum" sub="Yönetici hesabını oluşturun. Bu ekran yalnızca bir kez açılır."><form onSubmit={s.on}><F l="Kurulum kodu (SETUP_TOKEN)" name="token" type="password" autoComplete="off" /><F l="Ad soyad" name="name" autoComplete="name" /><F l="Kullanıcı adı" name="username" autoCapitalize="none" pattern="[A-Za-z0-9._\-]{3,30}" title="En az 3 karakter; harf, rakam, nokta, tire" autoComplete="username" /><F l="Şifre (en az 8 karakter)" name="password" type="password" minLength={8} autoComplete="new-password" /><F l="Şifre tekrar" name="again" type="password" autoComplete="new-password" /><Err t={s.err} /><Btn v="primary" size="lg" type="submit" className="w-full" disabled={s.busy}>{s.busy ? 'Oluşturuluyor…' : 'Yönetici hesabını oluştur'}</Btn></form></Frame>;
}
