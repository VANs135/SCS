/**
 * 站长提供的参谋。仅接受本地行军候选或 INS 5.12 军情，不开放通用对话转发。
 * 认证仅从服务端运行环境读取。限额按 Node 实例计，重启后重置。
 */
import {randomUUID} from 'node:crypto';
import {readFile} from 'node:fs/promises';

const isObject = x => x !== null && typeof x === 'object' && !Array.isArray(x);
const only = (x, keys) => isObject(x) && Object.keys(x).every(k => keys.includes(k));

const ENDPOINT = 'https://api.deepseek.com/chat/completions';
const SITE = 'https://37qbxvc3zs8xarxktg9.traesite.cn';
const COOKIE = '__Host-scs-advisor';
const POINTS = new Set(['E41.20','E41.21','E41.19','E42.21','E42.20','E40.21','E40.20']);
const MAP = /^E(?:[1-9]|[1-5]\d|6[0-2])\.(?:\d|[12]\d|3[0-7])$/;
const EXIT = /^E62\.(?:1[7-9]|2\d|3[0-3])$/;
const TASKS = new Map([
  ['fire', '北撤部队处于敌火覆盖下'],
  ['vacancy', '我方控制但无人驻守，敌军可能抢占'],
  ['withdraw', '该部现在可以按指定通路向北撤离'],
  ['column', '该部仍需北上，先查明通路并安排掩护'],
  ['missing', '我军仍未控制的要地'],
  ['guard', '我军已经控制的要地，需要警戒或接防'],
]);
const MARCH = new Map([['advance','推进'], ['cover','接防'], ['withdraw','北撤'], ['split','分兵推进']]);
const GRID = /^[A-F]?\d{1,2}\.\d{1,2}$/;
const FORMATIONS = new Set(['1abn','82abn','101abn','xxx_corps','polish']);
const GOALS = new Set(['arnhem','grave','nijmegen','son','veghel','zone','link','supply','clear','place','delay','repair','stand']);
const WORKS = new Map([
  ['it-never-snows', '不下雪'], ['fallschirmjaeger', '空降猎兵'],
  ['autumn-for-barbarossa', '巴巴罗萨之秋'], ['rostov-41', '罗斯托夫 41'],
]);
const SIDES = new Map([['allied', '盟军'], ['german', '德军'], ['soviet', '苏军'], ['axis', '轴心']]);
const HISTORY = new Map([['march', '行军'], ['consult', '军情'], ['interpret', '拟令'], ['operation', '编组命令']]);

async function loadPersona() {
  for (const url of [new URL('./staff-persona.json', import.meta.url), new URL('../data/ai/staff_persona.json', import.meta.url)]) {
    try {
      const data = JSON.parse(await readFile(url, 'utf8'));
      if (typeof data?.style !== 'string' || !data.style.trim() || !isObject(data.tasks) ||
          !['consult','interpret','operation','objective','course','opponent','axes'].every(k => typeof data.tasks[k] === 'string' && data.tasks[k].trim()))
        throw new Error('invalid staff persona');
      return data;
    } catch (e) {
      if (e.code !== 'ENOENT') throw e;
    }
  }
  throw new Error('staff persona missing');
}

const PERSONA = await loadPersona();
const promptFor = task => PERSONA.style + '\n' + PERSONA.tasks[task];
const INTERPRET = promptFor('interpret');
const OPERATION = promptFor('operation');
const SYSTEM = promptFor('consult');
const HISTORY_LIMIT = Math.min(12, Math.max(0, Number.isInteger(PERSONA.context?.history_limit) ? PERSONA.context.history_limit : 6));
const HISTORY_CHARS = Math.min(8000, Math.max(0, Number.isInteger(PERSONA.context?.history_chars) ? PERSONA.context.history_chars : 1600));
const fail = (res, status, error) => reply(res, status, {error});
const reply = (res, status, payload) => {
  if (res.destroyed || res.writableEnded) return;
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff', 'Cross-Origin-Resource-Policy': 'same-origin',
  }).end(JSON.stringify(payload));
};

// 部署产物只带公开的番号和撤离边格，原始数据库中的本机路径不随服务发布。
export async function buildRoster() {
  const data = async name => JSON.parse(await readFile(new URL('../data/works/ins/' + name, import.meta.url), 'utf8'));
  const {units} = await data('units.json');
  const scenario = await data('scenario_5_12.json');
  return {
    guards: units.filter(u => u.side === 'allied' && u.division === 'Guards Armoured Division').map(u => u.name),
    enemies: units.filter(u => u.side === 'german').map(u => u.name),
    exits: scenario.exit.northEdge.edgeHexes.map(h => h.replace(/_(Top|Bot)\./, '')),
  };
}

export async function loadRoster() {
  try {
    return JSON.parse(await readFile(new URL('./staff-units.json', import.meta.url), 'utf8'));
  } catch (e) {
    if (e.code !== 'ENOENT') throw e;
    return buildRoster();
  }
}

function validateContext(raw) {
  if (!only(raw, ['work','scenario','side','history']) ||
      typeof raw.work !== 'string' || !WORKS.has(raw.work) ||
      typeof raw.scenario !== 'string' || !/^\d{1,2}\.\d{1,2}$/.test(raw.scenario) ||
      typeof raw.side !== 'string' || !SIDES.has(raw.side)) return null;
  const rawHistory = raw.history === undefined ? [] : raw.history;
  if (!Array.isArray(rawHistory) || rawHistory.length > HISTORY_LIMIT) return null;
  const history = [];
  let chars = 0;
  for (const item of rawHistory) {
    if (!only(item, ['kind','intent','answer']) || !HISTORY.has(item.kind) ||
        typeof item.intent !== 'string' || typeof item.answer !== 'string' ||
        !item.intent.trim() || !item.answer.trim() || item.intent.length > 480 || item.answer.length > 480 ||
        /[\x00-\x1f\x7f]|sk-|https?:\/\//i.test(item.intent + item.answer)) return null;
    chars += item.intent.length + item.answer.length;
    if (chars > HISTORY_CHARS) return null;
    history.push({kind:item.kind, intent:item.intent, answer:item.answer});
  }
  return {work:raw.work, scenario:raw.scenario, side:raw.side, history};
}

function modelContext(context) {
  const out = {作品: WORKS.get(context.work), 剧本: context.scenario, 指挥方: SIDES.get(context.side)};
  if (context.history.length) {
    out.此前对话 = context.history.map(item => ({
      事项: HISTORY.get(item.kind), 指挥官意图: item.intent, 参谋意见: item.answer,
    }));
  }
  return out;
}

function validTrial(e, number) {
  const t=e.trial;
  if (!only(t,['take','hold','goal','counter','ownMin','ownMax','enemyMin','enemyMax','flank','cut','orderGain','ownMean','enemyMean','denied','pinCounter'])) return false;
  if (t.ownMean!==undefined || t.enemyMean!==undefined) {
    if (t.take<0 ? (t.ownMean!==-1 || t.enemyMean!==-1) :
        (!number(t.ownMean,100*t.ownMin,100*t.ownMax) || !number(t.enemyMean,100*t.enemyMin,100*t.enemyMax))) return false;
  }
  if (e.style==='pin') {
    if (t.take!==-1 || !number(t.denied,1,19) || !number(t.pinCounter,-1,100)) return false;
  } else if (t.denied!==undefined || t.pinCounter!==undefined) return false;
  return [t.take,t.hold,t.goal,t.counter].every(v=>number(v,-1,100)) &&
    number(t.ownMin,0,50) && number(t.ownMax,t.ownMin,50) &&
    number(t.enemyMin,0,50) && number(t.enemyMax,t.enemyMin,50) &&
    typeof t.flank==='boolean' && (e.supply ? number(t.cut,0,1) : t.cut===-1) &&
    number(t.orderGain,0,5000) && (!e.raid || t.orderGain===0) &&
    (t.take>=0 ? e.exposed>0 : !e.raid && t.ownMax===0 && t.enemyMax===0 && t.orderGain===0) &&
    (t.take>0 && t.counter>=0 ? t.hold>=0 && t.hold<=t.take && Math.abs(t.hold-t.take*(100-t.counter)/100)<=1.5 : t.hold===-1) &&
    (t.goal===-1 || t.goal===100 || (t.take>0 && t.goal===t.take));
}

// 对手与参谋共用站点额度，消息严格隔离。没有玩家文本、格号、部队编号或上下文入口。
function opponentFacts(body) {
  if (!only(body,['events']) || !Array.isArray(body.events) || body.events.length!==1) return null;
  const e=body.events[0];
  const count=(v,max=4096)=>Number.isInteger(v) && v>=0 && v<=max;
  const sides=new Map([['INS',['allied','german']],['AFB',['axis','soviet']],['ROS',['axis','soviet']],['FJ',['axis','allied']]]);
  if (!only(e,['kind','work','side','left','cut','gaps','reserve','options']) || !sides.get(e.work)?.includes(e.side) ||
      !(e.left===-1 || count(e.left,999)) || ![e.cut,e.gaps,e.reserve].every(n=>count(n)) ||
      !Array.isArray(e.options) || e.options.length<2 || e.options.length>4) return null;
  const modes=['split_and_advance','restore_corridor','rush_exit'];
  const corridor=modes.includes(e.options[0]?.action);
  if (corridor && (e.work!=='INS' || e.side!=='allied' || new Set(e.options.map(o=>o?.action)).size!==e.options.length)) return null;
  for (const [i,o] of e.options.entries()) {
    const extras=corridor ? ['missing','late'] : ['junction','bridge'];
    if (!only(o,['action','value','distance','support','enemy','uncertain','urgent','commit','delayed',...extras]) ||
        !count(o.value,999) || !count(o.distance,999) || ![o.support,o.enemy,o.commit,o.delayed].every(n=>count(n)) ||
        typeof o.uncertain!=='boolean' || typeof o.urgent!=='boolean') return null;
    if (corridor ? (!modes.includes(o.action) || !count(o.missing,7) || !count(o.late,o.delayed)) :
        (extras.some(k=>o[k]!==undefined && typeof o[k]!=='boolean') ||
         o.commit>1 || o.delayed!==0 || !(i===e.options.length-1 ? o.action==='local' : ['advance','hold','counter','seal'].includes(o.action)))) return null;
  }
  return e;
}

function validate(body, roster) {
  if (body?.events?.[0]?.kind==='opponent') return opponentFacts(body);
  const course = body?.events?.[0]?.kind === 'course';
  const axes = body?.events?.[0]?.kind === 'axes';
  const objective = body?.events?.[0]?.kind === 'objective';
  const interpret = body?.events?.[0]?.kind === 'interpret';
  const campaign = body?.events?.[0]?.kind === 'operation';
  const context = body?.context === undefined ? null : validateContext(body.context);
  if (body?.context !== undefined && !context) return null;
  if (!only(body, ['intent', 'events', 'context']) || typeof body.intent !== 'string' ||
      body.intent.length > (campaign || interpret || objective || course || axes ? 480 : 160) || /[\x00-\x1f\x7f]|sk-/i.test(body.intent) ||
      !Array.isArray(body.events) || !body.events.length || body.events.length > (campaign ? 5 : 4)) return null;
  if (axes) {
    if (body.context!==undefined || !body.intent.trim() || body.events.length!==1 || !only(body.events[0],['kind'])) return null;
    return {intent:body.intent};
  }
  if (course) {
    if (body.context!==undefined || !body.intent.trim() || body.events.length<2 || body.events.length>3) return null;
    const styles = new Set();
    const number = (v,min,max)=>Number.isInteger(v) && v>=min && v<=max;
    for (const e of body.events) {
      if (!only(e,['kind','style','units','armor','distance','gain','exposed','supply','column','estimated','raid','trial']) ||
          (body.events[0].trial===undefined ? e.trial!==undefined : !validTrial(e,number)) ||
          e.kind!=='course' || !['direct','flank','screen','armor','pin'].includes(e.style) || styles.has(e.style) ||
          !number(e.units,1,2) || !number(e.armor,0,e.units) || !number(e.distance,0,500) || !number(e.gain,1,500) ||
          !number(e.exposed,0,e.units) || !number(e.column,-1,20) ||
          ![e.supply,e.estimated,e.raid].every(v=>typeof v==='boolean') ||
          (e.style==='pin' ? !e.trial || e.units!==2 || e.armor>1 || e.exposed!==1 || e.column!==-1 || e.estimated || e.raid :
            e.exposed===0 ? e.column!==-1 || e.estimated || e.raid : e.column<2) ||
          (e.raid && (e.armor===0 || e.style!=='armor'))) return null;
      styles.add(e.style);
    }
    return {intent:body.intent,courses:body.events};
  }
  if (objective) {
    const e = body.events[0];
    if (body.context !== undefined || !body.intent.trim() || body.events.length !== 1 ||
        !only(e,['kind','previous']) || typeof e.previous !== 'string' || e.previous.length > 220 ||
        /[\x00-\x1f<>]|sk-|https?:/i.test(e.previous)) return null;
    return {intent:body.intent, previous:e.previous};
  }
  const withContext = facts => context ? {...facts, context: modelContext(context)} : facts;
  if (interpret) {
    if (!body.intent.trim() || body.events.length !== 1 || !only(body.events[0],['kind'])) return null;
    return withContext({intent:body.intent});
  }
  const kinds = new Set();
  const options = [];
  if (campaign) {
    for (const e of body.events) {
      if (!only(e,['kind','formation','tasks','duration','status','field','review']) || e.kind !== 'operation' ||
          !FORMATIONS.has(e.formation) || kinds.has(e.formation) || !Array.isArray(e.tasks) ||
          !e.tasks.length || e.tasks.length > GOALS.size || new Set(e.tasks).size !== e.tasks.length ||
          !Array.isArray(e.status) || e.status.length!==e.tasks.length ||
          !e.status.every(s=>['threat','held','pending','destroyed'].includes(s)) ||
          !e.tasks.every(t=>GOALS.has(t)) || !Number.isInteger(e.duration) || e.duration < 0 || e.duration > 99) return null;
      const f = e.field;
      if (f !== undefined && (!f || !only(f,['present','oos','road','distance']) ||
          !Number.isInteger(f.present) || f.present < 0 || f.present > 2000 ||
          !Number.isInteger(f.oos) || f.oos < 0 || f.oos > f.present ||
          !['na','open','screen','clear','unknown'].includes(f.road) ||
          !Array.isArray(f.distance) || f.distance.length !== e.tasks.length ||
          !f.distance.every(d=>Number.isInteger(d) && d >= -1 && d < 9000))) return null;
      if (e.review !== undefined) {
        const r = e.review;
        const count = v => Number.isInteger(v) && v >= 0 && v <= 2000;
        const style = v => ['press','secure','hold'].includes(v);
        if (!f || body.events.length !== 1 || !only(r,['current','options','contacts','damaged','original','place','incoming','attack']) ||
            (r.incoming!==undefined && !count(r.incoming)) ||
            (r.attack!==undefined && (!Number.isFinite(r.attack) || r.attack<0 || r.attack>100000)) ||
            !style(r.current) || !count(r.contacts) || !count(r.damaged) || r.damaged > f.present ||
            !Array.isArray(r.original) || !r.original.length || r.original.length > e.tasks.length ||
            !r.original.every((t,i)=>e.tasks[i]===t) ||
            (r.place !== undefined && (typeof r.place !== 'string' || !/^[a-zA-Z0-9 .'-]{1,48}$/.test(r.place))) ||
            !Array.isArray(r.options) || !r.options.length || r.options.length>2 ||
            !r.options.every(o=>only(o,['posture','screen','clear','uncovered']) && style(o.posture) &&
              count(o.screen) && count(o.clear) && o.screen+o.clear<=f.present && count(o.uncovered)) ||
            new Set(r.options.map(o=>o.posture)).size!==r.options.length) return null;
      }
      kinds.add(e.formation);
    }
    return withContext({intent:body.intent,orders:body.events});
  }
  if (body.events[0]?.kind === 'march') {
    if (body.events.length > 3) return null;
    for (const e of body.events) {
      if (!only(e, ['kind','aim','at','destination','count','caution']) || e.kind !== 'march' ||
          !MARCH.has(e.aim) || typeof e.at !== 'string' || !GRID.test(e.at) ||
          typeof e.destination !== 'string' || !GRID.test(e.destination) ||
          !Number.isInteger(e.count) || e.count < 1 || e.count > 3 || typeof e.caution !== 'boolean') return null;
      options.push({编号: options.length + 1, 任务: MARCH.get(e.aim), 参动部队数: e.count,
        首支部队出发地: e.at, 首支部队行军至: e.destination, 落点邻敌: e.caution});
    }
    return withContext({指挥官意图: body.intent.trim(), 备选行军方案: options});
  }
  for (const e of body.events) {
    if (!isObject(e) || !TASKS.has(e.kind) || kinds.has(e.kind) ||
        typeof e.at !== 'string' || !MAP.test(e.at)) return null;
    kinds.add(e.kind);
    const valid = ['kind','at'];
    const opt = {编号: options.length + 1, 军情: TASKS.get(e.kind), 位置: e.at};
    if (['fire','withdraw','column'].includes(e.kind)) {
      valid.push('unit','disordered','isolated');
      if (!roster.guards.includes(e.unit) || typeof e.disordered !== 'boolean' ||
          typeof e.isolated !== 'boolean') return null;
      opt.部队 = e.unit;
      if (e.disordered) opt.队形混乱 = true;
      if (e.isolated) opt.补给中断 = true;
    } else if (!POINTS.has(e.at)) return null;
    if (e.kind === 'withdraw' || (e.kind === 'fire' && 'via' in e)) {
      if (!roster.exits.includes(e.via) || !EXIT.test(e.via)) return null;
      valid.push('via');
      opt.撤离通路 = e.via;
    }
    if (e.kind === 'fire' || e.kind === 'vacancy') {
      if (!roster.enemies.includes(e.enemy)) return null;
      valid.push('enemy');
      opt.敌军 = e.enemy;
    }
    if (e.kind === 'missing') {
      if (!Number.isInteger(e.count) || e.count < 1 || e.count > POINTS.size) return null;
      valid.push('count');
      opt.未控制地点数量 = e.count;
    }
    if (e.kind === 'guard') {
      if (typeof e.empty !== 'boolean') return null;
      valid.push('empty');
      opt.无人驻守 = e.empty;
    }
    if (!only(e, valid)) return null;
    options.push(opt);
  }
  return withContext({指挥官意图: body.intent.trim(), 备选军情: options});
}

async function ask(fetchImpl, key, facts, events, signal) {
  const opponent = events[0].kind === 'opponent';
  const axes = events[0].kind === 'axes';
  const objective = events[0].kind === 'objective';
  const interpret = events[0].kind === 'interpret';
  const result = await fetchImpl(ENDPOINT, {
    method: 'POST', redirect: 'error', signal,
    headers: {'Content-Type':'application/json', 'Authorization':'Bearer ' + key},
    body: JSON.stringify({
      model: 'deepseek-flash', thinking: {type:'disabled'}, max_tokens:opponent ? 48 : interpret || axes ? 768 : 384, stream:false,
      response_format:{type:'json_object'},
      messages: [{role:'system', content:axes ? PERSONA.tasks.axes : opponent ? PERSONA.tasks.opponent : facts.courses ? promptFor('course') : objective ? promptFor('objective') : interpret ? INTERPRET : facts.orders ? OPERATION : SYSTEM}, {role:'user', content:JSON.stringify(facts)}],
    }),
  });
  if (!result.ok) {
    await result.body?.cancel();
    return null;
  }
  const chunks = [];
  let size = 0;
  for await (const chunk of result.body) {
    size += chunk.length;
    if (size > 65536) return null;
    chunks.push(chunk);
  }
  const c = JSON.parse(Buffer.concat(chunks).toString('utf8'))?.choices?.[0];
  if (c?.finish_reason !== 'stop' || typeof c?.message?.content !== 'string') return null;
  const data = JSON.parse(c.message.content);
  if (axes) {
    if (!only(data,['orders']) || !Array.isArray(data.orders) || !data.orders.length || data.orders.length>5 ||
        !data.orders.every(o=>only(o,['action','text','verb']) &&
          ['encircle','advance','clear','capture','relieve','reduce','screen','supply'].includes(o.action) &&
          typeof o.text==='string' && o.text.trim() && o.text.length<=480 && !/[\x00-\x1f\x7f]/.test(o.text) &&
          (!('verb' in o) || (typeof o.verb==='string' && /^[一-龥]{1,6}$/u.test(o.verb) && o.text.includes(o.verb))))) return null;
    // Check every word in order, allowing spoken pauses and keeping grid punctuation.
    const words = text => text.replace(/[ ，,。；;！　]/gu,'').replace(/^(?:大肥鱼|参谋长|参谋)?(?:你记一下|记一下|听好|我说|麻烦你|请你)?/u,'');
    if (words(data.orders.map(o=>o.text).join(''))!==words(facts.intent)) return null;
    return data;
  }
  if (opponent) {
    return only(data,['choice']) && Number.isInteger(data.choice) && data.choice>=1 && data.choice<=facts.options.length
      ? {choice:data.choice} : null;
  }
  if (objective) {
    const tasks = new Set(['scout','air','armor','breakthrough','line','clear','hold','relief','road','gap','north','south']);
    if (!only(data,['action','target','limit','tasks']) || !['capture','reach','clear','continue','clarify','push'].includes(data.action) ||
        (data.action==='push' && data.target!=='') ||
        typeof data.target !== 'string' || data.target.length>64 || typeof data.limit !== 'string' || data.limit.length>16 ||
        !facts.intent.includes(data.target) || !facts.intent.includes(data.limit) || /[\x00-\x1f<>]|sk-|https?:/i.test(data.target+data.limit) ||
        !Array.isArray(data.tasks) || new Set(data.tasks).size!==data.tasks.length || !data.tasks.every(t=>tasks.has(t))) return null;
    return data;
  }
  if (interpret) {
    if (!only(data,['drafts']) || !Array.isArray(data.drafts) || !data.drafts.length || data.drafts.length>2 ||
        !data.drafts.every(line=>typeof line==='string' && line.trim() && line.length<=480 &&
          !line.includes(key) && !/sk-|https?:|[\x00-\x1f<>]|已执行|已下令/i.test(line))) return null;
    return {drafts:data.drafts};
  }
  if (facts.orders) {
    if (!only(data,['orders','brief']) || !Array.isArray(data.orders) ||
        data.orders.length !== events.length || typeof data.brief !== 'string') return null;
    const pending = new Map(events.map(e=>[e.formation,e.tasks.length]));
    for (const item of data.orders) {
      if (!only(item,['formation','first','posture']) || !pending.has(item.formation) ||
          !Number.isInteger(item.first) || item.first < 1 || item.first > pending.get(item.formation) ||
          !['press','secure','hold'].includes(item.posture)) return null;
      const review = events.find(e=>e.formation===item.formation).review;
      if (review && !review.options.some(o=>o.posture===item.posture)) return null;
      pending.delete(item.formation);
    }
    const text = data.brief.trim();
    return {orders:data.orders,brief:text.length<=180 && !text.includes(key) &&
      !/sk-|https?:|[\x00-\x1f<>]|回合|阶段|小胜|大胜|玩家|游戏|胜利|胜负|已下令|已执行/i.test(text) ? text : ''};
  }
  if (!only(data, ['choice','brief']) || !Number.isInteger(data.choice) ||
      data.choice < 1 || data.choice > events.length || typeof data.brief !== 'string') return null;
  const e = events[data.choice - 1];
  const hexes = [e.at, e.via, e.destination].filter(Boolean);
  const brief = data.brief.trim();
  const lower = brief.toLowerCase();
  // 参谋提示常把地图格写成「E42.21（42.21）」：允许省略前方地图字母的同一格坐标，但不得出现其他坐标。
  const hexAllowed = new Set(hexes.flatMap(h => /^[a-f]\d/i.test(h) ? [h.toLowerCase(), h.toLowerCase().slice(1)] : [h.toLowerCase()]));
  const hexOk = hexes.every(h => {
    const k = h.toLowerCase();
    return lower.includes(k) || (/^[a-f]\d/i.test(k) && lower.includes(k.slice(1)));
  });
  const namedOk = [e.unit, e.enemy].filter(Boolean).every(name => brief.includes(name));
  // 禁止返回原始服务响应。不合格的表述置空，让游戏按所选编号回退到本地军情。
  const ok = brief.length <= 180 && !brief.includes(key) && !/sk-|https?:|[\x00-\x1f<>]|回合|阶段|小胜|大胜|玩家|算子|游戏|胜利|胜负/i.test(brief) &&
    !(['march','course'].includes(e.kind) && /已(经)?(执行|下令|调动|派遣|出发|到达|抵达|命令|批准)/.test(brief.replace(/\s/g,''))) &&
    namedOk && hexOk &&
    (brief.match(/[a-f]?\d{1,2}\.\d{1,2}/gi) || []).every(h => hexAllowed.has(h.toLowerCase()));
  return {choice: data.choice, brief: ok ? brief : ''};
}

export function createStaffHandler({readJsonBody, roster, env = process.env, fetchImpl = fetch, now = Date.now}) {
  const key = (env.SCS_DEEPSEEK_API_KEY || '').trim();
  const origin = (env.SCS_STAFF_ORIGIN || SITE).replace(/\/$/, '');
  const daily = Number(env.SCS_STAFF_DAILY_LIMIT ?? 100);
  const enabled = !!key && !/\s/.test(key) && Number.isSafeInteger(daily) && daily > 0 && daily <= 10000 &&
    /^(https:\/\/[a-z0-9.-]+(:\d+)?|http:\/\/(localhost|127\.0\.0\.1):\d+)$/i.test(origin);
  const visitors = new Map();
  let nextDay = 0, calls = 0, busy = 0;
  let minute = [];
  return async (req, res) => {
    if (req.method !== 'POST') return fail(res, 405, 'METHOD');
    if (!enabled) return fail(res, 503, 'UNAVAILABLE');
    // 不沿用大厅允许跨域的响应头。来源检查不代替用量上限。
    if (req.headers.origin !== origin || (req.headers['sec-fetch-site'] && req.headers['sec-fetch-site'] !== 'same-origin'))
      return fail(res, 403, 'ORIGIN');
    if (req.headers.authorization || req.headers['content-type']?.split(';')[0].trim().toLowerCase() !== 'application/json')
      return fail(res, 400, 'REQUEST');
    let body;
    try { body = await readJsonBody(req, 16384); }
    catch (e) { return fail(res, e.status === 413 ? 413 : 400, 'REQUEST'); }
    const facts = validate(body, roster);
    if (!facts || JSON.stringify(body).includes(key)) return fail(res, 400, 'REQUEST');
    if (res.destroyed) return;
    const time = now();
    if (time >= nextDay) {
      nextDay = (Math.floor(time / 86400000) + 1) * 86400000;
      calls = 0;
      visitors.clear();
    }
    if (calls >= daily) return fail(res, 429, 'DAILY_LIMIT');
    minute = minute.filter(t => t > time - 60000);
    if (busy >= 2 || minute.length >= 12) return fail(res, 429, 'BUSY');
    const existing = (req.headers.cookie || '').split(';').map(s => s.trim()).find(s => s.startsWith(COOKIE + '='))?.slice(COOKIE.length + 1);
    const id = visitors.has(existing) ? existing : randomUUID();
    const recent = (visitors.get(id) || []).filter(t => t > time - 60000);
    if (recent.length >= 3) return fail(res, 429, 'SLOW_DOWN');
    if (id !== existing) res.setHeader('Set-Cookie', COOKIE + '=' + id + '; Path=/; HttpOnly; Secure; SameSite=Strict');
    visitors.set(id, [...recent, time]);
    // 在等待网络之前扣额度。失败、超时和主动取消也计次，不能通过重试无限消费。
    busy++;
    calls++;
    minute.push(time);
    const ctrl = new AbortController();
    const abort = () => ctrl.abort();
    const timeout = setTimeout(abort, facts.kind==='opponent' ? 8000 : 15000);
    res.once('close', abort);
    try {
      const advice = await ask(fetchImpl, key, facts, body.events, ctrl.signal);
      if (!advice) return fail(res, 502, 'UNAVAILABLE');
      reply(res, 200, advice);
    } catch {
      fail(res, 502, 'UNAVAILABLE');
    } finally {
      clearTimeout(timeout);
      res.off('close', abort);
      busy--;
    }
  };
}
