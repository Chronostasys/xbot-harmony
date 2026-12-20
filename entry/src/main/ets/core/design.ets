/**
 * design.ets —— **语义设计令牌层**（本仓设计语言的"可执行宪法"）。
 *
 * 目的：把「尺度 / 层级 / 材质 / 排版 / 动效 / 交互反馈」收敛成**纯函数与常量表**，
 * 供 UI 侧消费 ⇒ 消灭组件里散落的字面量（圆角 17、字号 10/13、透明度 0.45、发光半径 12…）。
 *
 * 为什么单独成文件（三层来源，别混）：
 *   ① 原始刻度  `core/tokens.ets`  —— R_ / SP_ / FS_ / D_ 系列（数值阶梯，无语义）
 *   ② 语义令牌  **本文件**          —— "哪一档用在哪个位置" + 可判定的不变量
 *   ③ 落地取值  `core/theme.ets`    —— 色板/效果/派生面（唯一颜色来源，**本文件只读不改**）
 *
 * ⛔ 纪律（违反即回归）：
 *   1. 本文件**只读** `theme/tokens/motion`（+ `bubble.ets` 的 `withAlpha` = 全站唯一 alpha
 *      合成器，用于 goal 等半透明派生色），**不改**任何既有 token（`theme.ets` 有主）。
 *   2. 本文件属 `core/` ⇒ 被 `tools/tests/run.sh` 当**纯 TS** 编译
 *      ⇒ **禁止** import ArkUI/`@ohos.*`（`Curve`/`Color`/`FontWeight` 一律不进）。
 *      字重只存数字（400/500/600），由 UI 层映射成 `FontWeight`。
 *   3. **禁颜色字面量**：本文件不出现 `#RRGGBB`（只引用 `Palette` 角色名 + 派生面）。
 *      自检由 `tools/tests/design.test.ts` 读源码断言（改坏即红）。
 *   4. 语义令牌必须**可判定**：每个不变量都在 `designIssues()` 里，测试逐条钉住 + mutation 自证。
 *
 * ── 与既有底座的关系（复用，不另起一套）───────────────────────────────────────
 *   · 动效时长/曲线：引用 `core/motion.ets`（`MOTION_*`）——**不新造时长**。
 *   · 在飞心跳：主呼吸 = `MOTION_BREATH_MS`（真源 = `core/orb.ORB_BREATH_MS` = 8×D_SLOW）；本文件只声明**归属**（唯一 owner = 光球）。
 *   · 色值：一律经 `paletteOf/effectsOf/surfacesOf` 取，绝不写 hex。
 */

import {
  Palette, paletteOf, effectsOf, surfacesOf, isLightPalette, contrastRatio, ALL_THEMES,
  HAIRLINE_TARGET_RATIO,
} from './theme';
import {
  R_SM, R_MD, R_LG, R_XL, R_2XL,
  SP_1, SP_2, SP_3, SP_4, SP_5, SP_6, SP_8,
  FS_CAPTION, FS_BODY, FS_TITLE, FS_HERO,
  D_SLOW,
} from './tokens';
import { MOTION_FAST_MS, MOTION_BASE_MS, MOTION_MSG_IN_MS, MOTION_SLOW_MS } from './motion';
// 在飞心跳真源（与 `components/anim.ets:MOTION_BREATH_MS` **同源**；`core/orb.ets` 只 import tokens ⇒ 不成环）。
import { ORB_BREATH_MS } from './orb';
import { withAlpha } from './bubble';

// ════════════════════════════════════════════════════════════════════════════
// 1. 空间 —— 4pt 基础网格（+ 一档 2 的"光学半档"，只用于图标-文字对齐）
// ════════════════════════════════════════════════════════════════════════════
//
// 为什么是 4 的倍数：8pt 网格在触屏上"太粗"（Apple HIG 的排版节奏实际是 4pt 起），
// 而 web 侧（权威）Tailwind 的 1 单位 = 0.25rem = 4px ⇒ 4 是最小可对齐步长。
// `SPACE_HAIR = 2` 是**唯一**的例外：它只用于"图标与紧邻文字之间的视觉对齐"，
// 不构成布局节奏（由 `designIssues()` 断言：除 HAIR 外全是 4 的倍数）。

/** 光学半档（仅图标-文字微调；**不是**布局步长）。 */
export const SPACE_HAIR: number = 2;
export const SPACE_XXS: number = SP_1; // 4  ——块内最小间隙
export const SPACE_XS: number = SP_2;  // 8  ——行间 / 图标-文字
export const SPACE_SM: number = SP_3;  // 12 ——卡片内水平
export const SPACE_MD: number = SP_4;  // 16 ——屏幕边距 / 卡片内垂直
export const SPACE_LG: number = SP_5;  // 20 ——区块之间
export const SPACE_XL: number = SP_6;  // 24 ——大区块 / 抽屉顶
export const SPACE_XXL: number = SP_8; // 32 ——页面级留白

// ── 语义位置 → 空间档（**唯一映射**；组件不许再自己写数字）────────────────────
/** 卡片/面板水平内边距。 */
export const INSET_CARD_X: number = SPACE_SM;
/** 卡片/面板垂直内边距。 */
export const INSET_CARD_Y: number = SPACE_SM;
/** 列内行（设置行/列表行）水平内边距。 */
export const INSET_ROW_X: number = SPACE_SM;
/** 列内行垂直内边距（44 命中区靠行高+padding 共同达成，见 §6）。 */
export const INSET_ROW_Y: number = SPACE_XS;
/**
 * 列内行的**前导标记槽**宽度（会话行的状态点/星标、分组头的折叠箭头都住在这里）。
 *
 * 为什么必须有这个槽（2026-10-12 真机 dump 实证）：此前标记是**条件渲染**（`if (running)`
 * 才画状态点），于是「有标记的行」标题被顶到右侧、而「无标记的行」标题贴左 —— 真机量测
 * 同屏内标题左缘 **80px vs 134px（差 16vp）**，整列读起来是"参差不齐"的（Apple 列表的
 * 行文字**恒在同一条竖轴上**）。
 * ⇒ 槽**恒定占位**、内容可空 ⇒ 标题左缘与标记有无**无关**。
 *
 * 取值 = `SPACE_XL`(24)：槽内最坏情形（运行中 **且** 已标星）= 状态点 `SPACE_XS`(8) +
 * 光学半档 `SPACE_HAIR`(2) + 星标 `type.subhead`.size（`FS_BODY`-1 = **13**）= **23** ≤ 24 ✔。
 * ⛔ 改小槽宽前先重算这条（槽内会被挤压 ⇒ 标记溢出、标题又位移）。
 */
export const MARKER_GUTTER: number = SPACE_XL; // 24
/** 小徽标/chip 水平内边距。 */
export const INSET_CHIP_X: number = SPACE_XXS;
/** 小徽标/chip 垂直内边距（光学半档之上，实际取 2 ⇒ 视觉紧凑）。 */
export const INSET_CHIP_Y: number = SPACE_HAIR;
/** 屏幕左右安全边距（列表容器）。 */
export const GUTTER_SCREEN: number = SPACE_MD;
/**
 * 居中浮层面板（sheet）的**标准宽度** = 屏宽的 92%。
 *
 * 为什么钉成令牌（2026-10-12 真机审计）：9 个居中浮层曾**两套口径**（5 个 `'92%'` + 4 个 `'94%'`）
 * ⇒ 用户并排看不同面板，左右留白差 13px（3% vs 4%）=「不是一个家族」。文档口径本就唯一
 * （`docs/UI-AUDIT-CHECKLIST.md:41`「卡片宽度非 92%（居中失效）」；`docs/WEB-ALIGNMENT.md:3558`
 * 把 "92% vs 94%" 漂移直接列为缺陷类）。
 * 取值锚点：屏宽 4%/边 ≈ **`GUTTER_SCREEN`(16vp)**（本机 1320px ⇒ 52.8px/边 = 15.6vp）——
 * 与列表容器的屏幕安全边距**同值** ⇒ 浮层左缘与正文左缘落在同一条竖轴上（内建网格，非巧合）。
 * ⛔ 主题无关（几何不随深/浅色变）；抽屉 `DrawerSheet` 是**侧栏**不是居中卡 ⇒ 用 88% 另值。
 */
export const SHEET_WIDTH: string = '92%';
/** 气泡内水平内边距。 */
export const INSET_BUBBLE_X: number = SPACE_SM + SPACE_HAIR; // 14（对齐 web px-3.5）
/** 气泡内垂直内边距。 */
export const INSET_BUBBLE_Y: number = SPACE_XS;
/** 迭代块内（思考/正文/工具之间）间隙。 */
export const GAP_BLOCK: number = SPACE_XXS;
/** 消息条带（每条消息行）垂直呼吸。 */
export const GAP_ROW_Y: number = SPACE_SM / 2; // 6（对齐 web py-1.5）
/** 段落/块级节奏（Markdown 根块间距）。 */
export const GAP_PARAGRAPH: number = SPACE_XS;
/** 章节之间（大块）。 */
export const GAP_SECTION: number = SPACE_SM;

/** 空间语义表（供测试遍历；name 唯一）。 */
export class SpaceRole {
  name: string;
  vp: number;
  constructor(name: string, vp: number) {
    this.name = name;
    this.vp = vp;
  }
}

/** 全部语义空间档（严格递增，除光学半档外均为 4 的倍数）。 */
export function spaceRoles(): SpaceRole[] {
  return [
    new SpaceRole('space.hair', SPACE_HAIR),
    new SpaceRole('space.xxs', SPACE_XXS),
    new SpaceRole('space.xs', SPACE_XS),
    new SpaceRole('space.sm', SPACE_SM),
    new SpaceRole('space.md', SPACE_MD),
    new SpaceRole('space.lg', SPACE_LG),
    new SpaceRole('space.xl', SPACE_XL),
    new SpaceRole('space.xxl', SPACE_XXL),
  ];
}

// ════════════════════════════════════════════════════════════════════════════
// 2. 形状 —— 圆角/描边按**语义位置**分档（不是按数值大小）
// ════════════════════════════════════════════════════════════════════════════

/** chip/徽标圆角（小面）。 */
export const RADIUS_CHIP: number = R_MD;      // 6
/** 工具 pill / 小按钮 / 思考行圆角。 */
export const RADIUS_PILL: number = R_LG;      // 8
/** 输入框 / 卡片 / 浮层 / 目标条圆角。 */
export const RADIUS_CARD: number = R_XL;      // 12
/** 底部抽屉（Sheet）/ 大容器圆角。 */
export const RADIUS_SHEET: number = R_2XL;    // 16
/** 用户气泡四角。 */
export const RADIUS_BUBBLE: number = R_2XL;   // 16
/** 用户气泡"尾巴"角（右下角收小）。 */
export const RADIUS_BUBBLE_TAIL: number = R_SM; // 4
/** 结构性发丝宽度（hairline）。 */
export const STROKE_HAIRLINE: number = 1;
/** 内容左侧竖栏宽度（引用块 / 思考展开体 / 引用条的"栅栏"）。 */
export const STROKE_RAIL: number = 2;

/** 形状语义表。 */
export class RadiusRole {
  name: string;
  vp: number;
  constructor(name: string, vp: number) {
    this.name = name;
    this.vp = vp;
  }
}

export function radiusRoles(): RadiusRole[] {
  return [
    new RadiusRole('radius.chip', RADIUS_CHIP),
    new RadiusRole('radius.pill', RADIUS_PILL),
    new RadiusRole('radius.card', RADIUS_CARD),
    new RadiusRole('radius.sheet', RADIUS_SHEET),
  ];
}

// ════════════════════════════════════════════════════════════════════════════
// 3. 层级语言 —— 排版阶梯（**不用装饰**建立层次：字号 / 字重 / 行高 / 色阶）
// ════════════════════════════════════════════════════════════════════════════
//
// 设计原则（为什么这样才"像苹果"）：
//   · 层次的**第一把手**是**字重与字号**，不是颜色、更不是边框/阴影。
//     Apple 的层级几乎全靠 SF 的 weight + size + 灰阶（label / secondaryLabel / tertiaryLabel）。
//   · 行高必须**显式**（ArkUI 默认行高偏紧、不可控）。正文行高 ≥1.5 才"呼吸"。
//   · 字阶**严格递减且无重复**（`designIssues()` 断言）——重复档 = 层级塌陷。

/** 字重档（纯数字；UI 层映射 `FontWeight`）。 */
export const WEIGHT_REGULAR: number = 400;
export const WEIGHT_MEDIUM: number = 500;
export const WEIGHT_SEMIBOLD: number = 600;

/** 一个排版角色：字号（fp）+ 字重 + 行高（倍数）+ 字距 + 语义文字色角色。 */
export class TypeRole {
  name: string;
  size: number;
  weight: number;
  /** 行高**倍数**（UI 层 `size * lineHeight` 取 vp；比绝对值更耐改）。 */
  lineHeight: number;
  /** 字距（vp，负值收紧；大字号需收紧，小字号需放开）。 */
  tracking: number;
  /** 文字**语义色角色**（`Palette` 字段名，如 `textPrimary`）。 */
  colorRole: string;
  constructor(name: string, size: number, weight: number, lineHeight: number,
    tracking: number, colorRole: string) {
    this.name = name;
    this.size = size;
    this.weight = weight;
    this.lineHeight = lineHeight;
    this.tracking = tracking;
    this.colorRole = colorRole;
  }
}

/**
 * 全局排版阶梯（**严格递减、无重复**）。
 * 依据：web 正文字号 `text-sm`=14 / 消息正文原生 15（`core/tokens.ets` 注释）；
 *      Apple 正文 17、但在 1320×2848 的密度 3.0 屏上 15 更接近"手机正文"观感。
 */
export function typeRoles(): TypeRole[] {
  return [
    // 品牌/空态主标题（登录页 "xbot"、空态）
    new TypeRole('type.display', 28, WEIGHT_SEMIBOLD, 1.20, -0.4, 'textPrimary'),
    // 页面/卡片标题
    new TypeRole('type.title', FS_HERO, WEIGHT_SEMIBOLD, 1.25, -0.2, 'textPrimary'),
    // 小节标题（Sheet 头、分组标题）
    new TypeRole('type.headline', 17, WEIGHT_SEMIBOLD, 1.30, 0, 'textPrimary'),
    // 正文（消息正文）—— 层级的主角
    new TypeRole('type.body', 15, WEIGHT_REGULAR, 1.55, 0, 'textPrimary'),
    // 次要正文（设置说明、助手行辅助文）
    new TypeRole('type.callout', FS_BODY, WEIGHT_REGULAR, 1.50, 0, 'textSecondary'),
    // 标签/名称（工具名、设置行标题）
    new TypeRole('type.subhead', FS_BODY - 1, WEIGHT_MEDIUM, 1.40, 0, 'textPrimary'),
    // 元信息（思考行、时间戳、状态文本）
    new TypeRole('type.caption', FS_CAPTION, WEIGHT_REGULAR, 1.35, 0.1, 'textSecondary'),
    // 微型（chip / 徽标 / 角标）——**替代散落的 10 / 11 字面量**
    new TypeRole('type.micro', 10, WEIGHT_MEDIUM, 1.20, 0.2, 'textSecondary'),
  ];
}

/** 取排版角色（未知 ⇒ 回落 `type.body`，永不返回 undefined）。 */
export function typeOf(name: string): TypeRole {
  const all: TypeRole[] = typeRoles();
  for (let i = 0; i < all.length; i++) {
    if (all[i].name === name) { return all[i]; }
  }
  return all[3]; // type.body
}

// ── Markdown 面排版尺度组（输入 #4 要求：消灭 15/20/18/16/13/11 等凹口值）────────
/** Markdown 正文行高（web `leading-relaxed`=1.625；取 1.55 与全局 body 同源）。 */
export const MD_BODY_LEADING: number = 1.55;
/** 标题行高（web `line-height:1.3`）。 */
export const MD_HEADING_LEADING: number = 1.28;
/** 代码块行高（等宽字需更紧，但仍要可读）。 */
export const MD_CODE_LEADING: number = 1.50;
/** Markdown 块级节奏（根 `Column.space`；旧值 6 是凹口 ⇒ 归到 8 网格）。 */
export const MD_BLOCK_GAP: number = SPACE_XS;
/** 标题上/下外边距。 */
export const MD_HEADING_GAP_TOP: number = SPACE_MD;
export const MD_HEADING_GAP_BOTTOM: number = SPACE_XS;
/** 列表缩进步长（web `padding-left:1.5em`）。 */
export const MD_LIST_INDENT: number = SPACE_MD;
/** 列表项之间。 */
export const MD_LIST_ITEM_GAP: number = SPACE_XXS;
/** 分隔线上下留白（web `1em`）。 */
export const MD_SECTION_GAP: number = SPACE_SM;
/** 引用块左栅栏宽度。 */
export const MD_QUOTE_RAIL: number = STROKE_RAIL;
/** 引用块内边距。 */
export const MD_QUOTE_PAD: number = SPACE_SM;
/** 表格单元格内边距。 */
export const MD_TABLE_CELL_X: number = SPACE_XS;
export const MD_TABLE_CELL_Y: number = SPACE_XXS;

/** Markdown 标题阶梯（h1..h4；**非递增**，h4 == 正文 = web `1em` 的原义）。 */
export class MdHeading {
  level: number;
  size: number;
  constructor(level: number, size: number) {
    this.level = level;
    this.size = size;
  }
}

export function mdHeadings(): MdHeading[] {
  return [
    new MdHeading(1, 24),
    new MdHeading(2, 20),
    new MdHeading(3, 17),
    new MdHeading(4, 15), // == type.body（web `1em`）
  ];
}

/** Markdown 代码/行内码字号（web 代码 `13px`；行内码 `0.85em` ⇒ 15×0.85≈13）。 */
export const MD_CODE_SIZE: number = 13;
export const MD_INLINE_CODE_SIZE: number = 13;
export const MD_TABLE_SIZE: number = 13;

// ════════════════════════════════════════════════════════════════════════════
// 4. 材质 —— **分层表面**（这是"底里有底必然撞色"的结构性修复）
// ════════════════════════════════════════════════════════════════════════════
//
// 根因（输入 PILL §A1）：pill 底 / chip 底 / 浮层底**共用** surfaceAlt/surfaceHi/sunken
// ⇒ 任何"底里有底"都会撞色（已发生真 bug：chip 与选中 pill 同色 ⇒ chip 消失）。
//
// 修法：把"面"按**深度层级**编号，每个语义面**绑定到一个层级**（而非某个具体 token）：
//   · 深色系：层级越高越**亮**（L0 画布最暗 → L3 选中面最亮）—— 靠"填充亮度"分层。
//   · 浅色系：白面**无法再变亮** ⇒ 高层级用 `hairline + 柔影` 表达"浮起"，
//     而"往里嵌"（沉入）用**更深的填充**表达。所以颜色方向随明暗自适应（由 `isLightPalette` 决定语义）。
//
// 关键决定（**chip 恒为"内嵌凹槽"**）：chip 不是"另一种 pill"，它是 pill **内部**的一个下沉面
// ⇒ `chip = sunken`（恒定），与 pill 的填充**结构上不可能同色**（无论 pill 是否选中）。
// 这比"选中时把 chip 与 pill 的色对调"（补丁）更稳：选中只改 pill 自己的一层。

/** 面层级（0=最底画布 … 4=内嵌凹槽；数值仅表"深度序"，不表颜色方向）。 */
export const RUNG_CANVAS: number = 0;
export const RUNG_CARD: number = 1;
export const RUNG_RAISED: number = 2;
export const RUNG_ACTIVE: number = 3;
export const RUNG_SUNKEN: number = 4;

/** 一个语义面：绑定到某个**层级** + 描述"边界策略"。 */
export class SurfaceRole {
  name: string;
  rung: number;
  /** 该面是否需要**结构性发丝**（`Surfaces.hairline`）来立边界。 */
  hairline: boolean;
  constructor(name: string, rung: number, hairline: boolean) {
    this.name = name;
    this.rung = rung;
    this.hairline = hairline;
  }
}

/**
 * 语义面表（**唯一映射**）。组件只允许说"给我 `surface.chip` 的填充"，
 * 不允许自己挑 `surfaceHi`。
 */
export function surfaceRoles(): SurfaceRole[] {
  return [
    new SurfaceRole('surface.canvas', RUNG_CANVAS, false),
    new SurfaceRole('surface.card', RUNG_CARD, true),           // 卡片：浅色系靠发丝立边
    new SurfaceRole('surface.overlay', RUNG_CARD, true),        // 浮层/Sheet 面板（+ elev3 阴影）
    // **中性**"抬起但非行/非 pill"的面（2026-10-11，tokens-ux spec）：
    // 用于 `core/todo/Progress` 的**轨道底**与"**就地编辑框底**"—— 它们需要 RUNG_RAISED 的**抬升级**
    // 但既不是行（`overlayRow`）也不是 pill（`surface.pill`）⇒ 借用任一都是**错语义**，硬替又会改色。
    // ⛔ 取值 = `p.surfaceAlt`（与现状调用点**逐字节等价**，深色渲染不变）。
    new SurfaceRole('surface.raised', RUNG_RAISED, false),
    new SurfaceRole('surface.overlayRow', RUNG_RAISED, false),
    // **中性**"激活/选中"面（2026-10-11，tokens-ux spec）：自由面里 `pal().surfaceHi` 此前**无恒等 role**
    // （`RUNG_ACTIVE` 只有两个**有语义**的角色：`overlayRowHover`=浮层行悬停 / `pillSelected`=选中的 pill）
    // ⇒ 直取 `pal().surfaceHi` 的调用点无法收敛到唯一口径。本 role 提供**语义中性**的恒等入口。
    // ⛔ 取值 = `p.surfaceHi`（走 `RUNG_ACTIVE` ⇒ 与现状调用点**逐字节等价**，深色渲染不变）。
    //
    // ⚠️ **2026-10-11 复核（裁决：保留，登记为「预留 / 暂无消费」）**——
    //   背景：其**唯一**消费者 `SettingsLlm.ets` 的"就地编辑框底"在 `8fbe8d2` 换底为
    //   `surface.raised`（RUNG_RAISED，porcelain 下 `textSecondary` 4.696 ✓）⇒ 本 role 当前
    //   **0 个 `.ets` 消费者**。判定依据（三条，全部可复核）：
    //     ① **语义不重复**：本 role = RUNG_ACTIVE（`p.surfaceHi`）；`surface.raised` = RUNG_RAISED
    //        （`p.surfaceAlt`）—— **不同层级**（`surface_active.test.ts` ★③ 已钉二者不等）。
    //     ② **它是 RUNG_ACTIVE 的"中性恒等入口"**：同层的另两个名字（`pillSelected` /
    //        `overlayRowHover`）**语义狭窄**（"选中的 pill" / "浮层行悬停"）；未来任何"激活/选中"面
    //        直取 `pal().surfaceHi` 的调用点，收敛到本 role 才不丢语义 ⇒ 属**有意预留**。
    //     ③ **删除跨域**：删它会让**他域**判据变红 —— `tools/tests/design.test.ts:145`（面表计数 12）
    //        + `tools/tests/surface_active.test.ts`（本 role 的专属判据）⇒ 非本线可单方面决定。
    //   ⛔ 与 `Palette.foreground3`（⚠️-5）同类：**预留角色**，已登记，**不静默删**。
    //   ⛔ 若哪天真要收敛掉：须**同批**改 `design.test.ts` 的计数 + 退役 `surface_active.test.ts`，
    //      并给出"RUNG_ACTIVE 不需要中性入口"的论证（现有 `pillSelected`/`overlayRowHover` 覆盖不了）。
    new SurfaceRole('surface.active', RUNG_ACTIVE, false),
    new SurfaceRole('surface.overlayRowHover', RUNG_ACTIVE, false),
    new SurfaceRole('surface.pill', RUNG_RAISED, false),        // 工具 pill（普通）
    new SurfaceRole('surface.pillSelected', RUNG_ACTIVE, false),// 工具 pill（浮层打开的那一枚）
    new SurfaceRole('surface.chip', RUNG_SUNKEN, false),        // chip = **内嵌凹槽**（恒 ≠ pill）
    new SurfaceRole('surface.well', RUNG_SUNKEN, false),        // 代码块/终端/diff 行底
    new SurfaceRole('surface.input', RUNG_CARD, true),          // 输入框（聚焦时才描边）
  ];
}

/**
 * 语义面 → **填充色**（纯函数；换主题即换）。
 * 层级 → 色板角色的映射（**唯一**，组件不得自行挑角色）：
 *   canvas→appBg · card→surface · raised→surfaceAlt · active→surfaceHi · sunken→Surfaces.sunken
 */
export function surfaceFillOf(p: Palette, role: string): string {
  const s = surfaceRoles();
  let rung: number = RUNG_CARD;
  for (let i = 0; i < s.length; i++) {
    if (s[i].name === role) { rung = s[i].rung; }
  }
  return fillOfRung(p, rung);
}

/**
 * **同 rung 的别名家族**：与 `name` 落在**同一层级**的全部面角色（含它自己）。
 *
 * 为什么要这个出口（2026-10-11，结构性教训，来自 `contrast-landing` 的复核）：
 * 「按**面名**搜落点」的排查**必须能展开别名**，否则**永远漏** —— 别名 = 同一 rung ⇒ **同一底色**，
 * 但名字不同（`surfaceHi` / `surface.active` / `surface.pillSelected` / `surface.overlayRowHover`
 * 都是 `RUNG_ACTIVE`）。实例：只按字面量 `'surfaceHi'` 搜 ⇒ 漏掉坐在
 * `'surface.overlayRowHover'` 底上的文字落点（`pages/Index.ets:6626`·`:6673`、
 * `components/AskUserSheet.ets:199`）。
 * ⇒ **判据/排查一律从本函数派生**（它从 `surfaceRoles()` 表算），⛔ 别再硬编面名字面量。
 */
export function surfaceAliasesOf(name: string): string[] {
  const s = surfaceRoles();
  let target: number = -1;
  for (let i = 0; i < s.length; i++) { if (s[i].name === name) { target = s[i].rung; } }
  const out: string[] = [];
  if (target < 0) { return out; }
  for (let i = 0; i < s.length; i++) { if (s[i].rung === target) { out.push(s[i].name); } }
  return out;
}

/** 层级 → 填充色（与 `surfaceFillOf` 同源，供只拿到 rung 的调用点用）。 */
export function fillOfRung(p: Palette, rung: number): string {
  if (rung === RUNG_CANVAS) { return p.appBg; }
  if (rung === RUNG_CARD) { return p.surface; }
  if (rung === RUNG_RAISED) { return p.surfaceAlt; }
  if (rung === RUNG_ACTIVE) { return p.surfaceHi; }
  return surfacesOf(p).sunken;
}

/** 语义面是否需要发丝边界（浅色系"浮起"的承载）。 */
export function surfaceHairlineOf(role: string): boolean {
  const s = surfaceRoles();
  for (let i = 0; i < s.length; i++) {
    if (s[i].name === role) { return s[i].hairline; }
  }
  return false;
}

/** 结构性发丝色（唯一出口；组件不得直接 `pal().border` 当结构边界）。 */
export function hairlineOf(p: Palette): string {
  return surfacesOf(p).hairline;
}

/** 顶部 1px 镜面高光边（深色 = 白@12% `#1FFFFFFF`；浅色 = 结构性发丝 `hairline`）。 */
export function specularRimOf(p: Palette): string {
  return surfacesOf(p).specularRim;
}

/** 内嵌凹槽色（代码块 / chip / 终端 / diff 行底）。 */
export function wellOf(p: Palette): string {
  return surfacesOf(p).sunken;
}

/** 玻璃面基色（唯一出口；浮层材质）。 */
export function glassFillOf(p: Palette): string {
  return effectsOf(p).glassBg;
}

/** 该色板是不是"浅色系"（**按 appBg 亮度**，不按主题名）—— 语义方向的总开关。 */
export function isLightSurface(p: Palette): boolean {
  return isLightPalette(p);
}

// ── 4.1 纯白主题的**最小可辨层级差**（浅色最容易糊的量化防线）───────────────
//
// 问题（工具状态线实测）：porcelain 里 `surface.pill` 与 `surface.chip`
// 只差 **2 级灰度**（对比度 1.037）—— "底里有底"在白底上几乎读不出层次。
// 判据：任一可嵌套面之间的对比度必须 ≥ `MIN_LEVEL_DELTA`；低于 `HAIRLINE_ASSIST_BELOW`
// 时该面**必须补一条结构性发丝**（`hairlineOf`）来立边界。
/** 可嵌套面之间的**最小可辨对比度**（实测：dark 1.073 / light 1.030 / porcelain 1.037）。 */
export const MIN_LEVEL_DELTA: number = 1.025;
/** 低于它就"必须补发丝"（porcelain 1.037 ⇒ 落在补发丝区）。 */
export const HAIRLINE_ASSIST_BELOW: number = 1.05;

/** 某对"可嵌套面"是否层次不足（返回 '' = 足够，否则返回成因）。 */
export function levelDeltaIssue(p: Palette, a: string, b: string): string {
  const r: number = contrastRatio(surfaceFillOf(p, a), surfaceFillOf(p, b));
  if (r < MIN_LEVEL_DELTA) { return `${a} vs ${b} = ${r.toFixed(4)} < ${MIN_LEVEL_DELTA}`; }
  return '';
}

/** 该主题下 chip 是否需要**补发丝**（层次差 < HAIRLINE_ASSIST_BELOW）。 */
export function chipNeedsHairline(p: Palette): boolean {
  return contrastRatio(surfaceFillOf(p, 'surface.pill'),
    surfaceFillOf(p, 'surface.chip')) < HAIRLINE_ASSIST_BELOW;
}

// ── 4.2 组件专属语义面（**别名**，指向 §3 的规范层级 ⇒ 单一来源不破）──────────
//
// 目的：让组件说"给我 surface.goal 的填充"，而不是自己挑 surface/surfaceAlt。
// 每个别名**必须**指向 `surfaceRoles()` 里的一个规范面（测试断言）。
/** 思考行展开体（无填充，靠左栅栏 + 发丝）。 */
export const SURFACE_THINKING: string = 'surface.canvas';
/** 待办拉条（一行 + 可展开清单；无整块填充，靠上下发丝）。 */
export const SURFACE_TODO: string = 'surface.canvas';
/** 待办行的"进行中"底纹（内嵌凹槽）。 */
export const SURFACE_TODO_ACTIVE: string = 'surface.chip';
/** 目标横幅（辅助条，浮在输入框上方）。 */
export const SURFACE_GOAL: string = 'surface.card';
/** 目标徽标底。 */
export const SURFACE_GOAL_BADGE: string = 'surface.chip';
/** 编辑器/composer 输入面。 */
export const SURFACE_COMPOSER: string = 'surface.input';

// ── 4.2b 规范面的**常量名**（`surfaceFillOf` 的 role 字面量本就合法；补常量让组件能"引用常量"
//          而非"硬写字符串"—— `tools/lint/color-roles.sh` 明示"写常量是推荐姿势"）──────────
/** 工具 pill（普通）面。 */
export const SURFACE_PILL: string = 'surface.pill';
/** chip = 内嵌凹槽面（恒 ≠ pill）。 */
export const SURFACE_CHIP: string = 'surface.chip';
/** 卡片面。 */
export const SURFACE_CARD: string = 'surface.card';

// ── 4.3 组件专属排版档（**别名**，指向 §1 的排版阶梯）──────────────────────
/** 思考行 / 元信息。 */
export const TYPE_THINKING: string = 'type.caption';
/** 待办条文本 / 目标条文本（辅助条 ≤ 正文）。 */
export const TYPE_TODO: string = 'type.caption';
export const TYPE_GOAL: string = 'type.caption';
/** 工具名 / 设置行标题。 */
export const TYPE_PILL_NAME: string = 'type.subhead';
/** chip / 徽标。 */
export const TYPE_CHIP: string = 'type.micro';

// ── 4.4 阴影 / 层级（语义出口；⛔ 组件不得直接 effectsOf().elev1/2/3）─────────
/** 阴影语义档（映射到 `Effects` 的 elev1/2/3）。 */
export const ELEV_CARD: string = 'elev1';
export const ELEV_RAISED: string = 'elev2';
export const ELEV_OVERLAY: string = 'elev3';

/** 阴影语义档 → 实际色（唯一出口）。 */
export function elevationColorOf(p: Palette, level: string): string {
  const e = effectsOf(p);
  if (level === ELEV_OVERLAY) {
    // **浮层级**的边界通道（2026-10-11 修，`overlay_boundary_contrast` 量出的深色缺口）：
    //   深色族 `elev3`（纯黑 @42% 黑影）压在近黑画布上，边处净值只有 **1.0122**（= 没有边界）；
    //   而"深色靠**发光**立层次"是本仓既有的品牌语言 ⇒ 深色浮层改走 `glow`（`accent@45%` 彩色发光）。
    //   浅色族：发光已按 E2 关闭（= 透明）⇒ 仍走 `elev3` 柔影（⛔ 不能让浅色浮层失去阴影）。
    return isLightPalette(p) ? e.elev3 : e.glow;
  }
  if (level === ELEV_RAISED) { return e.elev2; }
  return e.elev1;
}

/** 语义面 → 应使用的阴影档（`surface.overlay` ⇒ overlay；卡片 ⇒ card）。 */
export function elevationLevelOf(role: string): string {
  if (role === 'surface.overlay') { return ELEV_OVERLAY; }
  if (role === 'surface.card' || role === 'surface.input') { return ELEV_CARD; }
  return ELEV_RAISED;
}

// ── 4.5 形状/间距的"组件专属档"（把 pill/marker 的字面量收编）────────────────
/** 工具 pill 水平内距（= space.xs）。 */
export const INSET_PILL_X: number = SPACE_XS;
/**
 * 工具 pill 垂直内距 = **5**（**光学档**，非 4 网格）。
 * 为什么不是 8：marker 槽 14 + 2×5 = **24vp** 的胶囊高度是"密而清楚"的关键；
 * 取 8 会让每枚 pill 长到 30vp（+25%），密集工具行会明显变散。
 */
export const INSET_PILL_Y: number = 5;
/**
 * 光学档白名单（**非** 4 网格；只有它们可以不是 4 的倍数）。
 *
 * ⚠️ 2026-10-11 追加 `11 / 15 / 52`（图标尺寸收编专项，**逐站点判类**后**有意不收编**者）：
 *   · `11` —— 微型图标/角标的**光学**字号（并入 `ICON_SM(12)` 会 +1 使密集行变散；保持不动）；
 *   · `15` —— 与相邻 16 档**视差 1** 的图标位（`QueueSheet` 的队列徽标；真机看视觉盒后才定）；
 *   · `52` —— 极少数**大号**图标位（`Index` 的 52）；并入 `ICON_XL(20)` 会**显著改尺寸** ⇒ 不动。
 *   ⇒ 三者都是"**光学/特例**"而非"漏收编"，登记在此**只为门禁可判**（⛔ 本表**只许缩短**）。
 */
export function opticalValues(): number[] {
  return [SPACE_HAIR, INSET_PILL_Y, INSET_GOAL_X, INSET_GOAL_Y, 11, 15, 52];
}
/** 状态标记槽边长（**恒定** ⇒ 所有 pill 图标/名字左对齐的前提）。 */
export const MARKER_SLOT: number = 14;
/** 标记 glyph 字号（勾/叉/减号）。 */
export const MARKER_GLYPH: number = 13;
/** 虚线圆（排队）字号（比实体 glyph 小 1 ⇒ 视觉重量相当）。 */
export const MARKER_GLYPH_DASHED: number = 12;
/** spinner 边长（= glyph 尺寸，占满槽）。 */
export const MARKER_SPINNER: number = 13;
/** pill 外边距（工具行内）。 */
export const GAP_PILL: number = SPACE_XXS - 1; // 3（光学档，密集行）
/** pill 最大宽度（超出即截断出省略号）。 */
export const PILL_MAX_W: number = 168;
/**
 * 工具 pill 的**半宽**（用户 2026-10-28：「工具渲染改一下宽度，一行可以放两个」+ 截图「为什么
 * 第一行只有一个 tool」）。固定半宽 ⇒ 每行**恰两枚**、列对齐；按内容宽 + maxWidth 会参差换行。
 * ⛔ 走令牌而不是就地写 `'47%'`：`panel_surface_consistency` D3 明令"零裸百分比宽"。
 */
export const PILL_HALF_W: string = '48.6%';

// ── 4.6 "在飞"的**静态**表达（⛔ 不含任何动画）──────────────────────────────
//
// 铁律（§5）：同一时刻只有一个"在飞动效" = 光球。工具的"在飞"只允许**静态**维度：
// 状态色 + 系统 spinner（工具身份）+ **表面层级提升** + 柔影。
// 本组只导出"静态"取值，任何 `motion.*` 都不得出现在这里（测试断言 owner 不含工具面）。
/** 在飞 pill 的表面（= **提升一档**到 `surface.pillSelected`）。 */
export const INFLIGHT_PILL_SURFACE: string = 'surface.pillSelected';
/** 在飞柔影半径（vp）。 */
export const INFLIGHT_PILL_GLOW_RADIUS: number = 12;
/** 在飞工具面的 owner（仅用于断言"工具面**不拥有**任何在飞动效"）。 */
export const INFLIGHT_OWNER_PILL: string = 'pill';

/**
 * 在飞光晕/柔影色 —— **唯一的主题分叉点**（**静态**色，非动画）。
 * 深色系：`effectsOf().glow`（accent@45% 的彩色外发光 = "在飞"的高级感来源）；
 * 浅色系：`effectsOf().elev2`（中性柔影）—— 45% 饱和色晕压白卡边上会读成"脏"。
 * 判据按 `isLightPalette`（色板亮度），⛔ 不按主题名。
 *
 * 消费方：工具 pill 的在飞柔影 + **光球（AssistantOrb）的外光晕** —— 二者本是**同一语义**
 *   （`docs/DESIGN-SYSTEM.md §7.2` 的表：深色 `glow` / 浅色 `elev2`）⇒ 收成**一个**出口，
 *   不再由组件各自 `effectsOf` + `isLightPalette` 分叉（orb-ux 申请的 `inflight.halo` 即此；
 *   经 `colorOf(p, INFLIGHT_HALO)` 统一到取色唯一入口）。
 */
export function inflightHaloOf(p: Palette): string {
  return isLightSurface(p) ? effectsOf(p).elev2 : effectsOf(p).glow;
}

/** 在飞 pill 柔影色 —— 与 `inflightHaloOf` **同源**（保留旧名以免断链，语义见其上注释）。 */
export function inflightPillShadowOf(p: Palette): string {
  return inflightHaloOf(p);
}

/** `colorOf` 的 role：在飞光晕（= `inflightHaloOf`，深色 glow / 浅色 elev2）。 */
export const INFLIGHT_HALO: string = 'inflightHalo';

/**
 * 光球**细环描边**色（**唯一出口**）：浅色系 = 结构性发丝 `hairline`（白底上真的看得见）；
 * 深色系 = `effectsOf().glowSoft`（accent @22% 弱发光，既有观感**逐字节不变**）。
 * 消费方：`AssistantOrb` 的 `paint.stroke`（⛔ 消除组件对 `Effects` 的直接读取；
 *   `inflightHaloOf` 只覆盖 glow/elev2、`hairlineOf` 只覆盖 hairline ⇒ 这里是第三档）。
 * ⛔ 未知档不静默：经 `colorOf(p, ORB_RING_STROKE)` 取用时受门禁 ⑥b 守护（字面量必须合法）。
 */
export function orbRingStrokeOf(p: Palette): string {
  return isLightSurface(p) ? hairlineOf(p) : effectsOf(p).glowSoft;
}
/** `colorOf` 的 role：光球细环描边（= `orbRingStrokeOf`，浅 hairline / 深 glowSoft）。 */
export const ORB_RING_STROKE: string = 'orbRingStroke';

// ════════════════════════════════════════════════════════════════════════════
// 4.7 组件专属尺寸档（图标 / 控件 / 面板 / 浮层）—— 收编三线交回的"魔数无 token"
// ════════════════════════════════════════════════════════════════════════════
//
// 来源：`chat-surface-ux` / `settings-ux` 交付时**诚实交回**的清单 —— 组件里的魔数常量没有
// 对应语义 token，而 `core/design.ets` 由 design-lead 独占 ⇒ 它们不能自己加、只好回退到魔数。
// 本组把那些魔数收成**语义档**（唯一数值来源），组件改引用常量即可（不再各写 12/14/28/240…）。

// ── 图标边长阶梯（symbol/glyph 的视觉边长；与字阶解耦）─────────────────────────
/** 小图标（列表行尾操作、紧凑标签）。 */
export const ICON_SM: number = 12;
/** 中图标（目标条/待办状态图标；web `size-3.5` = 14）。 */
export const ICON_MD: number = 14;
/** 大图标（触屏命中区内的操作图标；web `h-4 w-4` = 16）。 */
export const ICON_LG: number = 16;
export const ICON_XL: number = 20;   // 大图标档（原 22 与 20 的图标站点并入 ⇒ 见 tools/tests/icon_size_tokens.test.ts 台账）
/**
 * **面板/sheet 页头动作图标**（关闭 X、刷新…）的视觉边长。
 *
 * 为什么需要它（2026-10-12 实测清点）：9 个 sheet 的"关闭 X"曾**各写各的** —— `X_GLYPH=17`
 * （`AskUserSheet`/`StatusSheet` 两处各定义一份同名魔数）、`ICON_LG=16`、`ICON_MD=14` **三种尺寸并存**，
 * 且颜色也是三族（`pal().textSecondary` / `palOnce().textSecondary` / `colorOf(…,'iconMuted')`）。
 * 同一个"关闭"在不同面板里大小/深浅都不一样 ⇒ 观感像不同产品拼起来的（违反目标③"所有面板一个设计系统"）。
 *
 * 取值 = `ICON_LG`（**已有 token，非新魔数**）：① 它是"触屏命中区内的操作图标"档，页头 X 正是此语义；
 * ② 对齐 web 权威的关闭按钮尺寸（`MessageAnnotations.tsx:347` `size-4` = 16px）；③ 现状 4 个 sheet
 * 已用它（多数派）。**每处必须真实 ≥`HIT_TARGET_MIN` 布局盒**承载 `onClick`（`responseRegion` 负偏移
 * 外扩在真机/SDK21 上无效，见 `AGENTS.md` GOTCHAS）。
 * 判据：`tools/tests/sheet_chrome.test.ts`（形态契约，零扫描判红 + mutation 自证）。
 */
export const SHEET_ACTION_GLYPH: number = ICON_LG;

// ── 控件尺寸（设置行 / 输入 / chip）──────────────────────────────────────────
/** 输入控件高度 = 最小命中区 44（数值与 §6 `HIT_TARGET_MIN` 同源，测试钉同值以免分叉）。 */
export const CONTROL_INPUT_H: number = 44;
/** 数字输入框宽度（给足 5 位数不挤）。 */
export const CONTROL_INPUT_W_NUM: number = 96;
/** 可选 chip（分段/选项）水平内距 = space.sm。 */
export const CONTROL_CHIP_PAD_X: number = SPACE_SM;
/** 可选 chip（分段/选项）垂直内距 = space.xs。 */
export const CONTROL_CHIP_PAD_Y: number = SPACE_XS;
/** 控件行（设置/列表行）最小高度 = 最小命中区 44（与 §6 `HIT_TARGET_MIN` 同源）。 */
export const ROW_MIN_H: number = 44;
/** 行内（标签-说明）间隙 = 光学半档（视觉紧凑）。 */
export const ROW_GAP: number = SPACE_HAIR;
/** 缩进行左缩进 = space.xl（设置页"子项"）。 */
export const ROW_INDENT: number = SPACE_XL;

// ── 面板 / 浮层尺寸────────────────────────────────────────────────────────────
/** 面板收起态行高（web `h-7` = 28）。 */
export const CONTROL_ROW_H: number = 28;
/** 进度条宽度（web `w-12` = 48）。 */
export const PROGRESS_W: number = 48;
/** 进度条高度（web `h-1.5` = 6）。 */
export const PROGRESS_H: number = 6;
/** 可展开清单最大高度（web `max-h-[240px]`）。 */
export const LIST_MAX_H: number = 240;
/** 行内操作菜单宽度（触屏 popup）。 */
export const MENU_W: number = 120;
/** 工具组浮层宽度（web `POPOVER_CLASS` 430px；手机端收窄到 340vp）。 */
export const POPOVER_W: number = 340;
/** "+N" 溢出浮层宽度。 */
export const POPOVER_W_OVERFLOW: number = 320;
/** "更早区域"分隔条行高（web `h-7` = 28；三态恒定以免布局跳变）。 */
export const OVERLAY_ROW_H: number = 28;

// ════════════════════════════════════════════════════════════════════════════
// 4.8 目标辅助条（GoalBanner / TodoPanel 的 goal 视觉）—— 唯一取色/尺度出口
// ════════════════════════════════════════════════════════════════════════════
//
// 为什么收进令牌层：GoalBanner/TodoPanel 各自写了 PAD/ALPHA/TINT 常量，且**就地** `isLightPalette`
// 分叉（"浅色×0.5"这种暗规则散在组件里、不可测）。收成"语义出口函数"后：
//   · 浅/深分叉只在**一处**（`isLightSurface`），组件不再自行判主题；
//   · 每个 alpha 都在此成表、可被测试钉住。

/** 目标条水平内距（web `px-2.5` = 10，光学档；取 12 会把辅助条撑宽）。 */
export const INSET_GOAL_X: number = 10;
/** 目标条垂直内距（web `py-1.5` = 6）。 */
export const INSET_GOAL_Y: number = 6;

/** 进行中目标描边的不透明度（深色系，web `border-accent/30`）。 */
export const GOAL_BORDER_ALPHA_DARK: number = 0.3;
/** 进行中目标描边的不透明度（浅色系：白底需更实才看得见）。 */
export const GOAL_BORDER_ALPHA_LIGHT: number = 0.5;
/** 目标徽标底纹不透明度（web `bg-accent/15`）。 */
export const GOAL_BADGE_TINT: number = 0.15;
/** goal 行底纹不透明度（深色系，web `bg-accent/[0.07]`）。 */
export const GOAL_ROW_TINT_DARK: number = 0.07;
/** goal 行底纹不透明度（浅色系：白底 7% 不可见 ⇒ 14%）。 */
export const GOAL_ROW_TINT_LIGHT: number = 0.14;

/**
 * 目标卡片描边色（**唯一出口**）：已完成走 `success`、进行中走 `accent`；
 * 浅/深分叉在此判（`isLightSurface`，⛔ 不按主题名）——组件不再自己 `withAlpha` 挑 alpha。
 */
export function goalBorderOf(p: Palette, completed: boolean): string {
  const alpha: number = isLightSurface(p) ? GOAL_BORDER_ALPHA_LIGHT : GOAL_BORDER_ALPHA_DARK;
  return withAlpha(completed ? p.success : p.accent, alpha);
}

/** 目标状态徽标底纹色（唯一出口）：已完成 `success` / 进行中 `accent` @15%。 */
export function goalBadgeBgOf(p: Palette, completed: boolean): string {
  return withAlpha(completed ? p.success : p.accent, GOAL_BADGE_TINT);
}

/** goal 行底纹色（唯一出口）：`accent` @浅 14% / 深 7%。 */
export function goalRowTintOf(p: Palette): string {
  const alpha: number = isLightSurface(p) ? GOAL_ROW_TINT_LIGHT : GOAL_ROW_TINT_DARK;
  return withAlpha(p.accent, alpha);
}

// ════════════════════════════════════════════════════════════════════════════
// 4.9 弱化正文 / 全圆 —— 收编 ThinkingLine / MessageRow 的两个魔数
// ════════════════════════════════════════════════════════════════════════════
/**
 * 弱化正文不透明度（**历史**：思考展开体的"弱于正文"层）。
 *
 * ⚠️ 2026-10-14 起**不再是思考展开体的取色方式**：`components/ThinkingLine.ets` 实测
 *    `textMuted × TEXT_DIM` 合成对比度 light **1.90:1** / dark 2.24:1（用户亲报「历史正文几乎不可见」）
 *    ⇒ 刻度改由**层级**表达（展开体 = `core/theme.thinkingBodyColor` ⇒ 达标档 `textSecondary`）。
 *    本值保留（`tools/tests/design_wave_tokens.test.ts` 钉值 + `thinking_body_contrast.test.ts`
 *    用它作"旧写法"对照）；⛔ **不要在未实测对比度的新落点上叠它**（它会把达标档拖到地板以下）。
 */
export const TEXT_DIM: number = 0.75;
/** 全圆角（胶囊/圆头）——足够大即得"胶囊"形状（web `rounded-full`）。 */
export const RADIUS_FULL: number = 999;

// ════════════════════════════════════════════════════════════════════════════
// 4.10 危险态（实心底上的文字）—— 收编 `core/dangerconfirm.ets:110` 报备的缺角色
// ════════════════════════════════════════════════════════════════════════════
//
// 报备来源：现有色板**没有**"危险实心底上的文字"角色 —— `pal.onAccent` 在 aurora / nebula 是
// **深色**（其 accent 是亮青/亮紫），压在深红 `dangerBg` 上读不出。本层补上该角色
// （唯一口径），此后 `core/design.ets` 是唯一判据，组件/状态机（`dangerconfirm`）不再各挑一份。
/** 危险实心底（`Palette.dangerBg`）—— `state.danger.bg`。 */
export const COLOR_DANGER_BG: string = 'dangerBg';
/** 警告实心底（`Palette.warnBg`）—— `state.warn.bg`。 */
export const COLOR_WARN_BG: string = 'warnBg';
/** 危险实心底上的文字 —— `state.danger.fg`。 */
export const COLOR_DANGER_ON_FILL: string = 'dangerOnFill';
/** 警告实心底上的文字 —— `state.warn.fg`。 */
export const COLOR_WARN_ON_FILL: string = 'warnOnFill';

/**
 * 实心底上的文字色（唯一口径）：优先 `onAccent`，不足 `AA_NON_TEXT` 则退 `textPrimary`。
 * （`textPrimary` 在全部 5 主题上都与 dangerBg/warnBg 达标，由单测按主题复核。）
 */
export function onFillFgOf(p: Palette, fill: string): string {
  if (contrastRatio(p.onAccent, fill) >= AA_NON_TEXT) { return p.onAccent; }
  return p.textPrimary;
}

// ════════════════════════════════════════════════════════════════════════════
// 5. 动效 —— 时长/曲线全部引用既有底座；**只声明归属**（谁是"在飞"）
// ════════════════════════════════════════════════════════════════════════════
//
// ⛔ 铁律：同一时刻**只允许一个"在飞动效" = 光球**（`docs/DESIGN-SYSTEM.md §8`）。
// 本层把它变成**可判定**的：每个动效角色声明 `inFlight` 与 `owner`；
// `designIssues()` 断言"在飞角色的 owner **只有一个**" ⇒ 任何第二套在飞节拍都会红。

/** 唯一被允许的"在飞"owner（光球）。 */
export const INFLIGHT_OWNER_ORB: string = 'orb';

/** 曲线标识（UI 层映射成 `components/anim.ets` 的工厂）。 */
export const CURVE_SPRING: string = 'spring';
export const CURVE_EASE_OUT: string = 'easeOut';

/** 一个动效角色：时长（ms）+ 曲线 + 是否属于"在飞组" + owner。 */
export class MotionRole {
  name: string;
  ms: number;
  curve: string;
  inFlight: boolean;
  owner: string;
  constructor(name: string, ms: number, curve: string, inFlight: boolean, owner: string) {
    this.name = name;
    this.ms = ms;
    this.curve = curve;
    this.inFlight = inFlight;
    this.owner = owner;
  }
}

/**
 * 允许的时长集合（ms）—— **必须**是既有底座的取值或其整数分数/倍数。
 * 依据：`core/motion.ets`（180/200/220/320）+ 主呼吸刻度 2560 及其分数（640 = 1/4）。
 */
export function allowedDurations(): number[] {
  return [MOTION_FAST_MS, MOTION_MSG_IN_MS, MOTION_BASE_MS, MOTION_SLOW_MS, 640, 1280, 2560];
}

/** 主呼吸刻度（ms）= `core/orb.ORB_BREATH_MS`（= `D_SLOW × 8`）—— 与 `components/anim.ets:MOTION_BREATH_MS`
 *  **同源**（同一底座表达式，非"巧合同值"；2026-10-11 收敛，原先此处独立写 `MOTION_SLOW_MS × 8`）。 */
export const MOTION_BREATH_MS: number = ORB_BREATH_MS;
/** 细节拍 = `D_SLOW × 2`（= 640）—— 与 `components/anim.ets:MOTION_BEAT_MS` **同源**（同一底座表达式）。 */
export const MOTION_BEAT_MS: number = D_SLOW * 2;

/**
 * 动效角色表。
 * ⚠️ 一次性过渡（press/enter/transition/stateChange）**不属于**在飞组；
 *    只有 `motion.breath`（光球呼吸）与 `motion.beat`（打字机光标）属于在飞组，
 *    且两者 owner 都必须是 `orb`（光球子系统统一持有节拍）。
 */
export function motionRoles(): MotionRole[] {
  return [
    new MotionRole('motion.press', MOTION_FAST_MS, CURVE_SPRING, false, ''),
    new MotionRole('motion.enterRow', MOTION_MSG_IN_MS, CURVE_SPRING, false, ''),
    new MotionRole('motion.enterBlock', MOTION_BASE_MS, CURVE_SPRING, false, ''),
    new MotionRole('motion.transition', MOTION_SLOW_MS, CURVE_SPRING, false, ''),
    new MotionRole('motion.stateChange', MOTION_SLOW_MS, CURVE_SPRING, false, ''),
    new MotionRole('motion.breath', MOTION_BREATH_MS, CURVE_SPRING, true, INFLIGHT_OWNER_ORB),
    new MotionRole('motion.beat', MOTION_BEAT_MS, CURVE_SPRING, true, INFLIGHT_OWNER_ORB),
  ];
}

/** 一次性过渡时长（ms）—— UI 层直接用（避免组件写 180/220 字面量）。 */
export const DUR_PRESS: number = MOTION_FAST_MS;
export const DUR_ENTER_ROW: number = MOTION_MSG_IN_MS;
export const DUR_ENTER_BLOCK: number = MOTION_BASE_MS;
export const DUR_TRANSITION: number = MOTION_SLOW_MS;

// ════════════════════════════════════════════════════════════════════════════
// 6. 交互反馈 —— "爽"的判据（命中区 / 即时反馈 / 无抖动）
// ════════════════════════════════════════════════════════════════════════════

/** 按压不透明度（**全站唯一**；历史散落 0.75/0.7/0.6）。 */
export const PRESS_OPACITY: number = 0.6;
/** 按压缩放（仅卡片/大按钮；文本行不缩放以免抖动）。 */
export const PRESS_SCALE: number = 0.97;
/** 最小命中区（vp）—— Apple HIG ≥44pt；图标视觉尺寸可更小，命中区用 `responseRegion` 外扩。 */
export const HIT_TARGET_MIN: number = 44;
/** 长按触发时长（ms）。 */
export const LONG_PRESS_MS: number = 400;
/** 禁用态不透明度。 */
export const DISABLED_OPACITY: number = 0.4;
/** 失败态文案**恒静态**（无动效、无填充、无边框；见 `docs/DESIGN-SYSTEM.md §10`）。 */

// ════════════════════════════════════════════════════════════════════════════
// 7. 对比度门禁（WCAG 2.1）—— 把"可访问性"变成可断言
// ════════════════════════════════════════════════════════════════════════════

/**
 * **normal text（正文/小号文字）** 的 AA 阈值（WCAG 2.1 §1.4.3）。
 *
 * ⚠️ **档位 = 字号档，不是 role 名档**（2026-10-11 校正）：
 *   · normal text（< 18.66px，或非 bold） ⇒ **4.5**
 *   · large text（≥ 18.66px **bold** 或 ≥ 24px） ⇒ 3.0
 *   · 本仓排版阶梯（`: typeRoles()`）里**只有** `type.display`(28) / `type.title`(21 bold) 达 large
 *     ⇒ **没有任何 role 只出现在 large 档** ⇒ 判据只用两档：**有 normal 字号文字落点 ⇒ 本常量**；
 *     **只有非文本/图形落点 ⇒ `AA_NON_TEXT`**。
 */
export const AA_TEXT: number = 4.5;
/**
 * **非文本**（图标 / 描边 / 状态点 / 弧 / 环）阈值（WCAG 2.1 §1.4.11）。
 * ⚠️ 同 §1.4.3 的 large-text 档（= 3.0）**同值**，但语义不同：本常量判"**不是文字**的东西"。
 */
export const AA_NON_TEXT: number = 3.0;
/**
 * "几乎不该被读到"的最弱一档（`textMuted`）阈值 —— 与既有 `theme_contrast.test.ts` 同口径。
 * ⚠️ 这是**有意**低于 §1.4.3 的档（元信息不是"正文"）；⛔ 只许 `textMuted` 用，别外扩。
 *
 * ── **约定：哪些文案走这一档**（2026-10-11，按 **web 权威**取证）────────────────────────
 * **非交互元信息/占位/进度文案 ⇒ `textMuted`**（= web `--text-muted`，`xbot/web/src/index.css:163`），
 * ⛔ **不因主题变档**（色板自己会分身：浅 `#999999` / 深 `#6b6b6b`）。已取证的同族文案：
 *   · **「加载中…」**：web `SharePage.tsx:111`(`text-sm text-text-muted`) ·
 *     `plugins/ssh-runner/index.tsx:1565`/`:1759` · `plugins/git-fancy/index.tsx:248`/`:415` ·
 *     `git-fancy/commit.tsx:60` —— **一律 `text-text-muted`**。
 *   · 占位/时间戳类沿用既有 `textMuted` 口径（`docs/DESIGN-SYSTEM.md §4`）。
 * 判据 = `tools/tests/porcelain_surfacehi_contrast.test.ts §9`（源码扫 `Settings*.ets` 的
 *   「加载中…」→ 必须 `this.pal().textMuted`；唯一已登记偏离 = `SettingsAbout.ets`（用
 *   `secondaryText()`，浅色族变 `textSecondary` ⇒ 与 web 口径不符，待收敛））。
 */
export const AA_MUTED: number = 2.0;

/** 一条对比度要求：前景角色 / 背景角色 / 阈值 / 说明。 */
export class ContrastReq {
  fg: string;
  bg: string;
  min: number;
  note: string;
  constructor(fg: string, bg: string, min: number, note: string) {
    this.fg = fg; this.bg = bg; this.min = min; this.note = note;
  }
}

/**
 * 语义色 → 实际色值（**唯一解析**；支持 `Palette` 字段 + 三个派生面角色）。
 * ⛔ 不在这里写任何 hex。
 */
/**
 * **弱但必须可辨的图标**（**非文本**）—— 唯一出口 `colorOf(p, 'iconMuted')`。
 *
 * 为什么需要它：`textMuted` 的 tier 是 **2.0**（"几乎不该被读到"的**元信息**），porcelain 下
 * 它压纯白仅 **2.54:1** —— ⛔ **达不到 WCAG 2.1 §1.4.11 对"UI 组件与状态"要求的 3:1**。
 * 而 chevron（展开/收起）、关闭 ✕、拖拽把手这类图标是**交互指示**，不是"装饰性元信息"
 * ⇒ 浅色系必须提档到 ≥ `AA_NON_TEXT`（取最近的一档既有令牌 `textSecondary`，不新造色值）。
 * **深色系逐字节不变**（= `textMuted`）：深色下 `textMuted` 压深画布对比度充足，无需动。
 * 判据按 `isLightPalette(p)`（**色板亮度**），⛔ 不按主题名硬判。
 *
 * ⚠️ 只用于**图标**（非文本）。**文字**仍走 `textMuted`（其 2.0 tier 是"元信息"的有意选择，
 *    改文字档位是另一项设计决定 —— 见 `docs/PORCELAIN-AUDIT.md`）。
 */
export function iconMutedOf(p: Palette): string {
  return isLightPalette(p) ? p.textSecondary : p.textMuted;
}

/**
 * **面 → 面**的「**结构性分隔**」唯一出口 —— 与 `hairlineOf` 的"面**内**发丝"成**一档之差的成对**。
 *
 * 为什么需要它（`docs/DESIGN-SYSTEM.md §13`「特制白主题的层次语言」）：深色靠**发光/玻璃**分层，
 * 浅色必须靠**结构**分层。而 `hairline` 的目标只是 **1.3201**（§9.2 的 web 基线，用于**面内**行分隔）；
 * **面的轮廓**（卡片压画布的边界）在纯白上需要**更强**一档 —— 用色板里**既有**的 `borderStrong`
 * （本就是"次要按钮描边"的强边界色），**不新造色值**。
 *
 * | | 浅色系（`isLightPalette`） | 深色系 |
 * |---|---|---|
 * | 取值 | `p.borderStrong`（对白 ≈1.45:1） | `p.border`（**逐字节不变**） |
 *
 * ⛔ 用途边界：**面到面**（卡片/分区的外轮廓）。面**内**的行分隔仍走 `hairlineOf`（⛔ 不混用）。
 * 判据按 `isLightPalette(p)`（色板亮度），⛔ 不按主题名。
 */
/**
 * **内凹面（well/chip）的内描边** —— **仅深色画**（2026-10-11，contrast-ux 数据 + 主 agent 裁决）。
 *
 * 为什么：深色的 well/chip 底（`RUNG_SUNKEN`）对画布只有 **1.0005**（≈同色）⇒ **没有任何边界通道**；
 * 但**浅色不该多一道**（light 填充差 1.0788 / porcelain 1.0456 本就够，加线 = 凭空增噪）。
 * `SurfaceRole.hairline` 是**主题无关 boolean**，表达不了"只深色" ⇒ 用本出口：
 *   · 深色 ⇒ `surfacesOf(p).hairline`（实测 1.2188 ≥ 1.20 ✅）
 *   · 浅色 ⇒ `p.transparent`（**不画线** ⇒ 浅色渲染**逐字节不变**）
 * ⛔ 浅色臂一旦改成非 `transparent`，`dark_boundary_channels_contrast` 的 mutation 会判红。
 */
export function insetHairlineOf(p: Palette): string {
  return isLightPalette(p) ? p.transparent : surfacesOf(p).hairline;
}

export function structuralRuleOf(p: Palette): string {
  return isLightPalette(p) ? p.borderStrong : p.border;
}

export function colorOf(p: Palette, role: string): string {
  if (role === 'sunken') { return surfacesOf(p).sunken; }
  if (role === 'hairline') { return surfacesOf(p).hairline; }
  if (role === 'glassBg') { return effectsOf(p).glassBg; }
  if (role === 'appBg') { return p.appBg; }
  if (role === 'surface') { return p.surface; }
  if (role === 'surfaceAlt') { return p.surfaceAlt; }
  if (role === 'surfaceHi') { return p.surfaceHi; }
  if (role === 'textPrimary') { return p.textPrimary; }
  if (role === 'textSecondary') { return p.textSecondary; }
  if (role === 'textMuted') { return p.textMuted; }
  if (role === 'accent') { return p.accent; }
  if (role === 'accentSoft') { return p.accentSoft; }
  if (role === 'accentText') { return p.accentText; }
  if (role === 'accentDeep') { return p.accentDeep; }
  if (role === 'onAccent') { return p.onAccent; }
  if (role === 'dangerText') { return p.dangerText; }
  if (role === 'successText') { return p.successText; }
  if (role === 'statusError') { return p.statusError; }
  if (role === 'statusRunning') { return p.statusRunning; }
  if (role === 'statusIdle') { return p.statusIdle; }
  if (role === 'statusWaiting') { return p.statusWaiting; }
  if (role === 'border') { return p.border; }
  // ── 波：补齐的角色（在飞光晕 / 危险态实心底及其文字）──────────────────────────
  if (role === 'inflightHalo') { return inflightHaloOf(p); }
  if (role === 'dangerBg') { return p.dangerBg; }
  if (role === 'warnBg') { return p.warnBg; }
  // 警告文字/图标（`Palette.warn`，**逐主题语义色**）—— 不自造色相，直接用真源 `warn` 字段
  // （浅/深两套取值由色板给：如 dark 偏亮、light/porcelain 偏深，均沿用既有主题语义）。
  if (role === 'warn') { return p.warn; }
  // 光球细环描边（浅 hairline / 深 glowSoft）—— 第三档细环出口（见 `orbRingStrokeOf`）。
  if (role === 'orbRingStroke') { return orbRingStrokeOf(p); }
  // 弱但必须可辨的**图标**（浅 = textSecondary ≥3:1 / 深 = textMuted 逐字节）—— 见 `iconMutedOf`。
  if (role === 'iconMuted') { return iconMutedOf(p); }
  // **面→面**的结构性分隔（浅 = borderStrong 更强轮廓 / 深 = border 逐字节）—— 见 `structuralRuleOf`。
  if (role === 'structuralRule') { return structuralRuleOf(p); }
  if (role === 'dangerOnFill') { return onFillFgOf(p, p.dangerBg); }
  if (role === 'warnOnFill') { return onFillFgOf(p, p.warnBg); }
  // ── 目标⑤：补齐 6 个此前**只能 `pal().xxx` 直取**的角色 ─────────────────────────────
  // 语义/取值**逐字不变**（= 同名 `Palette` 字段）。接入的唯一目的：让「唯一取色入口」覆盖它们
  // ⇒ `tools/lint/color-roles.sh`（合法集**从本函数派生**，`sed 's/.*role === .../...'`）对它们
  //   也形成机器护栏（此前这些名字无论怎么拼都不会被 ⑥b 抓住）。
  // ⚠️ `foreground3` 目前 **0 消费点**（预留角色，见 `Palette.foreground3` 字段注释）—— 接入是
  //    **为门禁覆盖**，⛔ **不代表它有落点**（死角色登记见 `theme_contrast.test.ts` 的 `ZERO_USE_ROLES`）。
  // ⛔ `transparent` **刻意不接入**：它是"未知 role"的**兜底返回值**；把兜底值登记成合法 role，会让
  //    「请求了一个渲染为不可见的名字」（拼错 role 的典型症状）不再被 ⑥b 抓住 ⇒ 保留其**哨兵**语义
  //    （真正需要显式透明色的调用方走 `pal().transparent` 直取，属既有惯例）。
  if (role === 'foreground3') { return p.foreground3; }
  if (role === 'accentHover') { return p.accentHover; }
  if (role === 'accentSoftFade') { return p.accentSoftFade; }
  if (role === 'bubbleUser') { return p.bubbleUser; }
  if (role === 'borderStrong') { return p.borderStrong; }
  if (role === 'success') { return p.success; }
  return p.transparent;
}

/**
 * 全部对比度要求（**判据集中、可遍历**）。
 * 这是"白/深两套语义色两两可区分且对比度达标"的机器可判形式。
 */
export function contrastReqs(): ContrastReq[] {
  return [
    // 正文族
    new ContrastReq('textPrimary', 'appBg', AA_TEXT, '正文压画布（消息正文）'),
    new ContrastReq('textPrimary', 'surface', AA_TEXT, '正文压卡片'),
    new ContrastReq('textSecondary', 'surface', AA_TEXT, '次要正文压卡片'),
    new ContrastReq('textMuted', 'surface', AA_MUTED, '最弱一档（元信息）'),
    // 强调/链接/CTA
    new ContrastReq('accentSoft', 'surface', AA_TEXT, '链接/可点文字'),
    new ContrastReq('accentText', 'surface', AA_TEXT, '强调文字（徽标字）'),
    new ContrastReq('onAccent', 'accent', AA_TEXT, '关键 CTA 文字压实心主色'),
    // 语义色（文本态）
    new ContrastReq('dangerText', 'surface', AA_TEXT, '失败文字'),
    new ContrastReq('successText', 'surface', AA_TEXT, '成功文字'),
    // 表面/面层级（保证"底里有底"看得见）
    new ContrastReq('textPrimary', 'surfaceAlt', AA_TEXT, 'pill / 浮层行名称'),
    new ContrastReq('textSecondary', 'sunken', AA_TEXT, 'chip / 凹槽内文字'),
    new ContrastReq('textPrimary', 'surfaceHi', AA_TEXT, '选中 pill 名称'),
    // ── 目标⑤（2026-10-11）：把 `surfaceHi` 也纳入 `textSecondary` / `accent` 的底 ─────────────
    // 背景：`surfaceHi`（= `surface.active` / `surface.pillSelected` / `surface.overlayRowHover`，
    //   RUNG_ACTIVE）此前**只**作为 `textPrimary` 的底进矩阵 ⇒ 选中 pill / 高亮行 / 悬停行上的
    //   **次要文字**与**强调色图形**没有判定（`porcelain-audit` ⚠️-3，实测 `file:line` 见
    //   `tools/tests/porcelain_surfacehi_contrast.test.ts` 的 §3）。
    // 档位按 **role 类别**（= 字号档，见 `AA_TEXT` 注释）：
    //   · `textSecondary` 是**文字** role（10–14 落点）⇒ `AA_TEXT`(4.5)；porcelain 4.337 不达标
    //     ⇒ 按「台账只减不增」登记（修法跨域，交主 agent 另派线；见 `knownContrastLedger`）。
    //   · `accent` 是**非文本/图形** role（弧/环/点/图标）⇒ `AA_NON_TEXT`(3.0)（各主题均达标）。
    //     ⚠️ 它**另有** normal 字号**文字**落点（ANSI 终端 / MessageNav 序号）—— 那是**跨类误用**，
    //     属**落点侧**缺陷，已列"落点修复清单"（⛔ 不靠把该 role 整体抬到 4.5 来兜）。
    new ContrastReq('textSecondary', 'surfaceHi', AA_TEXT, '选中/高亮面上的次要文字（porcelain 4.337，见台账）'),
    new ContrastReq('accent', 'surfaceHi', AA_NON_TEXT, '强调色图形（弧/环/图标）压选中面（非文本）'),
    new ContrastReq('accentSoft', 'surfaceAlt', AA_NON_TEXT, '在飞标记（非文本）压 pill'),
    // 弱交互图标（chevron / 关闭 / 把手）—— **非文本** 3:1（WCAG §1.4.11）
    // 浅色 = textSecondary（≥3:1）/ 深色 = textMuted（逐字节）。见 `iconMutedOf`。
    new ContrastReq('iconMuted', 'appBg', AA_NON_TEXT, '弱交互图标（chevron/关闭/把手）压画布'),
    new ContrastReq('iconMuted', 'surface', AA_NON_TEXT, '弱交互图标压卡片'),
    // ── 目标⑤（2026-10-11）：把 `surfaceHi`（= `RUNG_ACTIVE` 别名族）也纳入 `iconMuted` 的底 ─────
    // 落点 = `pages/Index.ets:6692` 会话行**星标**（`SymbolGlyph`，未收藏支 = `iconMuted`），
    //   其底 = `surface.overlayRowHover`（= `RUNG_ACTIVE` = `surfaceHi`）—— **仅"当前会话"那一行的状态**。
    // 实算：light 6.1468 ✓ / porcelain 4.3374 ✓ / aurora 3.9022 ✓ / nebula 4.1535 ✓ / **dark 2.8164 ✗**。
    // ⇒ dark 缺 0.184，登记进 `knownContrastLedger()`（修法见该函数注释：走**落点侧**）。
    new ContrastReq('iconMuted', 'surfaceHi', AA_NON_TEXT, '弱图标压选中/高亮面（RUNG_ACTIVE；dark 2.816，见台账）'),
    // 警告文字（**文字** role：11–12 落点 ⇒ `AA_TEXT`；与 `theme_contrast` §J 的 porcelain ≥4.5 同口径）
    new ContrastReq('warn', 'surface', AA_TEXT, '警告文字（连接断开/降级提示）'),
    // 危险/警告**实心底上的文字**（`state.danger.fg` / `state.warn.fg`）—— 见 §4.10
    // ⚠️ 是**文字**（不是非文本）⇒ 档位 = `AA_TEXT`（2026-10-11 校正：原误用 `AA_NON_TEXT`）
    new ContrastReq('dangerOnFill', 'dangerBg', AA_TEXT, '危险实心底上的文字'),
    new ContrastReq('warnOnFill', 'warnBg', AA_TEXT, '警告实心底上的文字'),
  ];
}

/**
 * 结构性发丝的**可见度下限**（WCAG 对比度）。
 *
 * ⚠️ 这里**不用** 3.0：发丝是"安静的结构线"，不是"有意义 UI 控件的边界"。
 * 口径逐字取**本仓既有权威**（`docs/DESIGN-SYSTEM.md §9.2`）：
 *   · 浅色族 = `HAIRLINE_TARGET_RATIO`（= web 浅色 `--border` 压 `--bg-primary` 的实测值）；
 *   · 深色族 = 其自身 `border` 已批准的可见度（1.20 起，`hairline ≡ border` 逐字节）。
 */
export const HAIRLINE_MIN_LIGHT: number = HAIRLINE_TARGET_RATIO;
export const HAIRLINE_MIN_DARK: number = 1.20;

/** 该主题的发丝是否达标（返回 '' = 达标，否则返回原因）。 */
export function hairlineIssue(p: Palette): string {
  const r: number = contrastRatio(surfacesOf(p).hairline, p.appBg);
  const min: number = isLightSurface(p) ? HAIRLINE_MIN_LIGHT : HAIRLINE_MIN_DARK;
  if (r < min) { return `hairline/appBg=${r.toFixed(4)} < ${min}`; }
  return '';
}

/** 一条对比度实测结果。 */
export class ContrastResult {
  theme: string;
  fg: string;
  bg: string;
  ratio: number;
  min: number;
  pass: boolean;
  note: string;
  constructor(theme: string, fg: string, bg: string, ratio: number, min: number,
    pass: boolean, note: string) {
    this.theme = theme; this.fg = fg; this.bg = bg; this.ratio = ratio;
    this.min = min; this.pass = pass; this.note = note;
  }
}

/** 对某主题跑一遍全部对比度要求（实测比值）。 */
export function contrastAudit(theme: string): ContrastResult[] {
  const p: Palette = paletteOf(theme);
  const reqs: ContrastReq[] = contrastReqs();
  const out: ContrastResult[] = [];
  for (let i = 0; i < reqs.length; i++) {
    const r: ContrastReq = reqs[i];
    const ratio: number = contrastRatio(colorOf(p, r.fg), colorOf(p, r.bg));
    out.push(new ContrastResult(theme, r.fg, r.bg, ratio, r.min, ratio >= r.min, r.note));
  }
  return out;
}

/**
 * **已知台账**：历史遗留、当前**无生产调用点**或需一次设计决策才可修的达标缺口。
 * 格式 `theme|fg|bg`。⛔ 条目**不许删**（删 = 放宽阈值）；新增"未知缺口"会红。
 *
 * 实测（2026-10-11，本文件 `contrastAudit` 逐主题跑）：
 *   · `dark|onAccent|accent` = **4.346**（纯白压品牌紫，差 0.154）。
 *     出处：`docs/DESIGN-SYSTEM.md §11.3`（唯一杠杆是品牌主色，需用户拍板；主按钮真实底是渐变，
 *     最亮端 `accentSoft` 上白字只有 2.09 ⇒ 压暗 accent 治不了根）。
 *     ⚠️ aurora / nebula 的 `onAccent` 是**深色字**（压亮底），实测 9.937 / 6.951 ⇒ **达标**，
 *     故**不**入台账（列进来就等于白送一个容忍位）。
 *   · **目标⑤（2026-10-11）`surfaceHi` 格**（把 `surfaceHi` 纳入 `textSecondary` 的底后
 *     **新暴露**的**实测缺口**，落点 `file:line` 见
 *     `tools/tests/porcelain_surfacehi_contrast.test.ts` §3）：
 *       - `porcelain|textSecondary|surfaceHi` = **4.337** < 4.5
 *         （落点：`LiveTailView.ets:442+445` 与 `MessageRow.ets:925+928` 的 `OverflowBadge`「+N」、
 *          `SettingsLlm.ets:819+831` 的「取消」—— 均为 `FS_CAPTION`(12) 小号**文字**坐在 `surfaceHi` 面上）
 *     **为什么入台账而非就地修**：porcelain 的达标修法**二选一**——① 压深 `textSecondary`
 *     （牵动**全站**浅色次要文字 ⇒ 跨主题、影响面大）；② 改落点的**面**（`LiveTailView`/
 *     `SettingsLlm`/`MessageRow`/`Index` 组件侧，其中 `MessageRow.ets`/`Index.ets` 本波被其他线持有）
 *     ⇒ **均超出本线域**，按仓内纪律**显式登记 + 交由主 agent 裁决**（⛔ 不静默留缺口、⛔ 不放宽阈值）。
 *     ⚠️ 本行**不许**为了变绿而删 —— 删 = 承认重新引入不可读的选中面小号文字。
 *   · **目标⑤（2026-10-11）`dark|iconMuted|surfaceHi` = 2.816 < 3.0**（图标地板，差 0.184）。
 *     **落点（唯一，实测 `file:line`）**：`pages/Index.ets:6692` —— 会话行**星标**
 *     （`SymbolGlyph`，未收藏支 = `colorOf(p,'iconMuted')`），其底 = `surface.overlayRowHover`
 *     （= `RUNG_ACTIVE` = `surfaceHi`）；**仅在"当前会话"那一行的状态下**成立。
 *     **逐主题实算**（同一 role × 同一面，可比）：light **6.147** / porcelain **4.337** /
 *     aurora **3.902** / nebula **4.154** / **dark 2.816 ✗** ⇒ **只 dark 一主题缺**。
 *     ⚠️ 订正：常被误记为"深色三主题都不够"——那是把 **`dark` 的 `textMuted`（`#63636F`）**
 *     拿去压 aurora/nebula 的 `surfaceHi`（**跨主题错配**）算出的 2.594 / 2.810；
 *     按 `iconMutedOf` 的**正确**取值（各主题自己的 `textMuted`）只有 dark 不达标。
 *     **为什么走落点侧而非改 role（(a) 已被算掉）**：`iconMutedOf` 的分支判据是
 *     `isLightPalette(p)`（**色板亮度**，⛔ 仓规不许按主题名硬判）⇒ 改深色臂会**同时**改掉
 *     aurora/nebula **本已达标**的取值（6.026→ / 3.902→7.346 / 4.154→7.663），
 *     且波及**全部 ≈25 个 `iconMuted` 落点 × 3 个深色主题**（≈75 处渲染变亮）⇒ **代价远大于收益**。
 *     落点侧修法（最小爆炸半径，**1 处 × 1 状态**）：`Index.ets:6676` 的未收藏支改用 `textSecondary`
 *     （各主题 ≥4.33 ⇒ 达标；浅色族 `iconMuted` 本就 = `textSecondary`，故浅色**零变化**）。
 *     ⚠️ 该落点在 `pages/Index.ets`（**本线禁改**）⇒ 由主 agent 另派线落地。
 *     ⚠️ **订正**：本行记录的是「**role × 面**的能力缺口」（`iconMuted`(dark) 在 `surfaceHi` 上只有 2.816），
 *     **不是**某个落点 ⇒ **落点换 fg（如改 `textSecondary`）不会使本行陈旧**；本行**长期保留**作护栏
 *     （将来谁再把 `iconMuted` 放到 dark 的 `RUNG_ACTIVE` 面上，缺 0.184 这件事有账可查）。
 *     只有**改 role（(a)）或改主题色值**才会让它陈旧。
 *   · **已收缩（2026-10-11 同日，档位校正）**：先前的 `porcelain|accent|surfaceHi` / `dark|accent|surfaceHi`
 *     两条已**删除**。理由：`accent` 是**非文本/图形** role（弧/环/点/图标），按 **role 类别**（= 字号档，
 *     见 `AA_TEXT` 注释）该格应取 `AA_NON_TEXT`(3.0) ⇒ porcelain 4.017 / dark 3.839 **均达标**
 *     ⇒ 台账条目**变陈旧**，按「只减不增」纪律收缩。⛔ 这**不是放宽阈值**，是**校正到与 role 类别相符**
 *     （`accent` 唯一的 normal 字号**文字**落点是**跨类误用**，属落点侧缺陷，已列"落点修复清单"）。
 */
export function knownContrastLedger(): string[] {
  return [
    'dark|onAccent|accent',
    'porcelain|textSecondary|surfaceHi',
    'dark|iconMuted|surfaceHi',
  ];
}

// ════════════════════════════════════════════════════════════════════════════
// 7b. 「ANSI 终端语义色」**显式例外**（2026-10-11，主 agent 裁决 2）
// ════════════════════════════════════════════════════════════════════════════

/**
 * 一条「ANSI 终端语义色」例外：某 role 在**终端/代码块输出**里作**文字**色时，**有意**低于 `AA_TEXT`。
 *
 * **为什么是例外而不是收紧**（裁决原文）：这三个 role 的**文字**落点全部在
 * **ANSI 终端输出**（`core/ansi.ets` 的 `ANSI_COLOR_ROLES` 把 16 槽映射到语义 role，色相 =
 * red=错误 / green=成功 / cyan=运行 / blue=品牌）；web 权威侧（`noties_prism4j` 渲染）用的也是
 * **标准 xterm 色板** ⇒ ① 为凑 AA 把终端色压深 = **偏离 web 权威基准**（**parity 优先于局部 AA**）；
 * ② 把它们整体抬到 `AA_TEXT` 会产出**≈22 格"无落点"的虚构台账**，还会迫使**纯图形**的青/紫弧、
 * 进度环满足**正文**阈值 —— 那是**造账**，不是修缺陷。
 * ⇒ 处置 = **登记为例外**（⛔ 不放宽 `AA_TEXT` 本身、⛔ 不把三者接成"文字类"）。
 *
 * ⚠️ **边界**（机器判据见 `tools/tests/porcelain_surfacehi_contrast.test.ts §6`）：
 *   · 本表**只许缩短**（`ansiTerminalExceptions()` 的 role 集合冻结；改 ⇒ 红）；
 *   · 这三个 role **只许出现在 ANSI/终端 或 图形落点**——任何**非终端**的**直接文字**用法都算**越界**，
 *     必须登记进 `ansiRoleTextLeaks()`（同样**只许缩短**）。
 */
export class AnsiTextException {
  role: string;
  ansiSlot: string;
  terminals: string;
  sizes: string;
  ratios: string;
  constructor(role: string, ansiSlot: string, terminals: string, sizes: string, ratios: string) {
    this.role = role; this.ansiSlot = ansiSlot; this.terminals = terminals;
    this.sizes = sizes; this.ratios = ratios;
  }
}

/** 例外登记表（⛔ **只许缩短**；role 集合 = {accent, statusError, statusRunning}，改动 ⇒ 判据红）。 */
export function ansiTerminalExceptions(): AnsiTextException[] {
  return [
    new AnsiTextException('accent', 'ANSI 4（蓝）· 12（bright 蓝）',
      'SyntheticCard.ets:248/260（ANSI 正文 span）· ToolVisual.ets:115（pill 标签 span）',
      'FS_CAPTION 12 · FS_BODY 14 · type.caption 12',
      'dark 压 surface 4.43 / surfaceAlt 4.21 / surfaceHi 3.84；' +
      'porcelain 压 appBg 4.39 / surfaceAlt 4.35 / surfaceHi 4.02 / sunken 4.20'),
    new AnsiTextException('statusError', 'ANSI 1（红）',
      'SyntheticCard.ets:248/260（ANSI 正文 span）',
      'FS_CAPTION 12 · FS_BODY 14',
      'light 压 surfaceHi 4.25'),
    new AnsiTextException('statusRunning', 'ANSI 6 / 14（青）',
      'SyntheticCard.ets:248/260（ANSI 正文 span）',
      'FS_CAPTION 12 · FS_BODY 14',
      'light 压 appBg 3.73 / surface 3.90 / surfaceAlt 3.56 / surfaceHi 3.17 / sunken 3.46 / ' +
      'glassBg/appBg 3.87 / glassBg/surface 3.90；porcelain 压 appBg 4.39 / surfaceAlt 4.35 / ' +
      'surfaceHi 4.02 / sunken 4.20；dark 压 surfaceHi 4.27'),
  ];
}

/**
 * **越界的直接文字用法**（`role` 作 `.fontColor` 且**既非** ANSI 通道、**也非**图形 widget）。
 * ⛔ **只许缩短**（新增 ⇒ 判据红）；修法 = 换**文字** role（`accent` → `accentSoft` 就是本仓为
 * "链接/可点文字"定义的 4.5 档），**属落点侧**（组件）。
 *
 * ✅ **2026-10-11 已清空**（`accent-chrome` 线，commit `e1428a2`）：原 5 处越界全部改走文字 role ——
 *   `GoalBanner.ets:132`('保存') / `GoalBanner.ets:180`(状态徽标) → `accentText`；
 *   `MessageNav.ets:129`(序号) / `SettingsAbout.ets:358`('发布说明') / `TodoPanel.ets:190`('goal') → 同批改走文字 role。
 * ⚠️ 本表**保持为空**（而不是删函数）：它是 §6 边界扫描的**白名单**，扫描结果必须 == 它
 *   ⇒ 将来任何一处"把图形 role 当文字用"会被立刻抓住（mutation：注入一条 ⇒ 必红）。
 */
export function ansiRoleTextLeaks(): string[] {
  return [];
}

/** 台账之外的对比度缺口（空数组 = 全绿）。 */
export class ContrastFailure {
  theme: string;
  fg: string;
  bg: string;
  ratio: number;
  min: number;
  constructor(theme: string, fg: string, bg: string, ratio: number, min: number) {
    this.theme = theme; this.fg = fg; this.bg = bg; this.ratio = ratio; this.min = min;
  }
}

export function contrastFailures(theme: string): ContrastFailure[] {
  const ledger: string[] = knownContrastLedger();
  const all: ContrastResult[] = contrastAudit(theme);
  const out: ContrastFailure[] = [];
  for (let i = 0; i < all.length; i++) {
    const r: ContrastResult = all[i];
    if (r.pass) { continue; }
    const key: string = `${r.theme}|${r.fg}|${r.bg}`;
    if (ledger.indexOf(key) >= 0) { continue; }
    out.push(new ContrastFailure(r.theme, r.fg, r.bg, r.ratio, r.min));
  }
  return out;
}

// ════════════════════════════════════════════════════════════════════════════
// 8. 完整性自检（**纯函数**）—— 全部不变量的唯一出口
// ════════════════════════════════════════════════════════════════════════════

/** 一条不变量违规。 */
export class DesignIssue {
  code: string;
  detail: string;
  constructor(code: string, detail: string) {
    this.code = code;
    this.detail = detail;
  }
}

/** 面角色的填充是否两两不同（**可嵌套**的那些：chip 在 pill 内、行在浮层内…）。 */
export function nestingPairsDistinct(p: Palette): boolean {
  const pill: string = surfaceFillOf(p, 'surface.pill');
  const pillSel: string = surfaceFillOf(p, 'surface.pillSelected');
  const chip: string = surfaceFillOf(p, 'surface.chip');
  const overlay: string = surfaceFillOf(p, 'surface.overlay');
  const row: string = surfaceFillOf(p, 'surface.overlayRow');
  const hover: string = surfaceFillOf(p, 'surface.overlayRowHover');
  if (chip === pill) { return false; }          // chip ⊂ pill（真 bug 的根因）
  if (chip === pillSel) { return false; }       // chip ⊂ 选中 pill（历史 bug）
  if (pill === pillSel) { return false; }       // 选中必须可见
  if (overlay === row) { return false; }        // 浮层内的行
  if (row === hover) { return false; }          // 悬停行
  return true;
}

/** 层级与填充方向是否自洽（深色：越靠上越亮；浅色：卡面不再变亮，靠发丝）。 */
export function ladderDirectionOk(p: Palette): boolean {
  const light: boolean = isLightSurface(p);
  const canvas: string = fillOfRung(p, RUNG_CANVAS);
  const card: string = fillOfRung(p, RUNG_CARD);
  const raised: string = fillOfRung(p, RUNG_RAISED);
  const active: string = fillOfRung(p, RUNG_ACTIVE);
  if (!light) {
    // 深色：canvas < card < raised < active（严格递亮 ⇒ 层级可读）
    if (canvas === card || card === raised || raised === active) { return false; }
  } else {
    // 浅色：raised > active（越"选中"越深），且 raised != canvas（至少一档差）
    if (raised === canvas && active === canvas) { return false; }
  }
  return true;
}

/**
 * 全量自检（遍历全部主题）。返回空数组 = 设计令牌自洽。
 * 判据逐条：
 *   · 空间：除光学半档外均为 4 的倍数、严格递增；
 *   · 排版：字号阶梯严格递减且**无重复标称**；行高在 [1.15, 1.7]；正文行高 ≥ 1.5；
 *   · 形状：圆角阶梯非递减且落在既有 `RADII` 上；
 *   · 材质：可嵌套面两两不同 + 层级方向自洽；
 *   · 动效：每个时长 ∈ 允许集合；**在飞 owner 唯一**（铁律）；
 *   · 对比度：台账之外无缺口。
 */
export function designIssues(): DesignIssue[] {
  const out: DesignIssue[] = [];

  // 空间
  const sp: SpaceRole[] = spaceRoles();
  const optical: number[] = opticalValues();
  for (let i = 0; i < sp.length; i++) {
    if (optical.indexOf(sp[i].vp) < 0 && sp[i].vp % 4 !== 0) {
      out.push(new DesignIssue('space.grid', `${sp[i].name}=${sp[i].vp} 不是 4 的倍数`));
    }
    if (i > 0 && sp[i].vp <= sp[i - 1].vp) {
      out.push(new DesignIssue('space.monotonic', `${sp[i].name} 未严格递增`));
    }
  }

  // 别名有效性（组件专属面/排版档必须指向 §3/§1 的规范档 —— 单一来源不破）
  {
    const canonicalSurfaces: string[] = surfaceRoles().map((s: SurfaceRole) => s.name);
    const aliases: string[] = [SURFACE_THINKING, SURFACE_TODO, SURFACE_TODO_ACTIVE,
      SURFACE_GOAL, SURFACE_GOAL_BADGE, SURFACE_COMPOSER];
    for (let i = 0; i < aliases.length; i++) {
      if (canonicalSurfaces.indexOf(aliases[i]) < 0) {
        out.push(new DesignIssue('alias.surface', `${aliases[i]} 不是规范面`));
      }
    }
    const canonicalTypes: string[] = typeRoles().map((t: TypeRole) => t.name);
    const typeAliases: string[] = [TYPE_THINKING, TYPE_TODO, TYPE_GOAL, TYPE_PILL_NAME, TYPE_CHIP];
    for (let i = 0; i < typeAliases.length; i++) {
      if (canonicalTypes.indexOf(typeAliases[i]) < 0) {
        out.push(new DesignIssue('alias.type', `${typeAliases[i]} 不是规范排版档`));
      }
    }
  }

  // 排版
  const ty: TypeRole[] = typeRoles();
  const sizes: number[] = [];
  for (let i = 0; i < ty.length; i++) {
    sizes.push(ty[i].size);
    if (ty[i].lineHeight < 1.15 || ty[i].lineHeight > 1.7) {
      out.push(new DesignIssue('type.leading', `${ty[i].name} 行高 ${ty[i].lineHeight} 越界`));
    }
    if (ty[i].size <= 0) {
      out.push(new DesignIssue('type.size', `${ty[i].name} 字号非正`));
    }
  }
  for (let i = 0; i < sizes.length; i++) {
    for (let j = i + 1; j < sizes.length; j++) {
      if (sizes[i] === sizes[j]) {
        out.push(new DesignIssue('type.dup', `字号重复 ${sizes[i]}（层级塌陷）`));
      }
    }
    if (i > 0 && sizes[i] >= sizes[i - 1]) {
      out.push(new DesignIssue('type.monotonic', `字阶未严格递减 @${i}`));
    }
  }
  // 正文（type.body）行高必须 ≥ 1.5（可读性）
  if (typeOf('type.body').lineHeight < 1.5) {
    out.push(new DesignIssue('type.bodyLeading', '正文行高 < 1.5'));
  }

  // 形状
  const rr: RadiusRole[] = radiusRoles();
  for (let i = 1; i < rr.length; i++) {
    if (rr[i].vp < rr[i - 1].vp) { out.push(new DesignIssue('radius.monotonic', rr[i].name)); }
  }

  // 动效：时长 ∈ 允许集合；在飞 owner 唯一
  const allowed: number[] = allowedDurations();
  const mr: MotionRole[] = motionRoles();
  const owners: string[] = [];
  for (let i = 0; i < mr.length; i++) {
    if (allowed.indexOf(mr[i].ms) < 0) {
      out.push(new DesignIssue('motion.duration', `${mr[i].name}=${mr[i].ms} 不在允许档位`));
    }
    if (mr[i].inFlight) {
      if (owners.indexOf(mr[i].owner) < 0) { owners.push(mr[i].owner); }
      if (mr[i].owner.length === 0) {
        out.push(new DesignIssue('motion.owner', `${mr[i].name} 在飞但无 owner`));
      }
    }
  }
  if (owners.length !== 1) {
    out.push(new DesignIssue('motion.inflightOwner',
      `在飞 owner 必须唯一（实际 ${owners.length} 个：${owners.join(',')}）`));
  }

  // 材质 + 对比度（逐主题）
  for (let t = 0; t < ALL_THEMES.length; t++) {
    const p: Palette = paletteOf(ALL_THEMES[t]);
    if (!nestingPairsDistinct(p)) {
      out.push(new DesignIssue('surface.nesting', `${ALL_THEMES[t]} 可嵌套面撞色`));
    }
    if (!ladderDirectionOk(p)) {
      out.push(new DesignIssue('surface.ladder', `${ALL_THEMES[t]} 层级方向不自洽`));
    }
    const hl: string = hairlineIssue(p);
    if (hl.length > 0) {
      out.push(new DesignIssue('surface.hairline', `${ALL_THEMES[t]} ${hl}`));
    }
    // 可嵌套面的**最小可辨层级差**（浅色/纯白最容易糊的量化防线）
    const nestingPairs: string[][] = [
      ['surface.pill', 'surface.chip'],
      ['surface.pillSelected', 'surface.chip'],
      ['surface.overlay', 'surface.overlayRow'],
      ['surface.overlayRow', 'surface.overlayRowHover'],
    ];
    for (let i = 0; i < nestingPairs.length; i++) {
      const n = nestingPairs[i];
      const issue: string = levelDeltaIssue(p, n[0], n[1]);
      if (issue.length > 0) {
        out.push(new DesignIssue('surface.levelDelta', `${ALL_THEMES[t]} ${issue}`));
      }
    }
    const fails: ContrastFailure[] = contrastFailures(ALL_THEMES[t]);
    for (let i = 0; i < fails.length; i++) {
      out.push(new DesignIssue('contrast',
        `${fails[i].theme} ${fails[i].fg}/${fails[i].bg}=${fails[i].ratio.toFixed(3)} < ${fails[i].min}`));
    }
  }

  return out;
}

/** 便捷：某主题是否全绿。 */
export function themeOk(theme: string): boolean {
  const p: Palette = paletteOf(theme);
  if (!nestingPairsDistinct(p)) { return false; }
  if (!ladderDirectionOk(p)) { return false; }
  return contrastFailures(theme).length === 0;
}
