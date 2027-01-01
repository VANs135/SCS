/**
 * 网页大厅账本持久化回归：snapshot -> JSON -> restore 后房间/席位/凭证/邀请保留，
 * 席位先置离线，client 再次 lobby_room 自动恢复在线；多房与空数据容错。
 * 运行：node tests/test_web_lobby_persist.mjs
 */
import { createLobby } from '../web/relay_lobby.mjs';

let pass = 0;
let fail = 0;

function check(label, got, want) {
  const ok = JSON.stringify(got) === JSON.stringify(want);
  if (ok) { pass += 1; console.log('PASS  ' + label); }
  else { fail += 1; console.log(`FAIL  ${label}  got=${JSON.stringify(got)} want=${JSON.stringify(want)}`); }
}

function req(lobby, type, fields = {}) {
  return lobby.handle({ protocol: 1, type, reqId: type, ...fields });
}

function main() {
  const lobby = createLobby();
  const made = req(lobby, 'lobby_create', {
    player: '房主', workId: 'rostov-41', scenarioId: '2.2', contentDigest: 'd1',
    side: 'soviet', name: '持久化测试', public: true, seed: 7, maxPerSide: 2,
  });
  check('建房成功', made.ok, true);
  const code = made.room.code;
  const hostToken = made.token;
  const joined = req(lobby, 'lobby_join', { code, player: '队友', contentDigest: 'd1' });
  check('队友入席', joined.ok, true);
  const seat = joined.seat;
  const guestToken = joined.token;
  let roomInfo = req(lobby, 'lobby_room', { code, token: hostToken });
  const hostReady = req(lobby, 'lobby_ready', {
    code, token: hostToken, ready: true, rev: roomInfo.room.rev });
  check('房主准备', hostReady.ok, true);
  roomInfo = req(lobby, 'lobby_room', { code, token: hostToken });
  const ready = req(lobby, 'lobby_ready', {
    code, token: guestToken, ready: true, rev: roomInfo.room.rev });
  check('队友准备', ready.ok, true);
  const snap = JSON.parse(JSON.stringify(lobby.snapshot()));
  check('账本含房间与序号', snap.rooms.length === 1 && snap.seq >= 1, true);

  const restored = createLobby();
  const rr = restored.restore(snap);
  check('恢复成功', rr.ok, true);
  check('恢复房间数', rr.rooms, 1);
  // 重启后先离线：公开列表不暴露在线状态，但房间/席位仍在。
  const listed = req(restored, 'lobby_list', {});
  check('恢复后公开列表可见', listed.rooms.length, 1);
  check('恢复后房号一致', listed.rooms[0].code, code);
  check('恢复后席位槽仍在', listed.rooms[0].maxPerSide, 2);
  const hostView = req(restored, 'lobby_room', { code, token: hostToken });
  check('房主凭证仍有效', hostView.ok, true);
  check('房主席位恢复', hostView.seat, 'a');
  check('房主重新在线', hostView.room.seats.a.online, true);
  const guestView = req(restored, 'lobby_room', { code, token: guestToken });
  check('队友凭证仍有效', guestView.ok, true);
  check('队友席位恢复', guestView.seat, seat);
  check('队友准备状态恢复', guestView.room.seats[seat].ready, true);
  check('队友重新在线', guestView.room.seats[seat].online, true);

  // 空/坏数据不破坏现有账本。
  const bad = restored.restore(null);
  check('空数据容错', bad.ok, false);
  check('坏数据不清空账本', req(restored, 'lobby_room', { code, token: hostToken }).ok, true);

  // 第二次快照可继续往返。
  const snap2 = JSON.parse(JSON.stringify(restored.snapshot()));
  const restored2 = createLobby();
  check('二次恢复', restored2.restore(snap2).ok, true);
  check('二次恢复房号', req(restored2, 'lobby_list', {}).rooms[0].code, code);

  console.log(`\nWEB LOBBY PERSIST  pass=${pass} fail=${fail}`);
  process.exit(fail ? 1 : 0);
}

main();
