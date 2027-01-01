/**
 * SCS 网页版静态托管 + 联机中继（零依赖，Node.js 20）
 *
 * 站点提供以下服务：
 *   1. 托管 Godot Web 导出产物（index.html / index.js / index.wasm / index.pck ...）；
 *   2. 提供 /relay/* HTTP 中继：房主浏览器裁定对局，中继只按房间转发 JSON 文本，
 *      不解释规则、不落盘，房间数据全在内存，实例重启或回收即清空。
 *   3. 可选的同源 /api/staff，使用服务端密钥处理玩家主动咨询。
 *
 * 中继模型（双人房，与桌面「好友直连」同一套协议消息）：
 *   · 房主用 hostKey 首次 poll 时 create=1 创建房间，并带上 guestKey（写进邀请）；
 *   · 客人凭邀请里的 guestKey 加入；双方都用 since 游标轮询各自收件队列；
 *   · 长轮询：无新消息且对端在线状态没变时请求挂起，消息到达/状态变化立即返回，
 *     超时才回 204；回包按客户端 Accept-Encoding 做 gzip 压缩；
 *   · 30 分钟无活动自动回收房间。
 *
 * 运行：PORT=8000 node server.mjs（FunctionWeb 运行时通过 PORT 注入端口）
 */
import http from 'node:http';
import { readFile, writeFile, rename } from 'node:fs/promises';
import { createReadStream, statSync, readFileSync } from 'node:fs';
import os from 'node:os';
import { join } from 'node:path';
import { pipeline } from 'node:stream/promises';
import { extname } from 'node:path';
import { timingSafeEqual } from 'node:crypto';
import { gzip as gzipAsync, gunzip as gunzipAsync } from 'node:zlib';
import { createLobby } from './relay_lobby.mjs';
import { pathToFileURL } from 'node:url';
import { createStaffHandler, loadRoster } from './staff_api.mjs';

const PORT = Number(process.env.PORT || 8000);
const MAX_BODY = 4 * 1024 * 1024;          // 单次请求体上限（welcome 带整份局面，放宽到 4MB）
const MAX_MESSAGE = 2 * 1024 * 1024;       // 单条中继消息上限 2MB（welcome 含绘图快照留余量）
const MAX_BATCH = 64;                      // 单次批量消息条数
// 单次 poll 最多带回的条数与总字符数：整份 view 的 committed 单条可达 200KB，
// 积压多条时一次全吐会让弱网客户端大回包超时，改为分批拉取（cursor 指向本批最后一条）。
const POLL_MAX_MESSAGES = 8;
const POLL_MAX_CHARS = 1500000;
const MAX_QUEUE = 5000;                    // 每方向队列保留条数上限
const MAX_QUEUE_CHARS = 2 * 1024 * 1024;   // 每方向队列总字符上限（超限丢最旧、保留最新；客机缺号会 resync）
const MAX_HOSTSTATE_CHARS = 2 * 1024 * 1024; // 房主检查点（已压缩文本）上限 2MB，超出拒绝且不覆盖旧检查点
const ROOM_TTL_MS = 30 * 60 * 1000;        // 30 分钟无活动回收
const PEER_ONLINE_MS = 8000;               // 对端最近一次轮询在 8 秒内视为在线
const LONG_POLL_MS = 10000;                // 长轮询挂起上限：消息到达/在线状态变化立即返回
const GZIP_MIN_BYTES = 512;                // 中继 JSON 超过该字节且客户端支持 gzip 时压缩
const ROOM_RE = /^[A-Za-z0-9]{4,16}$/;
const KEY_RE = /^[A-Za-z0-9_-]{8,128}$/;

const mime = {'.js':'text/javascript','.mjs':'text/javascript','.css':'text/css','.json':'application/json',
  '.webmanifest':'application/manifest+json','.png':'image/png','.jpg':'image/jpeg','.jpeg':'image/jpeg',
  '.svg':'image/svg+xml','.wasm':'application/wasm','.wav':'audio/wav','.txt':'text/plain','.webp':'image/webp',
  '.ico':'image/x-icon','.woff2':'font/woff2','.glb':'model/gltf-binary'};

let routes = new Map();
try {
  routes = new Map(JSON.parse(await readFile(new URL('./static-routes.json', import.meta.url), 'utf8')));
} catch {
  console.warn('static-routes.json not found; relay API only');
}
/** 静态文件 ETag 表：prepare_deploy.mjs 用内容 sha1 生成；缺失时退回按 stat 现算。 */
const fileMeta = new Map();
try {
  const raw = JSON.parse(await readFile(new URL('./etags.json', import.meta.url), 'utf8'));
  for (const [name, meta] of Object.entries(raw)) fileMeta.set(name, meta);
} catch {}

function etagMatches(header, etag) {
  if (!header || !etag) return false;
  for (const part of String(header).split(',')) {
    const tag = part.trim();
    if (tag === '*' || tag === etag || tag.replace(/^W\//, '') === etag) return true;
  }
  return false;
}

function staticMeta(file, name) {
  const known = fileMeta.get(name);
  if (known) return known;
  try {
    const info = statSync(file);
    const meta = { etag: `"${info.size.toString(16)}-${Math.floor(info.mtimeMs).toString(16)}"`, size: info.size };
    fileMeta.set(name, meta);
    return meta;
  } catch {
    return null;
  }
}

/** 浏览器是否接受 Brotli（br;q=0 视为不接受）。 */
function acceptsBrotli(header) {
  if (!header) return false;
  for (const part of String(header).split(',')) {
    const [name, ...params] = part.trim().toLowerCase().split(';');
    if (name.trim() !== 'br') continue;
    const q = params.map((s) => s.trim()).find((s) => s.startsWith('q='));
    return !q || Number(q.slice(2)) > 0;
  }
  return false;
}

/** 预压缩副本（*.br）的元数据：构建阶段由 compress.mjs 生成；缺失时返回 null 走原文件。 */
const brMeta = new Map();
function brotliMeta(file, name, etag) {
  if (brMeta.has(name)) return brMeta.get(name);
  let meta = null;
  try {
    const info = statSync(new URL(`${file.href}.br`));
    if (info.size > 0) meta = { etag: etag ? etag.replace(/"$/, '-br"') : '', size: info.size };
  } catch {}
  brMeta.set(name, meta);
  return meta;
}

const pages = new Map();
for (const route of routes.values()) {
  if (route.html && !pages.has(route.html)) {
    pages.set(route.html, await readFile(new URL(`./html/${route.html.split('/').map(encodeURIComponent).join('/')}`, import.meta.url)));
  }
}

/** @type {Map<string, object>} */
const rooms = new Map();
// 网页大厅账本：与中继房同进程、同一份原子账本落盘，避免重启后“大厅有房、对局没了”。
const lobby = createLobby();

// 中继房 + 大厅账本 best-effort 落盘到系统临时目录：单实例进程重启后还能捞回未结束
// 的对局与等待室；多实例之间不共享，仍可能丢失。
const PERSIST_FILE = join(os.tmpdir(), 'scs-relay-rooms.json');
const PERSIST_DEBOUNCE_MS = 1000;
let _persistTimer = null;
let _persistWriting = false;
let _persistAgain = false;

// 异步落盘 + 单飞合并：JSON.stringify 之后用 writeFile/rename 让出事件循环，
// 不再在每次对局消息后同步阻塞中继线程；写盘期间再有变化，写完后补写一次最新快照。
async function persistRoomsNow() {
  if (_persistWriting) {
    _persistAgain = true;
    return;
  }
  _persistWriting = true;
  try {
    const list = [];
    for (const room of rooms.values()) {
      const guests = [];
      for (const [key, ch] of room.guests) {
        guests.push({ key, seen: ch.seen, seq: ch.seq, sawHost: ch.sawHost, queue: ch.queue });
      }
      list.push({
        room: room.room, hostKey: room.hostKey, guestKey: room.guestKey,
        createdAt: room.createdAt, updatedAt: room.updatedAt, hostSeen: room.hostSeen,
        seqHost: room.seqHost, toHost: room.toHost, guests,
        hostState: room.hostState, hostStateRev: room.hostStateRev,
        hostStateSavedAt: room.hostStateSavedAt,
      });
    }
    const tmp = PERSIST_FILE + '.tmp';
    const stateDoc = {
      version: 1,
      savedAt: Date.now(),
      relayRooms: list,
      lobby: lobby.snapshot(),
    };
    await writeFile(tmp, JSON.stringify(stateDoc));
    await rename(tmp, PERSIST_FILE);
  } catch {} finally {
    _persistWriting = false;
    if (_persistAgain) {
      _persistAgain = false;
      schedulePersist();
    }
  }
}

function schedulePersist() {
  if (_persistTimer) return;
  _persistTimer = setTimeout(() => { _persistTimer = null; persistRoomsNow(); }, PERSIST_DEBOUNCE_MS);
  if (typeof _persistTimer.unref === 'function') _persistTimer.unref();
}

function loadPersistedRooms() {
  try {
    const parsed = JSON.parse(readFileSync(PERSIST_FILE, 'utf8'));
    // 旧格式是房间数组；新格式 unified {version, relayRooms, lobby}。
    const list = Array.isArray(parsed) ? parsed
      : (parsed && Array.isArray(parsed.relayRooms) ? parsed.relayRooms : []);
    for (const r of list) {
      if (!r || !roomValid(r.room) || !keyValid(r.hostKey) || !keyValid(r.guestKey)) continue;
      const room = newRoom(r.room, r.hostKey, r.guestKey);
      room.createdAt = Number(r.createdAt) || room.createdAt;
      room.updatedAt = Date.now();
      room.hostSeen = 0;
      room.seqHost = Number(r.seqHost) || 0;
      room.hostState = typeof r.hostState === 'string' && r.hostState.length <= MAX_HOSTSTATE_CHARS
        ? r.hostState : null;
      room.hostStateRev = room.hostState ? (Number(r.hostStateRev) || 0) : 0;
      room.hostStateSavedAt = room.hostState ? (Number(r.hostStateSavedAt) || 0) : 0;
      room.toHost = Array.isArray(r.toHost) ? r.toHost.slice(-MAX_QUEUE) : [];
      room.toHostChars = queueCharsOf(room.toHost);
      trimHostQueue(room);
      room.guests = new Map();
      const guests = Array.isArray(r.guests) ? r.guests : [];
      for (const g of guests) {
        if (!g || !keyValid(g.key)) continue;
        const queue = Array.isArray(g.queue) ? g.queue.slice(-MAX_QUEUE) : [];
        const channel = {
          seen: 0, seq: Number(g.seq) || 0, sawHost: null,
          queue, queueChars: queueCharsOf(queue),
        };
        trimGuestQueue(channel);
        room.guests.set(g.key, channel);
      }
      if (!room.guests.has(r.guestKey)) {
        room.guests.set(r.guestKey, { seen: 0, queue: [], queueChars: 0, seq: 0, sawHost: null });
      }
      rooms.set(room.room, room);
    }
    if (parsed && !Array.isArray(parsed) && parsed.lobby) {
      lobby.restore(parsed.lobby);
    }
  } catch {}
}

loadPersistedRooms();

function corsHeaders(extra = {}) {
  return {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
    'Access-Control-Allow-Headers': 'Content-Type',
    'Cache-Control': 'no-store',
    ...extra,
  };
}

// 大回包（整份局面/多人广播批）改走 zlib 线程池异步压缩，避免 4V4 高峰期同步 gzip
// 卡住 Node 事件循环导致其他房的长轮询超时、断线。
function sendJson(response, status, payload, request = null) {
  if (response.destroyed || response.writableEnded) return;
  const body = Buffer.from(JSON.stringify(payload), 'utf8');
  const headers = corsHeaders({
    'Content-Type': 'application/json; charset=utf-8',
  });
  const finish = (buf) => {
    if (response.destroyed || response.writableEnded) return;
    headers['Content-Length'] = String(buf.length);
    response.writeHead(status, headers);
    response.end(buf);
  };
  const accept = request ? String(request.headers['accept-encoding'] || '') : '';
  if (request && body.length >= GZIP_MIN_BYTES && /\bgzip\b/i.test(accept)) {
    headers['Content-Encoding'] = 'gzip';
    headers['Vary'] = 'Accept-Encoding';
    gzipAsync(body, { level: 4 }, (err, zipped) => {
      if (err) {
        delete headers['Content-Encoding'];
        delete headers['Vary'];
        finish(body);
      } else {
        finish(zipped);
      }
    });
    return;
  }
  finish(body);
}

function sendEmpty(response, status) {
  if (response.destroyed || response.writableEnded) return;
  response.writeHead(status, corsHeaders({ 'Content-Length': '0' }));
  response.end();
}

export function readJsonBody(request, limit = MAX_BODY) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    let done = false;
    request.on('data', (chunk) => {
      if (done) return;
      size += chunk.length;
      if (size > limit) {
        done = true;
        reject(Object.assign(new Error('BODY_TOO_LARGE'), { status: 413 }));
        return;
      }
      chunks.push(chunk);
    });
    request.on('end', () => {
      if (done) return;
      if (!chunks.length) { resolve({}); return; }
      try {
        const parsed = JSON.parse(Buffer.concat(chunks).toString('utf8'));
        if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
          reject(Object.assign(new Error('BAD_JSON'), { status: 400 }));
          return;
        }
        resolve(parsed);
      } catch {
        reject(Object.assign(new Error('BAD_JSON'), { status: 400 }));
      }
    });
    request.on('error', () => {
      if (!done) reject(Object.assign(new Error('READ_FAILED'), { status: 400 }));
    });
  });
}

/** 读取中继写接口请求体：兼容 {gzip: base64} 压缩封装；失败时已回错误响应并返回 null。 */
async function readWireBody(request, response) {
  let body;
  try { body = await readJsonBody(request); } catch (e) { sendJson(response, e.status || 400, { ok: false, error: e.message }); return null; }
  // 新版客户端在消息体较大（整份 view / 多人广播批）时 gzip + base64 压成 {"gzip": ...}，
  // 减少上行体积；旧客户端直接传 {room,key,role,messages,...} 仍按原格式处理。
  if (body && typeof body.gzip === 'string' && body.gzip) {
    try {
      const packed = Buffer.from(body.gzip, 'base64');
      const inflated = await new Promise((resolve, reject) => {
        gunzipAsync(packed, { maxOutputLength: MAX_BODY }, (err, out) => {
          if (err) reject(err);
          else resolve(out.toString('utf8'));
        });
      });
      const decoded = JSON.parse(inflated);
      if (!decoded || typeof decoded !== 'object' || Array.isArray(decoded)) throw new Error('BAD_GZIP');
      body = decoded;
    } catch (e) {
      const tooBig = e && (e.code === 'ERR_BUFFER_TOO_LARGE' || String(e.message || '').includes('maxOutputLength'));
      sendJson(response, tooBig ? 413 : 400, { ok: false, error: tooBig ? 'BATCH_TOO_LARGE' : 'BAD_GZIP' });
      return null;
    }
  }
  return body;
}

function keyMatches(given, expected) {
  if (typeof given !== 'string' || typeof expected !== 'string') return false;
  const a = Buffer.from(given, 'utf8');
  const b = Buffer.from(expected, 'utf8');
  if (a.length !== b.length) return false;
  return timingSafeEqual(a, b);
}

function roomValid(room) { return typeof room === 'string' && ROOM_RE.test(room); }
function keyValid(key) { return typeof key === 'string' && KEY_RE.test(key); }

/** 注册一个客席通道；多人同方 4V4 每席一个独立 key 与收件队列。 */
function registerGuest(room, key) {
  if (!room.guests.has(key)) {
    room.guests.set(key, { seen: 0, queue: [], queueChars: 0, seq: 0, sawHost: null });
  }
  return room.guests.get(key);
}

function newRoom(roomId, hostKey, guestKey) {
  const now = Date.now();
  const room = {
    room: roomId, hostKey, guestKey, createdAt: now, updatedAt: now,
    hostSeen: 0,
    toHost: [],                       // 客席上行（带 from 标记来自哪个客席 key）
    toHostChars: 0,
    seqHost: 0,
    hostSawGuests: null,              // 上一次下发给房主的各客席在线签名
    waitHost: new Set(),
    waitGuests: new Set(),            // 客席长轮询挂起，按 waiter.key 区分
    guests: new Map(),                // guestKey -> { seen, queue, seq, sawHost }
    hostState: null,                  // 房主最近一次上报的压缩检查点文本
    hostStateRev: 0,
    hostStateSavedAt: 0,
  };
  registerGuest(room, guestKey);
  return room;
}

function guestOnline(ch, now = Date.now()) {
  return ch.seen > 0 && now - ch.seen <= PEER_ONLINE_MS;
}

function hostOnline(room, now = Date.now()) {
  return room.hostSeen > 0 && now - room.hostSeen <= PEER_ONLINE_MS;
}

function peersOnlineMap(room, now = Date.now()) {
  const peers = {};
  let any = false;
  for (const [key, ch] of room.guests) {
    const on = guestOnline(ch, now);
    peers[key] = on;
    if (on) any = true;
  }
  return { peers, any };
}

function guestPeerSig(room, now = Date.now()) {
  const entries = [];
  for (const key of [...room.guests.keys()].sort()) {
    entries.push([key, guestOnline(room.guests.get(key), now)]);
  }
  return JSON.stringify(entries);
}

/** 取房主当前游标之后可下发的一批客席消息与各客席在线状态（不改队列）。 */
function computeHostPoll(room, since) {
  const queue = room.toHost;
  while (queue.length && queue[0].seq <= since) {
    const dropped = queue.shift();
    room.toHostChars = Math.max(0, room.toHostChars - ((dropped && dropped.text) ? dropped.text.length : 0));
  }
  const messages = [];
  const from = [];
  let lastSeq = since;
  let chars = 0;
  for (const item of queue) {
    if (item.seq <= since) continue;
    if (messages.length >= POLL_MAX_MESSAGES) break;
    if (messages.length > 0 && chars + item.text.length > POLL_MAX_CHARS) break;
    messages.push(item.text);
    from.push(item.from || '');
    chars += item.text.length;
    lastSeq = item.seq;
  }
  // 本批只带回部分消息时，cursor 指向本批最后一条，客户端下一轮从这里继续拉。
  // 房间重建后 since 可能大于当前序号：回落到当前序号让客户端重新对齐。
  const cursor = messages.length ? lastSeq : (since > room.seqHost ? room.seqHost : since);
  const { peers, any } = peersOnlineMap(room);
  return { messages, from, cursor, peer: any, peers, sig: guestPeerSig(room), roomSeq: room.seqHost };
}

/** 取某个客席游标之后可下发的一批消息与房主在线状态（不改队列）。 */
function computeGuestPoll(room, channel, since) {
  const queue = channel.queue;
  while (queue.length && queue[0].seq <= since) {
    const dropped = queue.shift();
    channel.queueChars = Math.max(0, channel.queueChars - ((dropped && dropped.text) ? dropped.text.length : 0));
  }
  const messages = [];
  let lastSeq = since;
  let chars = 0;
  for (const item of queue) {
    if (item.seq <= since) continue;
    if (messages.length >= POLL_MAX_MESSAGES) break;
    if (messages.length > 0 && chars + item.text.length > POLL_MAX_CHARS) break;
    messages.push(item.text);
    chars += item.text.length;
    lastSeq = item.seq;
  }
  const cursor = messages.length ? lastSeq : (since > channel.seq ? channel.seq : since);
  return { messages, cursor, peer: hostOnline(room), roomSeq: channel.seq };
}

function removeWaiter(room, waiter) {
  if (waiter.role === 'host') room.waitHost.delete(waiter);
  else room.waitGuests.delete(waiter);
}

/** 光标覆盖层消息是可覆盖的瞬时状态：队列里还有同目标的旧光标时原地替换，
 *  减少 4V4 下光标消息堆积，避免把局面消息挤到后面。 */
function isCursorMessage(text) {
  return typeof text === 'string' && (text.includes('"op":"cursor"') || text.includes('"op": "cursor"'));
}

const CURSOR_COALESCE_SCAN = 64;

function queueCharsOf(queue) {
  let total = 0;
  for (const item of queue) {
    if (item && typeof item.text === 'string') total += item.text.length;
  }
  return total;
}

function trimGuestQueue(channel) {
  while (channel.queue.length > MAX_QUEUE || channel.queueChars > MAX_QUEUE_CHARS) {
    const dropped = channel.queue.shift();
    channel.queueChars -= (dropped && typeof dropped.text === 'string') ? dropped.text.length : 0;
  }
  if (channel.queueChars < 0) channel.queueChars = 0;
}

function trimHostQueue(room) {
  while (room.toHost.length > MAX_QUEUE || room.toHostChars > MAX_QUEUE_CHARS) {
    const dropped = room.toHost.shift();
    room.toHostChars -= (dropped && typeof dropped.text === 'string') ? dropped.text.length : 0;
  }
  if (room.toHostChars < 0) room.toHostChars = 0;
}

function pushGuestMessage(channel, text) {
  if (isCursorMessage(text)) {
    // 只回看尾部有限条：队列积压很厚时也保持 O(1)，旧光标留在原处等下一次刷新覆盖。
    const floor = Math.max(0, channel.queue.length - CURSOR_COALESCE_SCAN);
    for (let i = channel.queue.length - 1; i >= floor; i -= 1) {
      if (isCursorMessage(channel.queue[i].text)) {
        const old = channel.queue[i].text;
        channel.queue[i].text = text;
        channel.queueChars += text.length - ((typeof old === 'string') ? old.length : 0);
        trimGuestQueue(channel);
        return channel.seq;
      }
    }
  }
  channel.seq += 1;
  channel.queue.push({ seq: channel.seq, text });
  channel.queueChars += text.length;
  trimGuestQueue(channel);
  return channel.seq;
}

function pushHostMessage(room, text, from) {
  if (isCursorMessage(text)) {
    const floor = Math.max(0, room.toHost.length - CURSOR_COALESCE_SCAN);
    for (let i = room.toHost.length - 1; i >= floor; i -= 1) {
      if (room.toHost[i].from === from && isCursorMessage(room.toHost[i].text)) {
        const old = room.toHost[i].text;
        room.toHost[i].text = text;
        room.toHostChars += text.length - ((typeof old === 'string') ? old.length : 0);
        trimHostQueue(room);
        return room.seqHost;
      }
    }
  }
  room.seqHost += 1;
  room.toHost.push({ seq: room.seqHost, text, from });
  room.toHostChars += text.length;
  trimHostQueue(room);
  return room.seqHost;
}

/** 尝试结束一个挂起的长轮询；没有消息/在线状态变化/游标回落时继续挂起。 */
function finishWaiter(room, waiter, forceTimeout = false) {
  if (waiter.done) return true;
  const isHost = waiter.role === 'host';
  const info = isHost
    ? computeHostPoll(room, waiter.since)
    : computeGuestPoll(room, waiter.channel, waiter.since);
  const peerChanged = isHost
    ? room.hostSawGuests !== info.sig
    : waiter.channel.sawHost !== info.peer;
  const needReset = waiter.since > info.roomSeq;
  const hasMessages = info.messages.length > 0;
  if (!forceTimeout && !hasMessages && !peerChanged && !needReset) return false;
  waiter.done = true;
  if (waiter.timer) { clearTimeout(waiter.timer); waiter.timer = null; }
  removeWaiter(room, waiter);
  if (waiter.request && waiter.request.destroyed) return true;
  if (hasMessages || peerChanged || needReset) {
    if (isHost) {
      room.hostSawGuests = info.sig;
      sendJson(waiter.res, 200,
        { ok: true, cursor: info.cursor, messages: info.messages, from: info.from,
          peerOnline: info.peer, peers: info.peers },
        waiter.request);
    } else {
      waiter.channel.sawHost = info.peer;
      sendJson(waiter.res, 200,
        { ok: true, cursor: info.cursor, messages: info.messages, peerOnline: info.peer },
        waiter.request);
    }
  } else {
    sendEmpty(waiter.res, 204);
  }
  return true;
}

function wakeHostWaiters(room) {
  if (!room) return;
  for (const waiter of [...room.waitHost]) finishWaiter(room, waiter, false);
}

function wakeGuestWaiters(room, key = '') {
  if (!room) return;
  for (const waiter of [...room.waitGuests]) {
    if (key && waiter.key !== key) continue;
    finishWaiter(room, waiter, false);
  }
}

function closeRoom(roomId, status = 404) {
  const room = rooms.get(roomId);
  if (!room) return;
  rooms.delete(roomId);
  persistRoomsNow();
  const pending = [...room.waitHost, ...room.waitGuests];
  for (const waiter of pending) {
    if (waiter.done) continue;
    waiter.done = true;
    if (waiter.timer) { clearTimeout(waiter.timer); waiter.timer = null; }
    removeWaiter(room, waiter);
    sendJson(waiter.res, status, { ok: false, error: status === 404 ? 'ROOM_NOT_FOUND' : 'ROOM_CLOSED' });
  }
}

/** 解析房主登记的全部客席 key（逗号分隔）；只有通过房主 key 校验后才会注册。 */
function parseGuestKeys(url) {
  const out = [];
  for (const part of String(url.searchParams.get('guestKeys') || '').split(',')) {
    const k = part.trim();
    if (k && keyValid(k) && !out.includes(k)) out.push(k);
  }
  return out.slice(0, 16);
}

/** 对端在线超时点：等对方超时离线的那一刻唤醒，及时下发 peerOnline=false。 */
function peerWaitMs(room, role) {
  const now = Date.now();
  let minRemain = Infinity;
  if (role === 'host') {
    for (const ch of room.guests.values()) {
      if (ch.seen <= 0) continue;
      const remain = PEER_ONLINE_MS - (now - ch.seen);
      if (remain > 0) minRemain = Math.min(minRemain, remain);
    }
  } else if (room.hostSeen > 0) {
    const remain = PEER_ONLINE_MS - (now - room.hostSeen);
    if (remain > 0) minRemain = Math.min(minRemain, remain);
  }
  return Number.isFinite(minRemain) ? Math.min(LONG_POLL_MS, Math.max(50, minRemain + 25)) : LONG_POLL_MS;
}

function handlePoll(url, response, request) {
  const roomId = url.searchParams.get('room') || '';
  const key = url.searchParams.get('key') || '';
  const role = url.searchParams.get('role') || '';
  if (!roomValid(roomId) || (role !== 'host' && role !== 'guest')) {
    sendJson(response, 400, { ok: false, error: 'BAD_REQUEST' });
    return;
  }
  let room = rooms.get(roomId);
  const extraKeys = parseGuestKeys(url);
  if (!room) {
    const create = url.searchParams.get('create') === '1' && role === 'host';
    const guestKey = url.searchParams.get('guestKey') || '';
    if (!create || !keyValid(key) || !keyValid(guestKey)) {
      sendJson(response, 404, { ok: false, error: 'ROOM_NOT_FOUND' });
      return;
    }
    room = newRoom(roomId, key, guestKey);
    for (const k of extraKeys) registerGuest(room, k);
    rooms.set(roomId, room);
    schedulePersist();
  }
  const sinceRaw = Number.parseInt(url.searchParams.get('since') || '0', 10);
  const since = Number.isFinite(sinceRaw) && sinceRaw >= 0 ? sinceRaw : 0;
  let waiter;
  if (role === 'host') {
    if (!keyMatches(key, room.hostKey)) { sendJson(response, 403, { ok: false, error: 'BAD_KEY' }); return; }
    // 房主为本方新生成的中继客席 key 在这里登记；只有房主 key 校验通过后才注册。
    for (const k of extraKeys) registerGuest(room, k);
    room.hostSeen = Date.now();
    room.updatedAt = Date.now();
    wakeGuestWaiters(room);
    waiter = { res: response, role: 'host', since, request, timer: null, done: false };
    if (finishWaiter(room, waiter, false)) return;
    room.waitHost.add(waiter);
  } else {
    const channel = room.guests.get(key);
    if (!channel) { sendJson(response, 403, { ok: false, error: 'BAD_KEY' }); return; }
    channel.seen = Date.now();
    room.updatedAt = Date.now();
    // 本次轮询刷新了该客席 seen，房主侧可能从离线变在线：立刻唤醒房主挂起的轮询。
    wakeHostWaiters(room);
    waiter = { res: response, role: 'guest', key, channel, since, request, timer: null, done: false };
    if (finishWaiter(room, waiter, false)) return;
    room.waitGuests.add(waiter);
  }
  waiter.timer = setTimeout(() => {
    waiter.timer = null;
    finishWaiter(room, waiter, true);
  }, peerWaitMs(room, role));
  const abort = () => {
    if (waiter.done) return;
    waiter.done = true;
    if (waiter.timer) { clearTimeout(waiter.timer); waiter.timer = null; }
    removeWaiter(room, waiter);
  };
  request.on('aborted', abort);
  response.on('close', abort);
}

async function handleSend(request, response) {
  const body = await readWireBody(request, response);
  if (!body) return;
  const roomId = typeof body.room === 'string' ? body.room : '';
  const key = typeof body.key === 'string' ? body.key : '';
  const role = body.role === 'host' || body.role === 'guest' ? body.role : '';
  const messages = Array.isArray(body.messages) ? body.messages : [];
  if (!roomValid(roomId) || !role) { sendJson(response, 400, { ok: false, error: 'BAD_REQUEST' }); return; }
  if (!messages.length || messages.length > MAX_BATCH) { sendJson(response, 400, { ok: false, error: 'BAD_MESSAGES' }); return; }
  let total = 0;
  for (const text of messages) {
    if (typeof text !== 'string' || !text.length) { sendJson(response, 400, { ok: false, error: 'BAD_MESSAGES' }); return; }
    if (text.length > MAX_MESSAGE) { sendJson(response, 413, { ok: false, error: 'MESSAGE_TOO_LARGE' }); return; }
    total += text.length;
  }
  if (total > MAX_BODY) { sendJson(response, 413, { ok: false, error: 'BATCH_TOO_LARGE' }); return; }
  const room = rooms.get(roomId);
  if (!room) { sendJson(response, 404, { ok: false, error: 'ROOM_NOT_FOUND' }); return; }
  const now = Date.now();
  if (role === 'host') {
    if (!keyMatches(key, room.hostKey)) { sendJson(response, 403, { ok: false, error: 'BAD_KEY' }); return; }
    room.hostSeen = now;
    // 多目标合批：一次 POST 把广播给多个席位的消息分别投递到各自队列，
    // 避免 4V4 / 多人 PVE 按席串行请求；targets 与 messages 下标一一对应。
    const targets = Array.isArray(body.targets) ? body.targets : null;
    if (targets && targets.length === messages.length && targets.length > 0) {
      const channels = [];
      for (const rawTo of targets) {
        const to = typeof rawTo === 'string' ? rawTo : '';
        const channel = keyValid(to) ? room.guests.get(to) : null;
        if (!channel) { sendJson(response, 403, { ok: false, error: 'BAD_GUEST' }); return; }
        channels.push(channel);
      }
      const cursors = {};
      for (let i = 0; i < messages.length; i += 1) {
        const channel = channels[i];
        cursors[String(targets[i])] = pushGuestMessage(channel, messages[i]);
      }
      room.updatedAt = now;
      schedulePersist();
      wakeGuestWaiters(room);
      sendJson(response, 200, { ok: true, cursors });
      return;
    }
    // 单目标：新协议按 to 指定投递的客席；旧 1V1 不传 to 时投给创建时的主客席。
    const to = typeof body.to === 'string' && body.to ? body.to : room.guestKey;
    const target = room.guests.get(to);
    if (!keyValid(to) || !target) { sendJson(response, 403, { ok: false, error: 'BAD_GUEST' }); return; }
    for (const text of messages) {
      pushGuestMessage(target, text);
    }
    room.updatedAt = now;
    schedulePersist();
    wakeGuestWaiters(room);
    sendJson(response, 200, { ok: true, cursor: target.seq });
    return;
  }
  const channel = room.guests.get(key);
  if (!channel) { sendJson(response, 403, { ok: false, error: 'BAD_KEY' }); return; }
  channel.seen = now;
  for (const text of messages) {
    pushHostMessage(room, text, key);
  }
  room.updatedAt = now;
  schedulePersist();
  wakeHostWaiters(room);
  sendJson(response, 200, { ok: true, cursor: room.seqHost });
}

// ---------- 房主检查点（/relay/hoststate）：房主把最新快照上报中继，刷新页面后原房原 key 续开 ----------

async function handleHostStatePost(request, response) {
  const body = await readWireBody(request, response);
  if (!body) return;
  const roomId = typeof body.room === 'string' ? body.room : '';
  const key = typeof body.key === 'string' ? body.key : '';
  const room = rooms.get(roomId);
  if (!room) { sendJson(response, 404, { ok: false, error: 'ROOM_NOT_FOUND' }); return; }
  if (!keyMatches(key, room.hostKey)) { sendJson(response, 403, { ok: false, error: 'BAD_KEY' }); return; }
  if (typeof body.state !== 'string' || !body.state) {
    sendJson(response, 400, { ok: false, error: 'BAD_STATE' });
    return;
  }
  if (body.state.length > MAX_HOSTSTATE_CHARS) {
    sendJson(response, 413, { ok: false, error: 'HOSTSTATE_TOO_LARGE' });
    return;
  }
  room.hostStateRev += 1;
  room.hostState = body.state;
  room.hostStateSavedAt = Date.now();
  room.updatedAt = Date.now();
  schedulePersist();
  sendJson(response, 200, { ok: true, rev: room.hostStateRev });
}

function handleHostStateGet(url, response) {
  const roomId = url.searchParams.get('room') || '';
  const key = url.searchParams.get('key') || '';
  const room = rooms.get(roomId);
  if (!room) { sendJson(response, 404, { ok: false, error: 'ROOM_NOT_FOUND' }); return; }
  if (!keyMatches(key, room.hostKey)) { sendJson(response, 403, { ok: false, error: 'BAD_KEY' }); return; }
  if (!room.hostState) { sendJson(response, 404, { ok: false, error: 'NO_HOSTSTATE' }); return; }
  // 顺带返回各客席当前在线快照：续开的房主无需等下一轮长轮询即可补建客席连接并补发 welcome。
  const { peers, any } = peersOnlineMap(room);
  sendJson(response, 200, {
    ok: true, rev: room.hostStateRev, savedAt: room.hostStateSavedAt, state: room.hostState,
    peerOnline: any, peers,
  });
}

async function handleLeave(request, response) {
  let body;
  try { body = await readJsonBody(request); } catch (e) { sendJson(response, e.status || 400, { ok: false, error: e.message }); return; }
  const roomId = typeof body.room === 'string' ? body.room : '';
  const role = body.role === 'host' || body.role === 'guest' ? body.role : '';
  const room = rooms.get(roomId);
  if (room && role === 'host' && keyMatches(body.key, room.hostKey)) {
    room.hostSeen = 0;
    room.updatedAt = Date.now();
    schedulePersist();
    wakeGuestWaiters(room);
  }
  if (room && role === 'guest' && typeof body.key === 'string') {
    const channel = room.guests.get(body.key);
    if (channel) {
      channel.seen = 0;
      room.updatedAt = Date.now();
      schedulePersist();
      wakeHostWaiters(room);
    }
  }
  sendJson(response, 200, { ok: true });
}

// ---------- 网页大厅（/relay/lobby/req）：房间账本在 relay_lobby.mjs，POST 一条消息回一条结果 ----------

const LOBBY_MUTATING = new Set([
  'lobby_create', 'lobby_join', 'lobby_ready', 'lobby_update', 'lobby_side_reply',
  'lobby_switch_side', 'lobby_start', 'lobby_leave', 'lobby_close', 'lobby_rejoin',
  'lobby_kick', 'lobby_online', 'lobby_invite',
]);

async function handleLobbyReq(request, response) {
  let body;
  try { body = await readJsonBody(request); } catch (e) { sendJson(response, e.status || 400, { ok: false, error: e.message }); return; }
  const reqId = typeof body.reqId === 'string' ? body.reqId : '';
  if (String(body.type || '') === 'lobby_ping') {
    sendJson(response, 200, { protocol: 1, type: 'lobby_pong', reqId, t: Date.now() });
    return;
  }
  const result = lobby.handle(body);
  if (LOBBY_MUTATING.has(String(body.type || ''))) schedulePersist();
  sendJson(response, 200, { ...result, protocol: 1, type: 'lobby_result', reqId });
}

setInterval(() => {
  const now = Date.now();
  for (const [id, room] of rooms) {
    if (now - room.updatedAt > ROOM_TTL_MS) closeRoom(id, 404);
  }
}, 60_000).unref();

let staff = (_req, res) => res.writeHead(503, { 'Cache-Control': 'no-store' }).end();
try {
  staff = createStaffHandler({readJsonBody, roster: await loadRoster()});
} catch {
  console.warn('Staff roster unavailable. Local advice only.');
}

export const __relayTest = {
  MAX_QUEUE, MAX_QUEUE_CHARS, MAX_HOSTSTATE_CHARS,
  newRoom, registerGuest, pushGuestMessage, pushHostMessage,
  computeGuestPoll, computeHostPoll,
};

export const server = http.createServer(async (request, response) => {
  try {
    const host = request.headers.host || 'localhost';
    const url = new URL(request.url, `http://${host}`);
    const pathname = url.pathname;
    if (pathname === '/api/staff') {
      await staff(request, response);
      return;
    }
    if (request.method === 'OPTIONS') {
      response.writeHead(204, corsHeaders());
      response.end();
      return;
    }
    if (pathname.startsWith('/relay/')) {
      if (pathname === '/relay/health' && request.method === 'GET') {
        sendJson(response, 200, { ok: true, rooms: rooms.size });
        return;
      }
      if (pathname === '/relay/poll' && request.method === 'GET') { handlePoll(url, response, request); return; }
      if (pathname === '/relay/send' && request.method === 'POST') { await handleSend(request, response); return; }
      if (pathname === '/relay/hoststate') {
        if (request.method === 'GET') { handleHostStateGet(url, response); return; }
        if (request.method === 'POST') { await handleHostStatePost(request, response); return; }
      }
      if (pathname === '/relay/leave' && request.method === 'POST') { await handleLeave(request, response); return; }
      if (pathname === '/relay/close' && request.method === 'POST') {
        // 房主关房：删掉中继房间，客机下一次轮询立刻 404，不用等在线超时。
        let body;
        try { body = await readJsonBody(request); } catch (e) { sendJson(response, e.status || 400, { ok: false, error: e.message }); return; }
        const roomId = typeof body.room === 'string' ? body.room : '';
        const key = typeof body.key === 'string' ? body.key : '';
        const room = rooms.get(roomId);
        if (room && keyMatches(key, room.hostKey)) closeRoom(roomId, 404);
        sendJson(response, 200, { ok: true });
        return;
      }
      if (pathname === '/relay/lobby/req' && request.method === 'POST') { await handleLobbyReq(request, response); return; }
      sendJson(response, 404, { ok: false, error: 'NOT_FOUND' });
      return;
    }

    // 静态文件：与平台静态托管口径一致
    if (!['GET', 'HEAD'].includes(request.method)) {
      response.writeHead(405, { Allow: 'GET, HEAD' }).end();
      return;
    }
    let path = '';
    try {
      path = decodeURIComponent(pathname);
    } catch {
      response.writeHead(400).end();
      return;
    }
    if (path.includes('\0') || path.includes('\\') || path.split('/').some((part) => part === '..')) {
      response.writeHead(403).end();
      return;
    }
    const target = routes.get(path);
    if (!target) {
      response.writeHead(404).end();
      return;
    }
    if (target.html) {
      const body = pages.get(target.html);
      response.writeHead(200, {
        'Content-Type': 'text/html; charset=utf-8',
        'Cache-Control': 'no-store',
        'Content-Length': String(body.length),
        'X-Content-Type-Options': 'nosniff',
      }).end(request.method === 'HEAD' ? undefined : body);
      return;
    }
    if (target.file) {
      const file = new URL(`./html/${target.file.split('/').map(encodeURIComponent).join('/')}`, import.meta.url);
      const meta = staticMeta(file, target.file);
      const etag = meta ? meta.etag : '';
      const br = acceptsBrotli(request.headers['accept-encoding']) ? brotliMeta(file, target.file, etag) : null;
      const headers = {
        'Content-Type': mime[extname(target.file).toLowerCase()] || 'application/octet-stream',
        'Cache-Control': 'no-cache',
        'Vary': 'Accept-Encoding',
        'X-Content-Type-Options': 'nosniff',
      };
      if (br) {
        headers['Content-Encoding'] = 'br';
        if (br.etag) headers['ETag'] = br.etag;
        headers['Content-Length'] = String(br.size);
      } else {
        if (etag) headers['ETag'] = etag;
        if (meta) headers['Content-Length'] = String(meta.size);
      }
      const responseEtag = headers['ETag'] || '';
      if (responseEtag && etagMatches(request.headers['if-none-match'], responseEtag)) {
        delete headers['Content-Length'];
        response.writeHead(304, headers).end();
        return;
      }
      response.writeHead(200, headers);
      if (request.method === 'HEAD') response.end();
      else pipeline(createReadStream(br ? new URL(`${file.href}.br`) : file), response).catch(() => response.destroy());
      return;
    }
    response.writeHead(404).end();
  } catch (error) {
    if (!response.headersSent) {
      response.writeHead(error instanceof URIError ? 400 : 500).end();
    } else {
      response.destroy();
    }
  }
});

if (process.argv[1] && pathToFileURL(process.argv[1]).href === import.meta.url) {
  server.listen(PORT, '0.0.0.0', () => {
    console.log(`SCS web relay listening on ${server.address().port}`);
  });
}
