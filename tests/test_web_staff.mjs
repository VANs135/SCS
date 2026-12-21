// node --test tests/test_web_staff.mjs
// 只请求本机临时端口，模型传输使用内存桩。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { once } from 'node:events';
import { readJsonBody, server } from '../web/relay_server.mjs';
import { createStaffHandler, loadRoster } from '../web/staff_api.mjs';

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

test('march: fabricated coordinates or a claim of execution cannot replace the local brief',async t=>{
  const march = {kind:'march', aim:'cover', at:'E40.21', destination:'E42.21', count:1, caution:true};
  for(const brief of ['已下令由 E40.21 前往 E42.21。','从 E40.21 经 E8.4 前往 E42.21。','建议 E40.21 就地防守。']) {
    const c = await start(t,{provider:()=>completion({choice:1,brief})});
    assert.deepEqual(await (await c.post({events:[march],intent:'接防'})).json(),{choice:1,brief:''});
  }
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
  assert.equal((await c.post({...valid,intent:'x'.repeat(5000)})).status,413);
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
