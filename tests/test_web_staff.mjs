// node --test tests/test_web_staff.mjs
// 只请求本机临时端口，模型传输使用内存桩。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { once } from 'node:events';
import { readJsonBody, server } from '../web/relay_server.mjs';
import { createStaffHandler, loadRoster } from '../web/staff_api.mjs';
import { readFile } from 'node:fs/promises';

const roster = await loadRoster();
const origin = 'https://37qbxvc3zs8xarxktg9.traesite.cn';
const key = 'offline-staff-placeholder';
const headers = {'Content-Type':'application/json', Origin: origin};
const column = {kind:'withdraw', unit:'3/1 Gren', at:'E50.17', via:'E62.28', disordered:false, isolated:false};
const vacancy = {kind:'vacancy', enemy:'5/PG Wpn  107 PzBgd', at:'E42.21'};
const valid = {events:[column,vacancy], intent:'掩护近卫北撤'};
const advice = {choice:1, brief:'3/1 Gren 位于 E50.17，建议经 E62.28 撤离。'};
const completion = data => Response.json({choices:[{finish_reason:'stop',message:{
  content:JSON.stringify(data),reasoning_content:'private'}}],internal_metadata:key});

async function listen(t, instance) {
  instance.listen(0,'127.0.0.1');
  await once(instance,'listening');
  t.after(() => instance.close());
  return 'http://127.0.0.1:' + instance.address().port;
}

async function start(t, {env={}, provider=() => completion(advice)}={}) {
  const calls = [];
  let time = Date.UTC(2026,11,20,12);
  const handler = createStaffHandler({readJsonBody, roster, now:()=>time,
    env:{SCS_DEEPSEEK_API_KEY:key,...env},
    fetchImpl:async (url,opt) => {calls.push({url,opt});return provider(opt);}});
  const url = await listen(t,createServer(handler));
  return {calls, advance:ms=>{time+=ms;},
    post:(obj=valid, overrides={})=>fetch(url+'/api/staff',{
      method:'POST', headers:{...headers,...overrides},body:JSON.stringify(obj)})};
}

test('opponent: aggregate military facts only, no staff chat, isolated choice and shared budget',async t=>{
  const option={action:'advance',value:54,distance:7,support:1,enemy:2,uncertain:true,urgent:false,commit:1,delayed:0};
  const facts={kind:'opponent',work:'ROS',side:'axis',left:10,cut:0,gaps:3,reserve:7,options:[option,{...option,action:'local'}]};
  let answer={choice:1};
  const c=await start(t,{provider:()=>completion(answer)});
  for (const bad of [{intent:'secret'},{context:{}},{events:[facts,facts]}, ...[
    {work:'???'},{side:'german'},{orders:[]},{left:-9},{options:[option]},
    ...[{hex:'A1.2'},{action:'rush_exit'},{enemy:-1},{uncertain:1},{uid:'u'},{delayed:1}].map(x=>({options:[{...option,...x},facts.options[1]]})),
  ].map(x=>({events:[{...facts,...x}]}))]) {
    assert.equal((await c.post({events:[facts],...bad})).status,400);
  }
  assert.equal(c.calls.length,0);
  assert.deepEqual(await (await c.post({events:[facts]})).json(),answer);
  const input=JSON.parse(c.calls[0].opt.body);
  assert.deepEqual(JSON.parse(input.messages[1].content),facts);
  assert.equal(input.max_tokens,48);
  assert.doesNotMatch(input.messages[0].content,/大肥鱼/);
  assert.match(input.messages[0].content,/rush_exit/);
  const ins={...facts,work:'INS',side:'allied',options:['split_and_advance','rush_exit'].map(action=>({...option,action,missing:2,late:0}))};
  assert.deepEqual(await (await c.post({events:[ins]})).json(),answer);
  for (answer of [{choice:1,order:'move'},{choice:0},{choice:3},{choice:1.5},{choice:'1'}]) {
    assert.equal((await c.post({events:[facts]})).status,502);
  }
  const limit=await start(t,{env:{SCS_STAFF_DAILY_LIMIT:'1'},provider:()=>completion({choice:2})});
  assert.equal((await limit.post({events:[facts]})).status,200);
  assert.equal((await limit.post()).status,429);
});

test('ROS: multi-axis orders retain the original clauses and omit discussion history',async t=>{
  const payload={intent:'13装、14装合围前方敌军，16装往斯大林诺方向挺进，维京师清理9.10附近敌军',events:[{kind:'axes'}]};
  const orders=payload.intent.split('，').map((text,i)=>({text,action:['encircle','advance','clear'][i]}));
  let result={orders};
  const c=await start(t,{provider:()=>completion(result)});
  assert.equal((await c.post({...payload,context:{history:[]}})).status,400);
  assert.equal((await c.post({...payload,events:[{kind:'axes',ids:['C011']}]})).status,400);
  assert.deepEqual(await (await c.post(payload)).json(),result);
  const req=JSON.parse(c.calls[0].opt.body);
  assert.match(req.messages[0].content,/encircle/);
  assert.deepEqual(JSON.parse(req.messages[1].content),{intent:payload.intent});
  for (const bad of [{text:'改派友军'},{action:'move'},{uid:'C011'}]) {
    result={orders:[{...orders[0],...bad}]};
    assert.equal((await c.post(payload)).status,502);
  }
});

test('AFB, FJ, INS: preserve unit names, phase limit, locations and coordinates in parallel orders',async t=>{
  let result;
  const c=await start(t,{provider:()=>completion(result)});
  for(const [intent,actions] of [
    ['本阶段7装、20装合围前方敌军，10摩向奥尔沙方向挺进',['encircle','advance']],
    ['GpKil夺取穆尔代克铁路桥，Spui战斗群向多德雷赫特桥挺进',['capture','advance']],
    ['18伞团向埃因霍温挺进，海因克战斗群清理E4.14附近敌军',['advance','clear']]
  ]){
    result={orders:intent.split('，').map((text,i)=>({text,action:actions[i]}))};
    assert.deepEqual(await (await c.post({intent,events:[{kind:'axes'}]})).json(),result);
    const {messages}=JSON.parse(c.calls.at(-1).opt.body);
    assert.deepEqual(JSON.parse(messages[1].content),{intent});
  }
});

test('relief, pocket reduction and follow-up clauses retain wording and the website budget',async t=>{
  const orders=[
    {action:'relieve',text:'1GEB师\\步兵师接防斯大林诺'},
    {action:'encircle',text:'装甲部队兜住各部前方苏军',verb:'兜住'},
    {action:'reduce',text:'然后歼灭'}
  ];
  let result={orders};
  const c=await start(t,{provider:()=>completion(result)});
  const payload={intent:orders[0].text+'，'+orders[1].text+orders[2].text,events:[{kind:'axes'}]};
  assert.deepEqual(await (await c.post(payload)).json(),result);
  assert.equal(JSON.parse(c.calls[0].opt.body).max_tokens,768);
  result={orders:[{...orders[1],verb:'撤退'}]};
  assert.equal((await c.post(payload)).status,502);
  result={orders:[{text:'合围前方敌军',action:'encircle'},{text:'完成合围后留下步兵监视',action:'screen'},
    {text:'装甲部队向罗斯托夫推进',action:'advance'},{text:'如果补给线受到威胁，优先恢复交通',action:'supply'}]};
  assert.deepEqual(await (await c.post({...payload,intent:result.orders.map(o=>o.text).join('，')})).json(),result);
});

test('free orders permit spoken pauses but protect numbering, limits and clause order',async t=>{
  const first={action:'relieve',text:'斯大林诺这边交给第一山地师和198步接防'};
  const second={action:'encircle',text:'十三、十四装把眼前这股苏军围起来'};
  const orders=[first,second,{action:'reduce',text:'收口后吃掉他们'}];
  let result={orders};
  const c=await start(t,{provider:()=>completion(result)});
  const payload={intent:'大肥鱼，斯大林诺这边，交给第一山地师和198步接防。十三、十四装把眼前这股苏军围起来，收口后吃掉他们。',events:[{kind:'axes'}]};
  assert.deepEqual(await (await c.post(payload)).json(),result);
  for(const items of [orders.slice(0,2),[...orders].reverse(),[{...first,text:first.text.replace('198','99')},...orders.slice(1)]]) {
    result={orders:items};
    assert.equal((await c.post(payload)).status,502);
  }
  result={orders};
  assert.equal((await c.post({...payload,intent:'本阶段'+payload.intent})).status,502);
});

test('march: forward only local options, allow the different board coordinates',async t=>{
  const march = {kind:'march', aim:'advance', at:'45.08', destination:'45.09', count:1, caution:false};
  const cover = {...march, aim:'cover', at:'A11.7', destination:'A9.6', caution:true};
  const retreat = {...march, aim:'withdraw', at:'E1.13', destination:'E6.12', count:3};
  const proposal = {choice:2, brief:'建议由 A11.7 派兵接防 A9.6，务必掩护。'};
  const c = await start(t,{provider:()=>completion(proposal)});
  const payload = {intent:'优先接防', events:[march,cover,retreat]};
  for (const events of [[march,vacancy],[{...march,uid:'u'}],[{...march,count:4}],
    [{...march,destination:'XX.8'}],[{...march,aim:'attack'}],[march,march,march,march]]) {
    assert.equal((await c.post({...payload,events})).status,400);
  }
  assert.equal(c.calls.length,0);
  const r = await c.post(payload);
  assert.equal(r.status,200);
  assert.deepEqual(await r.json(),proposal);
  const data = JSON.parse(JSON.parse(c.calls[0].opt.body).messages[1].content);
  assert.equal(data.备选行军方案.length,3);
  assert.equal(data.备选行军方案[1].落点邻敌,true);
  assert.equal(data.备选行军方案[2].参动部队数,3);
});

test('course: only numbered deployment summaries and advice',async t=>{
  const option = {kind:'course',style:'direct',units:2,armor:1,distance:1,gain:2,exposed:1,supply:true,column:4,estimated:true,raid:false};
  const events=[option,{...option,style:'flank',column:-1,estimated:false,exposed:0}];
  const intent='先侦察城外再推进';
  const body={intent,events};
  const advice={choice:2,brief:'司令，建议先避开守军。'};
  const c=await start(t,{provider:()=>completion(advice)});
  for(const bad of [[option],[option,option],[{...option,uid:'secret'},events[1]],[{...option,armor:3},events[1]],
                    [{...option,column:100},events[1]],[option,{...events[1],raid:true}],[option,{kind:'interpret'}]]) {
    assert.equal((await c.post({...body,events:bad})).status,400);
  }
  assert.equal(c.calls.length,0);
  assert.deepEqual(await (await c.post(body)).json(),advice);
  const sent=JSON.parse(c.calls[0].opt.body);
  assert.deepEqual(JSON.parse(sent.messages[1].content),{intent,courses:events});
  assert.match(sent.messages[0].content,/courses/);
  for (const bad of [{...advice,choice:3},{...advice,move:'A14.21'}]) {
    const fail=await start(t,{provider:()=>completion(bad)});
    assert.equal((await fail.post(body)).status,502);
  }
  const falseOrder=await start(t,{provider:()=>completion({choice:1,brief:'已经执行'})});
  assert.deepEqual(await (await falseOrder.post(body)).json(),{choice:1,brief:''});
});

test('course trials: bounded local estimates only, no unit or combat identifiers',async t=>{
  const trial={take:83,hold:49,goal:-1,counter:42,ownMin:0,ownMax:2,enemyMin:1,enemyMax:1,flank:true,cut:0,orderGain:0};
  const a={kind:'course',style:'armor',units:2,armor:1,distance:2,gain:2,exposed:1,supply:true,column:4,estimated:false,raid:true,trial};
  const b={...a,style:'direct',raid:false,trial:{...trial,take:42,hold:42,counter:0,orderGain:13}};
  const body={intent:'夺取要点',events:[a,b]};
  const c=await start(t,{provider:()=>completion({choice:1,brief:'建议主力接敌。'})});
  for(const bad of [{uid:'secret'},{take:101},{goal:27},{counter:8},{hold:80},{cut:-1},{flank:1},{orderGain:12},{enemyMin:2},{ownMax:-1}]){
    assert.equal((await c.post({...body,events:[{...a,trial:{...trial,...bad}},b]})).status,400);
  }
  for(const trial of [null,undefined,{},[]]){
    assert.equal((await c.post({...body,events:[a,{...b,trial}]})).status,400);
  }
  assert.equal(c.calls.length,0);
  assert.equal((await c.post(body)).status,200);
  const sent=JSON.parse(c.calls[0].opt.body);
  assert.deepEqual(JSON.parse(sent.messages[1].content).courses,body.events);
  assert.match(sent.messages[0].content,/orderGain/);
});

test('course: pinning effects and weighted losses stay bounded',async t=>{
  const trial={take:-1,hold:-1,goal:-1,counter:-1,ownMin:0,ownMax:0,enemyMin:0,enemyMax:0,flank:false,cut:0,
    orderGain:0,ownMean:-1,enemyMean:-1,denied:1,pinCounter:0};
  const pin={kind:'course',style:'pin',units:2,armor:0,distance:2,gain:3,exposed:1,supply:true,column:-1,estimated:false,raid:false,trial};
  const direct={...pin,style:'direct',column:2,exposed:2,trial:{take:42,hold:42,goal:-1,counter:0,ownMin:0,ownMax:3,enemyMin:0,enemyMax:2,
    flank:true,cut:0,orderGain:13,ownMean:78,enemyMean:119}};
  const c=await start(t,{provider:()=>completion({choice:1,brief:'建议分兵牵制。'})});
  const post=(a,b)=>c.post({intent:'优先考虑分兵牵制，拿下维捷布斯克',events:[a,b]});
  for (const bad of [{denied:0},{denied:20},{pinCounter:101},{ownMean:0},{uid:'hidden'}])
    assert.equal((await post({...pin,trial:{...trial,...bad}},direct)).status,400);
  for (const bad of [{denied:1},{pinCounter:50},{ownMean:301},{enemyMean:-1},{ownMean:7.5}])
    assert.equal((await post(pin,{...direct,trial:{...direct.trial,...bad}})).status,400);
  assert.equal((await post({...pin,units:1},direct)).status,400);
  assert.equal(c.calls.length,0);
  assert.equal((await post(pin,direct)).status,200);
  const sent=JSON.parse(c.calls[0].opt.body);
  assert.deepEqual(JSON.parse(sent.messages[1].content).courses,[pin,direct]);
  assert.match(sent.messages[0].content,/pinCounter/);
});

test('objective: separate paused orders from history and reject unbounded model output', async t=>{
  const intent='主力继续，留一部护路';
  const previous='全军·夺取 Vitebsk·限当前阶段·target';
  const body={intent,events:[{kind:'objective',previous}]};
  const plan={action:'continue',target:'',limit:'',tasks:['road']};
  const c=await start(t,{provider:()=>completion(plan)});
  for (const events of [[{kind:'objective',previous,units:['secret']}],[{kind:'objective',previous:'sk-abc'}],
    [{kind:'objective',previous:'x'.repeat(221)}],body.events.concat(body.events)]) {
    assert.equal((await c.post({...body,events})).status,400);
  }
  assert.equal(c.calls.length,0);
  assert.deepEqual(await (await c.post(body)).json(),plan);
  const sent=JSON.parse(c.calls[0].opt.body);
  assert.deepEqual(JSON.parse(sent.messages[1].content),{intent,previous});
  assert.match(sent.messages[0].content,/capture/);
  for (const data of [{...plan,action:'move'},{...plan,unit:'C066'},{...plan,limit:'三回合内'},
      {...plan,target:'罗斯托夫'},{...plan,tasks:['road','road']},{...plan,tasks:['execute']},{drafts:[intent]}]) {
    const bad=await start(t,{provider:()=>completion(data)});
    assert.equal((await bad.post(body)).status,502);
  }
});

test('objective: push keeps the flank and rear guard, with no invented target',async t=>{
  const body={intent:'南翼别冒进，抽点人把后路看好，主力继续往前压',events:[{kind:'objective',previous:''}]};
  const plan={action:'push',target:'',limit:'',tasks:['south','road']};
  const c=await start(t,{provider:()=>completion(plan)});
  assert.deepEqual(await (await c.post(body)).json(),plan);
  const bad=await start(t,{provider:()=>completion({...plan,target:'南翼'})});
  assert.equal((await bad.post(body)).status,502);
});

test('interpret: send only the written order and accept bounded proposals',async t=>{
  const intent='三十军向埃因霍温推进，若松镇桥被炸则留工兵修桥，其余部队扫清当面之敌';
  const body={intent,events:[{kind:'interpret'}]};
  const drafts=[intent,intent.replace('推进','全力推进')];
  const c=await start(t,{provider:()=>completion({drafts})});
  assert.equal((await c.post({...body,events:[{kind:'interpret',units:['enemy']}]})).status,400);
  assert.equal((await c.post({...body,events:[...body.events,...body.events]})).status,400);
  assert.equal((await c.post({...body,intent:' '})).status,400);
  assert.equal(c.calls.length,0);
  assert.deepEqual(await (await c.post(body)).json(),{drafts});
  const sent=JSON.parse(c.calls[0].opt.body);
  assert.deepEqual(JSON.parse(sent.messages[1].content),{intent});
  assert.match(sent.messages[0].content,/drafts/);
  assert.match(sent.messages[0].content,/json/i);
  for(const data of [{drafts:[]},{drafts:[...drafts,intent]},{drafts:[key]},{drafts:[intent],move:'E40.20'},{drafts:['已下令']}]) {
    const bad=await start(t,{provider:()=>completion(data)});
    assert.equal((await bad.post(body)).status,502);
  }
});

test('persona shared and per-game context forwarded within strict limits',async t=>{
  const persona = JSON.parse(await readFile(new URL('../data/ai/staff_persona.json', import.meta.url), 'utf8'));
  const context = {work:'it-never-snows', scenario:'5.12', side:'allied',
    history:[{kind:'march', intent:'先接防桥头', answer:'建议从 45.08 前往 45.09。'}]};
  const c = await start(t);
  assert.equal((await c.post({...valid, context})).status,200);
  const sent = JSON.parse(c.calls[0].opt.body);
  assert.equal(sent.messages[0].content, persona.style + '\n' + persona.tasks.consult);
  assert.match(sent.messages[0].content, /大肥鱼/);
  const data = JSON.parse(sent.messages[1].content);
  assert.equal(data.context.作品, '不下雪');
  assert.equal(data.context.剧本, '5.12');
  assert.equal(data.context.指挥方, '盟军');
  assert.deepEqual(data.context.此前对话, [{事项:'行军', 指挥官意图:'先接防桥头', 参谋意见:'建议从 45.08 前往 45.09。'}]);
  const interpret = await start(t,{provider:()=>completion({drafts:['三十军扫清当面之敌']})});
  const body = {intent:'三十军扫清当面之敌', events:[{kind:'interpret'}], context};
  assert.equal((await interpret.post(body)).status,200);
  const sentInterpret = JSON.parse(interpret.calls[0].opt.body);
  assert.equal(sentInterpret.messages[0].content, persona.style + '\n' + persona.tasks.interpret);
  assert.deepEqual(JSON.parse(sentInterpret.messages[1].content).context, data.context);
  const invalid = [
    {...context, work:'unknown'}, {...context, scenario:'5.x'}, {...context, side:'neutral'},
    {...context, extra:true}, {...context, history:'x'},
    {...context, history:Array(7).fill(context.history[0])},
    {...context, history:[{...context.history[0], kind:'custom'}]},
    {...context, history:[{...context.history[0], answer:'sk-not-allowed'}]},
    {...context, history:[{...context.history[0], intent:'x'.repeat(481)}]},
    {...context, history:[{...context.history[0], answer:'长'.repeat(1601)}]},
  ];
  const bad = await start(t);
  for (const item of invalid) assert.equal((await bad.post({...valid, context:item})).status,400);
  assert.equal(bad.calls.length,0);
});

test('march: fabricated coordinates or a claim of execution cannot replace the local brief',async t=>{
  const march = {kind:'march', aim:'cover', at:'E40.21', destination:'E42.21', count:1, caution:true};
  for(const brief of ['已下令由 E40.21 前往 E42.21。','从 E40.21 经 E8.4 前往 E42.21。','建议 E40.21 就地防守。']) {
    const c = await start(t,{provider:()=>completion({choice:1,brief})});
    assert.deepEqual(await (await c.post({events:[march],intent:'接防'})).json(),{choice:1,brief:''});
  }
});

test('consult: bracketed short coordinate matches the same hex, other hexes still rejected',async t=>{
  const guard = {kind:'guard', at:'E42.21', empty:true};
  const body = {events:[guard], intent:'该地要不要接防？'};
  for (const brief of [
    'E42.21（42.21）为我军已控要地，当前无人驻守，建议先派兵警戒或接防。',
    'E42.21 为我军已控要地，现无人驻守，建议就近派兵接防。',
  ]) {
    const c = await start(t,{provider:()=>completion({choice:1,brief})});
    assert.deepEqual(await (await c.post(body)).json(),{choice:1,brief});
  }
  for (const brief of [
    'E42.21（43.21）为我军已控要地，建议先派兵接防。',
    'E42.21（F42.21）为我军已控要地，建议先派兵接防。',
  ]) {
    const c = await start(t,{provider:()=>completion({choice:1,brief})});
    assert.deepEqual(await (await c.post(body)).json(),{choice:1,brief:''});
  }
});

test('operation: one response per formation, no injected actions or unavailable tasks',async t=>{
  const one = {kind:'operation',formation:'1abn',tasks:['arnhem','zone'],status:['threat','pending'],duration:0};
  const two = {...one,formation:'82abn',tasks:['grave','nijmegen'],duration:1};
  const proposal = {orders:[{formation:'1abn',first:1,posture:'hold'},{formation:'82abn',first:2,posture:'press'}],brief:'先确保桥头。'};
  const obj = {events:[one,two],intent:'第一空降师守住安恒桥，82师迅速抢桥'};
  const c = await start(t,{provider:()=>completion(proposal)});
  for (const bad of [{...two,formation:'1abn'},{...two,tasks:['custom']},{...two,duration:-1},
    {...two,status:['threat']},{...two,uid:'foo'}]) assert.equal((await c.post({...obj,events:[one,bad]})).status,400);
  assert.equal(c.calls.length,0);
  assert.deepEqual(await (await c.post(obj)).json(),proposal);
  assert.equal((await c.post({...obj,events:[{...one,tasks:['stand'],status:['pending']},two]})).status,200);
  const field = {present:4,oos:1,distance:[3,-1],road:'na'};
  const send = f => c.post({...obj,events:[{...one,field:f},two]});
  assert.equal((await send(field)).status,200);
  assert.deepEqual(JSON.parse(JSON.parse(c.calls.at(-1).opt.body).messages[1].content).orders[0].field,field);
  for(const bad of [{...field,oos:5},{...field,distance:[1]},{...field,enemy:1},{...field,road:'bogus'}])
    assert.equal((await send(bad)).status,400);
  proposal.orders[0].first = 3;
  assert.equal((await c.post(obj)).status,502);
});

test('followup recommendations stay within local alternatives',async t=>{
  const proposal = {orders:[{formation:'xxx_corps',first:1,posture:'secure'}],brief:'先稳住沿线。'};
  const c=await start(t,{provider:()=>completion(proposal)});
  const review={current:'press',original:['place'],contacts:1,damaged:0,place:'Eindhoven',attack:3.5,incoming:4,
    options:[{posture:'secure',screen:1,clear:0,uncovered:0}]};
  const send=r=>c.post({intent:'三十军追加护路',events:[{kind:'operation',formation:'xxx_corps',
    tasks:['place','supply'],status:['pending','threat'],duration:1,
    field:{present:1,oos:0,road:'screen',distance:[5,-1]},review:r}]});
  assert.equal((await send(review)).status,200);
  for(const bad of [{...review,enemy:'hidden'},{...review,original:['clear']},{...review,damaged:2},
    {...review,options:[{...review.options[0],screen:2}]}]) assert.equal((await send(bad)).status,400);
  proposal.orders[0].posture='press';
  assert.equal((await send(review)).status,502);
});

test('The Guards: retain both the blocking detachment and the final objective',async t=>{
  const events = [
    {kind:'operation',formation:'101abn',tasks:['son','delay'],status:['threat','pending'],duration:0},
    {kind:'operation',formation:'xxx_corps',tasks:['clear','place'],status:['threat','pending'],duration:0}
  ];
  const reply = {orders:events.map(e=>({formation:e.formation,first:1,posture:'secure'})),brief:'掩护桥头，主力清除阻击。'};
  const c = await start(t,{provider:()=>completion(reply)});
  assert.deepEqual(await (await c.post({events,intent:'分兵赴Best阻援，三十军扫清当面之敌'})).json(),reply);
});

test('integration: API isolated from wildcard relay CORS, ordinary health check unaffected',async t=>{
  const url = await listen(t,server);
  const health = await fetch(url+'/relay/health');
  assert.equal(health.status,200);
  assert.equal((await health.json()).ok,true);
  assert.equal(health.headers.get('access-control-allow-origin'),'*');
  const options = await fetch(url+'/api/staff',{method:'OPTIONS',headers});
  assert.equal(options.status,405);
  assert.equal(options.headers.get('access-control-allow-origin'),null);
});

test('opt-in only, invalid or zero budget also disabled',async t=>{
  for (const env of [{SCS_DEEPSEEK_API_KEY:''},{SCS_STAFF_DAILY_LIMIT:'0'},{SCS_STAFF_DAILY_LIMIT:'n/a'}]) {
    const c = await start(t,{env});
    assert.equal((await c.post()).status,503);
    assert.equal(c.calls.length,0);
  }
});

test('fixed destination, secret in upstream header only, sanitized reply',async t=>{
  const c = await start(t);
  const res = await c.post();
  assert.equal(res.status,200);
  assert.equal(res.headers.get('cache-control'),'no-store');
  assert.equal(res.headers.get('access-control-allow-origin'),null);
  assert.deepEqual(await res.json(),advice);
  const {url,opt} = c.calls[0];
  assert.equal(url,'https://api.deepseek.com/chat/completions');
  assert.equal(opt.redirect,'error');
  assert.equal(opt.headers.Authorization,'Bearer '+key);
  assert.ok(!opt.body.includes(key));
  const body = JSON.parse(opt.body);
  assert.equal(body.model,'deepseek-flash');
  assert.equal(body.max_tokens,384);
  assert.deepEqual(body.messages.map(m=>m.role),['system','user']);
  assert.ok(body.messages[1].content.includes(valid.intent));
  assert.match(res.headers.get('set-cookie'),/HttpOnly; Secure; SameSite=Strict/);
});

test('only supported SCS facts, named units and corrected exit edges reach the provider',async t=>{
  const c = await start(t);
  assert.equal((await c.post(valid,{origin:'https://elsewhere.invalid'})).status,403);
  assert.equal((await c.post(valid,{'Sec-Fetch-Site':'cross-site'})).status,403);
  assert.equal((await c.post(valid,{'Content-Type':'text/plain'})).status,400);
  assert.equal((await c.post(valid,{Authorization:'Bearer client-token'})).status,400);
  assert.equal((await c.post({...valid,intent:'x'.repeat(20000)})).status,413);
  for (const bad of [
    {...valid,messages:[]},{...valid,model:'other'},{...valid,intent:'x'.repeat(161)},
    {...valid,intent:'sk-not-for-intent'}, {...valid,events:[]},
    ...[{via:'E62.14'},{via:'E62.15'},{via:'E62.16'},{via:'E62.34'},{unit:'unknown'},
      {kind:'command'},{at:'elsewhere'},{order:'go'},{disordered:1}].map(x=>({...valid,events:[{...column,...x}]})),
  ]) assert.equal((await c.post(bad)).status,400);
  assert.equal(c.calls.length,0);
  const other = {intent:'',events:[{...column,kind:'fire',enemy:vacancy.enemy},{kind:'missing',at:'E42.21',count:2}]};
  assert.equal((await c.post(other)).status,200);
  const {via,...plain} = column;
  assert.equal((await c.post({intent:'',events:[{...plain,kind:'column'},{kind:'guard',at:'E41.20',empty:false}]})).status,200);
});

test('per visitor and instance minute limits, including clients without cookies',async t=>{
  const c = await start(t);
  const first = await c.post();
  const cookie = first.headers.get('set-cookie').split(';')[0];
  for (let i=0;i<2;i++) assert.equal((await c.post(valid,{cookie})).status,200);
  assert.equal((await c.post(valid,{cookie})).status,429);
  for (let i=3;i<12;i++) assert.equal((await c.post()).status,200);
  assert.equal((await c.post()).status,429);
  assert.equal(c.calls.length,12);
  c.advance(60001);
  assert.equal((await c.post(valid,{cookie})).status,200);
});

test('concurrent capacity is reserved before upstream awaits',async t=>{
  let release, signal;
  const started = new Promise(r=>{signal=r;});
  const gate = new Promise(r=>{release=r;});
  const c = await start(t,{provider:async()=>{
    if(c.calls.length===2) signal();
    await gate;
    return completion(advice);
  }});
  const first = c.post(), second = c.post();
  await started;
  try {assert.equal((await c.post()).status,429);} finally {release();}
  assert.equal((await first).status,200);
  assert.equal((await second).status,200);
  assert.equal((await c.post()).status,200);
});

test('provider failures count against daily quota; no raw errors or automatic retries',async t=>{
  const c = await start(t,{env:{SCS_STAFF_DAILY_LIMIT:'1'},provider:()=>new Response(key,{status:401})});
  const res = await c.post();
  assert.equal(res.status,502);
  assert.deepEqual(await res.json(),{error:'UNAVAILABLE'});
  assert.deepEqual(await (await c.post()).json(),{error:'DAILY_LIMIT'});
  assert.equal(c.calls.length,1);
  c.advance(86400000);
  assert.equal((await c.post()).status,502);
  assert.equal(c.calls.length,2);
});

test('discard untrusted provider text and unrecognized actions',async t=>{
  for (const data of [{...advice,move:'E42.21'},{...advice,choice:20}]) {
    const c = await start(t,{provider:()=>completion(data)});
    assert.equal((await c.post()).status,502);
  }
  for (const suffix of ['回合','小胜','E62.15',key]) {
    const c = await start(t,{provider:()=>completion({...advice,brief:advice.brief+suffix})});
    assert.deepEqual(await (await c.post()).json(),{choice:1,brief:''});
  }
});
