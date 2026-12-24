'use client';
import { useState } from 'react';
import { Copy, Download, Send } from 'lucide-react';
import { rpc } from '@/lib/supabase';
import { fail, toast, useCan } from '@/lib/store';
import { day, dayLong, tl, uuid } from '@/lib/format';
import { exportExcel } from '@/lib/excel';
import { Btn, cx, DataTable, ErrorNote, Figures, form, Loading, Modal, saved, sheet, useQuery, type Col } from '@/ui/kit';
import { useRange } from '@/ui/Range';
export interface CloseRow { id: string; day: string; closed_by: string; z_total: number; system_total: number; card: number; meal: number; cash: number; opening: number; drawer: number; safe: number; difference: number; reason: string | null; spent: number; expenses: { name: string; amount: number; how: string | null }[] }
interface Book { days: CloseRow[]; drawer: number; safe_balance: number | null; safe: { id: string; day: string; amount: number; note: string; by: string }[] | null; expenses: { day: string; name: string; category: string; method: string; register: boolean; amount: number }[] | null }
/** WhatsApp grubuna atılan gün sonu şablonu */
export const closeText = (c: CloseRow) => `*Tarih:* ${c.day.split('-').reverse().join('.')}

*Z Raporu Ciro:* ${tl(c.z_total)}
*POS (Kart):* ${tl(c.card)}
*Yemek Kartı:* ${tl(c.meal)}

*Kasada Duran Fiziki Nakit:* ${tl(c.drawer)}
*Kilitli Kasaya Konulan Nakit:* ${tl(c.safe)}
*Kasadan Harcanmış Nakit:* ${tl(c.spent)}

*Giderler:*${c.expenses.length ? '\n' + c.expenses.map((e) => `${e.name}: ${tl(e.amount)}${e.how ? ` (${e.how})` : ''}`).join('\n') : ' Yok'}`;
export function CloseReport({ id, onClose }: { id: string; onClose: () => void }) {
  const { data, error, reload } = useQuery(() => rpc<CloseRow>('close_report', { p_session: id }), [id]); const text = data ? closeText(data) : '';
  const copy = async () => { try { await navigator.clipboard.writeText(text); toast('Kopyalandı. WhatsApp grubuna yapıştırın.'); } catch { fail(new Error('Kopyalanamadı. Metni elle seçip kopyalayın.')); } };
  return <Modal title={data ? `${dayLong(data.day)} gün sonu` : 'Gün sonu'} onClose={onClose} foot={data && <><Btn onClick={copy}><Copy size={17} />Kopyala</Btn><Btn v="primary" onClick={() => { window.open(`https://wa.me/?text=${encodeURIComponent(text)}`, '_blank', 'noopener'); }}><Send size={17} />WhatsApp’a gönder</Btn></>}>
    <ErrorNote error={error} retry={reload} />{!data ? !error && <Loading /> : <><pre data-testid="close-text" className="rounded-md bg-card p-4 font-sans leading-relaxed whitespace-pre-wrap select-text">{text}</pre>{data.difference !== 0 && <p className="mt-3 rounded-md bg-[#3a1d1a] px-4 py-3 text-[#ffb3a8]">Kasa farkı <span className="num">{tl(data.difference)}</span>{data.reason && `: ${data.reason}`}. Şablonunuzda yer almadığı için metne eklenmedi.</p>}{data.z_total !== data.system_total && <p className="mt-3 text-mute">Programdaki tahsilat {tl(data.system_total)}. Z raporuyla fark {tl(data.z_total - data.system_total)}.</p>}</>}</Modal>;
}
export function CashBook() {
  const [r, pick] = useRange('month'); const { data: b, error, reload } = useQuery(() => rpc<Book>('cash_book', { p_from: r.from, p_to: r.to }), [r.from, r.to], ['register', 'order', 'finance']); const [v, setV] = useState<string | null>(null); const fin = useCan('finance.manage'); const sum = (k: 'z_total' | 'card' | 'meal' | 'cash' | 'safe' | 'spent' | 'difference') => (b?.days ?? []).reduce((a, d) => a + d[k], 0);
  const move = (out: boolean) => { const id = uuid(); return form({ title: out ? 'Kilitli kasadan çıkış' : 'Kilitli kasaya giriş', submit: 'Kaydet', intro: <p className="text-mute">{out ? 'Bankaya yatırılan, patrona teslim edilen veya ödemede kullanılan para.' : 'Gün sonu dışında eklenen para. Kasadaki ilk parayı da buradan girin.'}</p>, fields: [{ key: 'a', label: 'Tutar', type: 'money', required: true, auto: true }, { key: 'n', label: 'Açıklama', required: true }], run: async (x) => { await rpc('safe_move', { p_id: id, p_amount: out ? -x.a : x.a, p_note: x.n }); await reload(); saved(); } }); };
  const M = (h: string, k: 'z_total' | 'card' | 'meal' | 'cash' | 'drawer' | 'safe' | 'spent' | 'difference', hide = false): Col<CloseRow> => ({ h, get: (d) => <span className={k === 'difference' && d[k] ? 'text-bad' : ''}>{tl(d[k])}</span>, val: (d) => d[k], money: true, hide });
  const list = (d: CloseRow) => d.expenses.map((e) => `${e.name} ${tl(e.amount)}`).join(', '); const cols: Col<CloseRow>[] = [{ h: 'Tarih', get: (d) => day(d.day), val: (d) => d.day.split('-').reverse().join('.') }, M('Z raporu', 'z_total'), M('Kart', 'card', true), M('Yemek kartı', 'meal', true), M('Nakit satış', 'cash', true), M('Kasada duran', 'drawer', true), M('Kilitli kasaya', 'safe'), M('Harcanan', 'spent', true), M('Fark', 'difference'), { h: 'Giderler', get: (d) => <span className="line-clamp-2 min-w-40 text-sm text-mute">{list(d)}</span>, val: list, hide: true }];
  const excel = () => { const d = b!; return exportExcel(`Miel kasa defteri ${r.from} ${r.to}.xlsx`, [sheet('Kasa defteri', cols, [...d.days, { id: 't', day: 'TOPLAM', closed_by: '', z_total: sum('z_total'), system_total: 0, card: sum('card'), meal: sum('meal'), cash: sum('cash'), opening: 0, drawer: d.days.at(-1)?.drawer ?? 0, safe: sum('safe'), spent: sum('spent'), difference: sum('difference'), reason: null, expenses: [] }]), { name: 'Anlık durum', head: ['Kalem', 'Tutar (TL)'], rows: [['Çekmecedeki nakit', d.drawer], ...(d.safe_balance != null ? [['Kilitli kasa', d.safe_balance], ['Toplam nakit', d.drawer + d.safe_balance]] as [string, number][] : [])], money: [1] }, ...(d.expenses ? [{ name: 'Giderler', head: ['Tarih', 'Gider', 'Kategori', 'Yöntem', 'Kasadan', 'Tutar'], rows: d.expenses.map((e) => [e.day.split('-').reverse().join('.'), e.name, e.category, e.method, e.register ? 'Evet' : 'Hayır', e.amount]), money: [5] }] : []), ...(d.safe ? [{ name: 'Kilitli kasa', head: ['Tarih', 'Açıklama', 'Personel', 'Tutar'], rows: d.safe.map((m) => [m.day.split('-').reverse().join('.'), m.note, m.by, m.amount]), money: [3] }] : [])]); };
  return <><div className="mb-4 flex flex-wrap items-center gap-2">{pick}<span className="flex-1" /><Btn disabled={!b} onClick={excel}><Download size={17} />Excel</Btn></div><ErrorNote error={error} retry={reload} />{!b ? !error && <Loading /> : <>
    <Figures items={[{ l: 'Z raporu toplamı', v: tl(sum('z_total')), c: 'text-gold2' }, { l: 'Kart', v: tl(sum('card')) }, { l: 'Yemek kartı', v: tl(sum('meal')) }, { l: 'Kasadan harcanan', v: tl(sum('spent')) }, { l: 'Çekmecede şu an', v: tl(b.drawer) }, ...(b.safe_balance != null ? [{ l: 'Kilitli kasada şu an', v: tl(b.safe_balance) }, { l: 'Toplam nakit', v: tl(b.drawer + b.safe_balance), c: 'text-ok' }] : [])]} />
    <DataTable rows={b.days} empty="Bu tarihlerde kapanan kasa yok." onRow={(d) => setV(d.id)} cols={cols} />
    {b.safe && <section className="mt-7"><div className="mb-2 flex flex-wrap items-center gap-2"><h2 className="flex-1 font-medium">Kilitli kasa hareketleri</h2>{fin && <><Btn size="sm" onClick={() => { move(false); }}>Para koy</Btn><Btn size="sm" onClick={() => { move(true); }}>Para al</Btn></>}</div><DataTable rows={[...b.safe].reverse()} empty="Bu tarihlerde hareket yok." cols={[{ h: 'Tarih', get: (m) => day(m.day) }, { h: 'Açıklama', get: (m) => m.note }, { h: 'Personel', get: (m) => m.by, hide: true }, { h: 'Tutar', get: (m) => <span className={cx(m.amount < 0 && 'text-bad')}>{tl(m.amount)}</span>, money: true }]} /></section>}</>}
    {v && <CloseReport id={v} onClose={() => setV(null)} />}</>;
}
