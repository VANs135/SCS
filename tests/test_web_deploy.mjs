// node tests/test_web_deploy.mjs <FunctionWeb 源目录>
import assert from 'node:assert/strict';
import {readdir, readFile} from 'node:fs/promises';
import {resolve, join} from 'node:path';
import {pathToFileURL} from 'node:url';
import {once} from 'node:events';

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
} finally { enabled.server.close(); }
