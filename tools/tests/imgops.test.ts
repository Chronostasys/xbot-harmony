/** 图片查看器纯逻辑测试（不夹取会让图被拖出屏幕、缩放失控）。 */
declare const process: { exit: (c: number) => void };

import {
  applyZoom, clampOffset, clampScale, fitContain, flingMoved, flingTarget, isZoomed, maxScale, minScale,
  nextZoom, panLimit, saveImageName, scaleText, zoomAnchor,
} from '../../entry/src/main/ets/core/imgops';

let pass = 0, fail = 0;
function eq(name: string, got: unknown, want: unknown): void {
  const g = JSON.stringify(got), w = JSON.stringify(want);
  if (g === w) { pass++; } else { fail++; console.log(`  ✗ ${name}\n      got  ${g}\n      want ${w}`); }
}

eq('下界 = 1（Contain 已整图可见，缩更小只留黑边且搅乱手势语义）', minScale(), 1);
eq('上界', maxScale(), 6);
eq('夹取下界', clampScale(0.1), 1);
eq('夹取下界（0.5 也不再允许）', clampScale(0.5), 1);
eq('夹取上界', clampScale(99), 6);
eq('正常保留', clampScale(2.5), 2.5);
eq('NaN 回落 1', clampScale(Number.NaN), 1);
eq('0/负数回落 1', clampScale(0), 1);

eq('未放大双击放大', nextZoom(1), 2.5);
eq('已放大双击复位', nextZoom(2.5), 1);
eq('接近 1 也算未放大', nextZoom(1.005), 2.5);

eq('未放大不许平移', panLimit(1, 400, 1000), 0);
eq('放大后可平移（(1000*2-400)/2）', panLimit(2, 400, 1000), 800);
eq('图比视口小则无平移', panLimit(1.2, 1000, 400), 0);

eq('夹取位移', clampOffset(999, 100), 100);
eq('夹取负位移', clampOffset(-999, 100), -100);
eq('无上限归零', clampOffset(50, 0), 0);
eq('NaN 归零', clampOffset(Number.NaN, 100), 0);

// ── 显示尺寸（`objectFit:Contain`）：平移边界的唯一来源 ──────────────────────────
// ⛔ 2026-11-26 用户 P1「放大后永远居中、看不到边缘」的真根因：组件把**从未赋值的** imgW/imgH
//    （恒 0）传给 panLimit ⇒ 上限恒 0 ⇒ tx/ty 恒 0（平移完全无效）。以下判据钉住"非零边界"。
eq('Contain 宽图（2:1 装进 400×400）', fitContain(1000, 500, 400, 400), { w: 400, h: 200 });
eq('Contain 高图（1:2 装进 400×400）', fitContain(500, 1000, 400, 400), { w: 200, h: 400 });
eq('Contain 小图会等比放大到贴边', fitContain(100, 100, 400, 400), { w: 400, h: 400 });
eq('Contain 非法入参 ⇒ 0×0（等价"不可平移"，不给错误边界）', fitContain(0, 100, 400, 400), { w: 0, h: 0 });
eq('Contain 视口未测量 ⇒ 0×0', fitContain(1000, 500, 0, 0), { w: 0, h: 0 });

{
  const f = fitContain(1000, 500, 400, 400);   // 400×200 显示
  eq('回归：显示尺寸喂 panLimit ⇒ 2× 时横向可拖 (400*2-400)/2 = 200', panLimit(2, 400, f.w), 200);
  eq('回归：纵向已满屏 ⇒ 0（不给出虚假边界）', panLimit(2, 400, f.h), 0);
  eq('回归：旧 bug 等价输入（传 0）⇒ 0（说明"恒居中"的来源）', panLimit(2.5, 400, 0), 0);
}

// ── 锚点缩放：手指按住哪，哪就留在原地 ────────────────────────────────────────
eq('锚点正中 ⇒ 位移按比例放大', zoomAnchor(0, 10, 1, 2), 20);
eq('锚点右侧 100 ⇒ 该点保持不动（内容左移）', zoomAnchor(100, 0, 1, 2), -100);
eq('缩小回 1 ⇒ 位移按比例收回', zoomAnchor(0, 200, 2, 1), 100);
eq('锚点在左下（负）同样成立', zoomAnchor(-100, 0, 1, 2), 100);
eq('非法 sOld ⇒ 0（防御，不抛）', zoomAnchor(10, 10, 0, 2), 0);
{
  // 不变量：p 处的内容点仍投影到 p
  const p = 120, t = -30, s0 = 1, s1 = 2.5;
  const t1 = zoomAnchor(p, t, s0, s1);
  const u = (p - t) / s0;
  eq('不变量：锚点下的内容点缩放后仍落在锚点', Math.round((t1 + u * s1) * 1000) / 1000, p);
}

// ── applyZoom：夹取 + 归中的单一出口 ─────────────────────────────────────────
eq('放大到 2.5 且锚点正中 ⇒ 位移 0',
  applyZoom({ zoom: 1, tx: 0, ty: 0 }, 2.5, 0, 0, { w: 400, h: 400 }, 400, 400),
  { zoom: 2.5, tx: 0, ty: 0 });
eq('缩小回 1 ⇒ 位移归零（不留幽灵位移）',
  applyZoom({ zoom: 2.5, tx: 120, ty: -80 }, 1, 0, 0, { w: 400, h: 400 }, 400, 400),
  { zoom: 1, tx: 0, ty: 0 });
eq('锚点在视口边缘也不会把图拖出界（夹到 -200）',
  applyZoom({ zoom: 1, tx: 0, ty: 0 }, 2, 400, 0, { w: 400, h: 400 }, 400, 400).tx, -200);
eq('超出上界被夹到 6',
  applyZoom({ zoom: 1, tx: 0, ty: 0 }, 99, 0, 0, { w: 400, h: 400 }, 400, 400).zoom, 6);

// ── 松手惯性 ────────────────────────────────────────────────────────────────
eq('惯性：位移 + 速度×投影窗', flingTarget(0, 1000, 500), 120);
eq('惯性：越过边界被夹', flingTarget(400, 1000, 500), 500);
eq('惯性：反向速度同理', flingTarget(0, -1000, 500), -120);
eq('惯性：无可用边界 ⇒ 0', flingTarget(50, 1000, 0), 0);
eq('惯性：NaN 速度 ⇒ 只夹取', flingTarget(500, Number.NaN, 500), 500);
eq('惯性是否值得动一帧（<0.5vp 不动）', flingMoved(10, 10.2), false);
eq('惯性是否值得动一帧（≥0.5vp 动）', flingMoved(10, 10.6), true);

eq('文件名含日期时间', saveImageName(new Date(2026, 9, 10, 8, 5, 3).getTime()), 'xbot-20261010-080503');
eq('缩放文本', scaleText(2.5), '250%');
eq('缩放文本夹取', scaleText(99), '600%');
eq('是否放大', isZoomed(2), true);
eq('是否放大（1）', isZoomed(1), false);

if (fail > 0) { console.log(`  imgops: ${pass} passed, ${fail} failed`); process.exit(1); }
console.log(`  imgops: ${pass} passed, 0 failed`);
process.exit(0);

export {};
