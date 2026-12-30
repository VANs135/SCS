// node tests/test_web_deploy.mjs <FunctionWeb 源目录>
import assert from 'node:assert/strict';
import {readdir, readFile, mkdtemp, cp, rm} from 'node:fs/promises';
import {resolve, join} from 'node:path';
import {pathToFileURL} from 'node:url';
import {once} from 'node:events';
import http from 'node:http';
import {tmpdir} from 'node:os';

const dir = resolve(process.argv[2]);
const config = JSON.parse(await readFile(join(dir, 'execution-config.json'), 'utf8'));
assert.ok(!('SCS_DEEPSEEK_API_KEY' in config.runtime.environment));
const routes = JSON.parse(await readFile(join(dir, 'static-routes.json'), 'utf8'));
assert.ok(routes.every(([url]) => url==='/' || url.startsWith('/index.')));
for (const f of await readdir(dir,{recursive:true,withFileTypes:true})) {
  if (!f.isFile()) continue;
  const data = await readFile(join(f.parentPath, f.name));
  assert.ok(!/sk-[a-zA-Z0-9_-]{24,}/.test(data.toString('latin1')), 'credential-like string in '+f.name);
  if(f.name==='index.pck') {
    assert.ok(data.includes('scripts/ai/web_staff.gd') && data.includes('/api/staff'));
    assert.ok(!data.includes('SCS_DEEPSEEK_API_KEY'));
  }
}
console.log('PASS  static bundle and deployment config');
const local = globalThis.fetch;
const load = async tag => {
  const {server} = await import(pathToFileURL(join(dir,'server.mjs')).href+'?check='+tag);
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  return {server,url:'http://127.0.0.1:'+server.address().port};
};
const request = {method:'POST',headers:{origin:'https://37qbxvc3zs8xarxktg9.traesite.cn','content-type':'application/json'},
  body:JSON.stringify({events:[{kind:'guard',at:'E42.21',empty:true}],intent:'该地要不要接防？'})};
delete process.env.SCS_DEEPSEEK_API_KEY;
delete process.env.SCS_STAFF_ORIGIN;
delete process.env.SCS_STAFF_DAILY_LIMIT;
let calls = 0;
globalThis.fetch = async (url,options)=>{
  calls++;
  assert.equal(url,'https://api.deepseek.com/chat/completions');
  assert.equal(options.headers.Authorization,'Bearer offline-service-only');
  const payload = JSON.parse(JSON.parse(options.body).messages[1].content);
  if (payload.intent?.includes('米乌斯河')) {
    assert.match(JSON.parse(options.body).messages[0].content,/encircle/);
    const orders=payload.intent.split('，').map((text,i)=>({text,action:i?'advance':'encircle'}));
    return Response.json({choices:[{finish_reason:'stop',message:{content:JSON.stringify({orders})}}]});
  }
  if (payload.kind==='opponent') {
    assert.match(JSON.parse(options.body).messages[0].content,/rush_exit/);
    return Response.json({choices:[{finish_reason:'stop',message:{content:'{"choice":2}'}}]});
  }
  if (payload.courses) {
    assert.equal(payload.courses.length,2);
    assert.match(JSON.parse(options.body).messages[0].content,/courses/);
    return Response.json({choices:[{finish_reason:'stop',message:{content:JSON.stringify({choice:2,brief:'建议从侧翼接近。'})}}]});
  }
  if ('previous' in payload) {
    assert.deepEqual(payload,{intent:'主力继续，留一部护路',previous:'全军·夺取 Vitebsk·限当前阶段'});
    assert.match(JSON.parse(options.body).messages[0].content,/continue/);
    return Response.json({choices:[{finish_reason:'stop',message:{content:JSON.stringify({action:'continue',target:'',tasks:['road'],limit:''})}}]});
  }
  if (payload.intent && !payload.orders) {
    assert.deepEqual(payload,{intent:'三十军，把挡路的敌军赶开'});
    return Response.json({choices:[{finish_reason:'stop',message:{content:'{"drafts":["三十军扫清当面之敌"]}'}}]});
  }
  if (payload.备选行军方案) {
    assert.equal(payload.备选行军方案[0].首支部队出发地,'45.08');
    return Response.json({choices:[{finish_reason:'stop',message:{content:'{"choice":1,"brief":"建议从 45.08 前往 45.09。"}'}}]});
  }
  return Response.json({choices:[{finish_reason:'stop',message:{content:'{"choice":1,"brief":"请派分队接防 E42.21。"}'}}]});
};
const disabled = await load('off');
try {
  const html = await local(disabled.url);
  assert.equal(html.status,200);
  assert.ok((await html.text()).includes('index.js'));
  for (const [route,item] of routes) if (item.file) {
    const res = await local(disabled.url+route,{method:'HEAD'});
    assert.equal(res.status,200);
    assert.ok(Number(res.headers.get('content-length')) > 0);
    if(route.endsWith('.wasm')) assert.equal(res.headers.get('content-type'),'application/wasm');
  }
  for (const name of ['server.mjs','staff_api.mjs','staff-units.json','execution-config.json'])
    assert.equal((await local(disabled.url+'/'+name)).status,404);
  assert.equal((await local(disabled.url+'/relay/health')).status,200);
  assert.equal((await local(disabled.url+'/api/staff',request)).status,503);
  assert.equal(calls,0);
  console.log('PASS  packaged static assets, relay and no-key fallback');
} finally { disabled.server.close(); }
process.env.SCS_DEEPSEEK_API_KEY='offline-service-only';
const enabled = await load('on');
try {
  const res = await local(enabled.url+'/api/staff',request);
  assert.equal(res.status,200);
  assert.deepEqual(await res.json(),{choice:1,brief:'请派分队接防 E42.21。'});
  assert.equal(calls,1);
  console.log('PASS  packaged site-managed consultation, simulated provider only');
  const event = {kind:'march',aim:'advance',at:'45.08',destination:'45.09',count:1,caution:false};
  const march = await local(enabled.url+'/api/staff',{...request,body:JSON.stringify({events:[event],intent:'推进'})});
  assert.equal(march.status,200);
  assert.deepEqual(await march.json(),{choice:1,brief:'建议从 45.08 前往 45.09。'});
  assert.equal(calls,2);
  console.log('PASS  packaged march proposals, simulated provider only');
  const interpretation = await local(enabled.url+'/api/staff',{...request,body:JSON.stringify({
    events:[{kind:'interpret'}],intent:'三十军，把挡路的敌军赶开'})});
  assert.equal(interpretation.status,200);
  assert.deepEqual(await interpretation.json(),{drafts:['三十军扫清当面之敌']});
  assert.equal(calls,3);
  console.log('PASS  packaged interpretation, simulated provider only');
  const objective = await local(enabled.url+'/api/staff',{...request,body:JSON.stringify({
    events:[{kind:'objective',previous:'全军·夺取 Vitebsk·限当前阶段'}],intent:'主力继续，留一部护路'})});
  assert.equal(objective.status,200);
  assert.deepEqual(await objective.json(),{action:'continue',target:'',limit:'',tasks:['road']});
  assert.equal(calls,4);
  console.log('PASS  packaged objective amendment, simulated provider only');
  const option={kind:'course',style:'direct',units:2,armor:1,distance:1,gain:2,exposed:1,supply:true,column:4,estimated:true,raid:false};
  const comparison=await local(enabled.url+'/api/staff',{...request,body:JSON.stringify({
    events:[option,{...option,style:'flank',column:-1,estimated:false,exposed:0}],intent:'向维捷布斯克推进'})});
  assert.equal(comparison.status,200);
  assert.deepEqual(await comparison.json(),{choice:2,brief:'建议从侧翼接近。'});
    console.log('PASS  packaged course recommendation, simulated provider only');
    const bid={action:'seal',value:10,distance:2,support:1,enemy:2,uncertain:true,urgent:true,commit:1,delayed:0};
    const opponent=await local(enabled.url+'/api/staff',{...request,body:JSON.stringify({events:[
      {kind:'opponent',work:'AFB',side:'axis',left:5,cut:0,gaps:1,reserve:2,options:[bid,{...bid,action:'local'}]}]})});
    assert.deepEqual(await opponent.json(),{choice:2});
    console.log('PASS  packaged opponent decision, simulated provider only');
    const axes=await local(enabled.url+'/api/staff',{...request,body:JSON.stringify({
      intent:'你在本回合对米乌斯河方向合围敌军，斯大林诺方向挺进就行',events:[{kind:'axes'}]})});
    assert.deepEqual((await axes.json()).orders.map(o=>o.action),['encircle','advance']);
    console.log('PASS  packaged ROS split order, simulated provider only');
} finally { enabled.server.close(); }

// Brotli 预压缩：构建阶段生成 *.br，服务端按 Accept-Encoding 返回；缺失或客户端拒绝时回退原文件。
const rawGet = (url, headers = {}, method = 'GET') => new Promise((ok, fail) => {
  const req = http.request(url, {method, headers}, (res) => {
    const chunks = [];
    res.on('data', (c) => chunks.push(c));
    res.on('end', () => ok({status: res.statusCode, headers: res.headers, body: Buffer.concat(chunks)}));
  });
  req.on('error', fail);
  req.end();
});
const built = await mkdtemp(join(tmpdir(), 'scs-web-build-'));
try {
  await cp(dir, built, {recursive: true});
  const {compressDir} = await import(pathToFileURL(join(built, 'compress.mjs')).href);
  const done = await compressDir(join(built, 'html'));
  const wasm = done.find((d) => d.name === 'index.wasm');
  assert.ok(wasm && wasm.br < wasm.raw * 0.5, 'wasm brotli should be much smaller');
  const {server} = await import(pathToFileURL(join(built, 'server.mjs')).href + '?check=br');
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const url = 'http://127.0.0.1:' + server.address().port;
  try {
    const brRes = await rawGet(url + '/index.wasm', {'accept-encoding': 'gzip, br'});
    assert.equal(brRes.status, 200);
    assert.equal(brRes.headers['content-encoding'], 'br');
    assert.equal(brRes.headers['content-type'], 'application/wasm');
    assert.match(String(brRes.headers.vary), /Accept-Encoding/i);
    assert.equal(Number(brRes.headers['content-length']), wasm.br);
    assert.equal(brRes.body.length, wasm.br);
    const brEtag = brRes.headers.etag;
    assert.ok(brEtag && brEtag.endsWith('-br"'));
    const cached = await rawGet(url + '/index.wasm', {'accept-encoding': 'br', 'if-none-match': brEtag});
    assert.equal(cached.status, 304);
    const identity = await rawGet(url + '/index.wasm');
    assert.equal(identity.status, 200);
    assert.equal(identity.headers['content-encoding'], undefined);
    assert.equal(Number(identity.headers['content-length']), wasm.raw);
    const refused = await rawGet(url + '/index.wasm', {'accept-encoding': 'br;q=0'});
    assert.equal(refused.headers['content-encoding'], undefined);
    assert.equal(Number(refused.headers['content-length']), wasm.raw);
    assert.equal((await rawGet(url + '/index.wasm.br')).status, 404);
    console.log('PASS  brotli precompressed assets with identity fallback');
  } finally { server.close(); }
} finally { await rm(built, {recursive: true, force: true}); }
