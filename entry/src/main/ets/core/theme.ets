/**
 * 语义色板（**全应用唯一颜色来源**）+ 多套主题色板 + 视觉手段 / 效果 token。
 *
 * 为什么必须先做这一步：改造前有 378 处硬编码颜色字面量散落在页面与组件里，
 * 直接"换个背景色"会得到一半深一半浅的破碎界面。正确做法是把颜色按**角色**收敛
 * （背景/卡片/正文/次要/边框/强调/成功/警告/危险），主题只决定这套角色的取值，
 * 换主题 = 换色板，不碰任何布局代码。
 *
 * 判据（可量化）：`theme.ets` 之外不再出现 `#RRGGBB` 字面量。
 *
 * 2026-10-10 扩展（不改既有 23 角色的取值/语义）：
 *  - 新增 `accentHover`（web `--accent-hover`）—— 唯一新增的**语义颜色角色**；
 *  - 新增两套霓虹深空主题 `aurora`（极光，主色 #34d3b4）/ `nebula`（星云，主色 #a78bfa），
 *    数值逐字取自 `.research/design-system.md` 的 xbot-aurora / xbot-nebula 表；
 *  - 新增 `Effects`（玻璃/光晕/渐变/层级）—— 由色板**派生**，跨主题自动一致，故单列结构
 *    （glassBlur 是数值，无法混进全 string 的 Palette）。
 *
 * 2026-10-11 扩展（**不改任何既有角色的取值** —— `darkPalette()`..`porcelainPalette()` 五套色板
 * 与 `paletteValues` 一字未动；只新增**派生结构**）：
 *  - 新增 `Surfaces`（`surfacesOf`）：补三处**语义缺失**，消掉"白色主题不割裂"的结构性根因 ——
 *    ① `hairline` 结构性发丝（浅色系从 `border` 压深到 `HAIRLINE_TARGET_RATIO`；深色族 = `border` 逐字节）；
 *    ② `sunken` 下沉内容面（**替代**历史上把阴影色 `Effects.elev1` 当块底色的误用，逐公式等价）；
 *    ③ `glassBase` 玻璃底基色（浅色系 `surface == appBg` 时改用 `surfaceAlt`，
 *       否则白底上玻璃面板恒等不可见 —— `effectsOf.glassBg` 已改用它）。
 *    ⚠️ 为什么进派生结构而不是 `Palette` 字段：`core/accent.ets` 的 `withAccent()` 逐字段复制，
 *    加字段会让"换强调色后的色板"多出空字段（`tools/tests/accent.test.ts:80` 会红）。详见 `Surfaces` 注释。
 *  - 门禁：`tools/tests/theme_contrast.test.ts`（WCAG 2.1）已把这三个角色纳入矩阵与台账。
 */

/** 一套语义色板。字段名就是"用途"，不是"颜色"—— 这样浅色主题才可能正确。 */
import {
  SHADOW_RADIUS_CARD, SHADOW_RADIUS_OVERLAY, SHADOW_RADIUS_HERO,
  SHADOW_RADIUS_RAISED, SHADOW_RADIUS_PILL, SHADOW_RADIUS_PANEL,
  SHADOW_RADIUS_DRAWER, LIGHT_SHADOW_DIFFUSION,
} from './tokens';

export class Palette {
  /** 最底背景（页面） */
  appBg: string = '';
  /** 卡片/输入框底色 */
  surface: string = '';
  /** 次级卡片底色（菜单项、pill） */
  surfaceAlt: string = '';
  /** 选中/高亮底色 */
  surfaceHi: string = '';
  /** 正文 */
  textPrimary: string = '';
  /** 次要文字 */
  textSecondary: string = '';
  /** 更弱的说明文字 */
  textMuted: string = '';
  /** 最弱一档文字（web `--foreground-3`）—— 时间戳/占位等"几乎不该被读到"的层级。
   *  ⚠️ 2026-10-11（porcelain-audit ⚠️-5）：本仓**尚无生产消费点**（pages/+components/ 里 0 处
   *     `.foreground3`；全仓仅本文件：声明 / 5 套色板赋值 / `withAccent` 逐字段拷贝 / `paletteValues`）
   *     ⇒ 它是**预留角色**（为对齐 web 权威的 `--foreground-3` **四阶文字契约**而保留）。
   *     ⛔ **不删**：删了会破 `paletteValues`（穷尽性）/ 五套色板的四阶阶梯 / web parity。
   *     ⛔ **已登记**：`tools/tests/theme_contrast.test.ts` 的 `ZERO_USE_ROLES` 机械核实它 0 引用；
   *        一旦有组件开始用 `.foreground3`，那段会**红** ⇒ 那时请把它纳入 §B 判定并给阈值。 */
  foreground3: string = '';
  /** 强调色背景（主按钮） */
  accent: string = '';
  /** 强调色的 hover 态（web `--accent-hover`） */
  accentHover: string = '';
  /** 强调色的浅色形态（链接、可点文字） */
  accentSoft: string = '';
  /** 强调色浅形态的**全透明**版本（流光/渐变的两端；跨主题都不突兀） */
  accentSoftFade: string = '';
  /** 强调色的深色形态（徽标/标签） */
  accentDeep: string = '';
  /** 强调色上的文字（标签内文字） */
  accentText: string = '';
  /** 主按钮上的文字 */
  onAccent: string = '';
  /** 用户气泡底色 */
  bubbleUser: string = '';
  /** 边框 */
  border: string = '';
  /** 更明显的边框（次要按钮） */
  borderStrong: string = '';
  /** 成功/开启 */
  success: string = '';
  /** 成功文字 */
  successText: string = '';
  /** 警告/注意 */
  warn: string = '';
  /** 警告底色（提示条） */
  warnBg: string = '';
  /** 危险按钮底 */
  dangerBg: string = '';
  /** 危险文字/图标 */
  dangerText: string = '';
  /** 运行中（web `--status-running`）—— 工具/进程"在飞"的语义色 */
  statusRunning: string = '';
  /** 等待/排队中（web `--status-waiting`） */
  statusWaiting: string = '';
  /** 空闲/已停（web `--status-idle`） */
  statusIdle: string = '';
  /** 出错（web `--status-error`，比 dangerText 更"状态机"） */
  statusError: string = '';
  /** 完全透明的占位（拱形/分隔用） */
  transparent: string = '';
}

export const THEME_DARK: string = 'dark';
export const THEME_LIGHT: string = 'light';
/** 霓虹深空：极光（极夜底 + 青绿，web xbot-aurora）。 */
export const THEME_AURORA: string = 'aurora';
/** 霓虹深空：星云（紫黑深空 + 霓虹紫，web xbot-nebula）。 */
export const THEME_NEBULA: string = 'nebula';
/** 极简白（**原生独享**，无 web 对应）：纯白画布 + 中性灰阶 + 极淡发丝 + 低透明扩散柔影。 */
export const THEME_PORCELAIN: string = 'porcelain';
/** 暖纸编辑版（对齐 web V3 Warm Editorial Paper `#FAF9F6` + Cobalt Ink `#2563EB`）。 */
export const THEME_EDITORIAL: string = 'editorial';

/** 全部内置主题（测试用；顺序 = 展示顺序）。 */
export const ALL_THEMES: string[] = [THEME_DARK, THEME_LIGHT, THEME_AURORA, THEME_NEBULA, THEME_PORCELAIN, THEME_EDITORIAL];

// ════════════════════════════════════════════════════════════════════════════
// 强调色叠加（2026-10-11 从 `core/accent.ets` **下沉**到本文件）
//
// 为什么下沉：强调色必须在**唯一取色入口** `paletteOf` 上生效（否则 40 个组件共 80 处
// `paletteOf(this.theme)` 拿不到覆盖 —— 真机实证的「标签写湖蓝、按钮仍紫」）。
// 而 `accent.ets` import 本文件（不能反向 import）⇒ 这段数学必须住在本文件。
// `core/accent.ets` 仍**原样再导出**这些名字（既有 import 全部不变）。
// ════════════════════════════════════════════════════════════════════════════

/** web `types/theme.ts` 的 `DEFAULT_ACCENT_COLOR`。 */
export const DEFAULT_ACCENT: string = '#3388BB';

function accentHexDigit(n: number): string {
  const d: string = '0123456789ABCDEF';
  let v: number = Math.round(n);
  if (v < 0) { v = 0; }
  if (v > 255) { v = 255; }
  return `${d.charAt(Math.floor(v / 16))}${d.charAt(v % 16)}`;
}

/** 解析 `#rgb` / `#rrggbb` / 无 `#` ⇒ `{r,g,b}`；非法返回 null。 */
export function parseHex(input: string): number[] | null {
  let h: string = input.trim();
  if (h.length === 0) { return null; }
  if (h.charAt(0) === '#') { h = h.slice(1); }
  if (h.length === 3) {
    h = `${h.charAt(0)}${h.charAt(0)}${h.charAt(1)}${h.charAt(1)}${h.charAt(2)}${h.charAt(2)}`;
  }
  if (h.length !== 6) { return null; }
  const digits: string = '0123456789abcdefABCDEF';
  for (let i = 0; i < 6; i++) {
    if (digits.indexOf(h.charAt(i)) < 0) { return null; }
  }
  return [
    parseInt(h.substring(0, 2), 16),
    parseInt(h.substring(2, 4), 16),
    parseInt(h.substring(4, 6), 16),
  ];
}

function toHexTriple(r: number, g: number, b: number): string {
  return `#${accentHexDigit(r)}${accentHexDigit(g)}${accentHexDigit(b)}`;
}

/** 规范化成 `#RRGGBB`；非法回落 `DEFAULT_ACCENT`（对齐 web 的 normalizeHex + 回落）。 */
export function normalizeAccent(v: string | undefined): string {
  if (v === undefined) { return DEFAULT_ACCENT; }
  const rgb: number[] | null = parseHex(v);
  if (rgb === null) { return DEFAULT_ACCENT; }
  return toHexTriple(rgb[0], rgb[1], rgb[2]);
}

/** 变亮（向白插值，t∈[0,1]）—— 对齐 web `lighten(color, 0.12)`。 */
export function lighten(hex: string, t: number): string {
  const rgb: number[] | null = parseHex(hex);
  if (rgb === null) { return hex; }
  const k: number = t < 0 ? 0 : (t > 1 ? 1 : t);
  return toHexTriple(rgb[0] + (255 - rgb[0]) * k, rgb[1] + (255 - rgb[1]) * k, rgb[2] + (255 - rgb[2]) * k);
}

/** 变暗（向黑插值，t∈[0,1]）—— 对齐 web `darken(color, 0.1)`。 */
export function darken(hex: string, t: number): string {
  const rgb: number[] | null = parseHex(hex);
  if (rgb === null) { return hex; }
  const k: number = t < 0 ? 0 : (t > 1 ? 1 : t);
  return toHexTriple(rgb[0] * (1 - k), rgb[1] * (1 - k), rgb[2] * (1 - k));
}

/** 对比前景色（黑或白）—— 对齐 web `contrastForeground`（用的相对亮度阈值）。 */
export function contrastForeground(hex: string): string {
  const rgb: number[] | null = parseHex(hex);
  if (rgb === null) { return '#FFFFFF'; }
  // ⛔ **不再用 BT.601 的 `lum > 150` 二值阈值**（2026-10-11 实测：它**不保证 AA** —— 强调色叠加后
  //    `onAccent` 压 `accent` 有 **15 组**只有 **3.5–3.9**，例 `porcelain + #3388BB = 3.90`：
  //    因 BT.601 亮度与实际对比度非线性，阈值附近会选错候选）。
  // ⇒ 改为**在"深/浅两候选"中取对比度更高者**：口径 = WCAG 相对亮度（由 `contrastRatio` 实现，
  //    与全仓对比度判据**同源**），数学上**必然是两候选里的最优解**，且随 accent **连续**、无阈值跳变。
  // ⚠️ 候选与旧实现**同值**（`#0B0B0E` / `#FFFFFF`）⇒ 不是新造色值；只改"怎么选"。
  return contrastRatio(hex, FOREGROUND_CANDIDATE_DARK) >= contrastRatio(hex, '#FFFFFF')
    ? FOREGROUND_CANDIDATE_DARK
    : '#FFFFFF';
}

/** 前景候选（深/浅）——与旧 `contrastForeground` 的返回值**同值**，仅显式具名。 */
const FOREGROUND_CANDIDATE_DARK: string = '#0B0B0E';

/**
 * 把强调色套到色板上：**只覆盖 accent 家族**，其余角色原样返回。
 *
 * @param p   主题色板（`buildPalette` 的产物）
 * @param hex 强调色（会先 `normalizeAccent`）
 * @param isDark 深色系主题（决定 hover 是变亮还是变暗，对齐 web）
 */
export function withAccent(p: Palette, hex: string, isDark: boolean): Palette {
  const a: string = normalizeAccent(hex);
  const next: Palette = new Palette();
  next.appBg = p.appBg;
  next.surface = p.surface;
  next.surfaceAlt = p.surfaceAlt;
  next.surfaceHi = p.surfaceHi;
  next.textPrimary = p.textPrimary;
  next.textSecondary = p.textSecondary;
  next.textMuted = p.textMuted;
  next.foreground3 = p.foreground3;
  next.accent = a;
  next.accentHover = isDark ? lighten(a, 0.12) : darken(a, 0.1);
  next.accentSoft = isDark ? lighten(a, 0.45) : darken(a, 0.18);
  next.accentSoftFade = `#00${a.slice(1)}`;
  next.accentDeep = isDark ? darken(a, 0.62) : lighten(a, 0.78);
  next.accentText = isDark ? lighten(a, 0.6) : darken(a, 0.22);
  next.onAccent = contrastForeground(a);
  next.bubbleUser = isDark ? darken(a, 0.18) : a;
  next.border = p.border;
  next.borderStrong = p.borderStrong;
  next.success = p.success;
  next.successText = p.successText;
  next.warn = p.warn;
  next.warnBg = p.warnBg;
  next.dangerBg = p.dangerBg;
  next.dangerText = p.dangerText;
  next.statusRunning = p.statusRunning;
  next.statusWaiting = p.statusWaiting;
  next.statusIdle = p.statusIdle;
  next.statusError = p.statusError;
  next.transparent = p.transparent;
  return next;
}

/** 黑曜石镜面暗黑（Obsidian Specular Dark · V4 Precision）：
 *  `#090A0F` 深黑曜石画布 + `#131620`/`#181C28` 抬升卡片 + 钴蓝 `#3B82F6` 主色 +
 *  翡翠 `#34D399` 成功 + 玫瑰 `#FB7185` 错误；顶部 1px 镜面高光边见 `Surfaces.specularRim`（`#1FFFFFFF`）。 */
export function darkPalette(): Palette {
  const p: Palette = new Palette();
  p.appBg = '#090A0F';        // L0 黑曜石画布（最深）
  p.surface = '#131620';      // L1 面板 / 悬浮卡
  p.surfaceAlt = '#181C28';   // L2 次级卡片 / 胶囊
  p.surfaceHi = '#22283A';    // L3 悬停 / 选中
  p.textPrimary = '#F1F5F9';
  p.textSecondary = '#94A3B8';
  p.textMuted = '#64748B';
  p.foreground3 = '#475569';
  p.accent = '#3B82F6';       // Cobalt 500
  p.accentHover = '#60A5FA';
  p.accentSoft = '#60A5FA';   // 钴蓝浅色（次级图标/文字）
  p.accentSoftFade = '#0060A5FA';
  p.accentDeep = '#172554';   // 轨道/徽标深钴底
  p.accentText = '#BFDBFE';
  p.onAccent = '#FFFFFF';
  p.bubbleUser = '#2563EB';   // Cobalt 600（白字对比度 ≥ 5.1:1）
  p.border = '#23293A';       // 发丝线（可见但克制）
  p.borderStrong = '#333C54';
  p.success = '#34D399';      // Emerald 400
  p.successText = '#34D399';
  p.warn = '#FBBF24';         // Amber 400
  p.warnBg = '#291D0A';
  p.dangerBg = '#BE123C';     // Rose 700
  p.dangerText = '#FB7185';   // Rose 400
  p.statusRunning = '#38BDF8';
  p.statusWaiting = '#FBBF24';
  p.statusIdle = '#64748B';
  p.statusError = '#F43F5E';
  p.transparent = '#00000000';
  return p;
}

/** 浅色（对齐 web V3 Warm Editorial Paper `#F9F7F3` 暖纸 + `#2563EB` 钴蓝主色；全角色过 WCAG AA）。 */
export function lightPalette(): Palette {
  const p: Palette = new Palette();
  p.appBg = '#F9F7F3';        // Warm Stone Paper（web V3 --bg-primary-src）
  p.surface = '#FFFFFF';      // 纯白浮卡
  p.surfaceAlt = '#F0EDE6';   // 暖石次级面（pill / 菜单行）
  p.surfaceHi = '#E5E1D8';    // 悬停 / 选中
  p.textPrimary = '#1C1917';  // Warm Charcoal Ink
  p.textSecondary = '#57534E';// Warm Stone Secondary
  p.textMuted = '#96918A';    // 暖灰元信息
  p.foreground3 = '#C2BDB5';  // web light --foreground-3
  p.accent = '#2563EB';       // Cobalt Ink（web V3 --accent）
  p.accentHover = '#1D4ED8';  // web V3 --accent-hover
  p.accentSoft = '#1D4ED8';
  p.accentSoftFade = '#001D4ED8';
  p.accentDeep = '#E8F0FE';
  p.accentText = '#1E40AF';
  p.onAccent = '#FFFFFF';
  p.bubbleUser = '#2563EB';   // Cobalt 用户气泡（替换旧紫色）
  p.border = '#E7E3DC';       // 暖灰发丝
  p.borderStrong = '#D4CFC6';
  p.success = '#1B7A34';
  p.successText = '#166534';
  p.warn = '#9C5900';
  p.warnBg = '#FFF4E5';
  p.dangerBg = '#D92D20';
  p.dangerText = '#B42318';
  p.statusRunning = '#2563EB';
  p.statusWaiting = '#9C5900';
  p.statusIdle = '#78716C';
  p.statusError = '#D70015';
  p.transparent = '#00000000';
  return p;
}

/**
 * ── 霓虹深色系的 `accentDeep`：`#04473a`(aurora) / `#4a1998`(nebula)（2026-10-11 波 C）──────
 * 背景：这两套的 `accentDeep` 原是"accent 压暗一档"（aurora `#0f8b73` L=0.198 /
 * nebula `#6d28d9` L=0.098），却被当**徽标/标签底**承载三处**真实**生产文字：
 *   · `textPrimary` —— `pages/Index.ets`「回到最新」pill（12fp，阈值 4.5）
 *   · `accentText`  —— `components/SettingsRows.ets`「默认」徽标 + `components/ToolPopover.ets` hunk 标记（阈值 4.5）
 *   · `textMuted`   —— `components/ToolPopover.ets` hunk 尾注（10fp，阈值 2.0）
 * 现值实测：aurora `textMuted` **1.07** / `accentText` 3.09 / `textPrimary` 3.33；
 *           nebula `textMuted` **1.77** / `accentText` 3.85 —— 三处都读不出来（对比度台账根因 C）。
 *
 * 取值口径（**两条约束一起解**，与 porcelain.textMuted 那次同法；阈值一个都没放宽）：
 *  · 约束 ①（不许更亮 = 可读性）：三条真实落点全部达标，且**最紧的一条**要留出与门禁 §F2 同
 *    刻度的**绝对余量 0.15** ⇒ 最紧 = `textMuted ≥ 2.15` ⇒ 亮度上界 `L ≤ 0.0740`(aurora) / `0.0718`(nebula)。
 *  · 约束 ②（不许更暗 = 填充仍可辨）：`accentDeep` 是**填充**，压过头会从卡片上消失。地板取
 *    **dark 主题已批准的徽标底**（`#2A1F5C` 压 dark.surfaceAlt `#14141C` = **1.2638**，WCAG 对比度）
 *    —— "不差于已批准观感"，不是新造尺度 ⇒ 亮度下界 `L ≥ 0.0284`(aurora) / `0.0229`(nebula)。
 *  · 窗口 = aurora `[0.0284, 0.0740]` / nebula `[0.0229, 0.0718]`；取**余量归一化最优的中点**：
 *      aurora `#04473a`（L=0.0484）：`textMuted` 2.710(+25%)、`accentText` 7.795、`textPrimary` 8.400、
 *                                    对 `surfaceAlt` 1.5817 / 对 `surface` 1.7263（均 ≥ 地板 1.2638）
 *      nebula `#4a1998`（L=0.0442）：`textMuted` 2.782(+29%)、`accentText` 6.039、`textPrimary` 9.082、
 *                                    对 `surfaceAlt` 1.6333 / 对 `surface` 1.7401
 *  ⚠️ 色相**不变**：取值 = 把原值在线性空间整体压深到目标亮度（三通道同比 ⇒ 保色相）。
 *  ⛔ 唯一改不掉的：`onAccent|accentDeep`（`#04150f`/`#150a2b` 是**深色字**，角色定义是"压在**实心**
 *    accent 上"）——它要 `accentDeep` **够亮**（L ≥ 0.20）才达标，与约束 ①**直接冲突** ⇒ **窗口为空，
 *    压暗无解**。该组合当前**无生产调用点**（唯一曾用它的一处已改用 `accentText`，见 `Index.ets`
 *    选中会话标签），台账保留当**回归护栏**；真要修在**消费者侧**（别把 `onAccent` 压在 accentDeep 上）。
 *  ⚠️ 本改动是**叶子**：`accentDeep` 不喂 `Effects`/`Surfaces`/`hairline`/`sunken` 任何派生
 *    ⇒ 这两套主题其余 27 个角色**逐字节不变**（门禁 §H4 逐值断言）。
 */

/**
 * 极光（xbot-aurora）：极夜底 + 青绿主色。
 * 关键色值**逐字**采用 `.research/design-system.md` 的 xbot-aurora 表（源表为小写 hex，故此处保持小写）。
 * 映射：bg-primary→appBg · bg-secondary→surface · bg-tertiary→surfaceAlt ·
 *       border/border-strong→border/borderStrong · text-*→text* ·
 *       md-link→accentSoft · accent→accent · accent-hover→accentHover · accent-fg→onAccent。
 */
export function auroraPalette(): Palette {
  const p: Palette = new Palette();
  p.appBg = '#070c16';        // --bg-primary
  p.surface = '#0b1424';      // --bg-secondary
  p.surfaceAlt = '#111d31';   // --bg-tertiary
  p.surfaceHi = '#17253c';    // 派生（tertiary 提亮一档）
  p.textPrimary = '#d7e6f5';  // --text-primary
  p.textSecondary = '#9fb6cc'; // --text-secondary
  p.textMuted = '#6b8399';    // --text-muted
  p.foreground3 = '#47586b';  // 派生（textMuted 再压暗一档 —— 最弱层级）
  p.accent = '#34d3b4';       // --accent
  p.accentHover = '#45e2c4';  // --accent-hover
  p.accentSoft = '#63e6c8';   // --md-link
  p.accentSoftFade = '#0063e6c8'; // accentSoft 的全透明版（流光两端）
  p.accentDeep = '#04473a';   // 派生（accent 压暗到可读 —— 取值口径见上方「霓虹深色系的 accentDeep」）
  p.accentText = '#7ff0d6';   // 派生（accent 提亮文字）
  p.onAccent = '#04150f';     // --accent-fg
  p.bubbleUser = '#1f9e88';   // 派生（accent 系的用户气泡底）
  p.border = '#1d2f47';       // --border
  p.borderStrong = '#2b4368'; // --border-strong
  p.success = '#34d399';      // 沿用 web dark --success
  p.successText = '#a7f3d0';  // 沿用 web dark 成功文字
  p.warn = '#fbbf24';         // 沿用 web dark --warning
  p.warnBg = '#16233a';       // 派生（深空警示底）
  p.dangerBg = '#7f1d1d';     // 沿用 dark 危险底
  p.dangerText = '#f87171';   // 沿用 dark 危险文字
  // 状态四色（派生：running 走本主题主色相，waiting/error 沿用深空语义，idle 用中性灰）
  p.statusRunning = '#34d3b4';
  p.statusWaiting = '#fbbf24';
  p.statusIdle = '#6b8399';
  p.statusError = '#f87171';
  p.transparent = '#00000000';
  return p;
}

/**
 * 星云（xbot-nebula）：紫黑深空 + 霓虹紫主色。
 * 关键色值**逐字**采用 `.research/design-system.md` 的 xbot-nebula 表（源表为小写 hex，故此处保持小写）。
 */
export function nebulaPalette(): Palette {
  const p: Palette = new Palette();
  p.appBg = '#08060f';        // --bg-primary
  p.surface = '#0f0a1e';      // --bg-secondary
  p.surfaceAlt = '#171030';   // --bg-tertiary
  p.surfaceHi = '#221642';    // 派生（tertiary 提亮一档）
  p.textPrimary = '#ece4ff';  // --text-primary
  p.textSecondary = '#b9a8d9'; // --text-secondary
  p.textMuted = '#8577ad';    // --text-muted
  p.foreground3 = '#5b5077';  // 派生（textMuted 再压暗一档）
  p.accent = '#a78bfa';       // --accent
  p.accentHover = '#b9a1ff';  // --accent-hover
  p.accentSoft = '#d68bff';   // --md-link
  p.accentSoftFade = '#00d68bff'; // accentSoft 的全透明版
  p.accentDeep = '#4a1998';   // 派生（accent 压暗到可读 —— 取值口径见 aurora 上方同节）
  p.accentText = '#c4b5fd';   // 派生（accent 提亮文字）
  p.onAccent = '#150a2b';     // --accent-fg
  p.bubbleUser = '#8b5cf6';   // 派生（accent 系的用户气泡底）
  p.border = '#2c1f4d';       // --border
  p.borderStrong = '#3f2d6b'; // --border-strong
  p.success = '#34d399';
  p.successText = '#a7f3d0';
  p.warn = '#fbbf24';
  p.warnBg = '#1a1029';       // 派生
  p.dangerBg = '#7f1d1d';
  p.dangerText = '#f87171';
  // 状态四色（派生：running 走本主题主色相，其余沿用深空语义/中性灰）
  p.statusRunning = '#a78bfa';
  p.statusWaiting = '#fbbf24';
  p.statusIdle = '#8577ad';
  p.statusError = '#f87171';
  p.transparent = '#00000000';
  return p;
}

/**
 * 极简白（**原生独享**，无 web 对应 —— 不抄 web slate 浅色）：
 * 纯白画布 + 中性灰阶 + 极淡发丝分隔 + 低透明扩散柔影（阴影见 effectsOf 的浅色分支）。
 *
 * 设计口径（对齐 Apple 系统色）：
 *  - 画布/卡片同为纯白，靠**发丝线 + 柔影**分层（不是靠灰底，故不出现 slate 的蓝灰）；
 *  - 正文/次级/更弱/最弱 = 四阶文字（#1D1D1F / #6E6E73 / #A2A2A7 / #C7C7CC），
 *    中性（R=G，B=R+5 —— 与 Apple 自家 label 家族同族偏移，非纯无彩色）；"干净"的关键；
 *    ⚠️ `textMuted` **刻意不等于** Apple `tertiaryLabel #AEAEB2`：那一个值压在
 *    `surfaceHi #EDEDEF`(1.89) / `accentDeep #E8F1FD`(1.94) / `sunken #F2F2F2`(1.98) 三处
 *    都 < 2:1（"更弱的一档"在白底族上糊掉），故按**两条约束**重算（见下）；
 *  - 强调色用 Apple Blue #0071E3（科技感签名色；用户强调色仍可覆盖）；
 *  - 用户气泡同为 Apple 蓝（**不留 slate 浅色里的品牌紫**）。
 *
 * ── `textMuted = #A2A2A7` 的取值依据（2026-10-11，两条约束一起解，不是拍一个值）──────
 *  · 约束 ①（可读性下限）：对**每一个**白底族的面（`appBg`/`surface`/`surfaceAlt`/`surfaceHi`/
 *    `sunken`/`accentDeep`）都必须 ≥ 2.0:1（最弱文字档的门禁阈值，**不放宽**）。
 *      可行窗口的下缘（本约束最紧）= `#A8A8AD`（最紧面 `surfaceHi` = 2.025）。
 *  · 约束 ②（层级不许塌陷）：`textMuted` 与 `textSecondary` 的间距不得**小于其他四套主题的最小值**
 *    （= nebula 的 1.845:1），否则 porcelain 会成为"次级/更弱分不出"的异类（丢掉一级文字层级）。
 *      可行窗口的上缘（本约束最紧）= `#9C9CA1`（间距 1.856）。
 *  · 窗口 = `#A8A8AD`…`#9C9CA1`；取**min-max 归一化余量最优**的中点 = `#A2A2A7`：
 *    最紧面 2.174（余量 +8.7%）、层级间距 1.995（余量 +8.2%）—— 两边都不贴线。
 *    旁证：它的 BT.601 亮度阶梯 52.0 落在其余四套的 [49.3, 77.8] 区间内。
 *  · 门禁把这两条约束**都断言**（`tools/tests/theme_contrast.test.ts` §G），改坏任一条即红。
 */
export function porcelainPalette(): Palette {
  const p: Palette = new Palette();
  // 画布 = **极淡灰**（不是纯白）：让"白卡"浮在淡灰上 = 浅色专属的**白度差**分层（L2，
  // 见 `docs/DESIGN-SYSTEM.md §13.3`）。纯白画布上"白卡 + 发丝"两档面无白度差 ⇒ 层次只能靠描边。
  // ⚠️ 改了它 ⇒ `hairline`（`surfacesOf` 按 `HAIRLINE_TARGET_RATIO` **派生**）自动重算 ✓；
  //    四阶文字/链接对比度全部复核达标（见 `tools/tests/theme_contrast.test.ts`）。
  p.appBg = '#F7F7F8';        // 极淡灰画布（白卡浮于其上）
  p.surface = '#FFFFFF';      // 卡片浮在画布上（靠发丝 + 柔影分层，非灰底）
  p.surfaceAlt = '#F6F6F7';   // 次级面（pill / 菜单行）
  p.surfaceHi = '#EDEDEF';    // 悬停 / 选中
  p.textPrimary = '#1D1D1F';  // Apple label
  p.textSecondary = '#6E6E73';// Apple secondaryLabel
  p.textMuted = '#A2A2A7';    // 「更弱」一档：**不用 Apple tertiaryLabel #AEAEB2**（见下）
  p.foreground3 = '#C7C7CC';  // Apple quaternaryLabel（最弱一档）
  p.accent = '#0071E3';       // Apple Blue
  p.accentHover = '#0062C4';  // 浅色系 hover 压暗（与 withAccent 的 light 分支同向）
  p.accentSoft = '#0066CC';   // 链接/可点文字（白底可读）
  p.accentSoftFade = '#000066CC';
  p.accentDeep = '#E8F1FD';   // 徽标/标签浅底
  p.accentText = '#0057B8';   // 强调文字（深一档）
  p.onAccent = '#FFFFFF';
  p.bubbleUser = '#0071E3';   // Apple 蓝用户气泡（清除紫残留）
  p.border = '#ECECEE';       // 极淡发丝（几乎不可见但存在）
  p.borderStrong = '#D8D8DC'; // 次要按钮描边
  // ⚠️ 2026-10-11（porcelain-audit ⚠️-1）：`warn`/`success` 被**当小号正文**用（13 处
  //   `.fontColor(pal().warn|pal().success)`：`AskUserSheet:113`/`MessageRow:563`/`QueueSheet:111`/
  //   `SelfCheckSheet:60`/`SettingsAbout:445,461,552,568`/`SettingsChannels:476,556,562,1053`/
  //   `Index.ets:3942,4053,4196`）⇒ 对白底必须过 **AA 正文 4.5**（旧值仅 4.238/4.205 ⇒ 不达标）。
  //   取值 = 原值在线性空间**整体压深**（保色相、只改明度，与 neon `accentDeep` 同一手法），
  //   目标 = porcelain 白底族**六个面**（appBg/surface/surfaceAlt/surfaceHi/sunken/accentDeep）全 ≥4.5：
  //     warn    `#B26A00` → **`#9C5900`**（最紧面 surfaceHi = 4.674，余量 +0.174）
  //     success `#1E8E3E` → **`#1B7A34`**（最紧面 surfaceHi = 4.629，余量 +0.129）
  //   ⛔ 不碰 `successText`(7.13) / `dangerText`(6.57)（已达标，别改浅）；⛔ 阈值一个没放宽。
  //   门禁：`tools/tests/theme_contrast.test.ts` §J（含零扫描判红 + mutation 自证）。
  p.success = '#1B7A34';
  p.successText = '#166534';
  p.warn = '#9C5900';
  p.warnBg = '#FFF4E5';
  p.dangerBg = '#D92D20';
  p.dangerText = '#B42318';
  // 状态四色（running 走主色 blue；waiting 压暗琥珀；idle 中性灰；error 苹果红）
  p.statusRunning = '#0071E3';
  // `statusWaiting` 与 `warn` **同值**（保持 porcelain 既有关系）；它作**状态点色**（0 生产文本落点）
  // ⇒ 同步压深只为与 warn 语义一致（更深一档 ⇒ 点更清楚；非文本需 ≥3:1，此处 ≥4.5，无越界）。
  p.statusWaiting = '#9C5900';
  p.statusIdle = '#8E8E93';
  p.statusError = '#D70015';
  p.transparent = '#00000000';
  return p;
}

/** 暖纸编辑版色板（对齐 web V3 Warm Editorial Paper `#FAF9F6` + Cobalt Ink `#2563EB`）。 */
export function editorialPalette(): Palette {
  const p: Palette = new Palette();
  p.appBg = '#F9F7F3';        // Warm Stone Paper（web V3 暖纸画布）
  p.surface = '#FFFFFF';      // 纯白浮卡（白度差 + 极淡暖发丝）
  p.surfaceAlt = '#F0EDE6';   // 暖石次级面（pill / 菜单行，与 chip 拉开 ≥1.025 层级差）
  p.surfaceHi = '#E5E1D8';    // 悬停 / 选中
  p.textPrimary = '#1C1917';  // Warm Charcoal Ink
  p.textSecondary = '#57534E';// Warm Stone Secondary
  p.textMuted = '#96918A';    // 弱元信息（压暖纸 ≥2.8:1 且与 textSecondary 拉开层级）
  p.foreground3 = '#C2BDB5';  // 最弱装饰层级
  p.accent = '#2563EB';       // Cobalt Ink（web V3 --accent）
  p.accentHover = '#1D4ED8';  // web V3 --accent-hover
  p.accentSoft = '#1D4ED8';   // 链接/可点文字（白/暖纸全 ≥6.0:1）
  p.accentSoftFade = '#001D4ED8';
  p.accentDeep = '#E8F0FE';   // 徽标/标签浅底
  p.accentText = '#1E40AF';   // 强调文字（深一档）
  p.onAccent = '#FFFFFF';
  p.bubbleUser = '#2563EB';   // Cobalt 用户气泡
  p.border = '#E7E3DC';       // 暖灰发丝
  p.borderStrong = '#D4CFC6'; // 次要按钮描边
  p.success = '#1B7A34';
  p.successText = '#166534';
  p.warn = '#9C5900';
  p.warnBg = '#FFF4E5';
  p.dangerBg = '#D92D20';
  p.dangerText = '#B42318';
  p.statusRunning = '#2563EB';
  p.statusWaiting = '#9C5900';
  p.statusIdle = '#78716C';
  p.statusError = '#D70015';
  p.transparent = '#00000000';
  return p;
}

/**
 * 主题 → Palette / Effects / Surfaces 的**记忆化**（纯缓存：语义零改动）。
 *
 * 为什么：`effectsOf` 实测 **2.1–3.3µs/次**、`surfacesOf` **1.7–5.7µs/次**（每次 `new` +
 * 十几次 `alphaHex` 颜色合成），而 `components/pages` 的 build 路径里有 **17 处**调用点
 * （`this.eff()` / `surfacesOf(this.pal())`）⇒ 每帧白算几十 µs。`paletteOf` 本身很便宜
 * （0.01µs），但它**每次都 new** ⇒ 只缓存 `effectsOf` 永远命中不了，故三者一起按输入记忆化。
 *
 * ⛔ 三条纪律：
 *   1. **纯语义不变**：缓存只做"同一输入复用同一结果"；键由输入唯一决定 ⇒ 不可能串味。
 *   2. **不得跨主题串味**：`paletteOf` 键 = 主题名；`effectsOf`/`surfacesOf` 键 = Palette
 *      **对象标识** —— 而 Palette 经 `paletteOf` 记忆化后每主题唯一 ⇒ 等价于按主题唯一。
 *   3. **有界**：手工 `new Palette()` 的调用方（`core/accent.ets`）会产生"一次性键"
 *      ⇒ 超上限即清空（宁可退化成不缓存，也不让 Map 无界增长）。
 *
 * ⛔ 因此：**调用方不得就地修改**取回的 Palette/Effects/Surfaces（全仓已核：无外部改字段；
 *    需要变体走 `core/accent.ets` 的 `new Palette()` 路径）。
 */
const PALETTE_MEMO: Map<string, Palette> = new Map<string, Palette>();
const EFFECTS_MEMO: Map<Palette, Effects> = new Map<Palette, Effects>();
const SURFACES_MEMO: Map<Palette, Surfaces> = new Map<Palette, Surfaces>();
/** 记忆化条目上限（正常只会用到"主题数"量级；上限只防"一次性键"泄漏）。 */
const MEMO_MAX_ENTRIES: number = 64;

/**
 * **应用级强调色覆盖**（`''` = 不覆盖 ⇒ 各主题用自己的强调色）。
 *
 * 为什么必须有它（2026-10-11 真机实证的**全局空操作**）：
 *   强调色叠加此前只发生在 `pages/Index.ets` 的 `pal()` 里（`withAccent(base, a, isDark)`），
 *   而**所有 40 个组件**共 80 处取色走的是 `paletteOf(this.theme)` —— 它不认识强调色
 *   ⇒ 真机上「设置面板标签写 `湖蓝`，但同一屏的按钮/chip 仍是主题紫」。
 * 现在把"叠加"下沉到 `paletteOf`（**唯一取色入口**）⇒ 任何组件、任何调用点自动一致。
 *
 * ⛔ 纪律：只有 `core/store.ets` 的 settings 落点会写它（`setAppAccent`），组件不得写。
 */
let APP_ACCENT: string = '';

/** 当前应用级强调色（`''` = 不覆盖）。 */
export function appAccentHex(): string {
  return APP_ACCENT;
}

/**
 * 设置应用级强调色（`''` = 取消覆盖 ⇒ 回到各主题本色）。
 * 变更即清色板缓存（缓存键含强调色，见 `paletteOf`）。
 */
export function setAppAccent(hex: string): void {
  const next: string = hex !== undefined && hex !== null ? hex.trim() : '';
  if (next === APP_ACCENT) {
    return;
  }
  APP_ACCENT = next;
  PALETTE_MEMO.clear();
}

/**
 * 渲染主题标识（页面 `@StorageLink('appTheme')` 的值）里色板名与强调色之间的**分隔符**。
 *
 * ⛔ 为什么标识里必须带强调色（2026-10-13 用户亲报「**theme 里的各种配色必须真实起作用**」
 *    /「配色根本没起作用」的真根因）：强调色覆盖（`APP_ACCENT`）此前只写进**模块级变量**
 *    ——它**不是** ArkUI 能观察的状态 ⇒ 改强调色时页面既没有 `@State` 也没有 `@Prop` 变化
 *    ⇒ 组件**不重渲染** ⇒ 全仓 80 处 `paletteOf(...)` 拿到的仍是切换前那份色板
 *    （与 `docs/ARKTS-GOTCHAS.md` 的「死消费」同族：值变了、可观察面没变）。
 *    把强调色并进**唯一可观察真源**（`appTheme`）⇒ 标识变 ⇒ 每个订阅者各自重渲染。
 */
const RENDER_SEP: string = '|';

/** 取"色板名"：容忍 `名字|强调色` 复合标识（无分隔符则原样返回）。 */
export function themeBaseName(id: string): string {
  const i: number = id.indexOf(RENDER_SEP);
  return i > 0 ? id.substring(0, i) : id;
}

/** 复合标识里的强调色（无则 `''`）。 */
export function themeInlineAccent(id: string): string {
  const i: number = id.indexOf(RENDER_SEP);
  return i > 0 ? id.substring(i + 1) : '';
}

/**
 * 组装渲染主题标识 —— 页面设 `themeName` 的**唯一出口**。
 *
 * 强调色为空（= 不覆盖）时**不加分隔符** ⇒ 标识逐字节等于旧值（零回归、零多余重渲染）。
 */
export function renderThemeKey(paletteTheme: string, accentHex: string): string {
  return accentHex.length > 0 ? `${paletteTheme}${RENDER_SEP}${accentHex}` : paletteTheme;
}

/** 取色板的**构造实现**（未知主题回落深色 —— 深色是既有默认）。 */
function buildPalette(theme: string): Palette {
  const name: string = themeBaseName(theme);
  if (name === THEME_LIGHT) { return lightPalette(); }
  if (theme === THEME_AURORA) { return auroraPalette(); }
  if (theme === THEME_NEBULA) { return nebulaPalette(); }
  if (name === THEME_PORCELAIN) { return porcelainPalette(); }
  if (name === THEME_EDITORIAL) { return editorialPalette(); }
  return darkPalette();
}

/** 取色板（**记忆化**：同一 (主题, 强调色) 只构造一次）。返回**共享对象** —— 调用方不得就地修改。
 *
 *  ⚠️ 缓存键 = `主题|强调色`（2026-10-11）：强调色覆盖后返回的是**新对象**，
 *     `EFFECTS_MEMO`/`SURFACES_MEMO` 以 Palette 对象为键 ⇒ 自动跟着算，不会串味。 */
export function paletteOf(theme: string): Palette {
  // 色板名与强调色**各自取值**：名容忍复合标识；强调色优先取**标识内**（页面在切换那一刻写入 ⇒
  // "改了立刻生效"，不受异步 `saveSettings` 往返影响），标识内没有才回落全局 `APP_ACCENT`。
  const name: string = themeBaseName(theme);
  const inline: string = themeInlineAccent(theme);
  const accent: string = inline.length > 0 ? inline : APP_ACCENT;
  const key: string = `${name}${RENDER_SEP}${accent}`;
  const hit: Palette | undefined = PALETTE_MEMO.get(key);
  if (hit !== undefined) {
    return hit;
  }
  let p: Palette = buildPalette(name);
  if (accent.length > 0) {
    // ⛔ 深浅必须走**亮度口径**（`isLightPalette(p)`），**不按主题名硬判**（本仓铁律）。
    //    此处 `p` 已是 `Palette`（下一行才叠加 accent）⇒ 直接判它；
    //    ⛔ 不可写 `isLightPalette(paletteOf(theme))`（会递归进本函数）。
    p = withAccent(p, accent, !isLightPalette(p));
  }
  if (PALETTE_MEMO.size >= MEMO_MAX_ENTRIES) {
    PALETTE_MEMO.clear();
  }
  PALETTE_MEMO.set(key, p);
  return p;
}

/** 规范化主题名（未知值回落 dark）。 */
export function normalizeTheme(v: string | undefined): string {
  // 容忍复合标识（`名字|强调色`）—— 未知值同样回落深色。
  const name: string = themeBaseName(v !== undefined ? v : '');
  if (name === THEME_LIGHT) { return THEME_LIGHT; }
  if (name === THEME_AURORA) { return THEME_AURORA; }
  if (name === THEME_NEBULA) { return THEME_NEBULA; }
  if (name === THEME_PORCELAIN) { return THEME_PORCELAIN; }
  if (name === THEME_EDITORIAL) { return THEME_EDITORIAL; }
  return THEME_DARK;
}

/** 主题显示名。 */
export function themeLabel(theme: string): string {
  if (theme === THEME_LIGHT) { return '浅色'; }
  if (theme === THEME_AURORA) { return '极光'; }
  if (theme === THEME_NEBULA) { return '星云'; }
  if (theme === THEME_PORCELAIN) { return '极简白'; }
  if (theme === THEME_EDITORIAL) { return '暖纸'; }
  return '深色';
}

/** 该主题是否「深色系」（决定强调色的 hover 方向：深色系变亮 / 浅色系变暗，对齐 web）。
 *  浅色系 = light + porcelain + editorial；未知主题一律算深色（与 normalizeTheme 的回落一致）。 */
export function isDarkThemeName(theme: string): boolean {
  return theme !== THEME_LIGHT && theme !== THEME_PORCELAIN && theme !== THEME_EDITORIAL;
}

/** 该主题是否「浅色系」—— `isDarkThemeName` 的反面。 */
export function isLightThemeName(theme: string): boolean {
  return !isDarkThemeName(theme);
}

/**
 * 色板是否为浅色 —— 按 `appBg` 的感知亮度（ITU-R BT.601）判定，**不看主题名**。
 *
 * 为什么需要它：`effectsOf` / `mdtheme.codeBgOf` 只拿得到 `Palette`（调用点在
 * `components/`，本波不能改签名），用主题名判会漏掉"新色板改了 appBg"以及"强调色覆盖"
 * 等情况；亮度判据对**任何**色板（含未来新增主题）都成立。
 */
export function isLightPalette(p: Palette): boolean {
  const rgb: number[] = hexToRgb(p.appBg);
  const lum: number = (rgb[0] * 299 + rgb[1] * 587 + rgb[2] * 114) / 1000;
  return lum > 128;
}

/**
 * 思考展开体（**长散文**，12.5fp 正文）的前景色 —— 取**达标档 `textSecondary`**。
 *
 * ⛔ 为什么不能沿用 `textMuted`（哪怕再乘 `TEXT_DIM`）：`AA_MUTED = 2.0` 在本仓
 *    **只给元信息**，明文「**不外扩到正文**」（`docs/DESIGN-SYSTEM.md:1198/1240`），
 *    而展开体是用户要读的散文。实测（2026-10-14，用户亲报「切主题后历史正文几乎不可见」）：
 *      · 旧写法 `textMuted × TEXT_DIM(0.75)` 浅色 **1.90:1**（`#94A3B8` 压 `#F8FAFC`）—— 连 2.0 都不到；
 *      · web 同款（`web/src/components/agent/ThinkingLine.tsx:72-73` = `text-muted` + `opacity-75`）
 *        浅色也只有 **1.87:1** ⇒ **两仓同病**，此处 web **不是**合法基准。
 *    ⚠️ 只把 `textMuted` 换成"达标档"但仍乘 0.75 **也解不掉**：porcelain `textSecondary` 压
 *      `#F7F7F8` 乘 0.75 后 = **2.97 < 3.0** ⇒ 那层压暗本身就是把达标档重新拖下地板的原因。
 *
 * 取值：`p.textSecondary`，**不再叠任何 `.opacity()`**（刻度由**层级**表达，不由透明度表达）。
 *    五套色板满不透明度对比度（对各自 `appBg`）：light **7.25** · porcelain **4.81** ·
 *    dark **7.10** · aurora **9.37** · nebula **9.19** —— **全部 ≥ AA 4.5**，
 *    且仍明显弱于正文（`textPrimary`）⇒ 深浅观感一致，不再是"浅色糊、深色还行"。
 *    与正文之外的弱档（引用块 = `textSecondary`）**同族**，不再自造第三档。
 * 判据：`tools/tests/thinking_body_contrast.test.ts`（含"退回旧写法必红"的判别力段）。
 */
export function thinkingBodyColor(p: Palette): string {
  return p.textSecondary;
}

/** 解析 `#RRGGBB`（非法按黑处理，保证 isLightPalette 不抛）。 */
function hexToRgb(hex: string): number[] {
  const h: string = hex.charAt(0) === '#' ? hex.slice(1) : hex;
  if (h.length !== 6) { return [0, 0, 0]; }
  return [
    parseInt(h.substring(0, 2), 16),
    parseInt(h.substring(2, 4), 16),
    parseInt(h.substring(4, 6), 16),
  ];
}

/** 切换主题（深/浅二态；霓虹主题由设置页直接选，不走这枚开关）。 */
export function toggleTheme(theme: string): string {
  return isLightThemeName(theme) ? THEME_DARK : THEME_LIGHT;
}

/**
 * 色板的所有取值（**枚举而非反射**）。
 *
 * 为什么不用 `Object.keys` + 转型：ArkTS 禁止 `as unknown`（`arkts-no-any-unknown`）。
 * 新增字段必须加进这个列表 —— 测试里有「字段数 == 列表长度」的核对，漏加会红。
 */
export function paletteValues(p: Palette): string[] {
  return [
    p.appBg, p.surface, p.surfaceAlt, p.surfaceHi,
    p.textPrimary, p.textSecondary, p.textMuted, p.foreground3,
    p.accent, p.accentHover, p.accentSoft, p.accentSoftFade, p.accentDeep, p.accentText, p.onAccent,
    p.bubbleUser,
    p.border, p.borderStrong,
    p.success, p.successText, p.warn, p.warnBg, p.dangerBg, p.dangerText,
    p.statusRunning, p.statusWaiting, p.statusIdle, p.statusError,
    p.transparent,
  ];
}

/** 色板是否完整（每个角色都有值 —— 防止新增字段忘了填两套色板）。 */
export function paletteComplete(p: Palette): boolean {
  const vs: string[] = paletteValues(p);
  for (let i = 0; i < vs.length; i++) {
    if (vs[i].length === 0) {
      return false;
    }
  }
  return true;
}

/**
 * `'#RRGGBB'` + alpha(0..1) → `'#AARRGGBB'`（ArkUI 的 ARGB 字面量语义）。
 * 与 `core/bubble.ets` 的 `withAlpha` 同语义；这里另置一份是为了**避免 theme↔bubble 循环 import**
 * （bubble.ets 已 import theme）。
 */
function alphaHex(hex: string, alpha: number): string {
  const h: string = hex.charAt(0) === '#' ? hex.slice(1) : hex;
  let a: number = Math.round(alpha * 255);
  if (a < 0) { a = 0; }
  if (a > 255) { a = 255; }
  const digits: string = '0123456789ABCDEF';
  const hi: string = digits.charAt(Math.floor(a / 16));
  const lo: string = digits.charAt(a % 16);
  return `#${hi}${lo}${h.slice(0, 6).toUpperCase()}`;
}

/** 浅色玻璃底对画布的**最低可辨度**（= `tools/tests/theme_contrast.test.ts` §E5 的地板；判据与渲染同源）。
 *  低于它 ⇒ 玻璃面板≈画布（"磨砂白材质"失去分层感）⇒ `glassBaseOf` 退到 `surfaceAlt`。 */
export const GLASS_BASE_MIN_RATIO: number = 1.02;

/**
 * 玻璃拟态面的**基色**（`effectsOf.glassBg` 由它派生，`Surfaces.glassBase` 也暴露它）。
 *
 * 为什么需要单独一层：玻璃底是 **基色 @84%(浅) / @62%(深)**，压在**它身后的画布**上。若基色与画布
 * 可辨度不足，合成结果≈画布本身 ⇒ 玻璃面板恒等不可见（"磨砂白材质"失去分层感）。
 *
 * ── ⚠️ 订正（2026-10-11，porcelain-audit ⚠️-2）──────────────────────────────────────────
 * 旧实现（+ 旧注释）写「`porcelain` 的 `surface == appBg == #FFFFFF` ⇒ 同色回退 `surfaceAlt`」，
 * **两个前提都已过期**：L2 把 porcelain 画布改成 `#F7F7F8`（白卡浮淡灰），`surface` 仍是 `#FFFFFF`
 * ⇒ `p.surface === p.appBg` 对**现有 5 套主题全为假** ⇒ 那条回退是**死分支**（永不触发）。
 * ⇒ 改为**显式活规则**（同名函数、同签名，仅换判据）：
 *   · **深色臂**：返回 `surface`（**逐字节不变** —— 玻璃深色=既定正确，其他线依赖其观感）；
 *   · **浅色臂**：`surface` 对画布**已够可辨**（≥ `GLASS_BASE_MIN_RATIO` = 门禁 §E5 地板）⇒ 就用它；
 *     否则（历史 porcelain：`surface == appBg` ⇒ 恒等不可见）退到**次级面** `surfaceAlt`，
 *     且**仅当它确实更可辨**（否则退它反而更糟）。
 *     现状：porcelain/light 的 `surface` 对画布 **1.0616 / 1.0462**（均 ≥ 1.02）⇒ 走 `surface`
 *     （**零像素变化**，判据从"死分支"变成"真在算的活规则"）。
 * ⛔ **曾考虑的「浅色一律 `surfaceAlt`」被否**（审计处方，实测打回）：那会让 porcelain 玻璃对画布掉到
 *    **1.0088**，跌破门禁 §E5 的地板 **1.02** ⇒ **更不可见**，与"恢复分层感"目标相反；且会把 light
 *    （`surfaceAlt` 恰比 `surface` 更贴画布）也改坏。本规则保证玻璃底**不差于 surface 方案**，深色零回归。
 * ⚠️ 判据按 `isLightPalette(p)`（色板亮度），⛔ 不按主题名。
 */
function glassBaseOf(p: Palette): string {
  if (!isLightPalette(p)) { return p.surface; }
  // `surface` 对画布已够可辨（≥ 门禁地板）⇒ 白玻璃压淡灰画布 = 现状，零像素变化。
  if (contrastRatio(p.surface, p.appBg) >= GLASS_BASE_MIN_RATIO) { return p.surface; }
  // 退化（surface≈画布 ⇒ 恒等不可见）⇒ 退次级面；仅当它确实更可辨时才退（否则更糟）。
  return contrastRatio(p.surfaceAlt, p.appBg) > contrastRatio(p.surface, p.appBg)
    ? p.surfaceAlt
    : p.surface;
}

/**
 * 层级阴影 1（`elev1`）的**唯一**公式 —— `Effects` 与 `Surfaces.sunken` 共用。
 *
 * 为什么要抽出来：`elev*` 本是"阴影色"，却被 5 处当**块底色**用
 * （`ToolPopover` 的代码块/终端块/diff 行底）。新增的 `sunken`（下沉内容面）
 * 必须与旧观感**逐字节等价**，否则就是未授权的视觉回归 ⇒ 共用同一个公式，
 * 等价性由**构造**保证（测试里再逐字节复核 `compositeOver(elev1, surface) === sunken`）。
 * 公式本身**逐字未改**：浅色 = 正文色 @6%，深色 = 黑 @24%。
 */
function legacyElev1Of(p: Palette): string {
  return isLightPalette(p) ? alphaHex(p.textPrimary, 0.06) : alphaHex('#000000', 0.24);
}

/**
 * 视觉手段 token（玻璃拟态 / 光晕 / 渐变 / 层级阴影）。
 *
 * 为什么单列结构而非塞进 Palette：
 *  - `glassBlur` 是**数值**，而 `paletteValues` 是 `string[]`（穷尽性不变式），混入即破；
 *  - 这些 token 全部可由语义色板**派生**，单列后跨主题零重复、永不与主色脱节。
 * 颜色一律是 ArkUI 的 `#AARRGGBB`（可直接喂 `.shadow({ color })` / `.backgroundColor()`）。
 */
export class Effects {
  /** 玻璃拟态底：半透明面板色（配 `.backgroundBlurStyle` 使用）。 */
  glassBg: string = '';
  /** 玻璃拟态描边：半透明边框。 */
  glassBorder: string = '';
  /** 玻璃模糊半径（vp）—— `backgroundBlurStyle(BlurStyle, {…})` / `backdropBlur(number)` 可用（SDK common.d.ts 已确认）。 */
  glassBlur: number = 0;
  /** accent 发光（强）：用于主按钮/输入聚焦的彩色阴影。 */
  glow: string = '';
  /** accent 发光（弱）：用于状态点/运行指示。 */
  glowSoft: string = '';
  /** 渐变起点（= 主色）。 */
  gradientFrom: string = '';
  /** 渐变终点（= 强调浅形态）。 */
  gradientTo: string = '';
/** 扫光高光色（sheen）——深色=白@6%（微提亮）；浅色=中性黑@6%（浅底无法再提亮，
 *  6% 黑在纯白上仍可见，且中心near-transparent 相对 accent 色带读作高光）。 */
  sheen: string = '';
  /** 层级阴影 1（最轻）。 */
  elev1: string = '';
  /** 层级阴影 2。 */
  elev2: string = '';
  /** 层级阴影 3（最重）。 */
  elev3: string = '';
}

/** 渐变**端色**对 `onAccent`（压在其上的字）要求的最低对比度 —— WCAG AA 正文级，
 *  与 `tools/tests/theme_contrast.test.ts` 的 `T_BODY` 同值（判据与渲染同源）。 */
export const GRADIENT_TEXT_MIN_RATIO: number = 4.5;

/**
 * 渐变**端色**（主按钮 / 徽标的 `gradientFrom`/`gradientTo`）：保证 `onAccent` 压在它上面
 * ≥ `GRADIENT_TEXT_MIN_RATIO`。
 *
 * 为什么不能直接用 `accent`/`accentSoft`：真按钮底色是**渐变**（不是纯 `accent`），最坏面在
 * **最亮端** `accentSoft` —— dark 实测白字压 `accent #7C5CFF` = **4.35**、压 `accentSoft #B9A7FF`
 * 仅 **2.09**（连大字 3:1 都过不了）⇒ 只压 `accent` 是"让测试变绿、真按钮仍不达标"。
 *
 * 口径（与 `deepenToRatio` 同一手法）：**只压深、不改色相**（线性空间三通道等比缩放，取满足目标
 * 的**最小**压深 ⇒ 尽量保留品牌观感）；**已达标的端逐字节不动**（浅色/霓虹主题原本就达标）。
 * ⛔ 只动**派生** `gradientFrom/To`，**不动** `accent`/`accentSoft`/`onAccent` 本身
 * ⇒ 品牌标记 `brandAccent()`、发光 token（`glow` = `accent@45%`）、链接色**全不受牵连**。
 */
function gradientEndOf(color: string, onAccent: string): string {
  if (contrastRatio(color, onAccent) >= GRADIENT_TEXT_MIN_RATIO) {
    return color;
  }
  return deepenToRatio(color, [onAccent], GRADIENT_TEXT_MIN_RATIO);
}

/** 由色板派生视觉效果 token（单一口径 —— 换主题即换效果）。
 *
 *  ⚠️ 深色主题的四个值（sheen/elev1..3）**逐字节不动**（其他线依赖其观感）；
 *  浅色主题（含 light / porcelain）走柔影分支：低透明 + 中性色相（正文色的极低 alpha），
 *  白底上不再出现"一圈脏影"。 */
function buildEffects(p: Palette): Effects {
  const e: Effects = new Effects();
  const light: boolean = isLightPalette(p);
  e.glassBlur = 18;
  // （覆盖见下方：`glassBlur` 与玻璃 alpha 同处尾部处理）
  // ── 环境（插件）值**覆盖**（`null` ⇒ 全部不动 ⇒ 逐字节现状）─────────────────────────
  const amb: AmbienceValues | null = currentAmbience;
  e.glassBlur = ambiencePick(amb === null ? AMBIENCE_UNSET : amb.glassBlur, 18);
  // 渐变端色走**对比度护航**（真按钮底色是渐变，不是纯 accent —— 见 `gradientEndOf`）
  e.gradientFrom = gradientEndOf(p.accent, p.onAccent);
  e.gradientTo = gradientEndOf(p.accentSoft, p.onAccent);
  if (light) {
    // ── 浅色玻璃（L4 + C3「光感白」再设计，`docs/DESIGN-SYSTEM.md §13.3 / §18`）─────────────
    // 深色玻璃 = **透光**（露出后面的彩色 ⇒ 低不透明度才"活"）；浅色玻璃 = **磨砂白**
    // （透出灰会"脏"）⇒ 不透明度必须**更高**、边界必须**更明确**（靠描边立边界，不靠对比）。
    // C3（2026-10-11）：浅色玻璃**再实一档**（0.80→0.84，"磨砂白"更像实心材质，不是"半透明灰"）；
    // **亮边更明确一档**（0.70→0.86 —— 浅色玻璃靠**亮边/描边**立边界，Apple 材质语言，
    //   ⛔ 不是"加深对比"：白底玻璃的边只能是"更实的一档中性亮边"）。
    // ⚠️ 影响面：全站浅色玻璃（`glassBg`/`glassBorder` 的 10+ 调用点，如 Index 浮层/MarkdownView 代码块）
    //   同步更实；对比度台账 `theme_contrast_matrix` 复核达标（玻璃合成底上的四阶文字）。
    // 深色臂逐字节保留原 0.62/0.55（见下 `else`）——本次只改**浅色**档。
    e.glassBg = alphaHex(glassBaseOf(p), ambiencePick(amb === null ? AMBIENCE_UNSET : amb.glassOpacity, 0.84));
    e.glassBorder = alphaHex(p.borderStrong, ambiencePick(amb === null ? AMBIENCE_UNSET : amb.glassOpacity, 0.86));
    // 浅底：白高光物理上不可见 ⇒ 换"中性"（无色相偏移）的极淡黑，读作扫光中心。
    e.sheen = alphaHex('#000000', 0.06);
    // 柔影：中性（取正文色相 → 略带主题冷调）+ 低透明；扩散交给调用点的 radius。
    e.elev1 = legacyElev1Of(p);
    // ⚠️ `elev2` 由 @10% 降到 @7%（L3）：浅色下**分层交给"白度差"**（L2：`appBg` 淡灰 + 白卡），
    //    柔影退为"贴边暗示"⇒ 影更克制、结构更清楚（⛔ 不是"深色去掉发光"，是**重组**分层手段）。
    //    ⚠️ 副作用（已知并接受）：`elev2` 同时是浅色 `inflightHaloOf`（光球外光晕）与 `glowSoft`
    //    ⇒ 光球在纯白上的外光晕同步变淡（@10%→@7%）；契约已按新值更新（`orb_porcelain_motion.test.ts`）。
    e.elev2 = alphaHex(p.textPrimary, 0.07);
    e.elev3 = alphaHex(p.textPrimary, 0.16);
    // ── 发光（E2，2026-10-11）：浅色系**不出辉光** ⇒ `glow` 透明（短路）────────────────────
    // 判据（「辉光能不能被读成光」）= **① 中心对底 ≥1.5:1 且 ② 含色彩语义（chroma > 0）**。
    // 实测：浅色旧值 `textPrimary@16%` 合成后对底 **1.383:1（porcelain）/1.394（light）**、**chroma = 0**
    // ⇒ **两条都不满足** ⇒ 不是"光"，是"脏灰团"（深色 = `accent` 紫 1.771、chroma > 0 ✅）。
    // 备选（已实测否掉）：浅色改 `accent@16%` 只有 1.238、`@10%` 1.14，要到 ≥24% 才够 1.5 ⇒ 变"脏彩"。
    // ⇒ **浅色一律不出**（`glow = p.transparent`）；层次由**发丝/白度差/柔影(§13)** 负责 ——
    //   星形图案 + 文案本身已足够表达空态。
    // ✅ 调用点已收口（2026-10-11，`1e3856f`）：`pages/Index.ets` 那 4 处（登录徽标 ×2/CTA/发送钮）已改走
    //    `shadowColorOf(p, tier)`（口径见本文件 `shadowColorOf`）—— 深色 = `glow` 逐字节、浅色 = `elev2/elev3` 柔影。
    //    ⛔ 装饰性径向光晕（登录顶辉光/空态星形圆光）**保持** `glow = transparent`（E2 本意）。
    //    判据：`tools/tests/porcelain_shadow_sites.test.ts`。
    e.glow = p.transparent;
    // ⚠️ `glowSoft` **本波不动**（V6 冻结：等用户真机截图定夺"灰团"是否要调）——它同样零 chroma，
    //    若定夺采纳，同法改透明（或并入本判据）。
    e.glowSoft = alphaHex(p.textPrimary, 0.10);
  } else {
    // 深色玻璃：**逐字节不变**（原公共段的值搬进本臂，浅色臂另给档 —— 见上 L4 注释）。
    e.glassBg = alphaHex(glassBaseOf(p), ambiencePick(amb === null ? AMBIENCE_UNSET : amb.glassOpacity, 0.62));
    e.glassBorder = alphaHex(p.borderStrong, ambiencePick(amb === null ? AMBIENCE_UNSET : amb.glassOpacity, 0.55));
    e.sheen = alphaHex('#FFFFFF', 0.06);
    e.elev1 = legacyElev1Of(p);
    e.elev2 = alphaHex('#000000', 0.32);
    e.elev3 = alphaHex('#000000', 0.42);
    // 深色：彩色 accent 发光 = 观感来源，**逐字节不变**（其他线依赖它）。
    e.glow = alphaHex(p.accent, 0.45);
    e.glowSoft = alphaHex(p.accent, 0.22);
  }
  return e;
}

/**
 * 由色板派生视觉效果 token（**记忆化**：键 = Palette 对象标识 ⇒ 不可能跨主题串味）。
 * 纯缓存 ⇒ 与 `buildEffects` 逐字段等价（`tools/tests/theme_memo.test.ts` 有等价性断言）。
 */
/**
 * **环境（插件）值** —— 对齐 web `plugins/xbot-ambience/index.ts:42-44` + `plugin-api/ambience.ts:41`。
 * `wallpaperOpacity` **原生不消费**（原生无壁纸渲染；见 `docs/WEB-PARITY.md`「原生 N/A（web 独有）」），
 * 保留在契约里以对齐 web。
 */
export class AmbienceValues {
  glassOpacity: number = 0;
  wallpaperOpacity: number = 1;
  glassBlur: number = 0;
}
/**
 * **未设置 = `null` ⇒ 完全走现状**（⛔ 不用 web 的 0.82/1/0 当缺省 —— 那会让"相乘"口径下缺省即变；
 * 覆盖式 + `null` 天然**逐字节不变**）。
 */
let currentAmbience: AmbienceValues | null = null;
/**
 * ⛔ **2026-10-13 订正（原注释写错了）**：此处曾写"`xbot.ambience` **无 `web` 面** ⇒ 服务端把它**整条跳过**
 *   ⇒ 这三个值**到不了客户端** ⇒ 无处可接"。**错在把两个 RPC 的门控混为一谈**：
 *   · `web_plugin_list` 确实按 `Web.Entry != ""` 跳过它 —— 但那是**插件目录**的清单，与配置无关；
 *   · `plugin_config`（`serverapp/rpc_table.go:2370+`）**不看 `Web.Entry`**，只看 `ConfigSchema` 是否为 nil
 *     ⇒ `xbot.ambience` **在返回里**。**实测**（登录后 curl）：`plugin_config{id:'xbot.ambience'}`
 *     ⇒ `values:{glassBlur:0, glassOpacity:0.82, wallpaper:'', wallpaperOpacity:1}`。
 *   ⇒ 值**一直在客户端手里**（`SettingsPlugins.load()` 早就在拉全量），只是**从没人应用**（死消费）。
 *   现由 `core/settingsplugins.ambienceFromPluginConfig` 解析，并在 `pages/Index.bootstrap()`（首帧前，
 *   保证主界面首次 build 已吃新值）与 `SettingsPlugins.load()`（改设置后）两处 `setAmbience(...)` 应用。
 * **唯一写入口**（覆盖式）：`null` ⇒ 复位（回到现状）；否则 **clamp**（按插件 schema 实测范围：
 * `glassOpacity 0~1`、`wallpaperOpacity 0~1`、`glassBlur 0~24`，见 `core/settingsplugins.ets:802-803`）。
 * ⚠️ 写后**清记忆化** ⇒ 下次 `effectsOf` 用新值重建（无需全字段拷贝 ⇒ 最小改动）。
 */
export function setAmbience(v: AmbienceValues | null): void {
  if (v === null) {
    currentAmbience = null;
  } else {
    const n: AmbienceValues = new AmbienceValues();
    // ⚠️ 哨兵必须**原样保留**：直接夹取会把"未设置"变成 0（= 全透明）—— 正是"缺省即变"的事故形态。
    n.glassOpacity = clampAmbience(v.glassOpacity, 0, 1);
    n.wallpaperOpacity = clampAmbience(v.wallpaperOpacity, 0, 1);
    n.glassBlur = clampAmbience(v.glassBlur, 0, 24);
    currentAmbience = n;
  }
  EFFECTS_MEMO.clear();
}
/** 只读探针（判据/调试用；⛔ 组件不得据此分支）。 */
export function ambienceOf(): AmbienceValues | null {
  return currentAmbience;
}

/**
 * 「**未设置**」哨兵 —— `AmbienceValues` 逐键用它表示**该键不覆盖**（⇒ 回落原生默认）。
 *
 * **为什么必须逐键**：服务端 `plugin_config` 的 `values` **恒被 schema 默认值填满**
 * （2026-10-13 实测 `xbot.ambience` ⇒ `{glassBlur:0, glassOpacity:0.82, wallpaperOpacity:1}`，
 * 与 `properties.*.default` 逐键相同）⇒ 「0.82」既可能是"用户设成 0.82"、也可能是"从没动过"。
 * 若原样套用，**深色玻璃会从 0.62 顶到 0.82、柔焦从 18 掉到 0** —— 即"缺省即变"事故。
 * ⇒ 只有**用户真改过**的键（`values[k] !== properties[k].default`）才被置成哨兵以外的值。
 */
export const AMBIENCE_UNSET: number = -1;

/** 覆盖式取用：哨兵 ⇒ **原生默认**；否则**值直用**（⛔ 无单位换算，与 web 同口径）。 */
export function ambiencePick(override: number, nativeDefault: number): number {
  return override >= 0 ? override : nativeDefault;
}

/** 夹取到 `[lo, hi]`；**负值 = 未设置 ⇒ 原样返回哨兵**（⛔ 不夹成 `lo` —— 那会把"没设置"变成 0）。 */
function clampAmbience(v: number, lo: number, hi: number): number {
  if (!(v >= 0)) {
    return AMBIENCE_UNSET;
  }
  return Math.min(hi, Math.max(lo, v));
}

export function effectsOf(p: Palette): Effects {
  const hit: Effects | undefined = EFFECTS_MEMO.get(p);
  if (hit !== undefined) {
    return hit;
  }
  const e: Effects = buildEffects(p);
  if (EFFECTS_MEMO.size >= MEMO_MAX_ENTRIES) {
    EFFECTS_MEMO.clear();
  }
  EFFECTS_MEMO.set(p, e);
  return e;
}

/**
 * **投影口径**（唯一出口）—— 给"把 `glow` 当投影用"的调用点用（2026-10-11，A 项）。
 *
 * 背景：`eff().glow` 的语义是**发光**，浅色系已按 E2 定为"**不出辉光**"（= 透明，见 §13.7）。
 * 但有几处把它当**投影/阴影**用（`shadow({color: eff().glow})`）⇒ 浅色下变成"**没有投影**"。
 * 投影与发光是**两件事**：投影该走 `elev*`（真正的中性柔影档）。
 *
 * | 主题 | 返回 | 语义 |
 * |---|---|---|
 * | 深色系 | `effectsOf(p).glow`（**逐字节不变**） | 深色"彩色发光 = 观感来源"，当投影用即既有观感 |
 * | 浅色系 | `tier==='overlay' ? elev3 : elev2` | 真投影档（中性柔影；非透明、chroma 近中性） |
 *
 * ⛔ 只在**浅色臂**分叉（深色逐字节）；判据按 `isLightPalette(p)`（色板亮度），⛔ 不按主题名。
 * ⚠️ 本函数**不能**调 `core/design.ets` 的 `elevationColorOf`（design → theme 是单向依赖，反向会成环）
 *    ⇒ 直接读 `effectsOf`（同一真源）。
 *
 * @param tier `'overlay'` ⇒ elev3（浮层级）；其余（默认）⇒ elev2（抬升级）
 */
/**
 * **投影半径口径**（唯一出口，B）—— 与 `shadowColorOf` 成对：一个给色、一个给半径。
 *
 * 洞见：**浅色柔影 = 更大半径 + 更低 alpha**（HIG 的"软影"）；深色柔影 = 更小半径 + 更高 alpha。
 * 此前半径是**调用点字面量**（深浅同半径）⇒ 浅色"没手感"。⇒ 令牌化 + 浅色**扩散系数**。
 *
 * | 主题 | 返回 |
 * |---|---|
 * | 深色系 | `SHADOW_RADIUS_*`（**基础档，逐字节不变**） |
 * | 浅色系 | `round(SHADOW_RADIUS_* × LIGHT_SHADOW_DIFFUSION)`（**更大**） |
 *
 * 档名 → 基础：`panel`28 / `hero`26 / `drawer`24 / `overlay`20 / `raised`18 / `pill`14 / 其余 `card`10。
 * ⛔ 判据按 `isLightPalette(p)`；⛔ 深色臂不乘扩散。
 */
export function shadowRadiusOf(p: Palette, tier: string): number {
  const base: number = shadowRadiusBaseOf(tier);
  return isLightPalette(p) ? Math.round(base * LIGHT_SHADOW_DIFFUSION) : base;
}

/** 档名 → 基础半径（⛔ 每个档的深色值 = 迁移前调用点的**原字面量**）。 */
function shadowRadiusBaseOf(tier: string): number {
  if (tier === 'hero') { return SHADOW_RADIUS_HERO; }        // 26
  if (tier === 'raised') { return SHADOW_RADIUS_RAISED; }    // 18
  if (tier === 'pill') { return SHADOW_RADIUS_PILL; }        // 14
  if (tier === 'panel') { return SHADOW_RADIUS_PANEL; }      // 28
  if (tier === 'drawer') { return SHADOW_RADIUS_DRAWER; }    // 24
  if (tier === 'overlay') { return SHADOW_RADIUS_OVERLAY; }  // 20
  return SHADOW_RADIUS_CARD;                                 // 10（默认）
}

export function shadowColorOf(p: Palette, tier: string): string {
  const e: Effects = effectsOf(p);
  if (!isLightPalette(p)) {
    return e.glow;
  }
  return tier === 'overlay' ? e.elev3 : e.elev2;
}

/**
 * **多层柔影**的一层（`shadowLayersOf` 的产物；调用点据此叠 `.shadow()`）。
 *
 * ArkUI `.shadow()` **每次只吃一层**（`common.d.ts:21070` `shadow(value: ShadowOptions | ShadowStyle)`
 * —— 同一元素连调两次是"后者覆盖前者"，不是"叠一层"）⇒ Apple 式**多层柔影**
 * （`0 1px 2px` 贴合 + `0 8px 24px` 环境）必须由**两个元素**各挂一层实现。
 */
export class ShadowLayer {
  color: string = '';
  radius: number = 0;
  offsetY: number = 0;
}

/**
 * 浅色**贴合层**半径系数：`round(base × 0.30)`（贴合影"小而紧"）。⛔ 只对浅色生效。
 */
const LIGHT_SHADOW_NEAR_SCALE: number = 0.30;

/**
 * 某档"是不是大面/浮层"（决定浅色贴合/环境两层的取色档：大面走 elev2/elev3，其余走 elev1/elev2）。
 */
function isBigSurfaceTier(tier: string): boolean {
  return tier === 'overlay' || tier === 'hero' || tier === 'panel' || tier === 'drawer';
}

/**
 * 影的**垂直偏移**（各档基线；⛔ 每个档的深色值 = 迁移前调用点的**原字面量**）。
 * `overlay/drawer/panel` 是"四边扩散"（偏移 0）；卡片/抬升/hero 是"向下投影"（偏移 2）。
 */
function shadowOffsetBaseOf(tier: string): number {
  return isBigSurfaceTier(tier) ? 0 : 2;
}

/**
 * **多层柔影**（C3「光感白」再设计，`docs/DESIGN-SYSTEM.md §18`）—— 浅色 = **2 层**，深色 = **1 层**。
 *
 * 为什么单列：浅色的"苹果感"来自**同族两档半径**（贴合 + 环境），而不是"把深色的影调淡"。
 * 此前浅色只有一个 `.shadow()` ⇒ 卡片"飘"，没有"落在纸面上的接触感"。
 *
 * | 主题 | 返回 | 逐字节契约 |
 * |---|---|---|
 * | 浅色系 | `[near(贴合：小半径/小偏移), far(环境：档基础半径×扩散)]` | `near = elev1(±大面 elev2)`、`far = elev2(±大面 elev3)` |
 * | 深色系 | `[near(透明), far(单层现状)]` | `far = 该档原值`、`near` **透明 ⇒ 不渲染** ⇒ **净观感逐字节不变** |
 *
 * ⛔ 判据按 `isLightPalette(p)`（色板亮度），⛔ 不按主题名；⛔ 深色**不增层**（靠 `near` 透明实现，
 *   ⇒ 调用点的视图树**不随主题分叉**，深色不因"少一层元素"而改变布局）。
 * ⚠️ 返回**恒 2 元素**（深色第 0 个透明）—— 调用点可无条件取 `[0]`/`[1]`，无需按主题分支。
 *
 * @param tier 档名（`card`/`raised`/`pill`/`panel`/`drawer`/`hero`/`overlay`；未知 ⇒ `card`）。
 */
export function shadowLayersOf(p: Palette, tier: string): ShadowLayer[] {
  const e: Effects = effectsOf(p);
  const base: number = shadowRadiusBaseOf(tier);
  const out: ShadowLayer[] = [];
  const near: ShadowLayer = new ShadowLayer();
  const far: ShadowLayer = new ShadowLayer();
  if (isLightPalette(p)) {
    const big: boolean = isBigSurfaceTier(tier);
    // 贴合层：小半径、1vp 偏移、同族低透明 ⇒ "接触影"（与 far 同色族，不是黑白两块）
    near.color = big ? e.elev2 : e.elev1;
    near.radius = Math.max(3, Math.round(base * LIGHT_SHADOW_NEAR_SCALE));
    near.offsetY = 1;
    // 环境层：档基础半径（浅色已乘 `LIGHT_SHADOW_DIFFUSION`）⇒ 大扩散、更柔
    far.color = big ? e.elev3 : e.elev2;
    far.radius = shadowRadiusOf(p, tier);
    far.offsetY = big ? 6 : 4;
  } else {
    // 深色：不加层（`near` 透明 ⇒ 0 成本），`far` = 该档的**逐字节现状**。
    near.color = p.transparent;
    near.radius = 0;
    near.offsetY = 0;
    // 与 `core/design.ets:elevationColorOf` 的深色臂同构（大面 ⇒ glow；抬升 ⇒ elev2；其余 ⇒ elev1）。
    // ⛔ 不 import design.ets（design → theme 单向依赖，反向成环）⇒ 在此内联同构映射。
    far.color = isBigSurfaceTier(tier) ? e.glow : (tier === 'raised' ? e.elev2 : e.elev1);
    far.radius = shadowRadiusOf(p, tier);
    far.offsetY = shadowOffsetBaseOf(tier);
  }
  out.push(near);
  out.push(far);
  return out;
}

/** 效果 token 是否完整（穷尽性守卫：颜色非空、glassBlur 为正数）。 */
export function effectsComplete(e: Effects): boolean {
  if (e.glassBg.length === 0 || e.glassBorder.length === 0) { return false; }
  if (e.glow.length === 0 || e.glowSoft.length === 0) { return false; }
  if (e.gradientFrom.length === 0 || e.gradientTo.length === 0 || e.sheen.length === 0) { return false; }
  if (e.elev1.length === 0 || e.elev2.length === 0 || e.elev3.length === 0) { return false; }
  if (!(e.glassBlur > 0)) { return false; }
  return true;
}

/**
 * ────────────────────────────────────────────────────────────────────────────
 * 对比度（WCAG 2.1）—— 让「某套主题的前景色糊在某背景上」**离线可判**。
 *
 * 为什么放在这里而不是测试里：视觉缺陷（白底白字 / 浅底浅字）此前只能靠人眼在模拟器上
 * 发现（`docs/ARKTS-GOTCHAS.md` 批次 13/14 是同一类问题的两个面：门禁查不到、测不到）。
 * 把度量的**唯一实现**放进"全应用唯一颜色来源"里，任何主题改动都能被
 * `tools/tests/theme_contrast.test.ts` 用同一口径机械判定；同时未来若要让代码
 * **按对比度自动挑前景色**（如 `accentDeep` 上的文字），也只应调用这几个函数，不要再造一份。
 *
 * 口径（逐条按 WCAG 2.1 定义，**不是**简单亮度均值）：
 *  - sRGB 通道先线性化（分段函数，不是直接取 8bit 均值）；
 *  - 相对亮度 L = 0.2126R + 0.7152G + 0.0722B（线性化后）；
 *  - 对比度 = (L亮 + 0.05) / (L暗 + 0.05)，范围 1..21。
 *
 * ⚠️ 不要用 `isLightPalette` 的 BT.601 感知亮度（`core/accent.ets` 的 `contrastForeground`
 * 也是那一套）来当对比度判据 —— 那是"分档挑黑/白字"的近似启发式，不是可审计的比值。
 */
function srgbChannelLinear(c8: number): number {
  const c: number = c8 / 255;
  return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
}

function isHexDigits(h: string): boolean {
  const digits: string = '0123456789abcdefABCDEF';
  for (let i = 0; i < h.length; i++) {
    if (digits.indexOf(h.charAt(i)) < 0) { return false; }
  }
  return true;
}

function byteHex(v0: number): string {
  const digits: string = '0123456789ABCDEF';
  let v: number = Math.round(v0);
  if (v < 0) { v = 0; }
  if (v > 255) { v = 255; }
  return `${digits.charAt(Math.floor(v / 16))}${digits.charAt(v % 16)}`;
}

/**
 * 解析 `#RRGGBB` / `#AARRGGBB` → `[r, g, b, a]`（各 0..255）。
 * 非法输入（长度不对/非十六进制）回落**不透明黑**，保证调用方永不拿到 NaN。
 * 与私有的 `hexToRgb` 不同：后者只认 6 位（`isLightPalette` 专用），本函数额外支持
 * ArkUI 的 8 位 ARGB 字面量（`Effects.glassBg` 等半透明 token）。
 */
export function parseColorRgba(hex: string): number[] {
  let h: string = hex.charAt(0) === '#' ? hex.slice(1) : hex;
  if (h.length === 6) { h = `FF${h}`; }
  if (h.length !== 8 || !isHexDigits(h)) { return [0, 0, 0, 255]; }
  return [
    parseInt(h.substring(2, 4), 16),
    parseInt(h.substring(4, 6), 16),
    parseInt(h.substring(6, 8), 16),
    parseInt(h.substring(0, 2), 16),
  ];
}

/** WCAG 2.1 相对亮度（0 = 黑，1 = 白）。**忽略 alpha**（视为已合成的不透明色）。 */
export function relativeLuminance(hex: string): number {
  const c: number[] = parseColorRgba(hex);
  const r: number = srgbChannelLinear(c[0]);
  const g: number = srgbChannelLinear(c[1]);
  const b: number = srgbChannelLinear(c[2]);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

/**
 * WCAG 2.1 对比度（1..21）。参数顺序无关。
 * 判据参考：正文 4.5:1（AA）/ 7:1（AAA）；大字与图形 3:1；装饰性最弱一档 2:1。
 */
export function contrastRatio(a: string, b: string): number {
  const la: number = relativeLuminance(a);
  const lb: number = relativeLuminance(b);
  const hi: number = Math.max(la, lb);
  const lo: number = Math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

/**
 * 把**半透明**的「上层色」合成到不透明底色上，返回 `#RRGGBB`。
 *
 * 用途：玻璃拟态的 `Effects.glassBg`（`surface @62%`）压在 `appBg` / `surface` 上时，
 * 真正决定文字可读性的是**合成后**的颜色，不是 `glassBg` 本身。直接拿带 alpha 的
 * `#AARRGGBB` 去算对比度是错的（alpha 会被当成第 4 个颜色通道丢掉）。
 */
export function compositeOver(top: string, bottom: string): string {
  const t: number[] = parseColorRgba(top);
  const b: number[] = parseColorRgba(bottom);
  const a: number = t[3] / 255;
  const r: number = t[0] * a + b[0] * (1 - a);
  const g: number = t[1] * a + b[1] * (1 - a);
  const bl: number = t[2] * a + b[2] * (1 - a);
  return `#${byteHex(r)}${byteHex(g)}${byteHex(bl)}`;
}

/**
 * 结构化「面」与「边界」（**由色板派生**，与 `Effects` 同一纪律）。
 *
 * 为什么单列结构而不是直接往 `Palette` 加字段（**这是本模块新增角色的既定纪律**）：
 *  1. 这些值**不必逐主题手写**，它们由色板**按规则**得出 ⇒ 派生后跨主题自动一致、
 *     新主题零重复（`Effects` 当初就是这么做的）；
 *  2. `core/accent.ets` 的 `withAccent()` 是**逐字段复制**建新色板（`:104-134`）——
 *     往 `Palette` 加字段会让"换强调色后的色板"多出空字段
 *     （`tools/tests/accent.test.ts:80`「换色后无空字段」会立刻红）。
 *     派生结构**天然规避**这个陷阱：换强调色不改 `border/surface/...` ⇒ 派生值不变。
 *  ⚠️ 若将来确实要把某个角色提升为 `Palette` 字段，**必须同时**给 `withAccent` 加复制行。
 */
export class Surfaces {
  /** **结构性发丝**：承载信息的边界 / 分隔线（`ThinkingLine` 左栅栏、`MarkdownView` 分隔线、
   *  缩略图卡与压缩卡描边）。与装饰性的 `border` 相对 —— 浅色系必须**真的看得见**。 */
  hairline: string = '';
  /** **下沉内容面**：比卡片更深一档的"内容块"底（代码块 / 终端块 / diff 行底）。
   *  ⛔ 替代历史上"把阴影色 `Effects.elev1` 当底色用"的误用；取值与旧观感**逐字节等价**。 */
  sunken: string = '';
  /** 玻璃拟态面的基色（`Effects.glassBg` 的派生源，见 `glassBaseOf`）。 */
  glassBase: string = '';
  /** 顶部 1px 镜面高光边（V4 Obsidian Specular Dark = 白 @12% `#1FFFFFFF`；浅色系回落 `hairline`）。 */
  specularRim: string = '';
}

/**
 * 结构性发丝的**目标可见度**（WCAG 对比度）—— 逐字取 **web 权威基线**：
 * `web/src/index.css:160` 浅色 `--border: #e0e0e0` 压在 `--bg-primary: #ffffff`（`:153`）上的实测值。
 *
 * 为什么用 web 的浅色 border 当基准：原生浅色系的 `border`（light `#E2E8F0` 对画布 1.178、
 * porcelain `#ECECEE` 对画布 1.180）比 web 基线**弱约 11%** —— 这正是"白底上结构性边界糊掉"的
 * **量化根因**（另一条线在真机上认定、此处给出数字）。深色族**不受此约束**：它们沿用已批准的观感。
 */
export const HAIRLINE_TARGET_RATIO: number = 1.3201;

/** 线性（线性化后）→ sRGB 8bit 浮点（0..255；未量化）。 */
function linearToSrgb8(lin: number): number {
  const c: number = lin <= 0.0031308 ? lin * 12.92 : 1.055 * Math.pow(lin, 1 / 2.4) - 0.055;
  const v: number = c * 255;
  if (v < 0) { return 0; }
  if (v > 255) { return 255; }
  return v;
}

/** 候选色是否对 `bases` 里每个底都达到 `target` 对比度。 */
function meetsAllRatio(cand: string, bases: string[], target: number): boolean {
  for (let i = 0; i < bases.length; i++) {
    if (contrastRatio(cand, bases[i]) < target) { return false; }
  }
  return true;
}

/**
 * 把 `hex` 在**线性空间整体压深**，直到它对 `bases` 里每个底都达到 `target` 对比度。
 * 闭式（不做搜索 ⇒ 无渲染路径开销）：先求最严的底所要求的目标亮度 `lStar`，
 * 再按 `f = lStar / 当前亮度` 缩放**线性通道**（缩放线性通道 ≡ 保持色相、只改明度）。
 * 量化到 8bit 后可能差一点点，故末尾逐通道减 1 兜底（实测 1 步；上限 8 步）。
 * ⚠️ 注释里别写 `L*斜杠L(...)` 那种式子 —— `星号斜杠` 会提前终止块注释（本文件踩过一次）。
 */
function deepenToRatio(hex: string, bases: string[], target: number): string {
  let lStar: number = 2;
  for (let i = 0; i < bases.length; i++) {
    const need: number = (relativeLuminance(bases[i]) + 0.05) / target - 0.05;
    if (need < lStar) { lStar = need; }
  }
  const rgb: number[] = parseColorRgba(hex);
  const lum: number = relativeLuminance(hex);
  let f: number = lum > 0 ? lStar / lum : 0;
  if (f > 1) { f = 1; }   // 已经比目标更暗 ⇒ 不再压深（是否达标由门禁判定，不在这里偷偷加暗）
  if (f < 0) { f = 0; }
  const ch: number[] = [
    linearToSrgb8(srgbChannelLinear(rgb[0]) * f),
    linearToSrgb8(srgbChannelLinear(rgb[1]) * f),
    linearToSrgb8(srgbChannelLinear(rgb[2]) * f),
  ];
  let cand: string = `#${byteHex(ch[0])}${byteHex(ch[1])}${byteHex(ch[2])}`;
  let guard: number = 0;
  while (guard < 8 && !meetsAllRatio(cand, bases, target)) {
    ch[0] = ch[0] - 1;
    ch[1] = ch[1] - 1;
    ch[2] = ch[2] - 1;
    cand = `#${byteHex(ch[0])}${byteHex(ch[1])}${byteHex(ch[2])}`;
    guard++;
  }
  return cand;
}

/** 结构性发丝：深色族 = `border` 现值（**逐字节等价**，观感已批准不动）；
 *  浅色族 = 把 `border` 按 `HAIRLINE_TARGET_RATIO` 压深（保持各主题自己的色相：slate / 中性）。 */
function hairlineOf(p: Palette): string {
  if (!isLightPalette(p)) { return p.border; }
  return deepenToRatio(p.border, [p.appBg, p.surface], HAIRLINE_TARGET_RATIO);
}

/** 由色板派生「面 / 边界」token 的**构造实现**（单一口径 —— 换主题即换面）。 */
function buildSurfaces(p: Palette): Surfaces {
  const s: Surfaces = new Surfaces();
  s.hairline = hairlineOf(p);
  // 下沉内容面：**逐公式等价**于旧的"elev1 阴影色当底色"（同一公式 + 同一合成底 `surface`）
  s.sunken = compositeOver(legacyElev1Of(p), p.surface);
  s.glassBase = glassBaseOf(p);
  s.specularRim = isLightPalette(p) ? s.hairline : alphaHex('#FFFFFF', 0.12);
  return s;
}

/** 由色板派生「面 / 边界」token（**记忆化**：键 = Palette 对象标识 ⇒ 无跨主题串味）。 */
export function surfacesOf(p: Palette): Surfaces {
  const hit: Surfaces | undefined = SURFACES_MEMO.get(p);
  if (hit !== undefined) {
    return hit;
  }
  const s: Surfaces = buildSurfaces(p);
  if (SURFACES_MEMO.size >= MEMO_MAX_ENTRIES) {
    SURFACES_MEMO.clear();
  }
  SURFACES_MEMO.set(p, s);
  return s;
}

/** 面 token 是否完整（穷尽性守卫，与 `effectsComplete` 同一纪律）。 */
export function surfacesComplete(s: Surfaces): boolean {
  if (s.hairline.length === 0 || s.sunken.length === 0 || s.glassBase.length === 0 || s.specularRim.length === 0) { return false; }
  return true;
}

/** 记忆化占用（诊断用；照 `core/markdown.mdCacheStats` 的先例）—— 让"缓存有界"可断言。 */
export class ThemeMemoStats {
  palettes: number = 0;
  effects: number = 0;
  surfaces: number = 0;
}

/** 读取记忆化占用（只读；不影响缓存）。 */
export function themeMemoStats(): ThemeMemoStats {
  const st: ThemeMemoStats = new ThemeMemoStats();
  st.palettes = PALETTE_MEMO.size;
  st.effects = EFFECTS_MEMO.size;
  st.surfaces = SURFACES_MEMO.size;
  return st;
}
