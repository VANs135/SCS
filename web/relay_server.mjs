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
import { readFile } from 'node:fs/promises';
import { createReadStream, statSync } from 'node:fs';
import { pipeline } from 'node:stream/promises';
import { extname } from 'node:path';
import { timingSafeEqual } from 'node:crypto';
import { gzipSync } from 'node:zlib';
import { createLobby } from './relay_lobby.mjs';
import { pathToFileURL } from 'node:url';
import { createStaffHandler, loadRoster } from './staff_api.mjs';

const PORT = Number(process.env.PORT || 8000);
const MAX_BODY = 4 * 1024 * 1024;          // 单次请求体上限（welcome 带整份局面，放宽到 4MB）
const MAX_MESSAGE = 1024 * 1024;           // 单条中继消息上限 1MB
const MAX_BATCH = 64;                      // 单次批量消息条数
// 单次 poll 最多带回的条数与总字符数：整份 view 的 committed 单条可达 200KB，
// 积压多条时一次全吐会让弱网客户端大回包超时，改为分批拉取（cursor 指向本批最后一条）。
const POLL_MAX_MESSAGES = 8;
const POLL_MAX_CHARS = 1500000;
const MAX_QUEUE = 5000;                    // 每方向队列保留条数上限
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

function corsHeaders(extra = {}) {
  return {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
    'Access-Control-Allow-Headers': 'Content-Type',
    'Cache-Control': 'no-store',
    ...extra,
  };
}

function sendJson(response, status, payload, request = null) {
  if (response.destroyed || response.writableEnded) return;
  let body = Buffer.from(JSON.stringify(payload), 'utf8');
  const headers = corsHeaders({
    'Content-Type': 'application/json; charset=utf-8',
  });
  const accept = request ? String(request.headers['accept-encoding'] || '') : '';
  if (request && body.length >= GZIP_MIN_BYTES && /\bgzip\b/i.test(accept)) {
    body = gzipSync(body, { level: 6 });
    headers['Content-Encoding'] = 'gzip';
    headers['Vary'] = 'Accept-Encoding';
  }
  headers['Content-Length'] = String(body.length);
  response.writeHead(status, headers);
  response.end(body);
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

function keyMatches(given, expected) {
  if (typeof given !== 'string' || typeof expected !== 'string') return false;
  const a = Buffer.from(given, 'utf8');
  const b = Buffer.from(expected, 'utf8');
  if (a.length !== b.length) return false;
  return timingSafeEqual(a, b);
}

function roomValid(room) { return typeof room === 'string' && ROOM_RE.test(room); }
function keyValid(key) { return typeof key === 'string' && KEY_RE.test(key); }

function newRoom(roomId, hostKey, guestKey) {
  const now = Date.now();
  return {
    room: roomId, hostKey, guestKey, createdAt: now, updatedAt: now,
    hostSeen: 0, guestSeen: 0,
    toHost: [], toGuest: [],          // toHost: 客人→房主；toGuest: 房主→客人
    seqHost: 0, seqGuest: 0,
    hostSawGuest: null, guestSawHost: null,
    waitHost: new Set(), waitGuest: new Set(),
  };
}

function peerOnline(room, role) {
  const now = Date.now();
  if (role === 'host') return room.guestSeen > 0 && now - room.guestSeen <= PEER_ONLINE_MS;
  return room.hostSeen > 0 && now - room.hostSeen <= PEER_ONLINE_MS;
}

function roomWaiters(room, role) {
  return role === 'host' ? room.waitHost : room.waitGuest;
}

/** 取当前游标之后可下发的一批消息与对端在线状态（不改房间队列）。 */
function computePoll(room, role, since) {
  const queue = role === 'host' ? room.toHost : room.toGuest;
  while (queue.length && queue[0].seq <= since) queue.shift();
  const roomSeq = role === 'host' ? room.seqHost : room.seqGuest;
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
  const peer = peerOnline(room, role);
  const reportedKey = role === 'host' ? 'hostSawGuest' : 'guestSawHost';
  // 本批只带回部分消息时，cursor 指向本批最后一条，客户端下一轮从这里继续拉。
  // 房间重建后 since 可能大于当前序号：回落到当前序号让客户端重新对齐。
  const cursor = messages.length ? lastSeq : (since > roomSeq ? roomSeq : since);
  return { messages, cursor, peer, reportedKey, roomSeq };
}

/** 尝试结束一个挂起的长轮询；没有消息/在线状态变化/游标回落时继续挂起。 */
function finishWaiter(room, waiter, forceTimeout = false) {
  if (waiter.done) return true;
  const info = computePoll(room, waiter.role, waiter.since);
  const peerChanged = room[info.reportedKey] !== info.peer;
  const needReset = waiter.since > info.roomSeq;
  const hasMessages = info.messages.length > 0;
  if (!forceTimeout && !hasMessages && !peerChanged && !needReset) return false;
  waiter.done = true;
  if (waiter.timer) { clearTimeout(waiter.timer); waiter.timer = null; }
  roomWaiters(room, waiter.role).delete(waiter);
  if (waiter.request && waiter.request.destroyed) return true;
  if (hasMessages || peerChanged || needReset) {
    room[info.reportedKey] = info.peer;
    sendJson(waiter.res, 200,
      { ok: true, cursor: info.cursor, messages: info.messages, peerOnline: info.peer },
      waiter.request);
  } else {
    sendEmpty(waiter.res, 204);
  }
  return true;
}

function wakeWaiters(room, role) {
  if (!room) return;
  for (const waiter of [...roomWaiters(room, role)]) {
    finishWaiter(room, waiter, false);
  }
}

function closeRoom(roomId, status = 404) {
  const room = rooms.get(roomId);
  if (!room) return;
  rooms.delete(roomId);
  for (const role of ['host', 'guest']) {
    for (const waiter of [...roomWaiters(room, role)]) {
      if (waiter.done) continue;
      waiter.done = true;
      if (waiter.timer) { clearTimeout(waiter.timer); waiter.timer = null; }
      roomWaiters(room, role).delete(waiter);
      sendJson(waiter.res, status, { ok: false, error: status === 404 ? 'ROOM_NOT_FOUND' : 'ROOM_CLOSED' });
    }
  }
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
  if (!room) {
    const create = url.searchParams.get('create') === '1' && role === 'host';
    const guestKey = url.searchParams.get('guestKey') || '';
    if (!create || !keyValid(key) || !keyValid(guestKey)) {
      sendJson(response, 404, { ok: false, error: 'ROOM_NOT_FOUND' });
      return;
    }
    room = newRoom(roomId, key, guestKey);
    rooms.set(roomId, room);
  }
  if (role === 'host') {
    if (!keyMatches(key, room.hostKey)) { sendJson(response, 403, { ok: false, error: 'BAD_KEY' }); return; }
    room.hostSeen = Date.now();
  } else {
    if (!keyMatches(key, room.guestKey)) { sendJson(response, 403, { ok: false, error: 'BAD_KEY' }); return; }
    room.guestSeen = Date.now();
  }
  room.updatedAt = Date.now();
  const sinceRaw = Number.parseInt(url.searchParams.get('since') || '0', 10);
  const since = Number.isFinite(sinceRaw) && sinceRaw >= 0 ? sinceRaw : 0;
  // 本次轮询刷新了本方 seen，对端可能从离线变在线：立刻唤醒对端挂起的轮询。
  wakeWaiters(room, role === 'host' ? 'guest' : 'host');
  const waiter = { res: response, role, since, request, timer: null, done: false };
  if (finishWaiter(room, waiter, false)) return;
  roomWaiters(room, role).add(waiter);
  let waitMs = LONG_POLL_MS;
  const otherSeen = role === 'host' ? room.guestSeen : room.hostSeen;
  if (otherSeen > 0) {
    const remain = PEER_ONLINE_MS - (Date.now() - otherSeen);
    // 对端在线时在它超时离线的那一刻唤醒，及时下发 peerOnline=false。
    if (remain > 0) waitMs = Math.min(waitMs, Math.max(50, remain + 25));
  }
  waiter.timer = setTimeout(() => {
    waiter.timer = null;
    finishWaiter(room, waiter, true);
  }, waitMs);
  const abort = () => {
    if (waiter.done) return;
    waiter.done = true;
    if (waiter.timer) { clearTimeout(waiter.timer); waiter.timer = null; }
    roomWaiters(room, role).delete(waiter);
  };
  request.on('aborted', abort);
  response.on('close', abort);
}

async function handleSend(request, response) {
  let body;
  try { body = await readJsonBody(request); } catch (e) { sendJson(response, e.status || 400, { ok: false, error: e.message }); return; }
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
    for (const text of messages) {
      room.seqGuest += 1;
      room.toGuest.push({ seq: room.seqGuest, text });
    }
    while (room.toGuest.length > MAX_QUEUE) room.toGuest.shift();
    room.updatedAt = now;
    wakeWaiters(room, 'guest');
    sendJson(response, 200, { ok: true, cursor: room.seqGuest });
    return;
  }
  if (!keyMatches(key, room.guestKey)) { sendJson(response, 403, { ok: false, error: 'BAD_KEY' }); return; }
  room.guestSeen = now;
  for (const text of messages) {
    room.seqHost += 1;
    room.toHost.push({ seq: room.seqHost, text });
  }
  while (room.toHost.length > MAX_QUEUE) room.toHost.shift();
  room.updatedAt = now;
  wakeWaiters(room, 'host');
  sendJson(response, 200, { ok: true, cursor: room.seqHost });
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
    wakeWaiters(room, 'guest');
  }
  if (room && role === 'guest' && keyMatches(body.key, room.guestKey)) {
    room.guestSeen = 0;
    room.updatedAt = Date.now();
    wakeWaiters(room, 'host');
  }
  sendJson(response, 200, { ok: true });
}

// ---------- 网页大厅（/relay/lobby/req）：房间账本在 relay_lobby.mjs，POST 一条消息回一条结果 ----------

const lobby = createLobby();

async function handleLobbyReq(request, response) {
  let body;
  try { body = await readJsonBody(request); } catch (e) { sendJson(response, e.status || 400, { ok: false, error: e.message }); return; }
  const reqId = typeof body.reqId === 'string' ? body.reqId : '';
  if (String(body.type || '') === 'lobby_ping') {
    sendJson(response, 200, { protocol: 1, type: 'lobby_pong', reqId, t: Date.now() });
    return;
  }
  const result = lobby.handle(body);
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
