import {test} from 'node:test';
import assert from 'node:assert/strict';
import {summarize,report} from '../tools/ins_assault_report.mjs';

test('keep allied attacks in phase order and distinguish missing supply',()=>{
  const fight='战斗 E_Top.42.21：攻 6.0 vs 防 2.5，3:1（地形左移-1），骰 8 → D1r2d1';
  const rows=summarize(['T1 — 盟军：移动 阶段','T1 '+fight,'T1 — 盟军：战斗 阶段','T1 '+fight,
    'T1 — 盟军：进击 阶段','T1 '+fight,'T1 盟军 补给检查：0 个单位断补','T1 — 德军：战斗 阶段',
    'T1 '+fight,'T2 — 盟军：移动 阶段','T2 '+fight].join('\r\n'));
  assert.equal(rows.length,2);
  assert.deepEqual(rows.map(r=>[r.move.length,r.combat.length,r.exploit.length,r.oos]),[[1,1,1,0],[1,0,0,null]]);
  assert.equal(rows[0].combat[0].defense,2.5);
  assert.match(report([{name:'test',rows}]),/E42.21 → E42.21 → E42.21/);
});

test('identify supporting air and off-map fire without counting German guns',()=>{
  const rows=summarize(['T1 — 盟军：炮击 阶段','T1 空袭 E_Bot.7.13：骰 3 → DG','T1 离图炮击 E_Bot.7.13：射 4',
    'T1 — 盟军：战斗 阶段','T1 战斗 E_Bot.7.13：攻 12.0 vs 防 3.0，4:1，骰 8 → D1',
    'T1 — 德军：炮击 阶段','T1 炮击 E_Bot.7.13：射 3'].join('\n'));
  assert.equal(rows[0].fire.length,2);
  assert.ok(report([{name:'test',rows}]).includes('E7.13（2） | **E7.13**'));
});
