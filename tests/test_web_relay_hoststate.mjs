/**
 * 中继房主检查点 /relay/hoststate 回归：
 * - 只有房主 key 可写入/读取，房间不存在或无检查点时返回明确错误；
 * - 覆盖写入按 rev 递增，超限拒绝且不覆盖旧检查点；
 * - 支持与 /relay/send 相同的 {gzip:base64} 压缩请求体；
 * - 房主 leave 后检查点与客席队列保留，用原 key 重连同一房间可继续取回客席消息。
 * 运行：node tests/test_web_relay_hoststate.mjs
 */
import { gzipSync } from 'node:zlib';
import { server, __relayTest } from '../web/relay_server.mjs';

let pass = 0;
let fail = 0;

function check(label, got, want) {
  const ok = JSON.stringify(got) === JSON.stringify(want);
  if (ok) { pass += 1; console.log('PASS  ' + label); }
  else { fail += 1; console.log(`FAIL  ${label}  got=${JSON.stringify(got)} want=${JSON.stringify(want)}`); }
}

async function postJson(base, path, body) {
  const res = await fetch(base + path, {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body),
  });
  let json = null;
  try { json = await res.json(); } catch {}
  return { status: res.status, json };
}

async function getJson(base, path) {
  const res = await fetch(base + path);
  let json = null;
  try { json = await res.json(); } catch {}
  return { status: res.status, json };
}

async function main() {
  check('导出检查点上限', __relayTest.MAX_HOSTSTATE_CHARS >= 2 * 1024 * 1024, true);
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const port = server.address().port;
  const base = `http://127.0.0.1:${port}`;
  const room = 'ROOMHS1';
  const hostKey = 'hostkey12345678';
  const guestKey = 'guestkey12345678';
  try {
    // 首次 host 长轮询 create=1 建房间（首次因在线签名变化立即 200 返回）。
    const created = await fetch(`${base}/relay/poll?room=${room}&key=${hostKey}&role=host&since=0&create=1&guestKey=${guestKey}`);
    await created.text();
    check('中继房创建成功', created.status, 200);

    let r = await getJson(base, `/relay/hoststate?room=${room}&key=${hostKey}`);
    check('新房间无检查点返回 404', r.status, 404);
    check('无检查点错误码', r.json && r.json.error, 'NO_HOSTSTATE');

    r = await postJson(base, '/relay/hoststate', { room, key: 'wrongkey12345678', state: 'x' });
    check('错误房主 key 写入被拒', r.status, 403);

    r = await postJson(base, '/relay/hoststate', { room: 'NOEXIST', key: hostKey, state: 'x' });
    check('不存在的房间写入返回 404', r.status, 404);

    r = await postJson(base, '/relay/hoststate', { room, key: hostKey });
    check('缺少 state 返回 400', r.status, 400);

    const state1 = 'H1J:{"v":1,"seq":3,"snapshot":{"seq":3}}';
    r = await postJson(base, '/relay/hoststate', { room, key: hostKey, state: state1 });
    check('房主写入检查点成功', r.status, 200);
    check('首次写入 rev=1', r.json && r.json.rev, 1);

    r = await getJson(base, `/relay/hoststate?room=${room}&key=${hostKey}`);
    check('房主读回检查点', r.status, 200);
    check('读回内容一致', r.json && r.json.state, state1);
    check('读回 rev 一致', r.json && r.json.rev, 1);
    check('读回带 savedAt', !!(r.json && r.json.savedAt > 0), true);

    r = await getJson(base, `/relay/hoststate?room=${room}&key=wrongkey12345678`);
    check('错误 key 读取被拒', r.status, 403);

    const state2 = 'H1J:{"v":1,"seq":8,"snapshot":{"seq":8}}';
    r = await postJson(base, '/relay/hoststate', { room, key: hostKey, state: state2 });
    check('覆盖写入成功', r.status, 200);
    check('覆盖写入 rev=2', r.json && r.json.rev, 2);

    const big = 'x'.repeat(__relayTest.MAX_HOSTSTATE_CHARS + 1);
    r = await postJson(base, '/relay/hoststate', { room, key: hostKey, state: big });
    check('超限检查点被拒', r.status, 413);
    r = await getJson(base, `/relay/hoststate?room=${room}&key=${hostKey}`);
    check('超限拒绝后保留旧检查点', r.json && r.json.state, state2);
    check('超限拒绝后 rev 不变', r.json && r.json.rev, 2);

    const state3 = 'H1G:压缩内容';
    const payload = JSON.stringify({ room, key: hostKey, state: state3 });
    r = await postJson(base, '/relay/hoststate', { gzip: gzipSync(Buffer.from(payload, 'utf8')).toString('base64') });
    check('gzip 压缩请求体写入成功', r.status, 200);
    check('gzip 写入 rev=3', r.json && r.json.rev, 3);
    r = await getJson(base, `/relay/hoststate?room=${room}&key=${hostKey}`);
    check('gzip 写入内容可读回', r.json && r.json.state, state3);
    check('无客席轮询时在线快照为离线', r.json && r.json.peers && r.json.peers[guestKey] === false, true);
    check('无客席轮询时 peerOnline=false', r.json && r.json.peerOnline, false);

    // 客席轮询后，检查点响应带回在线快照，续开房主可直接补建客席连接。
    const guestPoll = await fetch(`${base}/relay/poll?room=${room}&key=${guestKey}&role=guest&since=0`);
    await guestPoll.text();
    r = await getJson(base, `/relay/hoststate?room=${room}&key=${hostKey}`);
    check('客席轮询后在线快照为在线', r.json && r.json.peers && r.json.peers[guestKey] === true, true);
    check('客席轮询后 peerOnline=true', r.json && r.json.peerOnline, true);

    // 房主暂时离开（刷新页面）：房间与检查点仍保留，客席上行消息继续排队。
    r = await postJson(base, '/relay/leave', { room, role: 'host', key: hostKey });
    check('房主 leave 成功', r.status, 200);
    r = await getJson(base, `/relay/hoststate?room=${room}&key=${hostKey}`);
    check('房主离开后检查点仍可读', r.status, 200);
    check('房主离开后检查点内容不变', r.json && r.json.state, state3);

    r = await postJson(base, '/relay/send', { room, key: guestKey, role: 'guest', messages: ['guest-while-host-away'] });
    check('房主离开期间客席上行可入队', r.status, 200);
    const repoll = await fetch(`${base}/relay/poll?room=${room}&key=${hostKey}&role=host&since=0&create=1&guestKey=${guestKey}`);
    const repollJson = await repoll.json();
    check('原房原 key 可重新接管轮询', repoll.status, 200);
    check('重新接管后取回客席离线期间消息',
      repollJson && Array.isArray(repollJson.messages) && repollJson.messages.includes('guest-while-host-away'), true);
  } finally {
    await new Promise((resolve) => server.close(resolve));
  }
  console.log(`\nRELAY HOSTSTATE  pass=${pass} fail=${fail}`);
  process.exit(fail ? 1 : 0);
}

main().catch((err) => { console.error(err); process.exit(1); });
