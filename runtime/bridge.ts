// Local Tern adapter. Read only stdin and the fixed user policy. Never log drafts or tool output.
import { authorization, inspect, instructions, modes, problem, requestData, selectHistory, status, type Context, type Mode, type Row } from './core.ts';

type Input = { mode: Mode; draft: string } & (
  | { op: 'prepare'; source?: string; rows?: Row[]; incomplete?: boolean }
  | { op: 'inspect'; context: Context; answer: string }
);

function run(input: Input) {
  const { draft, mode } = input;
  if (input.op === 'inspect') return inspect(draft, input.answer, mode, input.context);
  const issue = problem(draft);
  if (issue) return { error: issue };
  const route = modes[mode];
  const provider = route.model.split('/')[0];
  const context = selectHistory(input.rows ?? [], route, draft);
  if (input.incomplete) context.historyIncomplete = true;
  return {
    model: route.model, effort: route.effort, provider, prompt: instructions(mode),
    consent: authorization(input.source, provider, context), status: status(context),
    data: requestData(draft, context),
  };
}

try {
  const input: Input = JSON.parse(await Bun.stdin.text());
  console.log(JSON.stringify(run(input)));
} catch {
  console.log(JSON.stringify({ error: '本地检查未通过，原始代码或格式可能有变化' }));
}
