/**
 * 单向向上流式跟底单测（覆盖高水位防下坠、跑道收缩守恒、首帧防超滚、目标严格单调递增）。
 */
declare const process: { exit: (c: number) => void };
import {
  MAX_DIP_CUSHION_VP,
  RUNWAY_MIN_FLOOR_VP,
  runwayBaseHeight,
  stepLiveHeight,
  nextMonotonicScrollTarget,
  shouldClearStaleRunway,
  reconcileCommittedTailConsumed,
} from '../../entry/src/main/ets/core/streamscroll';

let pass = 0;
let fail = 0;
function ok(name: string, cond: boolean, detail: string = ''): void {
  if (cond) { pass++; } else { fail++; console.log(`  ✗ ${name}${detail ? ` (${detail})` : ''}`); }
}
function eq(name: string, got: unknown, want: unknown): void {
  ok(name, got === want, `got=${JSON.stringify(got)} want=${JSON.stringify(want)}`);
}

// 1. 首帧测量只建基线，不产生超滚增量
{
  const s = stepLiveHeight(0, 420, 280, true);
  eq('首帧标记 isInitialMeasure', s.isInitialMeasure, true);
  eq('首帧高水位 = 420', s.nextHighWaterH, 420);
  eq('首帧 netScrollDy = 0（绝不把整行 420 当增量导致 Spring 回弹）', s.netScrollDy, 0);
  eq('首帧 dipCushionVp = 0', s.dipCushionVp, 0);
}

// 2. 跑道吸收区：总高度恒定，netScrollDy = 0
{
  const s = stepLiveHeight(100, 160, 280, true);
  eq('吸收区内高水位更新', s.nextHighWaterH, 160);
  eq('吸收区内 netScrollDy = 0', s.netScrollDy, 0);
  eq('吸收区内总高守恒', 160 + runwayBaseHeight(280, s.consumedVp) + s.dipCushionVp, 280);
}

// 3. 跨过吸收阈值（260 -> 310，targetRunway=280，底垫24）
{
  const s = stepLiveHeight(260, 310, 280, true);
  // prevSpacer = max(24, 280-260) = 24; nextSpacer = max(24, 280-280) = 24; shrink=0; growth=50
  eq('260->310 netScrollDy = 50', s.netScrollDy, 50);
  const s2 = stepLiveHeight(240, 290, 280, true);
  // prevSpacer = 40, nextSpacer = 24, shrink = 16, growth = 50 => net = 34
  eq('240->290 精确扣除跑道收缩 16vp => netScrollDy = 34', s2.netScrollDy, 34);
}

// 4. 迭代交接短暂高度回落：高水位不降，dipCushionVp 精确填平，总高度严格不减！
{
  const beforeTotal = 600 + runwayBaseHeight(280, 280) + 0;
  const dip = stepLiveHeight(600, 565, 280, true);
  eq('回落期间高水位锁定 600', dip.nextHighWaterH, 600);
  eq('回落 35vp 由 dipCushionVp=35 精确填平', dip.dipCushionVp, 35);
  eq('回落期间 netScrollDy = 0（绝不反向滚动）', dip.netScrollDy, 0);
  const duringTotal = 565 + runwayBaseHeight(280, dip.consumedVp) + dip.dipCushionVp;
  eq('回落瞬间总高度纹丝不动（彻底消除先向下掉）', duringTotal, beforeTotal);

  // 新迭代长到 640：只滚动超过原高水位 600 的真实增量 40vp（不是 640-565=75vp！）
  const grow = stepLiveHeight(dip.nextHighWaterH, 640, 280, true);
  eq('新迭代增长后高水位 = 640', grow.nextHighWaterH, 640);
  eq('新迭代增长后 dipCushionVp 清零', grow.dipCushionVp, 0);
  eq('新迭代净滚动增量 = 40（仅滚真实净增长，不重复滚回落段）', grow.netScrollDy, 40);
}

// 5. 单调目标计算：在飞动画未结束时新增长累加在 prevTargetY 上，绝不倒退
{
  const t1 = nextMonotonicScrollTarget(1000, -1, 50, 500);
  eq('首次目标 = 1050', t1, 1050);
  // 40ms 后 curY 刚走到 1020，又来 +30 => 必须累加在 1050 上得 1080（绝不是 1020+30=1050）
  const t2 = nextMonotonicScrollTarget(1020, t1, 30, 40);
  eq('在飞动画叠加目标 = 1080（严格递增）', t2, 1080);
  ok('严格大于 curY', t2 > 1020 && t2 > t1);
  // 动画超时后从最新 curY 起算
  const t3 = nextMonotonicScrollTarget(1080, t2, 20, 300);
  eq('动画结束后从 curY 起算 = 1100', t3, 1100);
}

eq('最小底垫常量 = 24', RUNWAY_MIN_FLOOR_VP, 24);

// 6. 切后台期间回合已落盘：回前台必须立即清空过期跑道，绝不留下 ~42vh 永久空白
eq('切后台且已空闲+助手已落盘 ⇒ 清空过期跑道', shouldClearStaleRunway(true, false, false, 'assistant', true), true);
eq('切后台但仍在跑 busy ⇒ 保留跑道', shouldClearStaleRunway(true, true, true, 'assistant', true), false);
eq('切后台但只有用户消息尚未产出回复 ⇒ 保留跑道', shouldClearStaleRunway(true, false, false, 'user', true), false);
eq('一直留在前台 ⇒ 不强制清空（由末尾助手行真实高度吸收）', shouldClearStaleRunway(true, false, false, 'assistant', false), false);

// 7. 已落盘末尾助手行真实高度回填：回复 ≥ 42vh 时跑道全额吸收（零残留空白）
eq('长回复 1200vp 对齐 280vp 跑道 ⇒ 全额吸收 280', reconcileCommittedTailConsumed(1200, 280), 280);
eq('短回复 90vp 对齐 280vp 跑道 ⇒ 吸收 90（剩余 190 防跳动）', reconcileCommittedTailConsumed(90, 280), 90);
eq('吸收满额后跑道仅留最小底垫 24vp', runwayBaseHeight(280, reconcileCommittedTailConsumed(1200, 280)), 24);

// 8. P0 回归防护：大幅高度收缩（如折叠长思考 / regionsBefore 折叠，8000 -> 120）绝不能产生数千 vp 空白垫片！
{
  const bigCollapse = stepLiveHeight(8000, 120, 280, true);
  eq('大幅收缩超过 MAX_DIP_CUSHION_VP ⇒ dipCushionVp 必须归 0（绝不白屏）', bigCollapse.dipCushionVp, 0);
  eq('大幅收缩后高水位重置为 120', bigCollapse.nextHighWaterH, 120);
  eq('大幅收缩后 consumedVp 对齐 120', bigCollapse.consumedVp, 120);
  ok('MAX_DIP_CUSHION_VP 硬上限 ≤ 48vp', MAX_DIP_CUSHION_VP <= 48);
}

console.log(`streamscroll: ${pass} passed, ${fail} failed`);
process.exit(fail > 0 ? 1 : 0);
