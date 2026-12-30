/**
 * 网页大厅等待室「自选换边 + 房主踢人」回归。
 * 运行：node tests/test_web_lobby_switch_side.mjs
 */
import { createLobby } from '../web/relay_lobby.mjs';

const WORK = 'rostov-41';
const SCEN = '2.2';
const SIDE_A = 'axis';
const SIDE_B = 'soviet';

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
  const lobby = createLobby();
  const made = req(lobby, 'lobby_create', {
    player: '房主', workId: WORK, scenarioId: SCEN, contentDigest: 'd1',
    side: SIDE_A, name: '换边房', public: true, seed: 0, maxPerSide: 4,
  });
  check('4V4 建房成功', made.ok, true);
  const code = made.room.code;
  const hostToken = made.token;
  const jb = req(lobby, 'lobby_join', { code, player: '客B', contentDigest: 'd1' });
  const ja2 = req(lobby, 'lobby_join', { code, player: '队友A2', contentDigest: 'd1' });
  check('b 席入席', jb.seat, 'b');
  check('a2 席入席', ja2.seat, 'a2');
  const bToken = jb.token;
  const a2Token = ja2.token;

  // 准备后自选换边：清空全员准备、rev 推进、原凭证继续有效。
  let rev = req(lobby, 'lobby_room', { code, token: hostToken }).room.rev;
  req(lobby, 'lobby_ready', { token: a2Token, ready: true, rev });
  rev = req(lobby, 'lobby_room', { code, token: hostToken }).room.rev;
  const sw = req(lobby, 'lobby_switch_side', { token: a2Token, rev });
  check('队友 a2 可自选换到对面 b2', sw.ok, true);
  check('换边回执带新席位 b2', sw.seat, 'b2');
  check('换边回执带原席位 a2', sw.from, 'a2');
  check('换边回执目标阵营', sw.side, SIDE_B);
  check('原 a2 席已空', sw.room.seats.a2, {});
  check('b2 席是原队友', sw.room.seats.b2.player, '队友A2');
  check('b2 席阵营变为对面', sw.room.seats.b2.side, SIDE_B);
  check('换边后全员准备清空', sw.room.seats.b2.ready, false);
  check('换边推进 rev', sw.room.rev, rev + 1);
  const rdy = req(lobby, 'lobby_ready', { token: a2Token, ready: true, rev: sw.room.rev });
  check('原席位凭证换边后仍有效', rdy.ok, true);

  // 客席 b 换到房主方空出的 a2。
  const swb = req(lobby, 'lobby_switch_side', { token: bToken, rev: rdy.room.rev });
  check('客席 b 可自选换到对面 a2', swb.ok, true);
  check('客席 b 新席位 a2', swb.seat, 'a2');
  check('客席 b 换边后目标阵营', swb.side, SIDE_A);
  check('原 b 席已空', swb.room.seats.b, {});
  check('a2 席仍不是房主身份', swb.room.seats.a2.host, false);

  // 房主不能走自选换边、旧 rev 被拒。
  check('房主不能走自选换边',
    req(lobby, 'lobby_switch_side', { token: hostToken, rev: swb.room.rev }).code, 'NOT_GUEST');
  check('旧 rev 换边被拒',
    req(lobby, 'lobby_switch_side', { token: bToken, rev: rdy.room.rev }).code, 'REV_MISMATCH');

  // 房主踢人：被踢凭证失效，房主席不可踢。
  const kicked = req(lobby, 'lobby_kick', { token: hostToken, seat: 'a2' });
  check('房主可踢走 a2', kicked.ok, true);
  check('被踢凭证失效',
    req(lobby, 'lobby_ready', { token: bToken, ready: true, rev: kicked.room.rev }).code, 'NOT_JOINED');
  check('房主自己不可被踢',
    req(lobby, 'lobby_kick', { token: hostToken, seat: 'a' }).code, 'BAD_SEAT');

  // 对面是 AI：自选换边被拒。
  const aiLobby = createLobby();
  const aiMade = req(aiLobby, 'lobby_create', {
    player: '房主', workId: WORK, scenarioId: SCEN, contentDigest: 'd1',
    side: SIDE_A, name: 'PVE 换边', public: true, seed: 0, maxPerSide: 4,
    aiSides: { [SIDE_B]: 'recruit' },
  });
  check('AI 房建房成功', aiMade.ok, true);
  const aiCode = aiMade.room.code;
  const aiJoin = req(aiLobby, 'lobby_join', {
    code: aiCode, player: '队友', contentDigest: 'd1', side: SIDE_A,
  });
  check('AI 房队友落在 a2', aiJoin.seat, 'a2');
  check('对面是 AI 时换边被拒',
    req(aiLobby, 'lobby_switch_side', { token: aiJoin.token, rev: aiJoin.room.rev }).code,
    'BAD_SIDE');
  // 房主整队换边要保留 PVE：AI 跟随到新的对手方。
  const aiHostSw = req(aiLobby, 'lobby_update', {
    token: aiMade.token, patch: { hostSide: SIDE_B }, rev: aiJoin.room.rev,
  });
  check('AI 房房主自选换边成功', aiHostSw.ok, true);
  check('AI 房换边后房主方翻转', aiHostSw.room.hostSide, SIDE_B);
  check('AI 房换边后 AI 跟随到新对手方', aiHostSw.room.aiSides[SIDE_A], 'recruit');

  // 对手方已有真人时选 PVE：自动把真人并到同方 a2，设置 AI 成功，模式不弹回 PVP。
  const pveLobby = createLobby();
  const pveMade = req(pveLobby, 'lobby_create', {
    player: '房主', workId: WORK, scenarioId: SCEN, contentDigest: 'd1',
    side: SIDE_A, name: '多人PVE', public: true, seed: 0, maxPerSide: 4,
  });
  const pveCode = pveMade.room.code;
  const pveJoin = req(pveLobby, 'lobby_join', {
    code: pveCode, player: '客B', contentDigest: 'd1',
  });
  check('PVE 前客席在 b', pveJoin.seat, 'b');
  const pveAi = req(pveLobby, 'lobby_update', {
    token: pveMade.token, patch: { aiSides: { [SIDE_B]: 'veteran' } }, rev: pveJoin.room.rev,
  });
  check('多人选 PVE 设 AI 成功', pveAi.ok, true);
  check('PVE 模式保留在对手方', pveAi.room.aiSides[SIDE_B], 'veteran');
  check('PVE 并席后客席落同方 a2', pveAi.room.seats.a2.player, '客B');
  check('PVE 并席后原 b 席被 AI 隐藏', Object.prototype.hasOwnProperty.call(pveAi.room.seats, 'b'), false);
  check('PVE 并席后客席凭证指向新席 a2',
    req(pveLobby, 'lobby_room', { code: pveCode, token: pveJoin.token }).seat, 'a2');

  // 1V1 对面无空席：拒绝自选换边。
  const oneLobby = createLobby();
  const oneMade = req(oneLobby, 'lobby_create', {
    player: '房主', workId: WORK, scenarioId: SCEN, contentDigest: 'd1',
    side: SIDE_A, name: '1V1 换边', public: true, seed: 0, maxPerSide: 1,
  });
  const oneJoin = req(oneLobby, 'lobby_join', {
    code: oneMade.room.code, player: '对手', contentDigest: 'd1', side: SIDE_B,
  });
  check('1V1 对面无空席换边被拒',
    req(oneLobby, 'lobby_switch_side', { token: oneJoin.token, rev: oneJoin.room.rev }).code,
    'SIDE_FULL');

  console.log(`\nWEB LOBBY SWITCH/KICK  ${fail === 0 ? 'PASS' : 'FAIL'}  pass=${pass} fail=${fail}`);
  process.exit(fail === 0 ? 0 : 1);
}

main();
