// Local Tern adapter. Read stdin and the bundled policy. Reserve stdout for the JSON response.
import { instructions, modes, problem, requestData, selectHistory, status, type Mode, type Row } from './core.ts';

type Input = {
  mode: Mode; draft: string; rows?: Row[]; incomplete?: boolean; withoutHistory?: boolean;
  route?: { model: string; effort: string; messages: number; chars: number };
};

function run(input: Input) {
  const { draft, mode } = input;
  const issue = problem(draft);
  if (issue) return { error: issue };
  const route = input.route ?? modes[mode];
  const provider = route.model.split('/')[0];
  const noHistory = mode === 'light' || input.withoutHistory || route.messages === 0;
  const context = noHistory ? {} : selectHistory(input.rows ?? [], route, draft);
  if (!noHistory && input.incomplete) context.historyIncomplete = true;
  return {
    model: route.model, effort: route.effort, provider, prompt: instructions(mode),
    status: status(context),
    data: requestData(draft, context),
  };
}

try {
  const input: Input = JSON.parse(await Bun.stdin.text());
  console.log(JSON.stringify(run(input)));
} catch {
  console.log(JSON.stringify({ error: '无法准备优化请求，请检查输入格式与策略' }));
}
