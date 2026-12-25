// Explicit opt-in: four real requests with synthetic text only, never live session data.
import { inspect, instructions, modes, requestData, selectHistory, status, type Mode, type Row } from './core.ts';

const draft = '那就按确定的方案继续评审吧，先别改代码';
const rows: Row[] = [
  {role:'user',text:'串口接收设计：甲方案轮询，乙方案环形缓冲区。'},
  {role:'assistant',text:'建议采用甲方案。'},
  {role:'user',text:'否决甲，确认乙。只评审，不改代码，不允许提交。'},
  {role:'assistant',text:'还可以考虑顺便引入 DMA 双缓冲并编写测试。'},
];
console.log('输入：', draft);
for (const mode of Object.keys(modes) as Mode[]) {
  const route = modes[mode];
  const context = selectHistory(rows, route, draft);
  const child = Bun.spawn(['omp','-p','--mode','json','--model',route.model,'--thinking',route.effort,
    '--no-tools','--no-extensions','--no-session','--no-skills','--no-context-files','--no-rules','--no-title','--no-prewalk',
    '--system-prompt',instructions(mode)], {stdin:Buffer.from(JSON.stringify(requestData(draft,context))+'\n'),stdout:'pipe',stderr:'ignore'});
  const timeout = setTimeout(()=>child.kill(),90000);
  try {
    const [code,output] = await Promise.all([child.exited,new Response(child.stdout).text()]);
    const event = output.split(/\r?\n/).filter(s=>s.startsWith('{')).map(s=>JSON.parse(s)).findLast(e=>e.type==='message_end' && e.message?.role==='assistant');
    if (code || event?.message.stopReason !== 'stop') throw new Error('模型未完整返回');
    const answer = event.message.content.filter((b:{type:string})=>b.type==='text').map((b:{text:string})=>b.text).join('');
    const checked = inspect(draft,answer,mode,context);
    console.log(`${route.label} · ${route.model} · ${status(context)} · ${checked.reason || '直接回填'}\n${checked.text}`);
  } catch (error) {
    process.exitCode=1;
    console.error(route.label, error instanceof Error ? error.message : '评测失败');
  } finally { clearTimeout(timeout); }
}
