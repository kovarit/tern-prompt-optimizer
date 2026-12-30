import { readFileSync } from 'node:fs';

export type Mode = 'auto' | 'light' | 'engineering' | 'deep';
export type Route = { label: string; model: string; effort: 'low' | 'medium'; messages: number; chars: number; instruction: string };
export type Row = { role: 'user' | 'assistant'; text: string };
export type Context = { history?: Row[]; historyIncomplete?: boolean };
const policy = JSON.parse(readFileSync(new URL('../prompt-optimizer.json', import.meta.url), 'utf8')) as {
  modes: Record<Mode, Route>; base: string; context: string; enhance: string; review: string; output: string;
  images: string; segments: string;
  rules: { reset: string[]; decision: string[] };
};
export const { modes } = policy;
const { rules } = policy;
export function instructions(mode: Mode, imageCount = 0, segmented = false) {
  const task = modes[mode].instruction;
  const parts = mode === 'light' ? [policy.base, task]
    : [policy.base, policy.context, policy.enhance, task, policy.review];
  if (imageCount) parts.push(policy.images);
  parts.push(segmented ? policy.segments : policy.output);
  return parts.join('\n');
}

const command = /^\s*[!$?\/]/;
export function problem(text: string) {
  if (!text.trim() || command.test(text)) return '请先输入普通文本草稿';
  if (text.length > 24000 && Array.from(text).length > 24000) return '草稿超过 24,000 字符，请分段处理';
  if (/[\uFFFC\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(text)) return '请使用纯文本草稿';
}
const refersBack = /这个|那个|这些|上述|上面|前文|前面|刚才|刚刚|之前|继续|上次|按.{0,12}方案|第[一二三四五六七八九十\d]+[种个项]|照做|此方案|该方案|\b(?:previous|continue|above|that|this)\b/i;
export function newTopic(text: string) {
  const start = text.trimStart().toLowerCase();
  if (rules.reset.some(term => start.startsWith(term))) return true;
  return /[。！？!?；;\n]\s*(?:换个话题|新话题|不考虑前文|忽略前文|不结合上下文|new topic\b)/i.test(start);
}
const points = (text: string) => /[\uD800-\uDBFF]/.test(text) ? Array.from(text) : text;
function clip(text: string, limit: number) {
  const chars = points(text);
  if (chars.length <= limit) return text;
  const part = (start: number, end: number) => typeof chars === 'string' ? chars.slice(start, end) : chars.slice(start, end).join('');
  // Keep short windows around decision words, including restrictions buried between long log fragments.
  const spans: [number, number][] = [];
  const width = Math.floor(limit / 6);
  const lower = text.toLowerCase();
  const anchors = new Set<number>();
  for (const term of rules.decision) {
    const at = lower.lastIndexOf(term);
    if (at >= 0) anchors.add(at);
  }
  for (const at of [...anchors].sort((a, b) => b - a)) {
    const pos = typeof chars === 'string' ? at : Array.from(text.slice(0, at)).length;
    if (pos < width || pos >= chars.length - width || spans.some(([a,b]) => a <= pos && pos < b)) continue;
    spans.push([pos - Math.floor(width / 3), pos + Math.floor(width * 2 / 3)]);
    if (spans.length === 3) break;
  }
  const edge = Math.floor((limit - 4 - spans.length * width) / 2);
  spans.push([0, edge], [chars.length - edge, chars.length]);
  let result = '', end = 0;
  for (const [a,b] of spans.sort((x,y) => x[0] - y[0])) {
    if (a > end) result += '…';
    if (b > end) result += part(Math.max(a, end), b);
    end = Math.max(end, b);
  }
  return result;
}

export function selectHistory(rows: Row[], route: Pick<Route, 'messages' | 'chars'>, draft: string): Context {
  if (!route.messages || newTopic(draft)) return {};
  // A self-contained definition question needs no previous conversation.
  if (!refersBack.test(draft) && /^(?:[\w.+#-]+\s*是什么|什么是\s*[\w.+#-]+|what is [\w.+#-]+)[?？。！\s]*(?:一句话(?:回答)?[。！]?)?$/i.test(draft.trim())) return {};
  const picked: Row[] = [];
  let incomplete = rows.length > route.messages;
  for (let i = rows.length - 1; i >= Math.max(0, rows.length - route.messages); --i) {
    const row = rows[i];
    const raw = row.text;
    if (!raw.trim()) continue;
    if (raw.length > 262144) { incomplete = true; break; }
    // Keep ordinary messages intact, including assignments, headers and log lines.
    const text = raw.replace(/<system-reminder\b[^>]*>[\s\S]*?<\/system-reminder>/gi, '').trim();
    if (!text) continue;
    if (/<(?:system-reminder|system-notice|tool[_-]result|think(?:ing)?)\b/i.test(text)) {
      incomplete = true;
      continue;
    }
    picked.push({role:row.role, text});
    if (row.role === 'user' && newTopic(text)) break;
  }
  // Max-min allocation: reserve every turn's share, redistribute unused space to longer turns.
  let left = route.chars;
  const ranked = picked.map(item => ({item, n:points(item.text).length})).sort((a,b) => a.n-b.n);
  for (const [i, {item, n}] of ranked.entries()) {
    const limit = Math.floor(left / (ranked.length - i));
    if (n > limit) { item.text = clip(item.text, limit); incomplete = true; }
    left -= Math.min(n, limit);
  }
  return { history: picked.length ? picked.reverse() : undefined, historyIncomplete: incomplete };
}

export function status(ctx: Context) {
  return (ctx.history?.length ? `历史 ${ctx.history.length} 条` : '仅草稿') + (ctx.historyIncomplete ? ' · 部分省略' : '');
}
export function requestData(draft: string | string[], ctx: Context, imageCount = 0) {
  return {draft, imageCount: imageCount || undefined, history: ctx.history, historyIncomplete: ctx.historyIncomplete || undefined};
}
