import 'server-only';
import { createClient } from '@supabase/supabase-js';
export const admin = () => {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL, key = process.env.SUPABASE_SECRET_KEY;
  if (!url || !key) throw new Error('SUPABASE_SECRET_KEY tanımlı değil.');
  return createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
};
export const email = (u: string) => `${u}@personel.mielcoffee.com.tr`;
export const bad = (message: string, status = 400) => Response.json({ message }, { status });
export const validUser = (u: unknown): u is string => typeof u === 'string' && /^[a-z0-9._-]{3,30}$/.test(u);
export const validPass = (p: unknown): p is string => typeof p === 'string' && p.length >= 8 && p.length <= 72;
