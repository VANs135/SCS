/**
 * 中继队列字节上限回归：单方向队列同时受条数与字符数上限约束，
 * 超限时丢最旧消息、保留最新消息，避免离线席位把内存与持久账本撑爆。
 * 运行：node tests/test_web_relay_queue_limit.mjs
 */
import { __relayTest } from '../web/relay_server.mjs';

let pass = 0;
let fail = 0;

function check(label, got, want) {
  const ok = JSON.stringify(got) === JSON.stringify(want);
  if (ok) { pass += 1; console.log('PASS  ' + label); }
  else { fail += 1; console.log(`FAIL  ${label}  got=${JSON.stringify(got)} want=${JSON.stringify(want)}`); }
}

function main() {
  const t = __relayTest;
  check('导出队列测试接口', !!t && t.MAX_QUEUE_CHARS > 0, true);
  if (!t) { console.log(`\nRELAY QUEUE LIMIT  pass=${pass} fail=${fail}`); process.exit(1); }
  const hostKey = 'hostkey12345678';
  const guestKey = 'guestkey12345678';
  const room = t.newRoom('ROOMQ1', hostKey, guestKey);
  const ch = room.guests.get(guestKey);
  const big = 'x'.repeat(700000);
  for (let i = 0; i < 8; i += 1) t.pushGuestMessage(ch, big + ':' + i);
  check('客席队列字符数不超上限', ch.queueChars <= t.MAX_QUEUE_CHARS, true);
  check('客席队列条数受限', ch.queue.length <= 3, true);
  check('客席保留最新消息', ch.queue[ch.queue.length - 1].text.endsWith(':7'), true);
  check('客席丢掉了旧消息', ch.queue[0].seq > 1, true);
  check('客席队列累计字符记账一致',
    ch.queue.reduce((sum, item) => sum + item.text.length, 0), ch.queueChars);

  for (let i = 0; i < 8; i += 1) t.pushHostMessage(room, big + ':h' + i, guestKey);
  check('房主队列字符数不超上限', room.toHostChars <= t.MAX_QUEUE_CHARS, true);
  check('房主队列条数受限', room.toHost.length <= 3, true);
  check('房主保留最新消息', room.toHost[room.toHost.length - 1].text.endsWith(':h7'), true);
  check('房主丢掉了旧消息', room.toHost[0].seq > 1, true);
  check('房主队列累计字符记账一致',
    room.toHost.reduce((sum, item) => sum + item.text.length, 0), room.toHostChars);

  // 拉取时按游标移除旧项也要同步扣减字符计数，不能越扣越小/漏扣。
  const info = t.computeGuestPoll(room, ch, ch.seq - 1);
  check('客席可取到最新一条', info.messages.length === 1, true);
  check('客席取尾巴后记账一致',
    ch.queue.reduce((sum, item) => sum + item.text.length, 0), ch.queueChars);

  console.log(`\nRELAY QUEUE LIMIT  pass=${pass} fail=${fail}`);
  process.exit(fail ? 1 : 0);
}

main();
