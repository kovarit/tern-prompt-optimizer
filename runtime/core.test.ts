import { test, expect } from 'bun:test';
import { modes, problem, requestData, selectHistory, status, type Row } from './core.ts';
const user = (text:string):Row => ({role:'user', text});
const assistant = (text:string):Row => ({role:'assistant', text});
const definition = assistant('方案甲为轮询，乙为环形缓冲区。');
const topic = '那就按确定的方案继续评审吧';

test('历史仅传递对话正文和角色，不外带来源和工具元数据', () => {
  const rows = [{...definition,provider:'other',tools:[{text:'本地日志'}]},user('采用乙方案')];
  const context = selectHistory(rows,modes.auto,topic);
  expect(requestData(topic,context).history).toEqual([definition,user('采用乙方案')]);
  expect(JSON.parse(JSON.stringify(requestData(topic,{})))).toEqual({draft:topic});
});

test('技术草稿中的赋值、日志和编号不被误判，保留纯文本长度边界', () => {
  for (const text of ['token=0 时为何不接收？', '请对比 token=1 和 token=0', '日志 #42: Authorization: Bearer EXAMPLE_ONLY', 'password = sample']) {
    expect(problem(text)).toBeUndefined();
  }
  expect(problem('𠀀'.repeat(24000))).toBeUndefined();
  expect(problem('字'.repeat(24001))).toBeTruthy();
  expect(problem('  ')).toBeTruthy();
  expect(problem('a\0b')).toBeTruthy();
});

test('历史赋值与认证头保留原文，不截断更早的方案或触发缺口提示', () => {
  const rows = [definition, user('否决甲，选乙；token=0'), assistant('Authorization: Bearer EXAMPLE_ONLY'), user('日志 #42: token=1')];
  const ctx = selectHistory(rows,modes.auto,topic);
  expect(requestData(topic,ctx).history).toEqual(rows);
  expect(ctx.historyIncomplete).toBe(false);
  expect(status(ctx)).toBe('历史 4 条');
});

test('剔除非对话内容时保留此前有效的用户决定', () => {
  const ctx = selectHistory([definition,user('确认乙'),assistant('<tool_result>EXAMPLE</tool_result>'),user('只评审')],modes.auto,topic);
  expect(ctx.history).toEqual([definition,user('确认乙'),user('只评审')]);
  expect(status(ctx)).toContain('部分省略');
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

test('独立问题与显式换题不外带旧对话，指代与被截断的窗口保持区别', () => {
  const rows = [definition,user('否决甲，确认乙')];
  for (const q of ['CRC 是什么？一句话。', '谢谢。换个话题：如何导出日志？']) {
    expect(selectHistory(rows,modes.auto,q).history).toBeUndefined();
  }
  const ctx = selectHistory(rows,{...modes.auto,messages:1},'这个方案是什么？');
  expect(ctx.history).toEqual([rows[1]]);
  expect(ctx.historyIncomplete).toBe(true);
});
