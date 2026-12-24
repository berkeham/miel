export interface Sheet { name: string; head: string[]; rows: (string | number | null)[][]; money?: number[] }
/** money: kuruş içeren sütunların sırası; Excel'e TL olarak, sayı biçiminde yazılır. */
export async function exportExcel(file: string, sheets: Sheet[]) {
  const { default: write } = await import('write-excel-file/browser');
  const data = sheets.map((s) => ({
    sheet: s.name.slice(0, 31), stickyRowsCount: 1, columns: s.head.map((h, i) => ({ width: Math.min(46, Math.max(h.length + 3, ...s.rows.slice(0, 300).map((r) => String(r[i] ?? '').length + 2))) })),
    data: [s.head.map((h) => ({ value: h, fontWeight: 'bold' as const, backgroundColor: '#E8C98E' })), ...s.rows.map((r) => r.map((c, i) => (c == null ? null : typeof c === 'number' ? { value: s.money?.includes(i) ? c / 100 : c, type: Number, format: s.money?.includes(i) ? '#,##0.00' : '#,##0.###' } : { value: c, type: String })))],
  }));
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  await (write as any)(data).toFile(file);
}
