/**
 * 图片查看器的**纯逻辑**（可脱机单测）：缩放与平移的夹取、双击档位、保存文件名。
 *
 * 为什么要夹取：不夹取的话双指缩放会把图缩到 0 或者放到几十倍、平移能把图拖出屏幕外
 * 再也找不回来（用户只能退出重开）。
 *
 * ── 2026-11-26 用户 P1：「点开图片放大后永远居中，看不到边缘细节」────────────────
 *   真根因是 `Lightbox` 把**从未赋值的** `imgW/imgH`（恒 0）喂给 `panLimit` ⇒ 上限恒 0
 *   ⇒ `tx/ty` 恒 0（平移完全无效）；缩放又恒绕**视口中心** ⇒ 越想看边缘越看不到。
 *   修法（本文件）：`fitContain`（Contain 的真实显示尺寸）+ `zoomAnchor`/`applyZoom`
 *   （锚点缩放，手指按住哪哪不动）+ `flingTarget`（松手惯性，省得反复抓-拖-放）。
 *   下界也从 0.5 抬到 1（Contain 已整图可见，再缩只留黑边还搅乱手势语义）。
 */

/**
 * 允许的缩放范围：**1 ~ 6**。
 *
 * ⛔ 下界为什么是 1（旧值 0.5，2026-11-26 改）：图已按 `objectFit:Contain` 完整装进视口 ⇒
 *   再缩小只是把图变小（四周留黑更多），没有任何"看到更多内容"的收益；更糟的是它和
 *   `isZoomed()`/下滑关闭的语义打架（`isZoomed(0.5)===true` ⇒ 图明明比视口小却"算放大"
 *   ⇒ 下滑关闭被禁用、平移却被 `panLimit` 夹成 0 ⇒ 手势全哑）。用户诉求是"看清边缘"，
 *   需要的是**放大 + 能拖到边**，不需要缩得出屏。
 */
export function minScale(): number {
  return 1;
}

export function maxScale(): number {
  return 6;
}

/** 夹取缩放（NaN/非正回落 1）。 */
export function clampScale(s: number): number {
  if (!Number.isFinite(s) || s <= 0) {
    return 1;
  }
  if (s < minScale()) {
    return minScale();
  }
  if (s > maxScale()) {
    return maxScale();
  }
  return s;
}

/** 双击档位：1 ↔ 2.5（再双击回 1）。 */
export function nextZoom(current: number): number {
  return Math.abs(current - 1) < 0.01 ? 2.5 : 1;
}

/**
 * 可平移的最大位移（图未放大时不允许平移；放大后按放大倍数给出边界）。
 *
 * ⚠️ `imageSize` 必须是**该轴上的显示尺寸**（`fitContain` 的产物），不是像素尺寸 ——
 *   传像素尺寸会让大图在小屏上"能拖出巨远的空白"。
 */
export function panLimit(scale: number, viewport: number, imageSize: number): number {
  const s: number = clampScale(scale);
  if (s <= 1.01) {
    return 0;
  }
  const scaled: number = imageSize * s;
  return Math.max(0, (scaled - viewport) / 2);
}

/** 夹取位移（两个方向都用各自的上限）。 */
export function clampOffset(v: number, limit: number): number {
  if (!Number.isFinite(v) || limit <= 0) {
    return 0;
  }
  if (v < -limit) {
    return -limit;
  }
  if (v > limit) {
    return limit;
  }
  return v;
}

// ── 显示尺寸 / 锚点缩放 / 惯性（2026-11-26：修「放大后永远居中、看不到边缘」）──────────

/** 视口内的一对长度（vp）。 */
export interface FitSize {
  w: number;
  h: number;
}

/**
 * `objectFit:Contain` 下的**实际显示尺寸**（等比装进视口）。
 *
 * ⛔ 为什么必须有它：`panLimit` 要的是"图在 scale=1 时占多大屏幕"，而组件此前传的是
 *   **从未赋值的** `imgW/imgH`（恒 0）⇒ `panLimit` 恒返 0 ⇒ `clampOffset` 恒返 0
 *   ⇒ `tx/ty` 永远是 0 ⇒ **放大后一拖就回中，边缘细节永远看不到**（用户 2026-11-26 亲报）。
 *   入参非法（含 0/Nan）⇒ 0×0（等价"不可平移"，不给错误边界）。
 */
export function fitContain(imgW: number, imgH: number, viewW: number, viewH: number): FitSize {
  if (!(imgW > 0) || !(imgH > 0) || !(viewW > 0) || !(viewH > 0)) {
    return { w: 0, h: 0 };
  }
  const k: number = Math.min(viewW / imgW, viewH / imgH);
  return { w: imgW * k, h: imgH * k };
}

/**
 * 以锚点缩放时的**新位移**：保持锚点下的内容不动。
 *
 * 模型：内容坐标 u（相对内容中心，未缩放）在屏幕上出现在 `t + u·s`；锚点 p 对应
 * `u = (p - t)/s`，换到 s' 后要 `p = t' + u·s'` ⇒ **t' = p − (p − t)·s'/s**。
 *
 * 为什么需要：旧实现缩放恒绕**视口中心** ⇒ 想看清图**左下角的字**，放大后它跑到屏外，
 * 只能再拖（而拖动又是坏的）。锚点缩放让"手指按住哪，哪就留在原地"。
 */
export function zoomAnchor(anchor: number, offset: number, sOld: number, sNew: number): number {
  if (!Number.isFinite(anchor) || !Number.isFinite(offset) || !Number.isFinite(sOld) || !Number.isFinite(sNew)
    || sOld <= 0) {
    return 0;
  }
  return anchor - (anchor - offset) * (sNew / sOld);
}

/** 缩放 + 位移的**唯一状态**（`applyZoom` 的入/出参）。 */
export interface ZoomState {
  zoom: number;
  tx: number;
  ty: number;
}

/**
 * 一次缩放的**单一出口**：夹取缩放 → 按锚点算位移 → 按新尺度夹进边界。
 *
 * ⛔ 所有改变 `zoom/tx/ty` 的路径（双指、双击、复位、视口变化）都必须走这里，
 *   否则"夹取"会漏一条腿（漏了就是能把图拖出屏幕再也找不回来）。
 */
export function applyZoom(cur: ZoomState, target: number, anchorX: number, anchorY: number,
  fit: FitSize, viewW: number, viewH: number): ZoomState {
  const z: number = clampScale(target);
  const nx: number = zoomAnchor(anchorX, cur.tx, clampScale(cur.zoom), z);
  const ny: number = zoomAnchor(anchorY, cur.ty, clampScale(cur.zoom), z);
  return {
    zoom: z,
    tx: clampOffset(nx, panLimit(z, viewW, fit.w)),
    ty: clampOffset(ny, panLimit(z, viewH, fit.h)),
  };
}

/**
 * 松手惯性（纯判据）：位移 + 速度 × 投影窗，再夹进边界。
 *
 * `FLING_DECAY_S` 是**手势投影窗**（秒），不是动画时长 ⇒ 不进 `allowedDurations()`。
 * 取 0.12s 的依据：约等于"一步甩动"的减速度手感（iOS UIScrollView 的 `decelerationRate`
 * 常速档在 0.1~0.15 量级）；再大就会一甩飞到自己没想看的地方。
 */
export const FLING_DECAY_S: number = 0.12;

/** 惯性移动小于这个量（vp）就不必起动画（省一帧无意义的 `animateTo`）。 */
export const FLING_EPSILON: number = 0.5;

export function flingTarget(offset: number, velocity: number, limit: number): number {
  if (limit <= 0) {
    return 0;
  }
  if (!Number.isFinite(offset) || !Number.isFinite(velocity)) {
    return clampOffset(offset, limit);
  }
  return clampOffset(offset + velocity * FLING_DECAY_S, limit);
}

/** 惯性是否值得动一帧（`true` ⇒ 起动画）。 */
export function flingMoved(from: number, to: number): boolean {
  return Math.abs(to - from) >= FLING_EPSILON;
}

/** 保存到相册的文件名（带时间戳，避免重名覆盖）。 */
export function saveImageName(nowMs: number): string {
  const d: Date = new Date(nowMs);
  const pad = (n: number): string => (n < 10 ? `0${n}` : `${n}`);
  return `xbot-${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}-${pad(d.getHours())}${pad(
    d.getMinutes())}${pad(d.getSeconds())}`;
}

/** 缩放百分比显示（`250%`）。 */
export function scaleText(s: number): string {
  return `${Math.round(clampScale(s) * 100)}%`;
}

/** 是否处于放大状态（决定要不要显示"复位"）。 */
export function isZoomed(s: number): boolean {
  return Math.abs(clampScale(s) - 1) > 0.01;
}

// ── 手势关闭（**原生补充**；web 的 lightbox 只给 Esc / 点遮罩，`web/src/components/agent/Lightbox.tsx:42-66`）──

/**
 * 「下滑关闭」的触发比例 = 视口高度的 **1/5**。
 * 取 1/5 的依据：小于它读作"手抖 / 本想平移"，大于它才是"我要关掉"；这是**手势阈值**（不是动画时长）
 * ⇒ 不进 `allowedDurations()`。
 */
export const SWIPE_DISMISS_RATIO: number = 0.2;

/**
 * 下滑手势**是否应当关闭**（纯判据）：
 *   · **放大态永不由下滑关闭** —— 此时单指拖动 = 平移（边界在 `panLimit`），两条手势语义互斥；
 *   · 只认**向下**（`dy > 0`），且需超过 `viewportH × SWIPE_DISMISS_RATIO`；
 *   · 非法入参（NaN/视口 ≤ 0）⇒ `false`（防御，不抛）。
 */
export function shouldDismissBySwipe(dy: number, viewportH: number, scale: number): boolean {
  if (isZoomed(scale)) {
    return false;
  }
  if (!Number.isFinite(dy) || !Number.isFinite(viewportH) || viewportH <= 0) {
    return false;
  }
  return dy >= viewportH * SWIPE_DISMISS_RATIO;
}
