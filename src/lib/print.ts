import { dateTime, num, time, tl } from './format';
import { getState } from './store';
import type { Batch, Order } from './types';
const esc = (s: unknown) => String(s ?? '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]!);
/** Gizli bir çerçevede yazdırma penceresi açar. Yazıcı yoksa aynı pencereden "PDF olarak kaydet" seçilir. */
export function printHtml(title: string, body: string, css: string) {
  const f = document.createElement('iframe'); f.style.cssText = 'position:fixed;width:0;height:0;border:0;right:0;bottom:0'; document.body.append(f);
  const d = f.contentDocument!; d.open(); d.write(`<!doctype html><html lang="tr"><meta charset="utf-8"><title>${esc(title)}</title><style>${css}</style><body>${body}</body></html>`); d.close();
  const go = () => { const old = document.title; document.title = title; f.contentWindow!.focus(); f.contentWindow!.print(); document.title = old; setTimeout(() => f.remove(), 60000); };
  const imgs = [...d.images].filter((i) => !i.complete); if (imgs.length) Promise.race([Promise.all(imgs.map((i) => new Promise((r) => { i.onload = i.onerror = r; }))), new Promise((r) => setTimeout(r, 2500))]).then(go); else setTimeout(go, 60);
}
const thermal = (w: number) => `@page{size:${w}mm auto;margin:0}*{box-sizing:border-box}body{width:${w}mm;margin:0;padding:4mm ${w > 60 ? 5 : 3}mm 8mm;font:12px/1.35 "Barlow","Arial Narrow",Arial,sans-serif;color:#000}
img{display:block;margin:0 auto 6px;max-width:70%;max-height:18mm}h1{font-size:17px;margin:0;text-align:center}p{margin:0}.c{text-align:center}.s{font-size:10.5px}hr{border:0;border-top:1px dashed #000;margin:7px 0}
table{width:100%;border-collapse:collapse}td{padding:1.5px 0;vertical-align:top}td:last-child{text-align:right;white-space:nowrap;padding-left:6px}.b{font-weight:700}.xl{font-size:17px;font-weight:700}.k{font-size:16px;font-weight:700}.opt{font-size:11px;padding-left:10px}`;
export function receiptHtml(o: Order) {
  const s = getState().settings; const items = o.batches.flatMap((b) => b.items).filter((i) => i.status !== 'cancelled');
  const m = new Map<string, { n: string; q: number; p: number; t: number; o: string }>();
  for (const i of items) { const op = i.options.map((x) => x.name).join(', '), k = `${i.product_id}|${i.price}|${op}`, e = m.get(k); if (e) { e.q += i.qty; e.t += i.total; } else m.set(k, { n: i.name, q: i.qty, p: i.price, t: i.total, o: op }); }
  const pay = new Map<string, number>(); for (const p of o.payments) { const k = p.brand ? `${p.method_name} (${p.brand})` : p.method_name; pay.set(k, (pay.get(k) ?? 0) + (p.kind === 'payment' ? p.amount : -p.amount)); }
  return `<img src="${esc(s.logo_url || '/miel-black.svg')}"><p class="c s">${esc(s.address)}</p><p class="c s">${esc(s.phone)}</p><hr>
<table><tr><td class="xl">${o.type === 'table' ? 'Masa ' + esc(o.label) : o.type === 'self' ? 'Self satış' : 'Paket servis'}</td><td>${esc(o.no)}</td></tr><tr><td>${dateTime(o.opened_at)}</td><td>${esc(o.waiter)}</td></tr></table>${o.customer ? `<p>${esc(o.customer.name)} ${esc(o.customer.phone)}</p>` : ''}${o.address ? `<p>${esc(o.address)}</p>` : ''}<hr>
<table>${[...m.values()].map((i) => `<tr><td>${i.q} x ${esc(i.n)}${i.q > 1 ? `<span class="s"> (${num(i.p)})</span>` : ''}${i.o ? `<div class="opt">${esc(i.o)}</div>` : ''}</td><td>${num(i.t)}</td></tr>`).join('')}</table><hr>
<table>${o.discount ? `<tr><td>Ara toplam</td><td>${tl(o.subtotal)}</td></tr>${o.discounts.map((d) => `<tr><td>${esc(d.label)}</td><td>−${tl(d.amount)}</td></tr>`).join('')}` : ''}<tr class="xl"><td>Toplam</td><td>${tl(o.total)}</td></tr>
${[...pay].filter(([, v]) => v).map(([k, v]) => `<tr><td>${esc(k)}</td><td>${tl(v)}</td></tr>`).join('')}${o.paid ? `<tr><td>Ödenen</td><td>${tl(o.paid)}</td></tr>` : ''}<tr class="b"><td>Kalan</td><td>${tl(o.total - o.paid - o.refunded > 0 && o.status === 'open' ? o.remaining : 0)}</td></tr></table><hr>
<p class="c">${esc(s.receipt_footer)}</p><p class="c s" style="margin-top:6px">Bu belge bilgi amaçlı hesap dökümüdür.<br>Mali değeri yoktur, fiş veya fatura yerine geçmez.</p>`;
}
export const printReceipt = (o: Order) => printHtml(`Hesap ${o.label} ${o.no}`, receiptHtml(o), thermal(getState().settings.receipt_width_mm));
export function printTicket(o: Order, b: Batch, stationId?: string) {
  const st = getState().stations; const items = b.items.filter((i) => i.status !== 'cancelled' && (!stationId || i.station_id === stationId)); if (!items.length) return;
  const by = new Map<string, typeof items>(); items.forEach((i) => { const n = st.find((x) => x.id === i.station_id)?.name ?? 'Genel'; by.set(n, [...(by.get(n) ?? []), i]); });
  printHtml(`Sipariş ${o.label}`, `<h1>${esc(o.label)}</h1><p class="c">${time(b.at)} · ${esc(b.by)}</p>${[...by].map(([n, l]) => `<hr><p class="b">${esc(n)}</p><table>${l.map((i) => `<tr><td class="k">${i.qty} x ${esc(i.name)}${i.options.length ? `<div class="opt">${esc(i.options.map((x) => x.name).join(', '))}</div>` : ''}${i.note ? `<div class="opt b">Not: ${esc(i.note)}</div>` : ''}</td><td></td></tr>`).join('')}</table>`).join('')}`, thermal(getState().settings.receipt_width_mm));
}
const printed = new Set<string>();
/** Yalnızca "bu cihaz sipariş fişi yazdırsın" işaretli cihazda çalışır. */
export function autoPrintBatch(o: Order) {
  if (!getState().settings.auto_print_kitchen || !localStorage.getItem('miel-printer')) return;
  const b = o.batches.at(-1); if (!b || printed.has(b.id) || Date.now() - Date.parse(b.at) > 60000) return; printed.add(b.id); printTicket(o, b);
}
export function printReport(title: string, sub: string, sections: { title: string; head: string[]; rows: (string | number)[][] }[]) {
  printHtml(title, `<header><img src="/miel-black.svg"><div><h1>${esc(title)}</h1><p>${esc(sub)}</p></div></header>${sections.map((s) => `<h2>${esc(s.title)}</h2><table><thead><tr>${s.head.map((h) => `<th>${esc(h)}</th>`).join('')}</tr></thead><tbody>${s.rows.map((r) => `<tr>${r.map((c) => `<td>${esc(c)}</td>`).join('')}</tr>`).join('')}</tbody></table>`).join('')}`,
    '@page{size:A4;margin:16mm}body{font:11px/1.45 Barlow,Arial,sans-serif;color:#111}header{display:flex;gap:18px;align-items:center;border-bottom:2px solid #111;padding-bottom:10px}header img{height:20px}h1{font-size:18px;margin:0}p{margin:0;color:#555}h2{font-size:13px;margin:18px 0 6px}table{width:100%;border-collapse:collapse}th{text-align:left;border-bottom:1px solid #111}td,th{padding:4px 8px 4px 0}td{border-bottom:1px solid #ddd}tr{break-inside:avoid}td:not(:first-child),th:not(:first-child){text-align:right}');
}
