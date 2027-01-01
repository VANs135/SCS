/**
 * SCS 网页大厅房间账本（Node 零依赖，内存态）。
 *
 * 口径对齐桌面大厅的 scripts/net/lobby_service.gd：
 *   · 六位数字房号；公开房才进大厅列表，私房凭房号（网页为可选密码）；
 *   · 席位按 maxPerSide 生成 a/a2..a4 与 b/b2..b4（1V1 只用 a/b）；
 *   · 支持同方多人共享指挥与联机 PVE（对手方设为 AI，不占人类席位）；
 *   · 准备、rev、换边提议与桌面同语义；
 *   · 与桌面的区别：网页版开局由房主浏览器裁定，房主在 lobby_start 里提交给各远端人类
 *     席位的中继邀请（invites 或旧的单个 invite），服务端只登记并在 lobby_match 里按席回给客席。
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
const MAX_PER_SIDE = 4;
const PLAYER_MAX = 16;
const NAME_MAX = 24;
const PASSWORD_MAX = 32;
const INVITE_MAX = 8192;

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

function seatFilled(seat) {
  return !!seat && Object.keys(seat).length > 0;
}

function seatPrefix(seatId) {
  return String(seatId).startsWith('a') ? 'a' : 'b';
}

function seatIndex(seatId) {
  const id = String(seatId);
  if (id.length <= 1) return 1;
  const n = Number.parseInt(id.slice(1), 10);
  return Number.isFinite(n) && n > 0 ? n : 1;
}

function slotIdsFor(perSide) {
  const out = [];
  for (const prefix of ['a', 'b']) {
    for (let i = 0; i < perSide; i += 1) {
      out.push(i === 0 ? prefix : `${prefix}${i + 1}`);
    }
  }
  return out;
}

function hasOwn(obj, key) {
  return Object.prototype.hasOwnProperty.call(obj || {}, key);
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

  function sideOfSlot(room, slot) {
    return seatPrefix(slot) === 'a' ? String(room.hostSide || '') : String(room.guestSide || '');
  }

  function setSideSlots(room, hostSide, guestSide) {
    for (const seatId of Object.keys(room.seats)) {
      const s = room.seats[seatId];
      if (!seatFilled(s)) continue;
      s.side = seatPrefix(seatId) === 'a' ? hostSide : guestSide;
    }
  }

  function resetReady(room) {
    for (const seatId of Object.keys(room.seats)) {
      const s = room.seats[seatId];
      if (seatFilled(s)) s.ready = false;
    }
  }

  function occupiedSeatIds(room) {
    const out = [];
    const perSide = Number(room.maxPerSide || 1);
    for (const slot of slotIdsFor(perSide)) {
      if (room.seats && room.seats[slot] && seatFilled(room.seats[slot])) out.push(slot);
    }
    for (const seatId of Object.keys(room.seats || {})) {
      if (!out.includes(seatId) && seatFilled(room.seats[seatId])) out.push(seatId);
    }
    return out;
  }

  function occupiedSeatsMap(room) {
    const out = {};
    for (const seatId of occupiedSeatIds(room)) {
      out[seatId] = String(room.seats[seatId].side || '');
    }
    return out;
  }

  function occupiedOnSide(room, side) {
    let n = 0;
    for (const seatId of occupiedSeatIds(room)) {
      if (String(room.seats[seatId].side || '') === side) n += 1;
    }
    return n;
  }

  /** 对手方（b 系）是否有真人入席；同方队友 a2..a4 不参与换边同意。 */
  function hasGuest(room) {
    for (const seatId of occupiedSeatIds(room)) {
      if (seatPrefix(seatId) === 'b') return true;
    }
    return false;
  }

  /**
   * 可被玩家加入/顶替的席位槽（跳过 AI 方的槽），按“哪边人少补哪边”的顺序：
   * 先对手方 b，再房主方队友 a2，再 b2、a3、b3、a4、b4（1V1 时只有 [b]）。
   */
  function humanSlotIds(room) {
    const ai = room.aiSides || {};
    const aSlots = [];
    const bSlots = [];
    for (const slot of slotIdsFor(Number(room.maxPerSide || 1))) {
      if (!room.seats || !hasOwn(room.seats, slot) || slot === 'a') continue;
      if (hasOwn(ai, sideOfSlot(room, slot))) continue;
      if (seatPrefix(slot) === 'b') bSlots.push(slot);
      else aSlots.push(slot);
    }
    const out = [];
    if (bSlots.length) out.push(bSlots.shift());
    while (bSlots.length || aSlots.length) {
      if (aSlots.length) out.push(aSlots.shift());
      if (bSlots.length) out.push(bSlots.shift());
    }
    return out;
  }

  function hasEmptyHumanSlot(room) {
    for (const slot of humanSlotIds(room)) {
      if (slot === 'a') continue;
      if (!seatFilled(room.seats[slot])) return true;
    }
    return false;
  }

  function findByToken(token) {
    if (!token) return null;
    for (const [roomId, room] of rooms) {
      for (const seatId of Object.keys(room.seats || {})) {
        const s = room.seats[seatId];
        if (!seatFilled(s)) continue;
        if (tokenEq(token, s.token) || tokenEq(token, s.resumeToken)) return { roomId, seat: seatId };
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
    const ai = room.aiSides || {};
    const perSide = Number(room.maxPerSide || 1);
    for (const slot of slotIdsFor(perSide)) {
      const s = room.seats[slot];
      const side = sideOfSlot(room, slot);
      if (hasOwn(ai, side)) continue;
      if (!seatFilled(s)) {
        seats[slot] = {};
        continue;
      }
      seats[slot] = {
        seat: slot,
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
      maxPerSide: perSide,
      aiSides: { ...(room.aiSides || {}) },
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
    const rawPerSide = Number(req.maxPerSide ?? 1);
    const perSide = Math.min(MAX_PER_SIDE, Math.max(1, Number.isFinite(rawPerSide) ? Math.trunc(rawPerSide) : 1));
    const ai = {};
    if (req.aiSides !== undefined) {
      if (!req.aiSides || typeof req.aiSides !== 'object' || Array.isArray(req.aiSides)) {
        return fail('BAD_CONFIG', 'aiSides 必须是 {阵营: 难度}');
      }
      for (const [rawSide, rawDiff] of Object.entries(req.aiSides)) {
        const aiSide = String(rawSide);
        const difficulty = String(rawDiff ?? '').trim();
        if (sides.length && !sides.includes(aiSide)) return fail('BAD_SIDE', 'AI 阵营不属于该作品');
        if (aiSide === side) return fail('BAD_SIDE', '房主所在方不能设为 AI');
        if (aiSide !== opponentFor(workId, side)) return fail('BAD_SIDE', '只有对手方可以设为 AI');
        if (!difficulty) return fail('BAD_CONFIG', 'AI 难度为空');
        ai[aiSide] = difficulty;
      }
    }
    const name = String(req.name || '').trim().slice(0, NAME_MAX) || '好友对局';
    const password = String(req.password || '').slice(0, PASSWORD_MAX);
    const digest = String(req.contentDigest || '');
    seq += 1;
    const roomId = `r_${now()}_${seq}`;
    const code = newCode();
    const seats = {};
    for (const slot of slotIdsFor(perSide)) {
      seats[slot] = slot === 'a' ? makeSeat(player, side, true, digest) : {};
    }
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
      maxPerSide: perSide,
      aiSides: ai,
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
      seats,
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
    const ai = room.aiSides || {};
    const sidePref = String(req.side || '');
    let slots = humanSlotIds(room);
    if (sidePref !== '') {
      if (hasOwn(ai, sidePref)) return fail('BAD_SIDE', '该阵营已设为 AI，不能加入');
      if (sidePref !== room.hostSide && sidePref !== room.guestSide) {
        return fail('BAD_SIDE', '阵营不合法');
      }
      slots = slots.filter((slot) => sideOfSlot(room, slot) === sidePref);
    }
    let empty = '';
    let takeOver = false;
    for (const slot of slots) {
      if (slot === 'a') continue;
      if (!seatFilled(room.seats[slot])) {
        empty = slot;
        break;
      }
    }
    if (!empty) {
      // 席位占位但已离线：允许顶替；房主席不顶替。
      for (const slot of slots) {
        if (slot === 'a') continue;
        const s = room.seats[slot];
        if (seatFilled(s) && !seatOnline(s)) {
          empty = slot;
          takeOver = true;
          break;
        }
      }
    }
    if (!empty) {
      if (sidePref !== '') return fail('ROOM_FULL', '该方席位已满，后来者不能顶替');
      if (Number(room.maxPerSide || 1) <= 1) return fail('ROOM_FULL', '两席已满，后来者不能顶替');
      return fail('ROOM_FULL', '席位已满，后来者不能顶替');
    }
    room.seats[empty] = makeSeat(player, sideOfSlot(room, empty), false, room.contentDigest);
    room.swapProposal = {};
    if (!room.public && !hasEmptyHumanSlot(room)) {
      // 私房人类席位坐满就吊销房主邀请，避免后来者继续使用。
      const hostSeat = room.seats.a;
      hostSeat.inviteToken = '';
    }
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
    let nextAi = { ...(room.aiSides || {}) };
    let aiChanged = false;
    const curPerSide = Number(room.maxPerSide || 1);
    let nextPerSide = curPerSide;
    let perSideChanged = false;
    const guestPresent = hasGuest(room);
    const has = (key) => hasOwn(patch, key);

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
    if (has('aiSides')) {
      const rawAi = patch.aiSides;
      if (!rawAi || typeof rawAi !== 'object' || Array.isArray(rawAi)) {
        return fail('BAD_CONFIG', 'aiSides 必须是 {阵营: 难度}');
      }
      nextAi = {};
      for (const [rawSide, rawDiff] of Object.entries(rawAi)) {
        const aiSide = String(rawSide);
        const difficulty = String(rawDiff ?? '').trim();
        if (!difficulty) return fail('BAD_CONFIG', 'AI 难度为空');
        nextAi[aiSide] = difficulty;
      }
      aiChanged = true;
      changed = true;
    }
    if (has('maxPerSide')) {
      // 每方人数 1–4（1V1–4V4）：可在等待室随时调整席位槽。
      const rawPs = patch.maxPerSide;
      if (typeof rawPs !== 'number' || !Number.isFinite(rawPs)) {
        return fail('BAD_CONFIG', '每方人数必须是 1–4');
      }
      const ps = Math.trunc(rawPs);
      if (ps < 1 || ps > MAX_PER_SIDE) {
        return fail('BAD_CONFIG', '每方人数只能是 1–4（1V1–4V4）');
      }
      if (ps < curPerSide) {
        for (const seatId of Object.keys(room.seats)) {
          if (seatIndex(seatId) <= ps) continue;
          if (seatFilled(room.seats[seatId])) {
            return fail('SEAT_TAKEN', `席位 ${String(seatId).toUpperCase()} 还有玩家在座，不能缩小人数`);
          }
        }
      }
      if (ps !== curPerSide) {
        nextPerSide = ps;
        perSideChanged = true;
      }
      changed = true;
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

    const sideWillChange = hostSideChanged && requestedSide !== room.hostSide;
    const proposalPending = guestPresent && sideWillChange && !reconfig;
    const oldGuestSide = String(room.guestSide || '');
    if (proposalPending && aiChanged) {
      return fail('SIDE_PENDING', '换边提议还在等对方回应，不能改 AI 配置');
    }
    // 显式提交 aiSides 时严格校验；随换作品/换边带出来的旧 AI 由下面清理，不拦。
    const sideReassigned = (hostSideChanged && !proposalPending)
      || (workChanged && !has('hostSide') && targetSides.length > 0);
    const futureGuestSide = sideReassigned ? nextGuestSide : String(room.guestSide || '');
    const aiSeatMoves = {};
    if (has('aiSides')) {
      for (const aiSide of Object.keys(nextAi)) {
        if (targetSides.length && !targetSides.includes(aiSide)) {
          return fail('BAD_SIDE', 'AI 阵营不属于该作品');
        }
        if (aiSide === nextHostSide) return fail('BAD_SIDE', '房主所在方不能设为 AI');
        if (aiSide !== opponentFor(nextWork, nextHostSide)) {
          return fail('BAD_SIDE', '只有对手方可以设为 AI');
        }
        // 按改配置后的席位方判断占用：整队换边/换作品时 a 系归新东家方、b 系归新对手方。
        let occSeats = [];
        for (const sid of occupiedSeatIds(room)) {
          if (sideReassigned) {
            if (seatPrefix(sid) === 'b' && aiSide === futureGuestSide) occSeats.push(sid);
          } else if (String(room.seats[sid].side || '') === aiSide) {
            occSeats.push(sid);
          }
        }
        if (occSeats.length > 0) {
          // 只选模式（不动作品/剧本/阵营）时，自动把对手方真人并到同方空席，保持多人 PVE 可选。
          if (sideReassigned || workChanged || scenarioChanged) {
            return fail('SEAT_TAKEN', '该方还有玩家在座，不能设为 AI');
          }
          const freeSlots = slotIdsFor(nextPerSide).filter((slot) => {
            if (slot === 'a' || seatPrefix(slot) !== 'a') return false;
            return !seatFilled(room.seats[slot]);
          });
          if (occSeats.length > freeSlots.length) {
            return fail('SEAT_TAKEN', '同方席位不足，无法把对手方玩家并到同方设 AI；请先调大人数');
          }
          occSeats.forEach((sid, i) => { aiSeatMoves[sid] = freeSlots[i]; });
        }
      }
    }

    room.name = nextName;
    room.public = nextPublic;
    if (perSideChanged) {
      const resized = {};
      for (const slot of slotIdsFor(nextPerSide)) {
        resized[slot] = hasOwn(room.seats, slot) ? room.seats[slot] : {};
      }
      room.seats = resized;
      room.maxPerSide = nextPerSide;
    }
    const configApplied = workChanged || scenarioChanged || aiChanged || perSideChanged
      || has('name') || has('public') || (sideWillChange && !proposalPending);
    if (hostSideChanged && !proposalPending) {
      room.hostSide = nextHostSide;
      room.guestSide = nextGuestSide;
      setSideSlots(room, nextHostSide, nextGuestSide);
    }
    if (workChanged || scenarioChanged) {
      room.workId = nextWork;
      room.scenarioId = nextScenario;
      room.contentDigest = nextDigest;
      for (const seatId of Object.keys(room.seats)) {
        const s = room.seats[seatId];
        if (seatFilled(s)) s.contentDigest = nextDigest;
      }
      if (workChanged && !has('hostSide') && targetSides.length) {
        room.guestSide = nextGuestSide;
        setSideSlots(room, room.hostSide, nextGuestSide);
      }
    }
    if (Object.keys(aiSeatMoves).length > 0) {
      for (const [oldSlot, newSlot] of Object.entries(aiSeatMoves)) {
        const movedSeat = { ...room.seats[oldSlot], side: room.hostSide, ready: false, online: true, lastSeen: now() };
        delete movedSeat.leftAt;
        room.seats[newSlot] = movedSeat;
        room.seats[oldSlot] = {};
      }
    }
    if (aiChanged || workChanged || scenarioChanged || (hostSideChanged && !proposalPending)) {
      const cleanAi = {};
      for (const rawSide of Object.keys(nextAi)) {
        let aiSide = String(rawSide);
        // 整队换边（房主自选换边）时，原对手方 AI 跟着换到新的对手方，保持联机 PVE 模式。
        if (hostSideChanged && !proposalPending && aiSide === oldGuestSide) {
          aiSide = String(room.guestSide || '');
        }
        if (targetSides.length && !targetSides.includes(aiSide)) continue;
        if (aiSide === room.hostSide || aiSide !== room.guestSide) continue;
        if (occupiedOnSide(room, aiSide) > 0) continue;
        cleanAi[aiSide] = nextAi[rawSide];
      }
      room.aiSides = cleanAi;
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
    if (seatPrefix(found.seat) !== 'b') return fail('NOT_GUEST', '只有客席能回应换边提议');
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
      setSideSlots(room, hostSide, guestSide);
      room.aiSides = {};
      resetReady(room);
    }
    room.swapProposal = {};
    room.rev += 1;
    touch(room);
    return { ok: true, room: publicRoom(room), seat: found.seat, accepted: !!accept };
  }

  /** 收集房主提交的远端席位中继邀请（支持新 invites 字典与旧的单个 invite）。 */
  function collectInvites(req, room) {
    const out = {};
    const rawMap = req.invites;
    if (rawMap && typeof rawMap === 'object' && !Array.isArray(rawMap)) {
      for (const [seat, rawText] of Object.entries(rawMap)) {
        const text = String(rawText ?? '');
        if (!text || text.length > INVITE_MAX) continue;
        if (seat !== 'a' && hasOwn(room.seats, seat) && seatFilled(room.seats[seat])) {
          out[seat] = text;
        }
      }
    }
    const single = String(req.invite || '');
    if (single && single.length <= INVITE_MAX) {
      let target = seatFilled(room.seats.b) ? 'b' : '';
      if (!target) {
        for (const seatId of occupiedSeatIds(room)) {
          if (seatId !== 'a') { target = seatId; break; }
        }
      }
      if (target && !hasOwn(out, target)) out[target] = single;
    }
    return out;
  }

  function startMatch(req) {
    const token = String(req.token || '');
    const found = findByToken(token);
    if (!found) return fail('NOT_JOINED', '席位凭证无效');
    const room = rooms.get(found.roomId);
    if (room.state === ST_PLAYING) {
      // 房主重试/重建中继房后可能带来新邀请：允许房主更新各席邀请，
      // 否则客席会继续拿到指向已关闭中继房的旧邀请。
      if (found.seat === 'a') {
        const incoming = collectInvites(req, room);
        if (Object.keys(incoming).length > 0) {
          room.matchInvites = { ...(room.matchInvites || {}), ...incoming };
        }
      }
      return {
        ok: true,
        matchId: room.matchId,
        room: publicRoom(room),
        duplicate: true,
        workId: room.workId,
        scenarioId: room.scenarioId,
        seed: room.seed,
        seats: occupiedSeatsMap(room),
        aiSides: { ...(room.aiSides || {}) },
      };
    }
    if (room.state !== ST_WAITING) return fail('ROOM_CLOSED', '房间已关闭');
    if (found.seat !== 'a') return fail('NOT_HOST', '只有房主能开局');
    if (Object.keys(room.swapProposal || {}).length > 0) {
      return fail('SIDE_PENDING', '换边提议还在等对方回应');
    }
    const ai = room.aiSides || {};
    if (!hasOwn(ai, String(room.guestSide || '')) && occupiedOnSide(room, String(room.guestSide || '')) === 0) {
      return fail('SEAT_EMPTY', '对手席还空着');
    }
    // 人类席位（AI 方不占席位）：全部准备、全部在线、内容摘要一致才能开局。
    let human = 0;
    let digest = '';
    for (const seatId of Object.keys(room.seats)) {
      const s = room.seats[seatId];
      if (!seatFilled(s) || hasOwn(ai, String(s.side || ''))) continue;
      human += 1;
      if (!s.ready) {
        if (Number(room.maxPerSide || 1) <= 1) return fail('NOT_READY', '双方都准备后才能开局');
        return fail('NOT_READY', '所有玩家都准备后才能开局');
      }
      if (!seatOnline(s)) return fail('OFFLINE', '有一席不在线');
      const seatDigest = String(s.contentDigest || '');
      if (digest === '') digest = seatDigest;
      else if (seatDigest !== digest) return fail('PACK_MISMATCH', '双方作品内容版本不同');
    }
    if (human === 0) return fail('SEAT_EMPTY', '没有玩家入席');
    const invites = collectInvites(req, room);
    // 有远端人类席位时必须给齐每席的中继邀请；仅房主一人（如 PVE 对手是 AI）无需邀请。
    const remoteSeats = occupiedSeatIds(room).filter((seatId) => seatId !== 'a');
    for (const seatId of remoteSeats) {
      if (!hasOwn(invites, seatId)) return fail('NO_INVITE', '缺少对手的中继邀请');
    }
    seq += 1;
    room.matchId = `m_${now()}_${seq}`;
    room.state = ST_PLAYING;
    room.matchInvites = invites;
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
      seats: occupiedSeatsMap(room),
      aiSides: { ...(room.aiSides || {}) },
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

  /**
   * 离开房间：
   *   · 等待室房主离开 = 解散房间，房号立即释放；
   *   · 等待室客席离开保留席位，只标离线，误点/切后台可用原凭证回来；
   *   · 对局中任何席位离开都只标离线，保留席位与凭证。
   */
  function leaveRoom(token) {
    const found = findByToken(token);
    if (!found) return fail('NOT_JOINED', '席位凭证无效');
    const room = rooms.get(found.roomId);
    const seatId = found.seat;
    const playing = room.state === ST_PLAYING;
    if (!playing && seatId === 'a') {
      room.state = ST_CLOSED;
      byCode.delete(room.code);
      room.swapProposal = {};
      touch(room);
      return {
        ok: true,
        closed: true,
        kept: false,
        playing: false,
        seat: seatId,
        room: publicRoom(room),
        token,
      };
    }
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

  // 自选换边：非房主玩家凭原席位凭证移到对面阵营空席（保留凭证/昵称，清空全员准备）。
  function switchSide(token, roomRev = -1) {
    const found = findByToken(token);
    if (!found) return fail('NOT_JOINED', '席位凭证无效');
    const room = rooms.get(found.roomId);
    if (room.state !== ST_WAITING) return fail('ROOM_CLOSED', '房间已经开局或关闭');
    if (Number.isFinite(roomRev) && roomRev >= 0 && roomRev !== Number(room.rev)) {
      return fail('REV_MISMATCH', '房间配置已变化，请刷新后重试');
    }
    const seatId = found.seat;
    if (seatId === 'a') return fail('NOT_GUEST', '房主请用改阵营或发起换边');
    const curSide = sideOfSlot(room, seatId);
    const targetSide = curSide === String(room.hostSide || '')
      ? String(room.guestSide || '') : String(room.hostSide || '');
    if (!targetSide || targetSide === curSide) return fail('BAD_SIDE', '目标阵营无效');
    if (hasOwn(room.aiSides || {}, targetSide)) {
      return fail('BAD_SIDE', '该阵营已设为 AI，不能换边');
    }
    let dest = '';
    for (const slot of humanSlotIds(room)) {
      if (slot === 'a' || sideOfSlot(room, slot) !== targetSide) continue;
      if (hasOwn(room.seats, slot) && !seatFilled(room.seats[slot])) { dest = slot; break; }
    }
    if (!dest) return fail('SIDE_FULL', '对面阵营席位已满，无法换边');
    const seat = { ...room.seats[seatId], side: targetSide, ready: false, online: true, lastSeen: now() };
    delete seat.leftAt;
    room.seats[dest] = seat;
    room.seats[seatId] = {};
    room.swapProposal = {};
    room.rev = Number(room.rev || 0) + 1;
    resetReady(room);
    touch(room);
    return { ok: true, room: publicRoom(room), seat: dest, from: seatId, side: targetSide };
  }

  function kickGuest(token, targetSeat = 'b') {
    const found = findByToken(token);
    if (!found) return fail('NOT_JOINED', '席位凭证无效');
    const room = rooms.get(found.roomId);
    if (found.seat !== 'a') return fail('NOT_HOST', '只有房主能移除对手');
    if (room.state !== ST_WAITING) return fail('ROOM_CLOSED', '房间已经开局或关闭');
    const target = targetSeat || 'b';
    if (target === 'a' || !hasOwn(room.seats, target)) return fail('BAD_SEAT', '没有这一席');
    if (!seatFilled(room.seats[target])) return { ok: true, room: publicRoom(room), empty: true };
    room.seats[target] = {};
    room.swapProposal = {};
    room.rev += 1;
    resetReady(room);
    touch(room);
    return { ok: true, room: publicRoom(room), seat: target };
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
      const occupied = occupiedSeatIds(room);
      if (!occupied.length) {
        rooms.delete(roomId);
        byCode.delete(room.code);
        continue;
      }
      // 等待中的房间以房主为锚：房主离线超过阈值（关页/断线）直接解散；
      // 对局中的房间保留到原空闲回收，避免短暂抖动踢掉正在进行的对局。
      if (room.state === ST_WAITING) {
        const host = room.seats.a;
        const hostGone = !seatFilled(host) || (!seatOnline(host) && t - (host.lastSeen || 0) > HOST_GONE_MS);
        if (hostGone) {
          rooms.delete(roomId);
          byCode.delete(room.code);
          continue;
        }
      }
      let anyOnline = false;
      for (const seatId of occupied) {
        if (seatOnline(room.seats[seatId])) { anyOnline = true; break; }
      }
      if (!anyOnline && t - (room.updatedAt || t) > ROOM_IDLE_MS) {
        rooms.delete(roomId);
        byCode.delete(room.code);
      }
    }
  }

  /** 导出可持久化账本：只含纯数据，重载后恢复等待室/房间/席位/邀请凭证。 */
  function snapshot() {
    const list = [];
    for (const room of rooms.values()) list.push(JSON.parse(JSON.stringify(room)));
    return { seq, rooms: list };
  }

  /** 从中继统一账本恢复大厅；重启后席位先置离线并重置时间，给客户端 rejoin 宽限。 */
  function restore(data) {
    if (!data || typeof data !== 'object' || !Array.isArray(data.rooms)) return { ok: false };
    rooms.clear();
    byCode.clear();
    const t = now();
    for (const raw of data.rooms) {
      if (!raw || typeof raw !== 'object') continue;
      const roomId = String(raw.roomId || '');
      const code = String(raw.code || '');
      if (!roomId || !code) continue;
      let room;
      try { room = JSON.parse(JSON.stringify(raw)); } catch { continue; }
      room.seats = room.seats && typeof room.seats === 'object' ? room.seats : {};
      room.aiSides = room.aiSides && typeof room.aiSides === 'object' ? room.aiSides : {};
      room.swapProposal = room.swapProposal && typeof room.swapProposal === 'object' ? room.swapProposal : {};
      room.matchInvites = room.matchInvites && typeof room.matchInvites === 'object' ? room.matchInvites : {};
      room.createdAt = Number(room.createdAt) || t;
      room.updatedAt = t;
      room.rev = Number(room.rev) || 1;
      for (const seatId of Object.keys(room.seats)) {
        const s = room.seats[seatId];
        if (!s || typeof s !== 'object' || !s.token) continue;
        s.online = false;
        s.lastSeen = t;
      }
      rooms.set(roomId, room);
      byCode.set(code, roomId);
    }
    seq = Math.max(Number(data.seq) || 0, 0);
    return { ok: true, rooms: rooms.size };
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
        const roomCode = String(req.code || '');
        const roomId = byCode.get(roomCode);
        if (!roomId) return fail('NO_ROOM', '房号不存在');
        const room = rooms.get(roomId);
        if (!room) return fail('NO_ROOM', '房号不存在');
        const out = { ok: true, room: publicRoom(room) };
        if (token) {
          const found = findByToken(token);
          if (found && found.roomId === roomId) out.seat = found.seat;
        }
        return out;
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
      case 'lobby_switch_side':
        markSeatOnline(token);
        return switchSide(token, req.rev === undefined ? -1 : Number(req.rev));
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
        return kickGuest(token, String(req.seat || req.targetSeat || 'b'));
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

  return { handle, listRooms, snapshot, restore };
}
