// Local Tern adapter. Read stdin and the bundled policy. Reserve stdout for the JSON response.
import { instructions, modes, problem, requestData, selectHistory, status, type Mode, type Row } from './core.ts';

type Input = {
  mode: Mode; draft: string | string[]; imageCount?: number; rows?: Row[]; incomplete?: boolean; withoutHistory?: boolean;
  route?: { model: string; effort: string; messages: number; chars: number };
};

function run(input: Input) {
  const { draft, mode, imageCount = 0 } = input;
  if (!Number.isSafeInteger(imageCount) || imageCount < 0 ||
      (Array.isArray(draft) && (!imageCount || draft.length !== imageCount + 1 || draft.some(s => typeof s !== 'string')))) {
    return { error: '图文结构不完整，已保留原稿' };
  }
  const text = Array.isArray(draft) ? draft.join('\n') : draft;
  const issue = problem(text);
  if (issue) return { error: issue };
  const route = input.route ?? modes[mode];
  const provider = route.model.split('/')[0];
  const noHistory = mode === 'light' || input.withoutHistory || route.messages === 0;
  const context = noHistory ? {} : selectHistory(input.rows ?? [], route, text);
  if (!noHistory && input.incomplete) context.historyIncomplete = true;
  return {
    model: route.model, effort: route.effort, provider, prompt: instructions(mode, imageCount, Array.isArray(draft)),
    status: status(context),
    data: requestData(draft, context, imageCount),
  };
}

try {
  const input: Input = JSON.parse(await Bun.stdin.text());
  console.log(JSON.stringify(run(input)));
} catch {
  console.log(JSON.stringify({ error: '无法准备优化请求，请检查输入格式与策略' }));
}
