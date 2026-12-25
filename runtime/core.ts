import { readFileSync } from 'node:fs';

export type Mode = 'auto' | 'light' | 'engineering' | 'deep';
export type Route = { label: string; model: string; effort: 'low' | 'medium'; messages: number; chars: number; instruction: string };
export type Row = { role: 'user' | 'assistant'; text: string; provider?: string };
export type Context = { history?: Row[]; historyIncomplete?: boolean; mixed?: boolean };
const policy = JSON.parse(readFileSync(new URL('../prompt-optimizer.json', import.meta.url), 'utf8')) as {
  modes: Record<Mode, Route>; base: string; context: string; enhance: string; review: string; output: string;
  rules: { reset: string[]; readOnly: string[]; negative: string[]; decision: string[]; actions: string[][] };
};
export const { modes } = policy;
const { rules } = policy;
export function instructions(mode: Mode) {
  const task = modes[mode].instruction;
  return (mode === 'light' ? [policy.base, task, policy.output]
    : [policy.base, policy.context, policy.enhance, task, policy.review, policy.output]).join('\n');
}

// Only a simple, delimited assignment is safe to redact in place. Ambiguous or multiline secrets form a history boundary.
const key = String.raw`(?:api[_ -]?key|password|passwd|token|secret|authorization|access[_-]?key|密码|密钥|令牌)["']?[ \t]*[:=：]`;
const assignment = new RegExp(key, 'i');
const simple = new RegExp(key + String.raw`[ \t]*[a-z0-9._~+/=-]+(?=[ \t]*(?:[;；，,\n]|$))`, 'gi');
const sensitive = /(?:@s:|\$\$(?:SEC|IMG|ATT|VID|MDL)\d+\$\$|\uFFFC|private key-----|\bbearer\s+|\bsk-|ghp_|github_pat_|AKIA[A-Z0-9]{10}|xox[baprs]-|\b[a-z]+:\/\/[^\s/]+:[^\s/]+@|\beyJ[\w-]+\.[\w-]+\.[\w-]+)/i;
export function unsafe(text: string) { return sensitive.test(text) || assignment.test(text); }
const chip = /[\p{Co}\uFFFC]|(?:^|\s)@s:|\$\$(?:SEC|IMG|ATT|VID|MDL)\d+\$\$|(?:^|\s|\p{S})#\d+\b|(?:\p{S}\uFE0F?|\[[^\]\n]{1,12}\])\s+#[\w.-]+/u;
export const command = /^\s*[!$?\/]/;
export function problem(text: string) {
  if (!text.trim() || command.test(text)) return '请先输入普通文本草稿';
  if (text.length > 24000 && Array.from(text).length > 24000) return '草稿超过 24,000 字符，请分段处理';
  if (unsafe(text)) return '发现疑似凭据或私密标记，请移除后再试';
  if (chip.test(text) || /[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(text)) return '请先移除附件、折叠粘贴或控制字符';
}
export function newTopic(text: string) {
  const start = text.trimStart().toLowerCase();
  return rules.reset.some(term => start.startsWith(term));
}
const contains = (text: string, terms: string[]) => terms.some(t => text.includes(t));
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

export function selectHistory(rows: Row[], route: Route, draft: string): Context {
  if (!route.messages || newTopic(draft)) return {};
  const picked: Row[] = [];
  let incomplete = false, mixed = false;
  for (let i = rows.length - 1; i >= Math.max(0, rows.length - route.messages); --i) {
    const row = rows[i];
    const raw = row.text;
    if (!raw.trim()) continue;
    if (raw.length > 262144) { incomplete = true; break; }
    const cleaned = raw.replace(/<system-reminder\b[^>]*>[\s\S]*?<\/system-reminder>/gi, '').trim();
    const reset = row.role === 'user' && newTopic(cleaned);
    const text = cleaned.replace(simple, '[已隐去凭据]').replace(/\$\$(?:IMG|ATT|VID|MDL|SEC)\d+\$\$/g, '[已省略引用]');
    if (unsafe(text) || chip.test(text) || /<(?:system-reminder|system-notice|tool[_-]result|think(?:ing)?)\b/i.test(text)) {
      incomplete = true;
      break;
    }
    if (text !== cleaned) incomplete = true;
    if (text && text !== '[已隐去凭据]' && text !== '[已省略引用]') {
      picked.push({role:row.role, text});
      if (row.provider && row.provider !== route.model.split('/')[0]) mixed = true;
    } else if (row.role === 'user') { incomplete = true; break; }
    if (reset) break;
  }
  // Max-min allocation: reserve every turn's share, redistribute unused space to longer turns.
  let left = route.chars;
  const ranked = picked.map(item => ({item, n:points(item.text).length})).sort((a,b) => a.n-b.n);
  for (const [i, {item, n}] of ranked.entries()) {
    const limit = Math.floor(left / (ranked.length - i));
    if (n > limit) { item.text = clip(item.text, limit); incomplete = true; }
    left -= Math.min(n, limit);
  }
  return { history: picked.length ? picked.reverse() : undefined, historyIncomplete: incomplete, mixed };
}

export function status(ctx: Context) {
  return (ctx.history?.length ? `历史 ${ctx.history.length} 条` : '仅草稿') + (ctx.historyIncomplete ? ' · 有脱敏或省略' : '');
}
export function requestData(draft: string, ctx: Context) {
  return {draft, history: ctx.history, historyIncomplete: ctx.historyIncomplete || undefined};
}
export function authorization(source: string | undefined, provider: string, ctx: Context) {
  if (source === provider && !ctx.mixed) return;
  const choices = ['取消', '仅发送本次草稿'];
  if (ctx.history?.length) choices.push(`本次发送草稿和 ${ctx.history.length} 条历史`);
  return {title: `${ctx.mixed ? '混合来源' : source || '来源未知'} → ${provider} · ${status(ctx)}`, choices};
}

const units = /[+-]?\d+(?:\.\d+)?\s*(?:ms|us|µs|ns|min|s|hz|khz|mhz|ghz|kb|mb|gb|kib|mib|gib|mv|ma|v|a|mm|cm|km|m|kg|g|°c|bps|kbps|mbps)(?![a-z])|[+-]?\d+(?:\.\d+)?\s*(?:%|毫秒|微秒|分钟|小时|秒|字节|次|天|个)/gi;
const denied = /(?:不要|不允许|不必|不做|不直接|不再|不得|禁止|严禁|无需|不|别|勿|do not |don't |never |must not |without )\s*(?:再|直接|执行|进行|任何|擅自|实际|自动|手动|做|\s){0,6}$/i;
function permits(text: string, words: string[]) {
  return words.some(word => {
    for (let i = text.indexOf(word); i >= 0; i = text.indexOf(word, i + word.length)) {
      // A suffix such as 改代码 inside 不修改代码 must inherit the longer verb's negation.
      const end = i + word.length;
      if (words.some(longer => longer.length > word.length && end >= longer.length && text.endsWith(longer, end))) continue;
      if (!denied.test(text.slice(Math.max(i - 28, 0), i)) && !/^(?:建议|思路|方案|方法|风险)/.test(text.slice(i + word.length))) return true;
    }
    return false;
  });
}
export function risk(draft: string, result: string, mode: Mode, ctx: Context) {
  const a = draft.toLowerCase(), b = result.toLowerCase();
  if (draft === result) return;
  const user = ctx.history?.filter(m => m.role === 'user').map(m => m.text).join('\n').toLowerCase() || '';
  const lostReadOnly = contains(a, rules.readOnly) && !contains(b, rules.readOnly);
  const lostNegative = contains(a, rules.negative) && !contains(b, rules.negative) && !contains(b, rules.readOnly);
  if (lostReadOnly || lostNegative || (contains(user, rules.readOnly) && !contains(b, rules.readOnly))) return '只读或否定约束可能丢失';
  if (rules.actions.some(words => permits(b, words) && !permits(a, words))) return '可能新增执行操作';
  const quantities = (s: string) => (s.match(units) || []).map(v => v.replace(/\s/g, '')).sort().join('|');
  if (quantities(draft) !== quantities(result)) return '数值或单位有变化';
  const bounds = (s: string) => (s.match(/(?:[<>≤≥]=?|不少于|不超过|小于|大于|至少|至多)\s*\d+(?:\.\d+)?/g) || []).map(v => v.replace(/\s/g, '')).sort().join('|');
  if (bounds(a) !== bounds(b)) return '阈值条件有变化';
  if (/(?:否决|不采用|拒绝|不使用|排除|拒用|reject )/.test(a + '\n' + user) && !/(?:否决|不采用|拒绝|不使用|排除|拒用|reject )/.test(b)) return '请核对已否决的选项';
  if (ctx.historyIncomplete && /方案|继续|之前|上面|前文|刚才|照做|那个|这个|previous|continue/.test(a)) return '历史有缺口，请核对决定';
  if ((contains(a, ['一句话','简答','one sentence']) && result.length > draft.length + 12) ||
      (mode === 'light' && result.length > draft.length * 1.5 + 10)) return '可能过度扩写';
}

const literals = /```[\s\S]*?```|`[^`\n]+`|(?:[a-z][\w+.-]*:\/\/|[a-z]:[\\/]|(?:\.\.?\/|[\w.-]+\/))[^\s，。；！？、）\])"'`]+|(?:^|(?<=\s))[@$/][\w.-]+|\b[\w]+_[\w_]+|\b[\w.-]+\.(?:[ch]|cpp|hpp|py|js|ts|rs|ps1|md|json|yaml|yml|ioc|uvprojx)\b|0x[\da-f]+|\d+(?:\.\d+)?/gi;
export function inspect(draft: string, answer: string, mode: Mode, ctx: Context) {
  let text = answer.trim();
  if (!draft.trimStart().startsWith('```')) text = text.replace(/^```(?:text|md|markdown|prompt)?\s*\n((?:(?!```)[\s\S])*)\n```$/i, '$1').trim();
  if (problem(text) || text.length > Math.max(900, draft.length * 4)) throw new Error('结果为空、含敏感信息或格式异常');
  const counts = new Map<string, number>();
  for (const token of text.match(literals) ?? []) counts.set(token, (counts.get(token) ?? 0) + 1);
  let reason = risk(draft, text, mode, ctx);
  for (const token of draft.match(literals) ?? []) {
    const count = counts.get(token) ?? 0;
    if (count < 1 && /^\d/.test(token)) reason = '数值有变化';
    else if (count < 1) throw new Error('原始代码、路径或标识符有变化');
    counts.set(token, count - 1);
  }
  return {text, reason};
}
