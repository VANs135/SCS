// node tools/ins_assault_report.mjs <原局.log> <复测.log> ...
// 战报只观察已经发生的行动。不把弹幕已歼灭的敌军当作“没有进攻”的依据。
import {readFile} from 'node:fs/promises';
import {basename, resolve} from 'node:path';
import {fileURLToPath} from 'node:url';

export function summarize(text) {
  const turns = new Map();
  let phase = text.includes('AI 参谋局部复测 · INS') ? '炮击' : '';
  for (const line of text.replace(/^\uFEFF/,'').split(/\r?\n/)) {
    const record = /^T(\d+) (.*)$/.exec(line);
    if (!record) continue;
    const turn = Number(record[1]), msg = record[2];
    const heading = /^— (盟军|德军)：(.+?) 阶段/.exec(msg);
    if (heading) phase = heading[1]==='盟军' ? heading[2] : '';
    const supply = /^盟军 补给检查：(\d+) 个单位断补/.exec(msg);
    if (!['炮击','移动','战斗','进击'].includes(phase) && !supply) continue;
    if (!turns.has(turn)) turns.set(turn,{turn,fire:[],move:[],combat:[],exploit:[],oos:null});
    const row=turns.get(turn);
    if (supply) {
      row.oos=Number(supply[1]);
      phase='';
      continue;
    }
    if (phase==='炮击') {
      const shot=/^(?:空袭|离图炮击|炮击) (\S+?)：/.exec(msg);
      if (shot) row.fire.push(shot[1]);
      continue;
    }
    const battle=/^战斗 (\S+?)：攻 ([\d.]+) vs 防 ([\d.]+)，(.+?)，骰 (\d+) → (\S+)/.exec(msg);
    if (!battle) continue;
    const [,hex,attack,defense,odds,dice,result]=battle;
    const key={'移动':'move','战斗':'combat','进击':'exploit'}[phase];
    row[key].push({hex,attack:Number(attack),defense:Number(defense),odds,dice:Number(dice),result});
  }
  return [...turns.values()];
}

export function report(logs) {
  const lines=['# INS 盟军突破对照','','按战报阶段区分两次机动中的突袭与常规战斗。断补是当次盟军补给检查的总数。空缺表示日志没有该项记录。','火力目标按格合并，括号内为打击次数。攻击顺序中的加粗地名表示同一格曾在当次炮击阶段受到火力准备。','','| 战报 | 回合 | 移动突袭 | 常规战斗 | 进击突袭 | 断补 | 火力目标 | 攻击顺序 |','| --- | --- | --- | --- | --- | --- | --- | --- |'];
  const short=h=>h.replace(/_(?:Top|Bot)\./,'');
  for (const {name,rows} of logs) {
    for (const r of rows) {
      const fire=[...new Set(r.fire)].map(h=>short(h)+'（'+r.fire.filter(x=>x===h).length+'）').join('、');
      const order=[...r.move,...r.combat,...r.exploit].map(b=>r.fire.includes(b.hex)?'**'+short(b.hex)+'**':short(b.hex)).join(' → ');
      lines.push('| '+[name,r.turn,r.move.length,r.combat.length,r.exploit.length,r.oos??'—',fire||'—',order||'—'].join(' | ')+' |');
    }
  }
  lines.push('','原局和复测的参战编制、行动与掷骰顺序可能不同。首轮复测按原局重做火力准备，此后由参谋指挥。仅比较实际出现的行动，不能据此推算整局胜率。');
  return lines.join('\n');
}

if (process.argv[1] && resolve(process.argv[1])===fileURLToPath(import.meta.url)) {
  const files=process.argv.slice(2);
  if (!files.length) throw new Error('请提供一份或多份 INS 战报路径');
  const logs=[];
  for (const file of files) {
    const rows=summarize(await readFile(file,'utf8'));
    if (!rows.length) throw new Error('未识别到盟军行动记录 '+basename(file));
    logs.push({name:basename(file).replaceAll('|','\\|'),rows});
  }
  console.log(report(logs));
}
