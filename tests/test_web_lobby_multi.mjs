/**
 * 网页大厅 Node 账本回归：多人同方 4V4 / 联机 PVE / 改人数 / 逐席清空 / 房主离开关房 / 逐席邀请。
 * 运行：node tests/test_web_lobby_multi.mjs
 */
import { createLobby } from '../web/relay_lobby.mjs';

let pass = 0;
let fail = 0;

function check(label, got, want) {
  const ok = JSON.stringify(got) === JSON.stringify(want);
  if (ok) {
    pass += 1;
    console.log('PASS  ' + label);
  } else {
    fail += 1;
    console.log(`FAIL  ${label}  got=${JSON.stringify(got)} want=${JSON.stringify(want)}`);
  }
}

function req(lobby, type, fields = {}) {
  return lobby.handle({ protocol: 1, type, reqId: type, ...fields });
}

function main() {
  // 1) 4V4 建房 + 自动入席顺序（先对手 b，再同方队友/对手交替）。
  const lobby = createLobby();
  const made = req(lobby, 'lobby_create', {
    player: '房主', workId: 'rostov-41', scenarioId: '2.2', contentDigest: 'd1',
    side: 'soviet', name: '四V四', public: true, seed: 0, maxPerSide: 4,
  });
  check('4V4 建房成功', made.ok, true);
  const hostToken = made.token;
  const hostRoom = made.room;
  check('4V4 maxPerSide', hostRoom.maxPerSide, 4);
  check('4V4 席位槽 8 个', Object.keys(hostRoom.seats).sort(), ['a', 'a2', 'a3', 'a4', 'b', 'b2', 'b3', 'b4']);
  check('4V4 对角 AI 为空', hostRoom.aiSides, {});
  const code = hostRoom.code;
  const joinOrder = [];
  const tokens = { a: hostToken };
  for (const name of ['客B', '队友A2', '对手B2', '队友A3', '对手B3', '队友A4', '对手B4']) {
    const j = req(lobby, 'lobby_join', { code, player: name, contentDigest: 'd1' });
    joinOrder.push(j.seat);
    if (j.ok) tokens[j.seat] = j.token;
  }
  check('自动入席顺序 b/a2/b2/a3/b3/a4/b4', joinOrder, ['b', 'a2', 'b2', 'a3', 'b3', 'a4', 'b4']);
  const full = req(lobby, 'lobby_join', { code, player: '第九人', contentDigest: 'd1' });
  check('满 8 人拒绝 ROOM_FULL', full.code, 'ROOM_FULL');
  const full4 = req(lobby, 'lobby_join', { code, player: '第九人', contentDigest: 'd1', side: 'soviet' });
  check('指定方满员提示该方已满', full4.error, '该方席位已满，后来者不能顶替');

  // 2) 逐席清空与人数缩小/扩容。
  const kickB2 = req(lobby, 'lobby_kick', { token: hostToken, seat: 'b2' });
  check('房主清空 b2 成功', kickB2.ok, true);
  check('清空回执带席位', kickB2.seat, 'b2');
  const kickA = req(lobby, 'lobby_kick', { token: hostToken, seat: 'a' });
  check('不能清空房主 a', kickA.code, 'BAD_SEAT');
  const revNow = req(lobby, 'lobby_room', { code, token: hostToken }).room.rev;
  const shrink = req(lobby, 'lobby_update', { token: hostToken, patch: { maxPerSide: 2 }, rev: revNow });
  check('高番号席位有人时不能缩小', shrink.code, 'SEAT_TAKEN');
  req(lobby, 'lobby_kick', { token: hostToken, seat: 'b3' });
  req(lobby, 'lobby_kick', { token: hostToken, seat: 'a3' });
  req(lobby, 'lobby_kick', { token: hostToken, seat: 'b4' });
  req(lobby, 'lobby_kick', { token: hostToken, seat: 'a4' });
  const rev2 = req(lobby, 'lobby_room', { code, token: hostToken }).room.rev;
  const shrink2 = req(lobby, 'lobby_update', { token: hostToken, patch: { maxPerSide: 2 }, rev: rev2 });
  check('清空高番号后可缩小到 2V2', shrink2.ok, true);
  check('缩容后只剩 4 席', Object.keys(shrink2.room.seats).sort(), ['a', 'a2', 'b', 'b2']);
  const rev3 = shrink2.room.rev;
  const grow = req(lobby, 'lobby_update', { token: hostToken, patch: { maxPerSide: 3 }, rev: rev3 });
  check('扩容到 3V3 补齐空席', Object.keys(grow.room.seats).sort(), ['a', 'a2', 'a3', 'b', 'b2', 'b3']);

  // 3) 换边提议由对家方任意 b 系席位回应；同方队友不能回应。
  const guestB = req(lobby, 'lobby_join', { code, player: '对手B3', contentDigest: 'd1', side: 'axis' });
  check('指定阵营入席当前为空的最前对手席 b2', guestB.seat, 'b2');
  tokens.b3 = guestB.token;
  const revSide = guestB.room.rev;
  const propose = req(lobby, 'lobby_update', { token: hostToken, patch: { hostSide: 'axis' }, rev: revSide });
  check('有对手在座时换边只生成提议', propose.ok, true);
  check('换边提议未立即生效', propose.room.hostSide, 'soviet');
  const wrongReply = req(lobby, 'lobby_side_reply', { token: tokens.a2, accept: true, rev: propose.room.rev });
  check('同方队友不能回应换边', wrongReply.code, 'NOT_GUEST');
  const guestReply = req(lobby, 'lobby_side_reply', { token: tokens.b3, accept: true, rev: propose.room.rev });
  check('对家方 b3 可同意换边', guestReply.ok, true);
  check('换边后房主执 axis', guestReply.room.hostSide, 'axis');
  check('换边后客方执 soviet', guestReply.room.guestSide, 'soviet');

  // 4) 房主离开等待室 = 立即解散房间。
  const left = req(lobby, 'lobby_leave', { token: hostToken });
  check('等待室房主离开返回 closed', left.closed, true);
  check('等待室房主离开不保留席位', left.kept, false);
  const gone = req(lobby, 'lobby_room', { code, token: hostToken });
  check('关房后 room_info 得 NO_ROOM', gone.code, 'NO_ROOM');
  check('关房后公开列表不再显示', req(lobby, 'lobby_list', {}).rooms.some((r) => r.code === code), false);

  // 5) 联机 PVE：只有房主一人时无需邀请也可开局；有同方队友则需队友的中继邀请。
  const pve = req(lobby, 'lobby_create', {
    player: '房主', workId: 'rostov-41', scenarioId: '2.2', contentDigest: 'd1',
    side: 'axis', name: 'PVE', public: true, maxPerSide: 2,
    aiSides: { soviet: 'recruit' },
  });
  check('PVE 建房成功', pve.ok, true);
  check('PVE 记录 AI 阵营', pve.room.aiSides, { soviet: 'recruit' });
  check('PVE 隐藏对手方席位', Object.keys(pve.room.seats).sort(), ['a', 'a2']);
  const pveHost = pve.token;
  const pveRev = pve.room.rev;
  const pveReady = req(lobby, 'lobby_ready', { token: pveHost, ready: true, rev: pveRev });
  check('PVE 房主准备', pveReady.ok, true);
  const pveStart = req(lobby, 'lobby_start', { token: pveHost, invites: {} });
  check('PVE 仅房主可无邀请开局', pveStart.ok, true);
  check('PVE 开局返回 AI 配置', pveStart.aiSides, { soviet: 'recruit' });
  check('PVE 开局返回人类席位', pveStart.seats, { a: 'axis' });

  // PVE + 同方队友：2V2 但对手是 AI，队友坐 a2。
  const pve2 = req(lobby, 'lobby_create', {
    player: '房主', workId: 'rostov-41', scenarioId: '2.2', contentDigest: 'd1',
    side: 'axis', name: 'PVE 队友', public: true, maxPerSide: 2,
    aiSides: { soviet: 'recruit' },
  });
  const code2 = pve2.room.code;
  const mate = req(lobby, 'lobby_join', { code: code2, player: '队友', contentDigest: 'd1' });
  check('PVE 队友自动补到同方 a2', mate.seat, 'a2');
  check('PVE 指定 AI 方不可加入', req(lobby, 'lobby_join', {
    code: code2, player: '闯入者', contentDigest: 'd1', side: 'soviet',
  }).code, 'BAD_SIDE');
  req(lobby, 'lobby_ready', { token: pve2.token, ready: true, rev: mate.room.rev });
  const mateRoom = req(lobby, 'lobby_room', { code: code2, token: mate.token }).room;
  req(lobby, 'lobby_ready', { token: mate.token, ready: true, rev: mateRoom.rev });
  const mateLatest = req(lobby, 'lobby_room', { code: code2, token: pve2.token }).room;
  const noInvite = req(lobby, 'lobby_start', { token: pve2.token, invites: {} });
  check('有远端队友时缺邀请拒绝', noInvite.code, 'NO_INVITE');
  const teammateInvite = 'SCS1:MATE';
  const started2 = req(lobby, 'lobby_start', {
    token: pve2.token, invites: { a2: teammateInvite },
  });
  check('PVE 队友局开局成功', started2.ok, true);
  check('PVE 队友局返回全部人类席位', started2.seats, { a: 'axis', a2: 'axis' });
  const mateMatch = req(lobby, 'lobby_match', { token: mate.token });
  check('队友取到本席邀请', mateMatch.invite, teammateInvite);
  check('队友 match_info 席位 a2', mateMatch.seat, 'a2');
  const hostMatch = req(lobby, 'lobby_match', { token: pve2.token });
  check('房主本席无中继邀请（本机席位）', hostMatch.code, 'NO_INVITE');
  const dup = req(lobby, 'lobby_start', {
    token: pve2.token, invites: { a2: 'SCS1:MATE2' },
  });
  check('重复开局更新队友邀请', req(lobby, 'lobby_match', { token: mate.token }).invite, 'SCS1:MATE2');

  // 6) PVP 2V2：两席邀请缺一不可，且各席只拿到自己的邀请。
  const pvp = req(lobby, 'lobby_create', {
    player: '房主', workId: 'rostov-41', scenarioId: '2.2', contentDigest: 'd1',
    side: 'soviet', name: '2V2', public: true, maxPerSide: 2,
  });
  const code3 = pvp.room.code;
  const g1 = req(lobby, 'lobby_join', { code: code3, player: '对手1', contentDigest: 'd1' });
  const g2 = req(lobby, 'lobby_join', { code: code3, player: '对手2', contentDigest: 'd1', side: 'axis' });
  check('2V2 指定对手阵营第二人落 b2', g2.seat, 'b2');
  req(lobby, 'lobby_ready', { token: pvp.token, ready: true, rev: g2.room.rev });
  let rcur = req(lobby, 'lobby_room', { code: code3, token: g1.token }).room;
  req(lobby, 'lobby_ready', { token: g1.token, ready: true, rev: rcur.rev });
  rcur = req(lobby, 'lobby_room', { code: code3, token: g2.token }).room;
  req(lobby, 'lobby_ready', { token: g2.token, ready: true, rev: rcur.rev });
  const onlyOne = req(lobby, 'lobby_start', { token: pvp.token, invites: { b: 'SCS1:B' } });
  check('2V2 缺 b2 邀请拒绝', onlyOne.code, 'NO_INVITE');
  const ok2 = req(lobby, 'lobby_start', {
    token: pvp.token, invites: { b: 'SCS1:B', b2: 'SCS1:B2' },
  });
  check('2V2 邀请齐全开局成功', ok2.ok, true);
  check('b 拿到自己的邀请', req(lobby, 'lobby_match', { token: g1.token }).invite, 'SCS1:B');
  check('b2 拿到自己的邀请', req(lobby, 'lobby_match', { token: g2.token }).invite, 'SCS1:B2');
  check('b 看不到 b2 的邀请', req(lobby, 'lobby_match', { token: g1.token }).invite === 'SCS1:B2', false);

  // 7) 网页密码房多席：所有席位共用房间密码；无密码/错密码拒绝。
  const pw = req(lobby, 'lobby_create', {
    player: '房主', workId: 'rostov-41', scenarioId: '2.2', contentDigest: 'd1',
    side: 'soviet', name: '密码2V2', public: true, maxPerSide: 2, password: '2468',
  });
  const pwCode = pw.room.code;
  check('密码房标记 hasPassword', pw.room.hasPassword, true);
  check('无密码加入拒绝', req(lobby, 'lobby_join', {
    code: pwCode, player: '客', contentDigest: 'd1',
  }).code, 'NEED_PASSWORD');
  check('错密码加入拒绝', req(lobby, 'lobby_join', {
    code: pwCode, player: '客', contentDigest: 'd1', inviteToken: '0000',
  }).code, 'NEED_PASSWORD');
  const pwJoin = req(lobby, 'lobby_join', {
    code: pwCode, player: '客', contentDigest: 'd1', inviteToken: '2468',
  });
  check('对密码入席', pwJoin.ok, true);
  check('密码房客席 b', pwJoin.seat, 'b');

  // 8) AI 配置校验与设置。
  const badAi = req(lobby, 'lobby_update', {
    token: pw.token, patch: { aiSides: { soviet: 'recruit' } }, rev: pwJoin.room.rev,
  });
  check('不能把房主方设为 AI', badAi.code, 'BAD_SIDE');
  const aiMoved = req(lobby, 'lobby_update', {
    token: pw.token, patch: { aiSides: { axis: 'recruit' } }, rev: pwJoin.room.rev,
  });
  check('对手方有真人时选 AI 自动并到同方', aiMoved.ok, true);
  check('并席后原 b 席空出（AI 方席位隐藏）',
    Object.prototype.hasOwnProperty.call(aiMoved.room.seats, 'b'), false);
  check('并席后客席在 a2', aiMoved.room.seats.a2.player, '客');
  check('并席后 AI 配置写入对手方', aiMoved.room.aiSides, { axis: 'recruit' });
  check('并席后 AI 方席位隐藏', Object.keys(aiMoved.room.seats).sort(), ['a', 'a2']);
  check('并席后客席凭证仍指向新席 a2',
    req(lobby, 'lobby_room', { code: pwCode, token: pwJoin.token }).seat, 'a2');
  req(lobby, 'lobby_kick', { token: pw.token, seat: 'a2' });
  const curPw = req(lobby, 'lobby_room', { code: pwCode, token: pw.token }).room;
  const aiOk = req(lobby, 'lobby_update', {
    token: pw.token, patch: { aiSides: { axis: 'recruit' } }, rev: curPw.rev,
  });
  check('清空对手后可设为 AI', aiOk.ok, true);
  check('AI 配置写入房间', aiOk.room.aiSides, { axis: 'recruit' });
  check('AI 方席位隐藏', Object.keys(aiOk.room.seats).sort(), ['a', 'a2']);

  console.log(`\n${pass} passed, ${fail} failed`);
  process.exit(fail === 0 ? 0 : 1);
}

main();
