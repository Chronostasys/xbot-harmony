/**
 * 上下文压缩点（compaction）纯逻辑测试 —— 判定 / 摘要拆分 / 迭代锚定。
 *
 * 权威基准（web）：
 *   · `web/src/components/agent/CompactionDivider.tsx:20-27`  splitMarker
 *   · `web/src/components/agent/TurnBody.tsx:992-1013`        compactionByIter（锚定 + 窗口外挂起）
 *
 * ⚠️ 判别力自证（提交信息）：把 `compactionAnchors` 的 `n <= after` 改成 `n < after`
 *   （或删掉窗口外挂起那行），本文件的锚定用例**必红**（见下方 ④⑤ 与 ⑦）。
 */
declare const process: { exit: (c: number) => void };
declare function require(m: 'fs'): { readFileSync(p: string, e: string): string };
declare function require(m: 'path'): { join(...p: string[]): string };
declare const __dirname: string;

import {
  anchorsAt, COMPACTED_LABEL, compactionAnchorTitle, compactionAnchors, compactionCoordBadge,
  CompactMarker, DEFAULT_MARKER_TITLE, formatCompactionDensity, formatCompactionTime,
  hasExpandableBody, NO_COMPACTIONS, splitMarker,
} from '../../entry/src/main/ets/core/compaction';
import { WebCompaction } from '../../entry/src/main/ets/core/chattypes';
import { normalizeEvent } from '../../entry/src/main/ets/core/normalize';
import { initialChatState, reduce } from '../../entry/src/main/ets/core/reduce';
import { emptyState, type State } from '../../entry/src/main/ets/core/model_types';
import { adapt } from '../../entry/src/main/ets/core/model_adapter';
import { stepAll } from '../../entry/src/main/ets/core/model_step';

const fs = require('fs');
const pathMod = require('path');

let pass = 0, fail = 0;
function ok(name: string, cond: boolean): void {
  if (cond) { pass++; } else { fail++; console.log(`  ✗ ${name}`); }
}
function eq(name: string, got: unknown, want: unknown): void {
  const g = JSON.stringify(got), w = JSON.stringify(want);
  if (g === w) { pass++; } else { fail++; console.log(`  ✗ ${name}\n      got  ${g}\n      want ${w}`); }
}

function mk(afterIteration: number, content?: string): WebCompaction {
  const c: WebCompaction = { afterIteration };
  if (content !== undefined) { c.content = content; }
  return c;
}
/** anchors 表 → 便于断言的「anchor → 压缩点 index 列表」。 */
function dump(m: Map<number, WebCompaction[]>): string {
  const keys: number[] = [];
  m.forEach((_v: WebCompaction[], k: number) => { keys.push(k); });
  keys.sort((a: number, b: number) => a - b);
  const parts: string[] = [];
  for (const k of keys) {
    const arr: WebCompaction[] = anchorsAt(m, k);
    const idx: number[] = [];
    for (const c of arr) { idx.push(c.afterIteration); }
    parts.push(`${k}:[${idx.join(',')}]`);
  }
  return parts.join(' ');
}

// ── ① 文案 / 常量（对齐 web i18n `agent.compacted` = zh-CN.ts:236）──
eq('文案 = 上下文已压缩', COMPACTED_LABEL, '上下文已压缩');
eq('标题兜底 = [Compacted context]', DEFAULT_MARKER_TITLE, '[Compacted context]');

// ── ② splitMarker 边界（逐字对齐 web CompactionDivider.tsx:20-27）──
{
  const m0: CompactMarker = splitMarker(undefined);
  eq('无 content ⇒ 兜底标题 + 空正文', [m0.title, m0.body], [DEFAULT_MARKER_TITLE, '']);

  const m1: CompactMarker = splitMarker('');
  eq('空串 ⇒ 兜底标题 + 空正文', [m1.title, m1.body], [DEFAULT_MARKER_TITLE, '']);

  const m2: CompactMarker = splitMarker('[Compacted context]');
  eq('只有标题行 ⇒ title=标记、body 空', [m2.title, m2.body], ['[Compacted context]', '']);

  const m3: CompactMarker = splitMarker('[Compacted context]\n\n这里是摘要正文\n第二行');
  eq('标题 + 正文（trim）', [m3.title, m3.body], ['[Compacted context]', '这里是摘要正文\n第二行']);

  // 前导空白/换行：trimStart 后首行为标题
  const m4: CompactMarker = splitMarker('\n\n  [Compacted context]\n  正文  ');
  eq('前导换行被 trimStart、正文右侧 trim', [m4.title, m4.body], ['[Compacted context]', '正文']);

  // ⚠️ trimStart 会吃掉**全部**前导空白（含换行）⇒ "首行为空白"不可达；
  //    全空白内容 ⇒ trim 后为空 ⇒ 兜底标题（与 web `title || '[Compacted context]'` 同源）。
  const m5: CompactMarker = splitMarker('   \n  ');
  eq('全空白 ⇒ 兜底标题 + 空正文', [m5.title, m5.body], [DEFAULT_MARKER_TITLE, '']);
}

// ── ③ hasExpandableBody（决定是否显示展开箭头）──
ok('无正文 ⇒ 不可展开', !hasExpandableBody(mk(0, '[Compacted context]')));
ok('有正文 ⇒ 可展开', hasExpandableBody(mk(0, '[Compacted context]\n\n摘要')));
ok('undefined ⇒ 不可展开', !hasExpandableBody(undefined));

// ── ④ 无压缩 ⇒ 空表；缺省 anchor ⇒ 共享空数组（零渲染契约）──
{
  const empty: Map<number, WebCompaction[]> = compactionAnchors([1, 2, 3], undefined);
  eq('undefined ⇒ 空表', empty.size, 0);
  eq('空数组 ⇒ 空表', compactionAnchors([1, 2, 3], []).size, 0);
  ok('缺省 anchor ⇒ 返回共享空数组（无分配）', anchorsAt(empty, 7) === NO_COMPACTIONS);
}

// ── ⑤ 锚定：afterIteration ∈ iterNums ⇒ 落在**该迭代之后** ──
{
  const m: Map<number, WebCompaction[]> = compactionAnchors([1, 2, 3, 4], [mk(3)]);
  eq('after=3 且 3 在窗口内 ⇒ anchor=3', dump(m), '3:[3]');
  ok('anchor=3 处有压缩点', anchorsAt(m, 3).length === 1);
  ok('anchor=0 处无压缩点', anchorsAt(m, 0) === NO_COMPACTIONS);
}

// ── ⑥ afterIteration=0 ⇒ 第一个迭代之前（turn 顶部 leading）──
{
  const m: Map<number, WebCompaction[]> = compactionAnchors([1, 2, 3], [mk(0)]);
  eq('after=0 ⇒ anchor=0', dump(m), '0:[0]');
}

// ── ⑦ 折叠跳号：afterIteration 落在**两个已渲染块之间** ⇒ 落到最近的更早块 ──
{
  // 迭代 2 被工具 only 折叠吸收 ⇒ 已渲染块号 = [1, 3, 4]；after=2 ⇒ anchor=1
  const m: Map<number, WebCompaction[]> = compactionAnchors([1, 3, 4], [mk(2)]);
  eq('跳号：after=2 ⇒ anchor=1（压缩点不丢）', dump(m), '1:[2]');
  // after=5（> 最后一个块 4）⇒ **越界挂起**（不渲染）。
  // ⛔ 2026-10-14 用户报障：「cancel 后『上下文已压缩』跑到**最下方**」的真形态就是这里
  //    —— 旧行为把它锚到**末块**（= turn 末尾）⇒ 横线画在不存在的"后面"。
  //    新规则（web `TurnBody.tsx:997-1003` 窗口守卫 + `derive.ts:333-344` 的「不连续零容忍」）：
  //    `afterIteration` 超出本 turn **现有**末块 ⇒ 该压缩点属于更靠后的未下发内容 ⇒ 挂起。
  // ⚡ 2026-11-20 语义收紧（用户真机：`iters=1,4,5,8,9 comps=10` ⇒ 旧守卫把紧凑末尾的压缩点
  //   误杀 ⇒ 永远看不到胶囊）。`after = last + 1` 表示「压缩紧跟本 turn 最后一个迭代之后」
  //   ⇒ 锚到 last（turn 末尾）是唯一正确位置，**必须渲染**；仍挂起的是 `after > last + 1`
  //   （cancel/重提交让迭代列表变短那种形态）。
  eq('after=5 = 末块+1 ⇒ 锚到末块（末尾压缩必须可见）', dump(compactionAnchors([1, 3, 4], [mk(5)])), '4:[5]');
}

// ── ⑧ 窗口外挂起（web TurnBody.tsx:996-1003）：after 落在全部已渲染块之前 ⇒ 不渲染 ──
{
  const m: Map<number, WebCompaction[]> = compactionAnchors([5, 6, 7], [mk(2)]);
  eq('after=2 早于窗口首块 5 ⇒ 挂起（不渲染）', m.size, 0);
  // 但 after=0（真·turn 开头）不被挂起
  eq('after=0 属于窗口顶 ⇒ 不挂起', dump(compactionAnchors([5, 6, 7], [mk(0)])), '0:[0]');
  // 边界：after 恰等于窗口首块 ⇒ 不挂起
  eq('after=5 恰为窗口首块 ⇒ 不挂起', dump(compactionAnchors([5, 6, 7], [mk(5)])), '5:[5]');
}

// ── ⑨ 同一 anchor 多个压缩点 ⇒ 归组、保序 ──
{
  const a: WebCompaction = mk(3, 'A');
  const b: WebCompaction = mk(3, 'B');
  const m: Map<number, WebCompaction[]> = compactionAnchors([1, 2, 3], [a, b]);
  eq('同 anchor 归组、保持出现顺序', dump(m), '3:[3,3]');
  eq('归组后同数组（顺序 A,B）', anchorsAt(m, 3).map((c: WebCompaction) => c.content), ['A', 'B']);
}

// ── ⑩ 多次压缩 + 多 anchor 混合 ──
{
  const list: WebCompaction[] = [mk(0), mk(2), mk(4), mk(9)];
  const m: Map<number, WebCompaction[]> = compactionAnchors([1, 2, 3, 4], list);
  // after=9 超过末块 4 ⇒ **挂起**（同上：不在 turn 末尾画线）；其余三点按锚定归位。
  eq('混合：0 / 2 / 4（9 越界挂起）', dump(m), '0:[0] 2:[2] 4:[4]');
}

// ── ⑪ 字段缺失 / 迭代号错位（脏数据不崩、判定正确）──
{
  // afterIteration 为负数（脏数据）：<= 任何块 ⇒ anchor=0（不抛、不丢）
  eq('负 afterIteration ⇒ anchor=0', dump(compactionAnchors([1, 2], [mk(-3)])), '0:[-3]');
  // 已渲染块为空（无迭代）⇒ 一律 anchor=0
  eq('无已渲染块 ⇒ anchor=0', dump(compactionAnchors([], [mk(2)])), '0:[2]');
  // 无 content 字段：splitMarker 兜底、body 空
  const c: WebCompaction = mk(1);
  eq('缺 content ⇒ body 空', splitMarker(c.content).body, '');
  ok('缺 content ⇒ 不可展开', !hasExpandableBody(c));
}

// ── ★ 锚点必须与渲染**同源**（用户 2026-11-20 真机：[CPT] anchors=10 kept=1/1 但无胶囊）──
// 渲染遍历 `ForEach(this.mergedBlocks())`（纯工具迭代被 pillmerge 合并 ⇒ head 号会变）；
// 若锚点仍按**未合并**的 `this.iters.blocks` 迭代号算，`compactionsAt(head)` 恒查不到 ⇒
// 压缩点「算出来了但不渲染」。⛔ 判据钉调用点，不钉"函数存在"。
{
  const viewSrc: string = fs.readFileSync(
    pathMod.join(__dirname, '..', '..', '..', '..', 'entry/src/main/ets/components/IterBlocksView.ets'), 'utf8');
  const i2: number = viewSrc.indexOf('private compactionMap(): Map<number, WebCompaction[]> {');
  ok('★ 找得到 compactionMap()', i2 >= 0);
  const body: string = i2 >= 0 ? viewSrc.substring(i2, i2 + 900) : '';
  ok('★ 锚点用 mergedBlocks()（与 ForEach 同源）', body.indexOf('this.mergedBlocks()') >= 0);
  ok('★ 锚点不得再用未合并的 iters.blocks', body.indexOf('this.iters.blocks') < 0);
}

// ── ★ 压缩点紧跟末尾之后（after = last + 1）必须锚到末尾（用户 2026-11-20 真机）────────
// 真机： ⇒ 旧守卫 last(9) < after(10) 直接丢弃。
{
  eq('★ after = last+1 ⇒ 锚到末迭代（末尾）', dump(compactionAnchors([1, 4, 5, 8, 9], [mk(10)])), '9:[10]');
  eq('★ after 远超末尾 ⇒ 仍挂起（不画错位置）', dump(compactionAnchors([1, 2], [mk(99)])), '');
  eq('★ after 在中间 ⇒ 锚到 ≤after 的最大块', dump(compactionAnchors([1, 4, 5, 8, 9], [mk(4)])), '4:[4]');
}

// ── ⑫ Memory Crystal 遥测格式（对齐 web CompactionDivider.tsx）──
{
  eq('coordBadge(22)', compactionCoordBadge(22), 'ITER #22');
  eq('coordBadge(0)', compactionCoordBadge(0), 'TURN HEAD');
  eq('anchorTitle(22)', compactionAnchorTitle(22), 'CAUSAL ANCHOR · AFTER ITER #22');
  eq('anchorTitle(0)', compactionAnchorTitle(0), 'CAUSAL ANCHOR · TURN HEAD');
  eq('density(0)', formatCompactionDensity(0), '');
  eq('density(420)', formatCompactionDensity(420), 'Σ 420c');
  eq('density(6210)', formatCompactionDensity(6210), 'Σ 6.2k');
  eq('time(empty)', formatCompactionTime(''), '');
  eq('time(invalid)', formatCompactionTime('not-a-date'), '');
  ok('time(valid RFC3339) => HH:mm:ss', /^\d{2}:\d{2}:\d{2}$/.test(formatCompactionTime('2026-12-09T16:32:45Z')));
}

// ── ⑬ 实时 causal compaction 链路 + 跨时间戳格式去重（web 6716ca1f + 7f5c0c07）──
{
  const evs = normalizeEvent({
    type: 'compaction',
    chat_id: 'chat_1',
    seq: 10,
    compaction: {
      turn_id: 7,
      after_iteration: 3,
      content: '[Compacted context]\n\nSummary body',
      timestamp: '2026-12-09T16:32:45.000Z',
    },
  }, 'chat_1');
  ok('normalize compaction => 1 turn_compacted event', evs !== null && evs.length === 1 && evs[0].type === 'turn_compacted');

  // reduce: live turn 接收 compaction + 随后 progress_structured 带不同格式时间戳（±1s）⇒ 必须去重为 1 条
  let s = initialChatState('chat_1');
  const openEvs = normalizeEvent({
    type: 'progress_structured',
    chat_id: 'chat_1',
    seq: 1,
    progress: { phase: 'thinking', iteration: 3, turn_id: 7, active_tools: [] },
  }, 'chat_1') ?? [];
  for (const e of openEvs) s = reduce(s, e);
  for (const e of (evs ?? [])) s = reduce(s, e);
  const dupTickEvs = normalizeEvent({
    type: 'progress_structured',
    chat_id: 'chat_1',
    seq: 11,
    progress: {
      phase: 'thinking',
      iteration: 4,
      turn_id: 7,
      active_tools: [],
      compactions: [
        { after_iteration: 3, content: '[Compacted context]\n\nSummary body', timestamp: '2026-12-09T16:32:46Z' },
      ],
    },
  }, 'chat_1') ?? [];
  for (const e of dupTickEvs) s = reduce(s, e);
  const t = s.turns.get(7 as never);
  const comps = t && t.phase.kind !== 'committed' ? t.phase.data.compactions : [];
  eq('reduce 跨时间戳格式去重 ⇒ 恰 1 条压缩点', comps ? comps.length : 0, 1);

  // model_adapter + model_step: 同样的 live compaction + 跨时间戳去重
  let ms: State = emptyState('chat_1', 0, -1);
  ms = stepAll(ms, adapt({ type: 'turn_started', seq: 1, turnID: 7, content: 'hi' }, 'chat_1', 0), '2026-12-09T16:32:40Z').state;
  for (const e of (evs ?? [])) {
    ms = stepAll(ms, adapt(e as never, 'chat_1', 0), '2026-12-09T16:32:45Z').state;
  }
  for (const e of dupTickEvs) {
    ms = stepAll(ms, adapt(e as never, 'chat_1', 0), '2026-12-09T16:32:46Z').state;
  }
  const mt = ms.turns.get(7);
  eq('model_step 实时压缩 + 跨时间戳去重 ⇒ 恰 1 条压缩点', mt ? mt.compactions.length : 0, 1);
  eq('model_step 保留 afterIteration=3', mt ? mt.compactions[0].afterIteration : -1, 3);
}
console.log(`\ncompaction.test: ${pass} passed / ${fail} failed`);
if (fail > 0) { process.exit(1); }
process.exit(0);
