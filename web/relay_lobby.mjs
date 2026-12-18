/**
 * SCS 网页大厅房间账本（Node 零依赖，内存态）。
 *
 * 口径对齐桌面大厅的 scripts/net/lobby_service.gd：
 *   · 六位数字房号；公开房才进大厅列表，私房凭房号加入；
 *   · 可选房间密码（只存 sha256，不下发、不进列表）；
 *   · 席位 a=房主 / b=客席，各带 token；准备、rev、换边提议与桌面同语义；
 *   · 与桌面的区别：网页版开局由房主浏览器裁定，房主在 lobby_start 里提交给客席的
 *     中继邀请，服务端只登记并在 lobby_match 里回给客席。
 */

import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';

const ST_WAITING = 'waiting';
const ST_PLAYING = 'playing';
const ST_CLOSED = 'closed';

/** 各作品阵营表（与 scripts/works/<work>/profile.gd 的 side_ids 一致）。 */
const WORK_SIDES = {
  'rostov-41': ['axis', 'soviet'],
  'it-never-snows': ['allied', 'german'],
  'fallschirmjaeger': ['axis', 'allied'],
  'autumn-for-barbarossa': ['axis', 'soviet'],
};
const ONLINE_TTL_MS = 10000;
const ROOM_IDLE_MS = 30 * 60 * 1000;
const HOST_GONE_MS = 30000;   // 等待中的房间：房主离线超过 30 秒自动解散
const PLAYER_MAX = 16;
const NAME_MAX = 24;
const PASSWORD_MAX = 32;

function sha(text) {
  return createHash('sha256').update(String(text)).digest('hex');
}

function tokenEq(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string' || a === '' || b === '') return false;
  const x = Buffer.from(a, 'utf8');
  const y = Buffer.from(b, 'utf8');
  if (x.length !== y.length) return false;
  return timingSafeEqual(x, y);
}

function newToken() {
  return randomBytes(16).toString('hex');
}

function fail(code, error) {
  return { ok: false, code, error };
}

function sidesFor(workId) {
  return WORK_SIDES[workId] || [];
}

function otherSide(side) {
  if (side === 'axis') return 'soviet';
  if (side === 'soviet') return 'axis';
  if (side === 'allied') return 'german';
  if (side === 'german') return 'allied';
  return '';
}

function opponentFor(workId, side) {
  const list = sidesFor(workId);
  for (const s of list) {
    if (s !== side) return s;
  }
  return otherSide(side);
}

function validSideName(side) {
  return side === 'axis' || side === 'soviet' || side === 'allied' || side === 'german';
}

export function createLobby() {
  /** @type {Map<string, object>} */
  const rooms = new Map();
  /** @type {Map<string, string>} */
  const byCode = new Map();
  let seq = 0;

  function now() {
    return Date.now();
  }

  function seatFilled(seat) {
    return !!seat && Object.keys(seat).length > 0;
  }

  function makeSeat(player, side, host, digest) {
    return {
      player,
      side,
      host,
      ready: false,
      online: true,
      lastSeen: now(),
      token: newToken(),
      resumeToken: newToken(),
      inviteToken: host ? newToken() : '',
      contentDigest: digest,
    };
  }

  function newCode() {
    for (let i = 0; i < 64; i += 1) {
      seq += 1;
      const code = String((now() + seq * 13) % 1000000).padStart(6, '0');
      if (!byCode.has(code)) return code;
    }
    seq += 1;
    return String(seq % 1000000).padStart(6, '0');
  }

  function touch(room) {
    room.updatedAt = now();
  }

  function seatOnline(seat) {
    if (!seatFilled(seat)) return false;
    return seat.online !== false && now() - (seat.lastSeen || 0) <= ONLINE_TTL_MS;
  }

  function resetReady(room) {
    for (const id of ['a', 'b']) {
      const seat = room.seats[id];
      if (seatFilled(seat)) seat.ready = false;
    }
  }

  function findByToken(token) {
    if (!token) return null;
    for (const [roomId, room] of rooms) {
      for (const seat of ['a', 'b']) {
        const s = room.seats[seat];
        if (!seatFilled(s)) continue;
        if (tokenEq(token, s.token) || tokenEq(token, s.resumeToken)) return { roomId, seat };
      }
    }
    return null;
  }

  function markSeatOnline(token) {
    const found = findByToken(token);
    if (!found) return;
    const room = rooms.get(found.roomId);
    const seat = room?.seats?.[found.seat];
    if (seatFilled(seat)) {
      seat.online = true;
      seat.lastSeen = now();
    }
  }

  function publicRoom(room) {
    const seats = {};
    for (const id of ['a', 'b']) {
      const s = room.seats[id];
      if (!seatFilled(s)) {
        seats[id] = {};
        continue;
      }
      seats[id] = {
        seat: id,
        player: s.player,
        side: s.side,
        host: !!s.host,
        ready: !!s.ready,
        online: seatOnline(s),
      };
    }
    return {
      roomId: room.roomId,
      code: room.code,
      name: room.name,
      public: !!room.public,
      hasPassword: !!room.passwordHash,
      workId: room.workId,
      scenarioId: room.scenarioId,
      contentDigest: room.contentDigest,
      seed: room.seed,
      hostSeat: 'a',
      hostSide: room.hostSide,
      guestSide: room.guestSide,
      rev: room.rev,
      swapProposal: { ...(room.swapProposal || {}) },
      state: room.state,
      matchId: room.matchId || '',
      matchError: room.matchError || '',
      seats,
    };
  }

  function listRooms(workFilter) {
    const out = [];
    for (const room of rooms.values()) {
      if (!room.public || room.state === ST_CLOSED) continue;
      if (workFilter && room.workId !== workFilter) continue;
      const p = publicRoom(room);
      delete p.contentDigest;
      out.push(p);
    }
    out.sort((a, b) => String(a.code).localeCompare(String(b.code)));
    return out;
  }

  function createRoom(req) {
    const player = String(req.player || '').trim().slice(0, PLAYER_MAX);
    if (!player) return fail('BAD_PLAYER', '玩家ID不能为空');
    const workId = String(req.workId || '').trim().slice(0, 64);
    const scenarioId = String(req.scenarioId || '').trim().slice(0, 32);
    if (!workId || !scenarioId) return fail('BAD_WORK', '作品或剧本为空');
    const side = String(req.side || '');
    const sides = sidesFor(workId);
    if (sides.length && !sides.includes(side)) return fail('BAD_SIDE', '阵营不合法');
    if (!validSideName(side)) return fail('BAD_SIDE', '阵营不合法');
    const name = String(req.name || '').trim().slice(0, NAME_MAX) || '好友对局';
    const password = String(req.password || '').slice(0, PASSWORD_MAX);
    const digest = String(req.contentDigest || '');
    seq += 1;
    const roomId = `r_${now()}_${seq}`;
    const code = newCode();
    const room = {
      roomId,
      code,
      name,
      public: !!req.public,
      passwordHash: password ? sha(password) : '',
      workId,
      scenarioId,
      contentDigest: digest,
      seed: Number(req.seed || 0),
      hostSide: side,
      guestSide: opponentFor(workId, side),
      swapProposal: {},
      rev: 1,
      state: ST_WAITING,
      matchId: '',
      matchError: '',
      matchInvites: {},
      createdAt: now(),
      updatedAt: now(),
      seats: { a: makeSeat(player, side, true, digest), b: {} },
    };
    rooms.set(roomId, room);
    byCode.set(code, roomId);
    return {
      ok: true,
      room: publicRoom(room),
      seat: 'a',
      token: room.seats.a.token,
      resumeToken: room.seats.a.resumeToken,
    };
  }

  function joinRoom(req) {
    const code = String(req.code || '').trim();
    const roomId = byCode.get(code);
    if (!roomId) return fail('NO_ROOM', '房号不存在');
    const room = rooms.get(roomId);
    if (!room || room.state !== ST_WAITING) return fail('ROOM_CLOSED', '房间已经开局或关闭');
    // 房主已离开（关页/掉线）：房间自动视为解散，不再让新客席加入死房。
    if (seatFilled(room.seats.a) && !seatOnline(room.seats.a)) {
      return fail('ROOM_CLOSED', '房主已离开，房间已关闭');
    }
    const player = String(req.player || '').trim().slice(0, PLAYER_MAX);
    if (!player) return fail('BAD_PLAYER', '玩家ID不能为空');
    const given = String(req.inviteToken || '');
    if (room.passwordHash && sha(given) !== room.passwordHash) {
      return fail('NEED_PASSWORD', '房间需要密码');
    }
    const digest = String(req.contentDigest || '');
    if (digest && room.contentDigest && room.contentDigest !== digest) {
      return fail('PACK_MISMATCH', '作品内容版本与房间不同');
    }
    let empty = '';
    let takeOver = false;
    for (const seat of ['a', 'b']) {
      if (!seatFilled(room.seats[seat])) {
        empty = seat;
        break;
      }
    }
    if (!empty) {
      // 客席占位但已离线：允许顶替；房主席不顶替。
      if (seatFilled(room.seats.b) && !seatOnline(room.seats.b)) {
        empty = 'b';
        takeOver = true;
      }
    }
    if (!empty) return fail('ROOM_FULL', '两席已满，后来者不能顶替');
    room.seats[empty] = makeSeat(
      player,
      empty === 'b' ? room.guestSide : room.hostSide,
      false,
      room.contentDigest,
    );
    room.swapProposal = {};
    room.rev += 1;
    resetReady(room);
    touch(room);
    const joined = room.seats[empty];
    const out = {
      ok: true,
      room: publicRoom(room),
      seat: empty,
      token: joined.token,
      resumeToken: joined.resumeToken,
    };
    if (takeOver) out.tookOver = true;
    return out;
  }

  function setReady(token, ready, rev) {
    const found = findByToken(token);
    if (!found) return fail('NOT_JOINED', '席位凭证无效');
    const room = rooms.get(found.roomId);
    if (room.state !== ST_WAITING) return fail('ROOM_CLOSED', '房间已经开局或关闭');
    if (rev !== room.rev) return fail('REV_MISMATCH', '房间配置已变化，请刷新后重新准备');
    room.seats[found.seat].ready = !!ready;
    touch(room);
    return { ok: true, room: publicRoom(room), seat: found.seat };
  }

  function updateRoom(token, patch, rev) {
    const found = findByToken(token);
    if (!found) return fail('NOT_JOINED', '席位凭证无效');
    const room = rooms.get(found.roomId);
    if (found.seat !== 'a') return fail('NOT_HOST', '只有房主能改房间配置');
    if (room.state !== ST_WAITING) return fail('ROOM_CLOSED', '房间已经开局或关闭');
    if (rev !== room.rev) return fail('REV_MISMATCH', '房间配置已变化，请刷新后重试');

    let nextName = room.name;
    let nextPublic = !!room.public;
    let nextWork = room.workId;
    let nextHostSide = room.hostSide;
    let nextGuestSide = room.guestSide;
    let nextScenario = room.scenarioId;
    let nextDigest = room.contentDigest;
    const guestPresent = seatFilled(room.seats.b);
    const has = (key) => Object.prototype.hasOwnProperty.call(patch, key);

    let reconfig = false;
    if (has('workId')) reconfig = String(patch.workId || '').trim() !== room.workId;
    if (has('scenarioId')) reconfig = reconfig || String(patch.scenarioId || '').trim() !== room.scenarioId;

    let requestedSide = '';
    let changed = false;
    let hostSideChanged = false;
    let workChanged = false;
    let scenarioChanged = false;

    if (has('name')) {
      nextName = String(patch.name || '').trim().slice(0, NAME_MAX);
      if (!nextName) return fail('BAD_NAME', '房名不能为空');
      changed = true;
    }
    if (has('public')) {
      nextPublic = !!patch.public;
      changed = true;
    }
    if (has('workId')) {
      nextWork = String(patch.workId || '').trim();
      if (!nextWork) return fail('BAD_WORK', '作品为空');
      workChanged = true;
      changed = true;
    }
    if (has('hostSide')) {
      requestedSide = String(patch.hostSide || '');
      if (!validSideName(requestedSide)) return fail('BAD_SIDE', '阵营不合法');
      hostSideChanged = true;
      changed = true;
      if (!guestPresent || reconfig || requestedSide === room.hostSide) {
        nextHostSide = requestedSide;
        nextGuestSide = opponentFor(nextWork, requestedSide);
      }
    }
    if (has('scenarioId')) {
      if (!has('contentDigest')) return fail('BAD_CONFIG', '改剧本需要同时提交内容摘要');
      nextScenario = String(patch.scenarioId || '').trim();
      nextDigest = String(patch.contentDigest || '').trim();
      if (!nextScenario) return fail('BAD_WORK', '剧本为空');
      if (!nextDigest) return fail('BAD_CONFIG', '剧本内容摘要为空');
      scenarioChanged = true;
      changed = true;
    } else if (has('contentDigest')) {
      return fail('BAD_CONFIG', '内容摘要只能随剧本一起提交');
    }
    if (workChanged && !scenarioChanged) return fail('BAD_CONFIG', '改作品需要同时提交剧本与内容摘要');

    const targetSides = sidesFor(nextWork);
    if (targetSides.length) {
      if (requestedSide && !targetSides.includes(requestedSide)) {
        return fail('BAD_SIDE', '阵营不属于该作品');
      }
      if (workChanged && !has('hostSide') && !targetSides.includes(nextHostSide)) {
        return fail('BAD_CONFIG', '换作品需同时选阵营');
      }
      if (workChanged && !has('hostSide')) {
        nextGuestSide = opponentFor(nextWork, nextHostSide);
      }
    }
    if (!changed) return fail('BAD_CONFIG', '没有可改的配置');

    room.name = nextName;
    room.public = nextPublic;
    const sideWillChange = hostSideChanged && requestedSide !== room.hostSide;
    const proposalPending = guestPresent && sideWillChange && !reconfig;
    const configApplied = workChanged || scenarioChanged || has('name') || has('public')
      || (sideWillChange && !proposalPending);
    if (hostSideChanged && !proposalPending) {
      room.hostSide = nextHostSide;
      room.guestSide = nextGuestSide;
      if (seatFilled(room.seats.a)) room.seats.a.side = nextHostSide;
      if (seatFilled(room.seats.b)) room.seats.b.side = nextGuestSide;
    }
    if (workChanged || scenarioChanged) {
      room.workId = nextWork;
      room.scenarioId = nextScenario;
      room.contentDigest = nextDigest;
      if (seatFilled(room.seats.a)) room.seats.a.contentDigest = nextDigest;
      if (seatFilled(room.seats.b)) room.seats.b.contentDigest = nextDigest;
      if (workChanged && !has('hostSide') && targetSides.length) {
        room.guestSide = nextGuestSide;
        if (seatFilled(room.seats.b)) room.seats.b.side = nextGuestSide;
      }
    }
    if (proposalPending) {
      room.swapProposal = {
        hostSide: requestedSide,
        guestSide: opponentFor(nextWork, requestedSide),
        at: now(),
      };
    } else if (hostSideChanged || workChanged || scenarioChanged) {
      room.swapProposal = {};
    }
    room.rev += 1;
    touch(room);
    if (configApplied) resetReady(room);
    return { ok: true, room: publicRoom(room), seat: 'a' };
  }

  function replySide(token, accept, rev) {
    const found = findByToken(token);
    if (!found) return fail('NOT_JOINED', '席位凭证无效');
    const room = rooms.get(found.roomId);
    if (found.seat !== 'b') return fail('NOT_GUEST', '只有客席能回应换边提议');
    if (room.state !== ST_WAITING) return fail('ROOM_CLOSED', '房间已经开局或关闭');
    if (rev !== room.rev) return fail('REV_MISMATCH', '房间配置已变化，请刷新后重试');
    const proposal = room.swapProposal || {};
    if (Object.keys(proposal).length === 0) return fail('NO_PROPOSAL', '当前没有换边提议');
    if (accept) {
      const hostSide = String(proposal.hostSide || '');
      const guestSide = String(proposal.guestSide || '');
      if (!hostSide || !guestSide) return fail('BAD_SIDE', '换边提议数据不完整');
      room.hostSide = hostSide;
      room.guestSide = guestSide;
      if (seatFilled(room.seats.a)) room.seats.a.side = hostSide;
      if (seatFilled(room.seats.b)) room.seats.b.side = guestSide;
      resetReady(room);
    }
    room.swapProposal = {};
    room.rev += 1;
    touch(room);
    return { ok: true, room: publicRoom(room), seat: 'b', accepted: !!accept };
  }

  function startMatch(req) {
    const token = String(req.token || '');
    const found = findByToken(token);
    if (!found) return fail('NOT_JOINED', '席位凭证无效');
    const room = rooms.get(found.roomId);
    if (room.state === ST_PLAYING) {
      // 房主重试/重建中继房后可能带来新邀请：允许房主更新客席邀请，
      // 否则客席会继续拿到指向已关闭中继房的旧邀请。
      const retryInvite = String(req.invite || '');
      if (found.seat === 'a' && retryInvite && retryInvite.length <= 8192) {
        room.matchInvites = { ...(room.matchInvites || {}), b: retryInvite };
      }
      return {
        ok: true,
        matchId: room.matchId,
        room: publicRoom(room),
        duplicate: true,
        workId: room.workId,
        scenarioId: room.scenarioId,
        seed: room.seed,
        seats: {
          a: seatFilled(room.seats.a) ? room.seats.a.side : '',
          b: seatFilled(room.seats.b) ? room.seats.b.side : '',
        },
      };
    }
    if (room.state !== ST_WAITING) return fail('ROOM_CLOSED', '房间已关闭');
    if (found.seat !== 'a') return fail('NOT_HOST', '只有房主能开局');
    if (Object.keys(room.swapProposal || {}).length > 0) {
      return fail('SIDE_PENDING', '换边提议还在等对方回应');
    }
    if (!seatFilled(room.seats.b)) return fail('SEAT_EMPTY', '对手席还空着');
    if (!room.seats.a.ready || !room.seats.b.ready) return fail('NOT_READY', '双方都准备后才能开局');
    if (!seatOnline(room.seats.a) || !seatOnline(room.seats.b)) {
      return fail('OFFLINE', '有一席不在线');
    }
    if (String(room.seats.a.contentDigest || '') !== String(room.seats.b.contentDigest || '')) {
      return fail('PACK_MISMATCH', '双方作品内容版本不同');
    }
    const invite = String(req.invite || '');
    if (!invite || invite.length > 8192) return fail('NO_INVITE', '缺少对手的中继邀请');
    seq += 1;
    room.matchId = `m_${now()}_${seq}`;
    room.state = ST_PLAYING;
    room.matchInvites = { b: invite };
    room.matchError = '';
    touch(room);
    return {
      ok: true,
      matchId: room.matchId,
      room: publicRoom(room),
      duplicate: false,
      workId: room.workId,
      scenarioId: room.scenarioId,
      seed: room.seed,
      seats: { a: room.seats.a.side, b: room.seats.b.side },
    };
  }

  function matchForSeat(token) {
    const found = findByToken(token);
    if (!found) return fail('NOT_JOINED', '席位凭证无效');
    const room = rooms.get(found.roomId);
    if (room.state !== ST_PLAYING) return fail('NOT_PLAYING', '房间还没有开局');
    const seat = found.seat;
    const invite = String((room.matchInvites || {})[seat] || '');
    if (!invite) return fail('NO_INVITE', '裁判邀请还没生成，请稍后重试');
    return {
      ok: true,
      matchId: room.matchId,
      workId: room.workId,
      scenarioId: room.scenarioId,
      seed: room.seed,
      seat,
      side: seatFilled(room.seats[seat]) ? room.seats[seat].side : '',
      port: 0,
      invite,
      room: publicRoom(room),
    };
  }

  function setOnline(token, online) {
    const found = findByToken(token);
    if (!found) return fail('NOT_JOINED', '席位凭证无效');
    const room = rooms.get(found.roomId);
    const seat = room.seats[found.seat];
    if (seatFilled(seat)) {
      seat.online = !!online;
      seat.lastSeen = now();
    }
    return { ok: true };
  }

  function closeRoom(token) {
    const found = findByToken(token);
    if (!found) return fail('NOT_JOINED', '席位凭证无效');
    const room = rooms.get(found.roomId);
    if (found.seat !== 'a') return fail('NOT_HOST', '只有房主能关闭房间');
    rooms.delete(found.roomId);
    byCode.delete(room.code);
    return { ok: true, closed: true, code: room.code };
  }

  function leaveRoom(token) {
    const found = findByToken(token);
    if (!found) return fail('NOT_JOINED', '席位凭证无效');
    const room = rooms.get(found.roomId);
    const seatId = found.seat;
    const playing = room.state === ST_PLAYING;
    const seat = room.seats[seatId];
    if (seatFilled(seat)) {
      seat.online = false;
      seat.leftAt = now();
      seat.lastSeen = now();
    }
    if (!playing) {
      room.swapProposal = {};
      room.rev += 1;
      resetReady(room);
    }
    touch(room);
    return { ok: true, kept: true, playing, seat: seatId, room: publicRoom(room), token };
  }

  function rejoinRoom(token) {
    const found = findByToken(token);
    if (!found) return fail('NOT_JOINED', '席位已失效，请用房号或邀请重新加入');
    const room = rooms.get(found.roomId);
    if (room.state === ST_CLOSED) return fail('ROOM_CLOSED', '房间已关闭，请让房主重开');
    const seatId = found.seat;
    const seat = room.seats[seatId];
    if (seatFilled(seat)) {
      seat.online = true;
      delete seat.leftAt;
      seat.lastSeen = now();
    }
    touch(room);
    return {
      ok: true,
      room: publicRoom(room),
      seat: seatId,
      token,
      resumeToken: seatFilled(seat) ? String(seat.resumeToken || '') : '',
    };
  }

  function kickGuest(token) {
    const found = findByToken(token);
    if (!found) return fail('NOT_JOINED', '席位凭证无效');
    const room = rooms.get(found.roomId);
    if (found.seat !== 'a') return fail('NOT_HOST', '只有房主能移除对手');
    if (room.state !== ST_WAITING) return fail('ROOM_CLOSED', '房间已经开局或关闭');
    if (!seatFilled(room.seats.b)) return { ok: true, room: publicRoom(room), empty: true };
    room.seats.b = {};
    room.swapProposal = {};
    room.rev += 1;
    resetReady(room);
    touch(room);
    return { ok: true, room: publicRoom(room) };
  }

  function inviteForHost(token) {
    const found = findByToken(token);
    if (!found) return fail('NOT_JOINED', '席位凭证无效');
    const room = rooms.get(found.roomId);
    if (found.seat !== 'a') return fail('NOT_HOST', '只有房主能生成邀请');
    const host = room.seats.a;
    if (seatFilled(host) && !host.inviteToken) host.inviteToken = newToken();
    touch(room);
    return {
      ok: true,
      code: room.code,
      inviteToken: seatFilled(host) ? String(host.inviteToken || '') : '',
      room: publicRoom(room),
    };
  }

  function prune() {
    const t = now();
    for (const [roomId, room] of rooms) {
      if (room.state === ST_CLOSED) {
        rooms.delete(roomId);
        byCode.delete(room.code);
        continue;
      }
      const a = seatFilled(room.seats.a) ? room.seats.a : null;
      const b = seatFilled(room.seats.b) ? room.seats.b : null;
      if (!a && !b) {
        rooms.delete(roomId);
        byCode.delete(room.code);
        continue;
      }
      // 等待中的房间以房主为锚：房主离线超过阈值（关页/断线）直接解散；
      // 对局中的房间保留到原空闲回收，避免短暂抖动踢掉正在进行的对局。
      if (room.state === ST_WAITING) {
        const hostGone = !a || (!seatOnline(a) && t - (a.lastSeen || 0) > HOST_GONE_MS);
        if (hostGone) {
          rooms.delete(roomId);
          byCode.delete(room.code);
          continue;
        }
      }
      const anyOnline = (a && seatOnline(a)) || (b && seatOnline(b));
      if (!anyOnline && t - (room.updatedAt || t) > ROOM_IDLE_MS) {
        rooms.delete(roomId);
        byCode.delete(room.code);
      }
    }
  }

  function handle(req) {
    prune();
    const type = String(req.type || '');
    const token = String(req.token || '');
    switch (type) {
      case 'lobby_hello':
        return { ok: true, name: 'SCS 网页大厅', protocol: 1, rooms: listRooms(String(req.workFilter || '')) };
      case 'lobby_list':
        return { ok: true, rooms: listRooms(String(req.workFilter || '')) };
      case 'lobby_room': {
        markSeatOnline(token);
        const roomId = byCode.get(String(req.code || ''));
        if (!roomId) return fail('NO_ROOM', '房号不存在');
        const room = rooms.get(roomId);
        if (!room) return fail('NO_ROOM', '房号不存在');
        return { ok: true, room: publicRoom(room) };
      }
      case 'lobby_create': {
        const out = createRoom(req);
        if (out.ok) markSeatOnline(out.token);
        return out;
      }
      case 'lobby_join': {
        const out = joinRoom(req);
        if (out.ok) markSeatOnline(out.token);
        return out;
      }
      case 'lobby_ready':
        markSeatOnline(token);
        return setReady(token, !!req.ready, Number(req.rev));
      case 'lobby_update':
        markSeatOnline(token);
        return updateRoom(token, req.patch && typeof req.patch === 'object' ? req.patch : {}, Number(req.rev));
      case 'lobby_side_reply':
        markSeatOnline(token);
        return replySide(token, !!req.accept, Number(req.rev));
      case 'lobby_match':
        markSeatOnline(token);
        return matchForSeat(token);
      case 'lobby_start':
        markSeatOnline(token);
        return startMatch(req);
      case 'lobby_leave':
        return leaveRoom(token);
      case 'lobby_close':
        return closeRoom(token);
      case 'lobby_rejoin': {
        const out = rejoinRoom(token);
        if (out.ok) markSeatOnline(token);
        return out;
      }
      case 'lobby_kick':
        markSeatOnline(token);
        return kickGuest(token);
      case 'lobby_online':
        markSeatOnline(token);
        return setOnline(token, req.online !== false);
      case 'lobby_invite':
        markSeatOnline(token);
        return inviteForHost(token);
      default:
        return fail('UNKNOWN_TYPE', '大厅不认识这个消息');
    }
  }

  return { handle, listRooms };
}
