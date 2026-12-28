/**
 * 流式/新迭代出现时的**单向向上跟底**纯逻辑（可脱机单测；不 import ArkUI）。
 *
 * 解决真机 P0「新迭代从下方出现时先向下再向上，看起来像抖动」的三重根因：
 *  1. 迭代交接瞬间（LiveTailView → IterBlocksView / 占位行切换），live 行高度可能短暂回落 8–40vp；
 *     List 在贴底时会立刻把 yOffset 往回钳位，导致整屏内容**先向下掉**，紧接着新迭代长出来又被推**向上**。
 *     → 用单调高水位线 `highWaterH` + `dipCushionVp` 兜底：回落期间由底部占位等量补齐，总高度绝不缩水。
 *  2. 底部 42vh 跑道在 `h` 跨过吸收阈值时同时收缩，旧实现未精确扣除跑道收缩量，且首帧 `prevH=0` 把整行高度
 *     当成 `delta` 塞进 `curY + dy` → 超出 `maxScrollOffset` 触发 `EdgeEffect.Spring` 向下回弹。
 *     → 用守恒公式 `netGrowth = growth - (prevSpacerH - nextSpacerH)` 精确对齐 `maxScrollOffset` 增量；
 *       首帧只建基线，绝不把整行高度当增量。
 *  3. 旧实现把 `dy` 加在运动中的 `curY` 上且节流长达 110ms → 新迭代先向下撑出停顿 ~100ms 再向上跳。
 *     → 维护单调递增目标 `targetY = max(curY, prevTargetY) + dy`，确保 `yOffset` 严格只增不减
 *       （画面内容**只向上**，绝不回头向下），配合无超调 `Curve.LinearOutSlowIn` 丝滑跟进。
 */

/** 底部留白跑道的最小底垫（vp）。 */
export const RUNWAY_MIN_FLOOR_VP: number = 24;

/**
 * 迭代交接防下坠垫片（`dipCushionVp`）的硬上限（vp）：
 * ⛔ 仅用于吸收迭代交接瞬间（LiveTailView → IterBlocksView）8–48vp 的微小高度抖动。
 *    若 `prevHighWater - newH > MAX_DIP_CUSHION_VP`（例如折叠长思考块、服务端区域折叠 `regionsBefore`、
 *    或新回合接管），属于真实结构收缩 —— 必须同步回落高水位并清零垫片；否则 `dipCushionVp` 会飙到
 *    数千 vp（真机 P0 实证：`origBounds` 26,622px = 8000vp 整屏纯白！）。
 */
export const MAX_DIP_CUSHION_VP: number = 48;

export class LiveHeightStep {
  /** 更新后的高水位线（vp）。 */
  nextHighWaterH: number = 0;
  /** RunwaySpacerView 应消费的跑道高度（vp）。 */
  consumedVp: number = 0;
  /** 高度短暂回落时的防下坠垫片（vp，≥0；成长时为 0）。 */
  dipCushionVp: number = 0;
  /** 列表总内容高度的**精确净增量**（vp，≥0；已扣除跑道同时收缩量）。 */
  netScrollDy: number = 0;
  /** 是否为首帧建基线（首帧不做 `curY + dy` 增量滚动，避免超滚回弹）。 */
  isInitialMeasure: boolean = false;
}

/** 计算底部跑道在给定已消费高度下的基础高度（不含 dip 垫片）。 */
export function runwayBaseHeight(targetRunway: number, consumedVp: number): number {
  if (targetRunway <= 0) {
    return 0;
  }
  const c: number = Math.min(targetRunway, Math.max(0, Math.round(consumedVp)));
  return Math.max(RUNWAY_MIN_FLOOR_VP, targetRunway - c);
}

/**
 * 计算 live 行高度变化一步的精确状态转移。
 *
 * 不变量：
 *  - `isBusy === true` 且 `prevHighWater > 0` 时：`newH + runwayBaseHeight + dipCushionVp` 单调不减
 *    （迭代交接瞬间即使 `newH` 变小，总高度也纹丝不动 ⇒ 绝不发生“先向下掉”）。
 *  - `netScrollDy >= 0` 恒成立，且等于列表底部真实净增长（扣除跑道同步收缩量 ⇒ 绝不超滚回弹）。
 */
export function stepLiveHeight(
  prevHighWater: number,
  newH: number,
  targetRunway: number,
  isBusy: boolean,
): LiveHeightStep {
  const out: LiveHeightStep = new LiveHeightStep();
  if (!(newH > 0)) {
    out.nextHighWaterH = prevHighWater;
    out.consumedVp = targetRunway > 0 ? Math.min(targetRunway, Math.max(0, Math.round(prevHighWater))) : 0;
    return out;
  }

  // 首帧测量：建立高水位基线，同步跑道消费，不产生 `curY + h` 超滚增量
  if (!(prevHighWater > 0)) {
    out.isInitialMeasure = true;
    out.nextHighWaterH = newH;
    out.consumedVp = targetRunway > 0 ? Math.min(targetRunway, Math.round(newH)) : 0;
    out.dipCushionVp = 0;
    out.netScrollDy = 0;
    return out;
  }

  // 迭代交接短暂高度回落（≤ MAX_DIP_CUSHION_VP）：保持高水位线不变，用 dipCushionVp 精确填平差额，零下坠、零滚动；
  // 若回落幅度超过 MAX_DIP_CUSHION_VP（折叠思考块 / 区域折叠 / 换回合），属真实结构收缩：
  // 立即重设高水位为 newH 并清零垫片，绝不制造大段空白！
  if (newH <= prevHighWater) {
    const dip: number = Math.round(prevHighWater - newH);
    if (isBusy && dip <= MAX_DIP_CUSHION_VP) {
      out.nextHighWaterH = prevHighWater;
      out.consumedVp = targetRunway > 0 ? Math.min(targetRunway, Math.round(prevHighWater)) : 0;
      out.dipCushionVp = dip;
      out.netScrollDy = 0;
      return out;
    }
    out.nextHighWaterH = newH;
    out.consumedVp = targetRunway > 0 ? Math.min(targetRunway, Math.round(newH)) : 0;
    out.dipCushionVp = 0;
    out.netScrollDy = 0;
    return out;
  }

  // 真实净增长（超过高水位线）：清掉 dip 垫片，精确扣除跑道同步收缩量
  const growth: number = newH - prevHighWater;
  const prevConsumed: number = targetRunway > 0 ? Math.min(targetRunway, Math.round(prevHighWater)) : 0;
  const nextConsumed: number = targetRunway > 0 ? Math.min(targetRunway, Math.round(newH)) : 0;
  const prevSpacer: number = runwayBaseHeight(targetRunway, prevConsumed);
  const nextSpacer: number = runwayBaseHeight(targetRunway, nextConsumed);
  const spacerShrink: number = Math.max(0, prevSpacer - nextSpacer);

  out.nextHighWaterH = newH;
  out.consumedVp = nextConsumed;
  out.dipCushionVp = 0;
  out.netScrollDy = Math.max(0, growth - spacerShrink);
  return out;
}

/**
 * 计算单向向上的下一个滚动目标 `yOffset`：
 *  - 若上一次流式动画仍在进行中（`elapsedMs < activeWindowMs`）且上次目标尚未到达（`prevTargetY > curY`），
 *    则在 `prevTargetY` 基础上累加 `dy`（绝不从落后的 `curY` 重算导致目标倒退/掉速）；
 *  - 返回值严格满足 `targetY >= curY + dy > curY`（单调递增，画面内容只向上、绝不向下）。
 */
export function nextMonotonicScrollTarget(
  curY: number,
  prevTargetY: number,
  dy: number,
  elapsedMs: number,
  activeWindowMs: number = 220,
): number {
  const safeCur: number = curY > 0 ? curY : 0;
  const safeDy: number = dy > 0 ? dy : 0;
  const base: number = (prevTargetY > safeCur && elapsedMs >= 0 && elapsedMs < activeWindowMs)
    ? prevTargetY
    : safeCur;
  return base + safeDy;
}

/**
 * 判据：后台切换回来时，若发送跑道已过期（回合在后台已完成落盘，当前已空闲且无在飞 live 行），
 * 应立即清空 `runwayChatId`，避免底部残留一整块 ~42vh 的永久空白。
 */
export function shouldClearStaleRunway(
  runwayActive: boolean,
  isBusy: boolean,
  hasLiveRow: boolean,
  lastRowRole: string,
  pausedInBg: boolean,
): boolean {
  return runwayActive && !isBusy && !hasLiveRow && pausedInBg && lastRowRole === 'assistant';
}

/**
 * 当最后一条已落盘助手行完成布局测量时，按其真实高度对齐跑道已消费高度（对齐 Web `minHeight: 42vh` 语义）：
 * 无论该回复是在前台极速落盘、SSE 重连补回还是从未挂载 live 行，只要回复本身 ≥ 42vh，
 * 底部跑道必然吸收完毕，绝不残留大段空白。
 */
export function reconcileCommittedTailConsumed(
  committedRowH: number,
  targetRunway: number,
): number {
  if (!(targetRunway > 0) || !(committedRowH > 0)) {
    return 0;
  }
  return Math.min(targetRunway, Math.round(committedRowH));
}
