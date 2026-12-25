import { test, expect } from 'bun:test';
import { authorization, inspect, modes, problem, requestData, selectHistory, status, type Row } from './core.ts';
const user = (text:string):Row => ({role:'user', text});
const assistant = (text:string):Row => ({role:'assistant', text});
const definition = assistant('方案甲为轮询，乙为环形缓冲区。');
const topic = '那就按确定的方案继续评审吧';

test('跨来源每次确认；空历史、仅草稿也是外发', () => {
  for (const source of [undefined, 'local']) {
    const consent = authorization(source, 'openai-codex', {});
    expect(consent?.choices).toEqual(['取消','仅发送本次草稿']);
    expect(consent?.title).toContain('openai-codex');
    expect(authorization(source, 'openai-codex', {history:[definition]})?.choices[2]).toContain('1 条');
  }
  const mixed = selectHistory([{...definition, provider:'other'}],modes.auto,topic);
  expect(authorization('openai-codex','openai-codex',mixed)?.title).toContain('混合来源');
  expect(authorization('openai-codex','openai-codex',{})).toBeUndefined();
  expect(JSON.parse(JSON.stringify(requestData(topic,{})))).toEqual({draft:topic});
});

test('草稿阻断秘密；普通技术讨论不误拦', () => {
  for (const value of ['token=EXAMPLE', 'api_key: sample', 'Password = sample', 'Authorization: Bearer SAMPLE', '密码：样例', '密钥=示例', 'https://user:example@localhost', '-----BEGIN PRIVATE KEY-----']) expect(problem(value)).toBeTruthy();
  expect(problem('请分析 token 计数和 task-switch 延迟')).toBeUndefined();
  expect(problem('𠀀'.repeat(24000))).toBeUndefined();
  expect(problem('字'.repeat(24001))).toBeTruthy();
});

test('脱敏不丢否决；无法安全分离时不退回更早的建议', () => {
  const ctx = selectHistory([definition,user('否决甲，确认乙，先不改代码；token=TEST_VALUE；保持接口')],modes.auto,topic);
  const payload = JSON.stringify(requestData(topic,ctx));
  expect(payload).not.toContain('TEST_VALUE');
  expect(payload).toContain('否决甲，确认乙，先不改代码');
  expect(payload).toContain('保持接口');
  expect(ctx.historyIncomplete).toBe(true);
  const gap = selectHistory([definition,user('Authorization: Bearer SAMPLE'),user('保持只读')],modes.auto,topic);
  expect(gap.history).toEqual([user('保持只读')]);
  expect(status(gap)).toContain('省略');
  expect(inspect(topic,'按甲方案修改代码','auto',gap).reason).toBeTruthy();
});

test('换题、润色和空历史仅使用草稿', () => {
  for (const draft of ['新话题：I2C','  不结合上下文', 'Switch topics: parsing']) expect(selectHistory([definition],modes.auto,draft).history).toBeUndefined();
  expect(selectHistory([definition,user('另一个问题：只调查采样')],modes.auto,topic).history).toEqual([user('另一个问题：只调查采样')]);
  expect(selectHistory([definition],modes.light,topic).history).toBeUndefined();
  expect(status(selectHistory([],modes.deep,topic))).toBe('仅草稿');
});

for (const route of [modes.auto,modes.engineering,modes.deep]) {
  test(route.label + '：长日志中保留方案定义、否决和 Unicode 中段限制', () => {
    const line = '读𠀀'.repeat(7000);
    const ctx = selectHistory([definition,user(line+'否决甲，选乙'+line),user(line+'不可改动现有 ISR 接口'+line)],route,topic);
    expect(ctx.history?.[0]).toEqual(definition);
    expect(ctx.history?.[1].text).toContain('否决甲，选乙');
    expect(ctx.history?.[2].text).toContain('不可改动现有 ISR 接口');
    const combined = ctx.history!.map(m=>m.text).join('');
    expect([...combined].length).toBeLessThanOrEqual(route.chars);
    expect(combined).not.toMatch(/[\uD800-\uDFFF]/u);
    const many = Array.from({length:25},(_,i)=>user('消息'+i));
    expect(selectHistory(many,route,topic).history).toEqual(many.slice(-route.messages));
  });
}

test('权限升级、否决反转、单位和阈值变化不自动回填', () => {
  for (const [before,after] of [
    ['只评审 `uart.c` 第 42 行，不改代码','修改 `uart.c` 第 42 行并提交'],['只评审，不改代码','评审并改代码'],
    ['不要运行测试','运行测试'],['否决甲方案','采用甲方案'],['耗时 150 ms','耗时 150 s'],['耗时 150 ms','耗时 160 ms'],
    ['限制 < 10 ms','限制 > 10 ms'],['看看方案','直接部署'],['review only','edit code and commit'],
  ]) expect(inspect(before,after,'auto',{}).reason).toBeTruthy();
  expect(inspect('只看不改，150 ms','只分析，不修改代码，150 ms','auto',{}).reason).toBeUndefined();
  expect(inspect('I2C 是什么？一句话回答。','I2C 是什么？一句话回答。','auto',{}).reason).toBeUndefined();
  expect(inspect('看看','请完成下列事项。'.repeat(8),'light',{}).reason).toBeTruthy();
  expect(()=>inspect('检查 `uart.c`','检查代码','auto',{})).toThrow();
  expect(()=>inspect('请检查','密码=样例','auto',{})).toThrow();
});
