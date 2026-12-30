import { expect, test } from 'bun:test';

const route = {model:'other/example', effort:'high', messages:1, chars:1000};
const rows = [{role:'user',text:'旧话题'}, {role:'user',text:'只评审；token=EXAMPLE_ONLY'}];
function prepare(extra: Record<string, unknown> = {}) {
  const request = {mode:'auto', route, draft:'继续评审', rows, ...extra};
  const result = Bun.spawnSync([process.execPath, '--no-install', '--no-env-file', `${import.meta.dir}/bridge.ts`], {
    stdin: Buffer.from(JSON.stringify(request)), stdout:'pipe', stderr:'pipe',
  });
  expect(result.exitCode).toBe(0);
  return JSON.parse(result.stdout.toString());
}

test('切换模型仍按预算保留原始草稿和历史字段', () => {
  for (const model of ['openai-codex/example','other/example']) {
    const draft = '分析 token=0 和 token=1 的差异，先只评审';
    const plan = prepare({draft,route:{...route,model}});
    expect(plan.provider).toBe(model.split('/')[0]);
    expect(plan.data).toEqual({draft,history:[rows[1]],historyIncomplete:true});
  }
  expect(prepare({rows:[]}).data).toEqual({draft:'继续评审'});
});

test('关闭历史、单次仅草稿与润色只发送草稿', () => {
  for (const extra of [{withoutHistory:true},{mode:'light'},{route:{...route,messages:0,chars:0}}]) {
    const plan = prepare({...extra, incomplete:true});
    expect(plan.data).toEqual({draft:'继续评审'});
  }
});

test('单图和多图只发送文字与数量，轻量润色不带历史或本地附件标识', () => {
  const draft = '只解释图二的报错';
  const local = {images:[{id:'private', path:'private.png', blob:'test-blob'}]};
  for (const imageCount of [1, 2]) {
    const plan = prepare({mode:'light', draft, imageCount, ...local});
    expect(plan.data).toEqual({draft, imageCount});
  }
});

test('图文交错保留空段和顺序；换题仍切断历史', () => {
  const draft = ['', '换个话题：只看这张图', '𠀀 对比第二张'];
  expect(prepare({draft, imageCount:2}).data).toEqual({draft, imageCount:2});
  const follow = ['方案甲', '按图一继续评审'];
  expect(prepare({draft:follow, imageCount:1}).data).toEqual({
    draft:follow, imageCount:1, history:[rows[1]], historyIncomplete:true,
  });
});

test('纯图、命令、未知占位符和不完整的分段不能生成优化请求', () => {
  for (const draft of [['', '  '], ['', '/run'], ['检查', '\uFFFC'], ['缺段'], ['文本', {path:'private.png'}]]) {
    const plan = prepare({draft, imageCount:1});
    expect(plan.error).toBeTruthy();
    expect(plan.data).toBeUndefined();
  }
});

test('动态字符预算约束长历史且保留中段决定', () => {
  const plan = prepare({rows:[{role:'user',text:'A'.repeat(2000)+'确认乙，不改代码'+'B'.repeat(2000)}]});
  expect(plan.data.history[0].text.length).toBeLessThanOrEqual(1000);
  expect(plan.data.history[0].text).toContain('确认乙');
  expect(plan.data.historyIncomplete).toBe(true);
});
