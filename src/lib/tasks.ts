'use client';
import { AppError, rpc, sb, serverCall } from './supabase';
import { getState, loadTasks } from './store';
import { uuid } from './format';
export interface MyTask { id: string; text: string; kind: 'done' | 'text' | 'photo'; by: string; due: number; redo_note: string | null; need_claim: boolean }
/** Bildirimi hemen gönder; veritabanı da ayrıca dener, aynı bildirim iki kez gitmez. */
export const pushNow = () => { serverCall('/api/push', {}).catch(() => {}); };
export const claimTask = (id: string) => rpc('task_claim', { p_id: id }).finally(loadTasks);
export const declineTask = async (id: string, why: string) => { await rpc('task_decline', { p_id: id, p_reason: why }); pushNow(); await loadTasks(); };
export async function answerTask(t: MyTask, answer: string, photo: Blob | null) {
  let path: string | null = null;
  if (t.kind === 'photo') { if (!photo) throw new AppError('Fotoğraf çekmeniz gerekiyor.'); path = `${getState().profile!.id}/${uuid()}.jpg`; const { error } = await sb.storage.from('tasks').upload(path, photo, { contentType: 'image/jpeg' }); if (error) throw new AppError('Fotoğraf gönderilemedi. İnternetinizi kontrol edip yeniden deneyin.'); }
  await rpc('task_answer', { p_id: t.id, p_answer: answer || null, p_photo: path }); pushNow(); await loadTasks();
}
export async function shrink(file: File): Promise<Blob> {
  const b = await createImageBitmap(file, { imageOrientation: 'from-image' }).catch(() => { throw new AppError('Fotoğraf okunamadı. Yeniden çekin.'); }); const k = Math.min(1, 1400 / Math.max(b.width, b.height)), c = document.createElement('canvas');
  c.width = Math.round(b.width * k); c.height = Math.round(b.height * k); c.getContext('2d')!.drawImage(b, 0, 0, c.width, c.height); b.close();
  return new Promise((ok, no) => c.toBlob((x) => (x ? ok(x) : no(new AppError('Fotoğraf okunamadı. Yeniden çekin.'))), 'image/jpeg', 0.78));
}
