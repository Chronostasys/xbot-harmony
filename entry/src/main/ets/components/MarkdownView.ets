import { AuthImage } from './AuthImage';
import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { Palette, paletteOf, surfacesOf, Effects, effectsOf, contrastRatio, isLightPalette } from '../core/theme';
import { withAlpha } from '../core/bubble';
import { codeTone, CodeTone, isLightMdTheme } from '../core/mdtheme';
import { R_SM, R_MD, R_LG, SP_1, SP_2, SP_3 } from '../core/tokens';
// 排版节奏（本波「布局/层级」重做的主战场）：行高此前**全文一处都没有**（`docs/REDESIGN.md §1.2`）
// ⇒ ArkUI 默认行高偏紧、"呼吸"完全不可控。这里把尺度全部取自 `core/design.ets` 的 `MD_*` 组。
import {
  MD_BLOCK_GAP, MD_BODY_LEADING, MD_CODE_LEADING, MD_CODE_SIZE, MD_HEADING_GAP_BOTTOM,
  MD_HEADING_GAP_TOP, MD_HEADING_LEADING, MD_LIST_INDENT, MD_LIST_ITEM_GAP, MD_TABLE_CELL_X,
  MD_TABLE_CELL_Y, MD_TABLE_SIZE, MdHeading, mdHeadings, typeOf, SPACE_HAIR,
  // `#13` 视觉裁决（`docs/WEB-ALIGNMENT.md §16.2 #13`）：代码块底 = `surface.well`(sunken)、
  // 圆角 = `RADIUS_CARD`、边 = 结构性发丝 `hairlineOf`。
  PRESS_OPACITY, RADIUS_CARD, RADIUS_CHIP, STROKE_HAIRLINE, colorOf, hairlineOf, wellOf, ICON_SM } from '../core/design';
import { copyLabel } from '../core/feedback';
import {
  MdBlock, MdBlockKind, MdSpan, alignOf, parseInlineCached, parseMarkdownCached,
  TableField, tableRowFields, useTableGrid,
} from '../core/markdown';
// 渲染**判据**全在 core/mdview（纯逻辑、可脱机单测）：链接目标 / 溢出策略 / 代码 token 色 / 行内样式记忆化。
import {
  MdInlineStyle, MdInlineMemo, MdInlineMemoStats, mdInlineKey, codeOverflow, MdOverflow, codeTokenColor,
} from '../core/mdview';
import { HlSpan, highlightCode } from '../core/highlight';
import { currentLinkBase, resolveOpenable } from '../core/msgops';
import { t as i18nT } from '../core/i18n';

/**
 * 行内样式的**模块级记忆化容器**（P1#5）。
 * 组件会被反复重建（流式期每拍），但"同一文本 + 同一主题"的样式是常量 ⇒ 只算一次。
 * 统计口径可经 `mdInlineStyleStats()` 读取（本文件导出，供自检/测试读取源码形态）。
 */
const mdInlineMemo: MdInlineMemo = new MdInlineMemo();

/** 行内样式记忆化统计（自检/测试用；与 `core/mdview.MdInlineMemo.stats()` 同源）。 */
export function mdInlineStyleStats(): MdInlineMemoStats {
  return mdInlineMemo.stats();
}

/**
 * MarkdownView —— 把 Markdown 渲染成原生 ArkUI（零 WebView）。
 *
 * 覆盖聊天里真会出现的子集（标题/段落/列表/代码块/引用/分隔线/表格 + 内联样式 + 图片占位）。
 * 代码块自带复制；图片走 `onImage` 回调（xbot 的图片端点是 cookie 鉴权，需由页面用
 * `XbotHttp.getBinary()` 取字节再解码 —— ArkUI 的 Image(url) 不会带会话 cookie）。
 */
/**
 * 取出文本里的图片 src（供页面用 cookie 鉴权拉字节渲染）。
 *
 * ⚠️ 必须是**模块级函数**，不能写成 struct 的 static 方法：ArkUI 的 struct 不是普通类，
 * 真机上静态成员会解析成 undefined，调用直接抛 "undefined is not callable"
 * （2026-10-09 真机登录报错根因）。同理见 pages/Index.ets 的 selectionsFor。
 */
export function imagesIn(text: string): string[] {
  const out: string[] = [];
  const spans: MdSpan[] = parseInlineCached(text);
  for (let i = 0; i < spans.length; i++) {
    if (spans[i].image.length > 0) {
      out.push(spans[i].image);
    }
  }
  return out;
}

/** 行内码文本的正文阈值（WCAG AA）。 */
const INLINE_CODE_MIN_RATIO: number = 4.5;

/**
 * 行内码**文本色**——必须与**它自己的底**（md 主题的 `tone.inlineBg`）配对。
 *
 * ⛔ 为什么不能无条件用全局 `pal.accentText`：全局应用主题与 md 主题是**两条独立的明暗轴**
 *   （应用主题 = dark/light/aurora/nebula/porcelain；md 主题 = 23 套，各自有 mode）。
 *   二者**相反**时会把"深字压深底 / 浅字压浅底"：
 *     · 极简白/浅色应用 + 默认 `vscode-dark`（最常见的默认组合）⇒ 深 `accentText`
 *       压深 `inlineBg`，实测 **1.1 ~ 2.5:1**（正文阈值 4.5）—— 行内码几乎读不出；
 *     · 深色应用 + `github-light`/`solarized-light` 等浅色 md 主题 ⇒ 浅 `accentText`
 *       压浅底，实测 **1.28 ~ 1.49:1**。
 *   二者**同明暗**时（深色应用 + 深色 md 主题）`accentText` 已可读 ⇒ **原样保留（零回归）**。
 *
 * 取值规则（不新造色值，全部复用既有角色）：
 *   · `accentText` 对 `inlineBg` 已 ≥ 4.5 ⇒ 用它（保色相，观感不变）；
 *   · 否则退回 **md 主题自己的代码字色** `tone.fg` —— 它与 `inlineBg` **同族配对**
 *     （web `markdown-themes.css` 的 `--md-inline-code-text` 也是这么配的），故必然可读。
 */
function inlineCodeFg(pal: Palette, tone: CodeTone): string {
  if (contrastRatio(pal.accentText, tone.inlineBg) >= INLINE_CODE_MIN_RATIO) {
    return pal.accentText;
  }
  return tone.fg;
}

/**
 * 行内片段的**预计算样式** —— 类与"按文本记忆化"容器在 `core/mdview.ets`（纯逻辑，可脱机单测）。
 * 本文件只保留"读取当前色板 → 产出样式数组"这一步（色彩是 UI 侧职责）。
 */

/**
 * 行内片段的**预计算样式**。
 *
 * 为什么在 TS 侧算好：ArkUI 的 `Text` 只接受 Span 类子组件，在 `Text(){ForEach(){ if/else }}`
 * 里做条件渲染不保证支持 —— 这正是"渲染错乱"的典型来源。改成一维 ForEach + 纯属性赋值，
 * 分支逻辑全部提前算完。
 *
 * `baseColor` = **普通文字**（非行内码 / 非链接）的前景色，默认 `pal.textPrimary`。
 * 引用块传 `pal.textSecondary` —— 对齐 web `index.css:190 --md-blockquote-text: var(--text-secondary)`
 * 与 `:567`（引用块整体弱一档），使引用在层次上**弱于正文**（原先引用文字与正文同色 ⇒ 层次塌陷，
 * 引用只剩一条 3px 竖条在表达"这是引用"）。行内码 / 链接的颜色由各自分支覆盖，不受它影响。
 */
export function inlineStyles(text: string, pal: Palette, mdTheme: string, baseColor?: string): MdInlineStyle[] {
  // ── 按文本记忆化（P1#5）───────────────────────────────────────────────────
  // 为什么：此函数此前**每次 build** 对全部行内文本重算（`MdInlineStyle[]` + `codeTone()` +
  // `contrastRatio` 数学），完全不进缓存 ⇒ 96KB 文档实测**单帧 960 次**。流式期组件反复重建
  // ⇒ 这份开销每次都白付。键含**主题 + 调色板**（`mdInlineKey`）⇒ 换主题/换强调色不会命中旧色。
  const bc: string = baseColor !== undefined ? baseColor : '';
  return mdInlineMemo.getOrCompute(mdInlineKey(text, pal, mdTheme, bc),
    () => computeInlineStyles(text, pal, mdTheme, baseColor));
}

/**
 * AGY 液态墨迹 8 阶逐字柔光淡入尾羽：
 * 流式追赶期对末尾 ≤8 码点按**单字逐阶**透明度（0.90 → 0.78 → 0.64 → 0.48 → 0.34 → 0.22 → 0.12 → 0.05）
 * 通过 `withAlpha` 逐字羽化；追平后 `settle`（0→1，360ms 三次缓出）把尾羽丝滑溶入 100% 实墨。
 * 零 `.opacity()` 动画（100% 满足门禁⑨与深浅双主题自适应）。
 */
const AGY_FADE_STOPS: number[] = [0.90, 0.78, 0.64, 0.48, 0.34, 0.22, 0.12, 0.05];
const AGY_FADE_CHUNK: number = 1;

export function applyTrailingFade(styles: MdInlineStyle[], pal: Palette, settle: number = 0): MdInlineStyle[] {
  if (styles.length === 0 || settle >= 0.99) {
    return styles;
  }
  const last: MdInlineStyle = styles[styles.length - 1];
  if (last.link.length > 0 || last.text.length === 0) {
    return styles;
  }
  const runes: string[] = Array.from(last.text);
  const out: MdInlineStyle[] = styles.slice(0, styles.length - 1);
  const cloneWith = (txt: string, color: string): MdInlineStyle => {
    const c: MdInlineStyle = new MdInlineStyle();
    c.text = txt;
    c.bold = last.bold;
    c.italic = last.italic;
    c.strike = last.strike;
    c.mono = last.mono;
    c.color = color;
    c.bg = last.bg;
    c.size = last.size;
    c.underline = last.underline;
    c.link = last.link;
    return c;
  };
  const sClamped: number = settle < 0 ? 0 : (settle > 1 ? 1 : settle);
  const totalTail: number = AGY_FADE_STOPS.length * AGY_FADE_CHUNK;
  const headEnd: number = Math.max(0, runes.length - totalTail);
  if (headEnd > 0) {
    out.push(cloneWith(runes.slice(0, headEnd).join(''), last.color));
  }
  const baseHex: string = last.color.length >= 7 ? last.color : pal.textPrimary;
  const tailRunes: string[] = runes.slice(headEnd);
  const stepCount: number = AGY_FADE_STOPS.length;
  // 短文本按比例靠后取最柔和的淡入档，确保首字也从透明墨迹浮现
  const stopOffset: number = Math.max(0, stepCount - Math.ceil(tailRunes.length / AGY_FADE_CHUNK));
  let pos: number = 0;
  let stepIdx: number = stopOffset;
  while (pos < tailRunes.length && stepIdx < stepCount) {
    const end: number = Math.min(tailRunes.length, pos + AGY_FADE_CHUNK);
    const seg: string = tailRunes.slice(pos, end).join('');
    const baseAlpha: number = AGY_FADE_STOPS[stepIdx];
    const alpha: number = baseAlpha + (1 - baseAlpha) * sClamped;
    out.push(cloneWith(seg, withAlpha(baseHex, alpha)));
    pos = end;
    stepIdx += 1;
  }
  return out;
}

/** `inlineStyles` 的实际计算（只在缓存未命中时执行）。 */
function computeInlineStyles(text: string, pal: Palette, mdTheme: string, baseColor?: string): MdInlineStyle[] {
  const spans: MdSpan[] = parseInlineCached(text);
  const out: MdInlineStyle[] = [];
  const tone: CodeTone = codeTone(mdTheme);
  // 若 appTheme 明暗与 mdTheme 错位（如冷启动/切换期间浅色画布配默认 vscode-dark），
  // 行内码底/字必须退回同明暗的 palette 凹槽面（wellOf + textPrimary），杜绝浅纸黑块。
  const toneMatchesPal: boolean = isLightMdTheme(mdTheme) === isLightPalette(pal);
  const inlineBg: string = toneMatchesPal ? tone.inlineBg : wellOf(pal);
  const inlineFg: string = toneMatchesPal ? inlineCodeFg(pal, tone) : pal.textPrimary;
  for (let i = 0; i < spans.length; i++) {
    const sp: MdSpan = spans[i];
    const st: MdInlineStyle = new MdInlineStyle();
    st.color = baseColor !== undefined ? baseColor : pal.textPrimary;
    st.bg = pal.transparent;
    if (sp.code) {
      // 用窄不换行空格（NNBSP \u202F）替代普通空格：避免行内码折行时前导空格留在上一行末尾变成孤立色块。
      st.text = `\u202F${sp.text}\u202F`;
      st.mono = true;
      st.size = 13;
      st.color = inlineFg;
      st.bg = inlineBg;
    } else if (sp.math) {
      st.text = `\u202F${sp.text}\u202F`;
      st.mono = true;
      st.size = 13;
      st.color = inlineFg;
      st.bg = inlineBg;
    } else if (sp.link.length > 0) {
      st.text = sp.text;
      // 链接色 = **app 层** `accent`（web `index.css:188/292 --md-link: var(--accent)`）。
      // 此前用 `accentSoft`（偏浅）—— 与 web 的 app 级链接 token 不一致，对齐之。
      st.color = pal.accent;
      st.underline = true;
      // 可点击目标：组件据它给该 Span 挂 `onClick`（旧实现没有 ⇒ 链接点不开，P0#1）。
      st.link = sp.link;
    } else {
      st.text = sp.text;
      st.bold = sp.bold;
      st.italic = sp.italic;
      st.strike = sp.strike;
    }
    out.push(st);
  }
  return out;
}

/**
 * 流式活跃尾段专属 `@Component`：
 *   · ⛔ ArkUI V1 中带参 `@Builder`（按值传参）在 `if` 分支稳定时**不会**随参数变化重渲，
 *     会导致流式正文永久冻在首字（真机实证只显示「主」一字）。
 *   · ✅ 独立 `@Component` + 原始类型 `@Prop` 在 ArkUI V1 中 **100% 响应式**，同时组件与
 *     内部 `Text` 节点在 30fps 打字/换行期间**原地复用、零销毁重建**，兼顾零漏字与丝滑换行。
 */
@Component
struct StreamingTailParagraph {
  @Prop text: string = '';
  @Prop typing: boolean = false;
  @Prop fadeSettle: number = 0;
  @Prop fontScale: number = 1;
  @Prop fitContent: boolean = false;
  @Prop theme: string = 'dark';
  @Prop mdTheme: string = 'vscode-dark';
  onOpenLink: (href: string) => void = () => {
  };

  private pal(): Palette {
    return paletteOf(this.theme);
  }

  private sz(n: number): number {
    return n * this.fontScale;
  }

  build() {
    Text() {
      ForEach(
        this.typing
          ? applyTrailingFade(inlineStyles(this.text, this.pal(), this.mdTheme, this.pal().textPrimary), this.pal(), this.fadeSettle)
          : inlineStyles(this.text, this.pal(), this.mdTheme, this.pal().textPrimary),
        (s: MdInlineStyle) => {
          Span(s.text)
            .fontSize(this.sz(s.size))
            .fontColor(s.color)
            .fontWeight(s.bold ? FontWeight.Bold : FontWeight.Normal)
            .fontStyle(s.italic ? FontStyle.Italic : FontStyle.Normal)
            .fontFamily(s.mono ? 'monospace' : 'sans-serif')
            .textBackgroundStyle({ color: s.bg, radius: R_SM })
            .decoration({
              type: s.strike ? TextDecorationType.LineThrough
                : (s.underline ? TextDecorationType.Underline : TextDecorationType.None),
              color: s.color,
            })
            .onClick(() => {
              if (s.link.length > 0) {
                this.onOpenLink(s.link);
              }
            })
        },
        (s: MdInlineStyle, i: number) => this.typing
          ? `stp-${i}-${s.text.length}-${s.color}`
          : `stp-${i}-${s.text.length}`,
      )
    }
    .width(this.fitContent ? LayoutPolicy.wrapContent : '100%')
    .textAlign(TextAlign.Start)
    .lineHeight(this.sz(typeOf('type.body').size) * MD_BODY_LEADING)
    .wordBreak(WordBreak.BREAK_WORD)
  }
}

@Component
export struct MarkdownView {
  @Prop text: string = '';
  /** 代码块是否换行（设置里可切） */
  @Prop wrapCode: boolean = true;
  /** 消息字号缩放（1 = 默认；由设置面板控制，范围 0.85–1.4 已在上游夹取） */
  @Prop fontScale: number = 1;
  /** 显式主题覆盖（测试/独立预览）；生产走 AppStorage 直读（见 `themeId()`）。 */
  @Prop theme: string = 'dark';

  /** 生效主题：**直读 AppStorage 当前值**（绕过缓存 item 的 @Prop/@StorageProp 不重投不重渲坑）。
   *
   * ⛔ 2026-10-17 白底白字终极修复：用户实测「前四个 commit 迭代白字、stream 迭代黑字」+
   *   「切回黑后黑底黑字」= C 块 MarkdownView 的色板**没有随主题切换**。根因：
   *   MarkdownView 在虚拟列表**缓存 item** 里，@Prop theme 与 @StorageProp appTheme
   *   **都不触发重渲/不重投**（0152795 亲证的平台坑；本轮插桩实证：
   *   reload/键变/@Observed themeGen 全部执行但 MarkdownView 仍持旧色板）。
   *   唯一绕法：build 重跑时**直读 AppStorage.get()**（不建订阅、不依赖重投）——
   *   配合 rowDs structural 的 row.themeGen++（@Observed 赋值强制行重渲），
   *   行重渲时此处必读到最新主题值。
   */
  private themeId(): string {
    const live: string = AppStorage.get<string>('appTheme') ?? '';
    return live.length > 0 ? live : (this.appTheme.length > 0 ? this.appTheme : this.theme);
  }
  /**
   * 全局主题**订阅**（生产唯一真源）—— 正文实际取色点。历史行由 `LazyForEach` 承载，主题变更
   * 不改变行键 ⇒ 只靠 `@Prop` 投递会**冻结在创建那刻**（浅色主题下取深色板 = 白底白字）。
   * 本组件**自己订阅** AppStorage ⇒ 主题变更时每个已存在实例各自重渲染（与列表键语义无关）。
   */
  @StorageProp('appTheme') @Watch('onAppThemeChange') appTheme: string = '';
  /** @Watch 触发 @State 变化 → 强制 build 重跑（绕缓存 item 的 @StorageProp 不触发重渲坑）。 */
  @State themeTick: number = 0;
  onAppThemeChange(): void { this.themeTick++; }
  /** Markdown 主题 id（与 web 共享 `web:ui:md-theme`；只影响代码块/行内码配色）。 */
  @Prop mdTheme: string = 'vscode-dark';
  /**
   * Markdown 主题的**全局订阅**（生产唯一真源）—— 与色板**同一纪律**（`appTheme`）。
   *
   * 为什么必须有它（用户 2026-10-13 亲报，两条症状同一根因）：
   *   「浅色模式有时候字颜色对有时候不对像抽奖」+「配色里那么多 color，看起来只有浅色深色的差别，
   *     所有浅色 theme 看起来完全一样」。
   *   历史行由 `LazyForEach` 承载，其 item builder **只在新建时执行** ⇒ `@Prop mdTheme` 会
   *   **冻结在创建那一刻**：切了 md 主题（例如 `github-light` → `vscode-light`）之后，已存在的行
   *   仍用旧 md 主题的代码块/行内码配色，只有新行用新配色 ⇒ 同一屏两种配色 = "抽奖"；
   *   而所有浅色 md 主题共享**同一套应用色板**（`appPaletteForMdTheme` 只分 light/dark）
   *   ⇒ 若 md 主题的差异**唯一**落在代码块配色上，冻结就等于"所有浅色 theme 看起来一样"。
   *   ⛔ 与 `@Prop` 的差别：`@StorageProp` 是**组件级订阅**，不经列表重投递 ⇒ 每个已存在实例
   *      各自重渲染（同 `appTheme` 的既有做法，见 `docs/ARKTS-GOTCHAS.md` 的 `LazyForEach` 族）。
   */
  @StorageProp('appMdTheme') @Watch('onMdThemeChange') appMdThemeGlobal: string = '';
  @State mdThemeTick: number = 0;
  onMdThemeChange(): void { this.mdThemeTick++; }
  /** 切会话时强制 Block 全重建——避免 LazyForEach 已存在行残留旧 theme。 */
  @StorageProp('currentChatId') @Watch('onChatChange') chatIdForTick: string = '';
  onChatChange(): void { this.themeTick++; this.mdThemeTick++; }
  /**
   * 链接相对地址的解析基准（服务端地址）。空 = 只放行绝对地址（`http/https/mailto`）。
   * 对齐 web 的浏览器行为：相对链接按**同源**解析（`MarkdownRenderer.tsx:311-321` 是真 `<a href>`）。
   * 原生端由页面把服务端地址透传进来（未透传时相对链接会被白名单拒绝 —— 宁可拒绝也不猜地址）。
   */
  @Prop linkBase: string = '';

  /** 生效 md 主题：同款直读 AppStorage（绕同坑）。 */
  private mdThemeNow(): string {
    const live: string = AppStorage.get<string>('appMdTheme') ?? '';
    return live.length > 0 ? live : (this.appMdThemeGlobal.length > 0 ? this.appMdThemeGlobal : this.mdTheme);
  }

  /** 当前语义色板（深浅两套，换主题只换取值） */
  private pal(): Palette {
    return paletteOf(this.themeId());
  }

  /** 视觉效果 token（玻璃/光晕/渐变/层级）—— 由色板派生，跨主题自动一致。 */
  private eff(): Effects {
    return effectsOf(this.pal());
  }
  /** 点击图片占位时的回调（参数是图片 src） */
  onImage: (src: string) => void = () => {
  };
  /** 取图片字节（带鉴权；页面持有 HTTP 客户端） */
  loadImage: (src: string) => Promise<ArrayBuffer> = async (s: string) => {
    return new ArrayBuffer(0);
  };
  /**
   * 复制反馈的**落地回调**（参数 = 已算好的展示文案）—— 由页面注入**品牌 toast**
   * （`components/Toast.ets`，其头注明言"取代系统 `promptAction.showToast`"）。
   *
   * ⛔ 为什么改成注入回调：代码块「复制」此前用系统 `promptAction.showToast`，而页面级复制走自绘
   *    `Toast` ⇒ **同一动作两种落点**（`polish-audit` B6）。系统 toast **不读** `pal()`/`effectsOf`
   *    ⇒ 面/字/圆角/位置与设计系统**不同族**。本回调让代码块复制与消息级复制**同一落点**。
   * ⛔ 回调缺省 = 空实现（同本组件既有 `onImage`/`loadImage` 口径）—— 未接线的宿主（如自检 sheet）
   *    不会误弹系统 toast；也已**移除**组件内的 `promptAction` 与 `setTimeout`（见 copy 处）。
   */
  onToast: (msg: string) => void = () => {
  };
  /** 消息内图片最大高度（vp） */
  imageMaxHeight: number = 340;
  /**
   * **内容定宽**模式（用户气泡用）：根容器与行内正文改用 `LayoutPolicy.wrapContent`
   * （`width` 的 `Length | LayoutPolicy` 重载，API 20+）⇒ 组件**随内容收窄**、上限由父的
   * `constraintSize` 约束。默认 `false` = 撑满父宽（助手正文）。
   *
   * ⛔ 为什么需要：用户气泡此前是 `Row{ Column{MarkdownView}.layoutWeight(1) }` ⇒ 气泡恒撑满
   *   `max-w-[85%]`（web 是 `flex` 内容定宽 ⇒ 短消息自动收窄）。根 + 段落 `Text` 的 `width('100%')`
   *   是"必然撑满"的根因；`LayoutPolicy.wrapContent` 是 ArkUI 原生解法（无需复制属性链）。
   * ⚠️ 只对**全段落**消息开启（见 `UserBubble.fitWidth()`）：含代码块/表格等 `matchParent` 子块时，
   *   `wrapContent` 父会被折叠成 0（SDK 原文：无确定尺寸子项 ⇒ 容器与子项均 (0,0)）。
   */
  @Prop fitContent: boolean = false;

  /**
   * 是否**流式在飞**（live 迭代正文）。
   *
   * 只影响一件事：解析前的 `clipTrailingUnclosedMath`（web `MarkdownRenderer.tsx:516`
   * `streaming ? clip : normalized`）—— 未闭合的 `$$` / `$` 尾部在流式期被裁掉，
   * 避免半截 TeX 在底部堆成乱码；**已完成**的消息永远不裁（内容原样）。
   */
  @Prop streaming: boolean = false;
  /** 打字机是否仍在逐字追赶或处于尾羽溶入期（仅流式尾块为 true 时启用 AGY 液态墨迹渐隐）。 */
  @Prop typing: boolean = false;
  /** 尾羽溶入进度（0 = 活跃流式羽化；0→1 = 追平后 280ms 丝滑溶入实墨）。 */
  @Prop fadeSettle: number = 0;

  private blocksNow(): MdBlock[] {
    return parseMarkdownCached(this.text, this.streaming);
  }

  /** 是否把流式末段交给常驻 `@Component StreamingTailParagraph`（仅纯文本段落走常驻原地复用；其余块走带键 `ForEach`）。 */
  private usePersistentTail(all: MdBlock[]): boolean {
    if (!this.streaming || all.length === 0) {
      return false;
    }
    const last: MdBlock = all[all.length - 1];
    return last.kind === MdBlockKind.Paragraph && imagesIn(last.text).length === 0;
  }

  private listBlocksNow(): MdBlock[] {
    const all: MdBlock[] = this.blocksNow();
    return this.usePersistentTail(all) ? all.slice(0, all.length - 1) : all;
  }

  private persistentTailText(): string {
    const all: MdBlock[] = this.blocksNow();
    return this.usePersistentTail(all) ? all[all.length - 1].text : '';
  }

  /** 块键：流式末块在非纯段落路径下附带量化尾羽键，保证标题/列表/引用同样 100% 响应式更新。 */
  private blockForEachKey(b: MdBlock, idx: number, total: number): string {
    const base: string = b.key + '@' + this.themeTick + '@' + this.mdThemeTick;
    if (this.streaming && idx === total - 1) {
      const fb: number = this.typing ? Math.round(this.fadeSettle * 20) : 20;
      return `${base}@t${this.typing ? 1 : 0}@f${fb}`;
    }
    return base;
  }

  build() {
    // 块级节奏 = `MD_BLOCK_GAP`(8)（`core/design.ets`；旧凹口值 6）。web 靠 margin 折叠、原生
    // `Column.space` 不折叠 ⇒ 8 是与下方各块自身 margin 相加后最接近 `MarkdownRenderer` 的节奏。
    Column({ space: MD_BLOCK_GAP }) {
      // 走缓存：流式期间整行会反复重建，没缓存就要反复解析几百 KB（见 core/markdown.ets 注释）
      ForEach(this.listBlocksNow(), (b: MdBlock, idx: number) => {
        this.Block(b, idx, !this.usePersistentTail(this.blocksNow()) && idx === this.listBlocksNow().length - 1)
      }, (b: MdBlock, idx: number) => this.blockForEachKey(b, idx, this.listBlocksNow().length))
      if (this.usePersistentTail(this.blocksNow())) {
        StreamingTailParagraph({
          text: this.persistentTailText(),
          typing: this.typing,
          fadeSettle: this.fadeSettle,
          fontScale: this.fontScale,
          fitContent: this.fitContent,
          theme: this.themeId(),
          mdTheme: this.mdThemeNow(),
          onOpenLink: (href: string) => {
            this.openLink(href);
          },
        })
      }
    }
    // 撑满父宽（助手正文）；`fitContent` ⇒ 随内容收窄（用户气泡，见该 @Prop 注释）。
    .width(this.fitContent ? LayoutPolicy.wrapContent : '100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  Block(b: MdBlock, idx: number, isLast: boolean = false) {
    if (b.kind === MdBlockKind.Heading) {
      Text() {
        ForEach(
          (this.streaming && this.typing && isLast)
            ? applyTrailingFade(inlineStyles(b.text, this.pal(), this.mdThemeNow(), this.pal().textPrimary), this.pal(), this.fadeSettle)
            : inlineStyles(b.text, this.pal(), this.mdThemeNow(), this.pal().textPrimary),
          (s: MdInlineStyle) => {
            Span(s.text)
              .fontWeight(FontWeight.Bold)
              .fontSize(this.sz(this.headingSize(b.level)))
              .fontColor(s.color)
          },
          (s: MdInlineStyle, i: number) => (this.streaming && this.typing && isLast)
            ? `h-${b.key}-${i}-${s.text.length}-${s.color}`
            : `h-${b.key}-${i}-${s.text.length}`,
        )
      }
      .width('100%')
      // 断行策略（目标③/②，15b 定案）：**词边界优先**（`BREAK_WORD`）。
      //   ArkUI 语义（SDK `enums.d.ts:4244-4259` 原文）：非 CJK 文本"preferentially wraps lines at
      //   appropriate characters (for example, spaces). If no breakpoints are found, it breaks
      //   between any two characters"（= CSS `overflow-wrap:break-word`）。
      //   旧值 `BREAK_ALL` 是另一个极端（恒在任意字符断 = CSS `word-break:break-all`）⇒ 英文标题被
      //   劈词（截图实证 `decisio|n`），违反 `docs/REDESIGN.md:326`（⛔ 禁止 `BREAK_ALL` 劈词）
      //   与 `UI-AUDIT-CHECKLIST.md:639`（多行正文 ⇒ `BREAK_WORD`）。
      .wordBreak(WordBreak.BREAK_WORD)
      // 标题行高显式（web `index.css:540 line-height:1.3`）；旧实现无 `.lineHeight`。
      .lineHeight(this.sz(this.headingSize(b.level)) * MD_HEADING_LEADING)
      // 标题上/下外边距进 token（`MD_HEADING_GAP_TOP/BOTTOM`；旧凹口值 `top:8|4 / bottom:2`）。
      .margin({ top: MD_HEADING_GAP_TOP, bottom: MD_HEADING_GAP_BOTTOM })
    } else if (b.kind === MdBlockKind.Code) {
      this.CodeBlock(b)
    } else if (b.kind === MdBlockKind.Math) {
      this.MathBlock(b)
    } else if (b.kind === MdBlockKind.Divider) {
      // 分隔线用**结构性发丝**（`Surfaces.hairline`）；原先误用 `surfaceHi`（那是"悬停/选中底色"，
      // 语义是 L3 填充不是分隔）⇒ 主题一变分隔线就与底色打架，且深浅下都不"安静"。
      // 深色族 `hairline ≡ border` 逐字节零变化；浅色/极简白下比 `border` 清楚（承载"分段"信息）。
      Divider().color(surfacesOf(this.pal()).hairline).strokeWidth(1)
        // web `index.css:583` `hr { margin: 1em 0 }`（正文 14px ⇒ 上下各 14）。
        // ArkUI 的 `Column({space:6})` **不做 margin 折叠**（web 会折叠）⇒ 这里取 SP_2(8)，
        // 合计 8+6=14 ≈ web 的 1em；原为 6 ⇒ 分隔线上下过挤、读作"粘连"。
        .margin({ top: SP_2, bottom: SP_2 })
    } else if (b.kind === MdBlockKind.Quote) {
      // ⚠️ 左侧竖条必须用**边框**，绝不能用 `Divider().vertical(true).height('100%')`：
      // 父容器高度由内容决定时，子元素的百分比高度没有参照（循环测量）⇒ 竖条塌成 0 高、
      // 引用块失去唯一视觉标识。边框宽度是固定值、随容器自身高度拉伸，不存在百分比依赖。
      // 见 docs/ARKTS-GOTCHAS.md 第 12 条。同类：任何"内容定高"的父容器里都不要放百分比高度子元素。
      Column() {
        // 引用正文走 textSecondary（web `index.css:190/567`）—— 层次**弱于正文**，
        // 让 3px accent 竖条成为唯一的"强调"，而不是引用块里外都是同一档字色。
        //
        // ⛔ 2026-11-20（用户：「表格里的 md 你都不会渲染」）：引用体必须**按块递归渲染**，
        //   否则 `> | a | b |` 的表格、`> - x` 的列表、`> ```code``` ` 全部退化成一段纯文本。
        if (b.children.length > 0) {
          // ⛔ @Builder 里只能写 UI 语法（普通 for 循环 = ArkTS 10905209）⇒ 必须用 ForEach。
          ForEach(b.children, (c: MdBlock, ci: number) => {
            this.Block(c, ci, isLast && ci === b.children.length - 1)
          }, (c: MdBlock, ci: number) => (this.streaming && isLast && ci === b.children.length - 1)
            ? `q-${b.key}-${ci}@t${this.typing ? 1 : 0}@f${this.typing ? Math.round(this.fadeSettle * 20) : 20}`
            : `q-${b.key}-${ci}`)
        } else {
          this.Inline(b.text, this.pal().textSecondary, this.streaming && this.typing && isLast)
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      // 对齐 web `index.css:566` `padding: 0 0.75em`（左右 12，上下 0）；原生端给上下各 SP_1(4)
      // 留一点呼吸（web 靠 margin 折叠、原生 Column 不折叠）⇒ 原 SP_2(8)+8 过厚、玻璃块显得笨重。
      .padding({ left: 11, right: SP_3, top: SP_1, bottom: SP_1 })
      // 引用块：左侧 3px accent 竖条 + 半透明玻璃底（竖条必须用 border，见上）
      .backgroundColor(this.eff().glassBg)
      // 圆角对齐 web `index.css:569` `border-radius: 0 4px 4px 0`：**只有右侧**两角圆角，
      // 左侧贴 3px 竖条保持方角（原为四角 8vp ⇒ 竖条两端"翘"出圆角，读作描边而非结构边界）。
      .borderRadius({ topRight: R_SM, bottomRight: R_SM })
      .border({ width: { left: 3, top: 0, right: 0, bottom: 0 }, color: this.pal().accent })
    } else if (b.kind === MdBlockKind.List) {
      Column({ space: MD_LIST_ITEM_GAP }) {
        ForEach(b.items, (item: string, k: number) => {
          Row({ space: 6 }) {
            if (this.liChecked(b, k) >= 0) {
              // 任务列表（GFM）：勾选态用符号（**系统符号，禁 emoji/字符图标**）。
              // 对齐 web remark-gfm 的 checkbox；此前 `[ ]`/`[x]` 被当字面文本上屏（缺失）。
              SymbolGlyph(this.liChecked(b, k) === 1
                ? $r('sys.symbol.checkmark_circle_fill') : $r('sys.symbol.circle'))
                .fontSize(typeOf('type.callout').size)
                .fontColor([this.liChecked(b, k) === 1 ? this.pal().successText : colorOf(this.pal(), 'iconMuted')])
                .margin({ top: SPACE_HAIR })
                .flexShrink(0)
            } else {
              // ⛔ 对齐 web（GFM 的 start 语义）：有序项用**原始序号**，不再用「块内下标+1」——
              //   否则一旦块里混入其它层级/类型，编号就串（用户 2026-11-20 截图：3./4./5.）。
              Text(b.ordered ? `${this.liNumber(b, k)}.` : '•')
                .fontSize(typeOf('type.callout').size)
                .fontColor(this.pal().textSecondary)
                .margin({ top: SPACE_HAIR })
                .flexShrink(0)
            }
            // ⛔ P0（用户报「含列表项时该行最后若干字符超出屏宽」的真因）：
            //    `Inline(...)` 内部是 `.width('100%')` 的 `Text`，**直接放进 `Row` 里**
            //    ⇒ 子弹头宽度 + `space:6` 之外**还要再占满父 Row 的 100%** ⇒ 每行右侧稳定
            //    溢出 (`子弹头+6`)。正文段落无此病（495-509 已修同类：Text 在 Column 里，
            //    100% 即父宽）。修 = 用 `layoutWeight(1)` 容器吃掉"剩余宽度"，
            //    内层 Text 的 100% 于是 = 剩余宽 ✓（本仓既有范式：第 438/638 行）。
            Column() {
              this.Inline(item, this.pal().textPrimary, this.streaming && this.typing && isLast && k === b.items.length - 1)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
          // 逐项嵌套级别（不再用 `b.level` 首项级别 ⇒ 嵌套子列表真正缩进，对齐 web）
          .padding({ left: this.liLevel(b, k) * MD_LIST_INDENT })
        }, (item: string, k: number) => `${b.key}-li${k}#${item.length}#${item.length > 0 ? item.charAt(item.length - 1) : ''}`
          + ((this.streaming && isLast && k === b.items.length - 1)
            ? `@t${this.typing ? 1 : 0}@f${this.typing ? Math.round(this.fadeSettle * 20) : 20}` : ''))
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    } else if (b.kind === MdBlockKind.Table) {
      this.TableBlock(b)
    } else {
      this.Inline(b.text, this.pal().textPrimary, this.streaming && this.typing && isLast)
      // 图片：xbot 的图片引用是 cookie 鉴权端点（ArkUI Image(url) 不带 cookie）
      // ⇒ 由页面取字节，AuthImage 负责解码/显示/缓存；点按交给查看器。
      ForEach(imagesIn(b.text), (src: string, k: number) => {
        AuthImage({
          src: src,
          load: this.loadImage,
          onOpen: this.onImage,
          maxHeight: this.imageMaxHeight,
          theme: this.themeId(),
        })
      }, (src: string, k: number) => `${b.key}-img${k}`)
    }
  }

  /** 段落/引用/列表项的行内渲染（零条件分支：样式全部预计算）。
   *  `baseColor` 透传给 `inlineStyles`（引用传 textSecondary，其余传 textPrimary）。 */
  @Builder
  Inline(text: string, baseColor: string, fadeTail: boolean = false) {
    Text() {
      ForEach(
        fadeTail
          ? applyTrailingFade(inlineStyles(text, this.pal(), this.mdThemeNow(), baseColor), this.pal(), this.fadeSettle)
          : inlineStyles(text, this.pal(), this.mdThemeNow(), baseColor),
        (s: MdInlineStyle) => {
        Span(s.text)
          .fontSize(this.sz(s.size))
          .fontColor(s.color)
          .fontWeight(s.bold ? FontWeight.Bold : FontWeight.Normal)
          .fontStyle(s.italic ? FontStyle.Italic : FontStyle.Normal)
          .fontFamily(s.mono ? 'monospace' : 'sans-serif')
          // 行内码圆角胶囊（Span 的 backgroundColor 无圆角，改用 textBackgroundStyle 带 R_SM）
          .textBackgroundStyle({ color: s.bg, radius: R_SM })
          .decoration({
            type: s.strike ? TextDecorationType.LineThrough
              : (s.underline ? TextDecorationType.Underline : TextDecorationType.None),
            color: s.color,
          })
          // ── 链接可点击（P0#1）──────────────────────────────────────────────
          // 旧实现把链接渲染成"带下划线的彩色 Span"却**没有任何 onClick** ⇒ 链接根本点不开。
          // web 权威是渲染真 `<a target="_blank" href>`（`MarkdownRenderer.tsx:311-321`）；
          // 原生对应"交给系统按 viewData 打开"（与页面 `Index.ets:4543 openUrl` 同一手段）。
          // ⛔ Span 只支持 onClick/onHover 两个通用事件（SDK `span.d.ts:108-110`）。
          // 非链接 span 也挂 onClick，但内部判空为 no-op（ArkUI 无法在属性链里条件省略）。
          .onClick(() => {
            if (s.link.length > 0) {
              this.openLink(s.link);
            }
          })
      }, (s: MdInlineStyle, i: number) => fadeTail ? `sp-${i}-${s.text.length}-${s.color}` : `sp-${i}-${s.text.length}`)
    }
    // `fitContent`（用户气泡）⇒ 随内容收窄；否则撑满（助手正文）。
    .width(this.fitContent ? LayoutPolicy.wrapContent : '100%')
    .textAlign(TextAlign.Start)
    // 正文字行高显式（`MD_BODY_LEADING`=1.55 × `type.body` 15fp）——本仓此前正文**无一处**
    // `.lineHeight()`（`docs/REDESIGN.md §1.2`），行高由 ArkUI 默认值接管、不可控。
    .lineHeight(this.sz(typeOf('type.body').size) * MD_BODY_LEADING)
    // 断行策略（目标③/②，15b 定案）：**词边界优先**（`BREAK_WORD`），非恒劈词的 `BREAK_ALL`。
    //   ArkUI 语义（SDK `enums.d.ts:4244-4259` 原文）：非 CJK 文本"preferentially wraps lines at
    //   appropriate characters (for example, spaces). If no breakpoints are found, it breaks
    //   between any two characters."（= CSS `overflow-wrap:break-word`）；CJK 文本与 `NORMAL` 同效
    //   ⇒ 中文仍可逐字断（无回归）。旧值 `BREAK_ALL`（= CSS `word-break:break-all`）恒在任意字符断
    //   ⇒ 英文正文被劈词（装机截图实证 `co|ding` / `expl|ore` / `mar|kdown` / `decisio|n` /
    //   `Ne|ver`），违反 `docs/REDESIGN.md:326`（⛔ 禁止 `BREAK_ALL` 劈词）
    //   与 `UI-AUDIT-CHECKLIST.md:639`（多行正文 ⇒ `BREAK_WORD`）。
    //   ⚠️ 唯一风险 = "无空格超长 token（URL/路径/base64）是否仍撑宽父容器"（web 侧既有教训：
    //   `break-word` 对 flex 的 min-content 无效）。本站点已由**装机对照实验**定论（§21.44）。
    .wordBreak(WordBreak.BREAK_WORD)
  }

  /** 统一字号缩放入口（所有正文/标题/代码都经这里，避免漏改一处导致大小不一致）。 */
  private sz(n: number): number {
    return n * this.fontScale;
  }

  /**
   * 打开消息里的链接（P0#1）—— "点击后发生什么"：交给**系统按 viewData 打开**（浏览器/邮件客户端）。
   *
   * - 协议白名单复用 `core/msgops.resolveOpenable`（http/https/mailto，相对地址按 `linkBase` 解析）；
   * - 与页面 `pages/Index.ets:4543 openUrl` 同一手段（`startAbility({action:'ohos.want.action.viewData'})`）；
   * - 白名单拒绝（`javascript:`/`data:`/未知相对地址）⇒ **什么都不做**（不打开、不猜测）。
   *
   * ⚠️ 做成组件内自足实现（而非新增调用方回调）：避免为接线去改 `MessageRow/LiveTailView/Index`
   *   三个**并行 agent 正在改**的文件（冲突风险）；`linkBase` 已留作页面透传入口。
   */
  private openLink(href: string): void {
    // 基地址：显式 `linkBase`（页面透传）优先，否则用 HTTP 层注册的服务端 base
    // （`core/http.ets` 构造时 `setLinkBase`；全仓此前**零注入** ⇒ 相对链接恒打不开）。
    const base: string = this.linkBase.length > 0 ? this.linkBase : currentLinkBase();
    const abs: string = resolveOpenable(href, base);
    if (abs.length === 0) {
      return;
    }
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      ctx.startAbility({ action: 'ohos.want.action.viewData', uri: abs }).catch(() => {
        // 有意吞：`startAbility` 异步失败无处可提示（打开链接由系统选择器接管，用户已见系统 UI）；
        // 此处失败不改变页面状态 ⇒ 只吞。（同步异常由外层 try 记 `console.error`。）
      });
    } catch (e) {
      console.error('open link failed');
    }
  }

  /**
   * 代码块**语言条**底色：代码块本体与语法高亮（`wellOf(pal)` + `codeTokenColor`）已全面归口到
   * 当前应用主题色板（`#13` 视觉裁决），语言条必须与本体保持**同一明暗族**（`pal().surfaceAlt`），
   * 彻底杜绝浅色/极简白模式下「全黑语言条 + 近白底上浅灰不可见『复制』字」的撕裂。
   */
  private codeStripBg(): string {
    return this.pal().surfaceAlt;
  }

  /** 代码块语言条「复制」按钮前景色：与 `wellOf(pal)` 胶囊底恒满足 WCAG AA 对比度。 */
  private codeStripAction(): string {
    return this.pal().accentText;
  }

  @Builder
  CodeBlock(b: MdBlock) {
    Column() {
      Row({ space: SP_2 }) {
        // V5 IDE 级代码块头：等宽语言微胶囊 + 图标化复制按钮（全色板统一明暗族）
        Text(b.lang.length > 0 ? b.lang : 'code')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontFamily('monospace')
          .fontColor(this.pal().textSecondary)
          .padding({ left: 7, right: 7, top: 2, bottom: 2 })
          .backgroundColor(wellOf(this.pal()))
          .borderRadius(RADIUS_CHIP)
        Blank().layoutWeight(1)
        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.rectangle_on_rectangle'))
            .fontSize(12)
            .fontColor([this.codeStripAction()])
          Text(i18nT('复制'))
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.codeStripAction())
        }
        .padding({ left: 8, right: 8, top: 3, bottom: 3 })
        .backgroundColor(wellOf(this.pal()))
        .borderRadius(RADIUS_CHIP)
        .alignItems(VerticalAlign.Center)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => {
          try {
            const data: pasteboard.PasteData =
              pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, b.code);
            pasteboard.getSystemPasteboard().setData(data);
            this.onToast(copyLabel(i18nT('复制'), true));
          } catch (e) {
            console.error('copy failed');
          }
        })
      }
      .width('100%')
      .padding({ left: SP_2 + 2, right: SP_2 + 2, top: SP_2, bottom: SP_2 })
      .alignItems(VerticalAlign.Center)
      .backgroundColor(this.codeStripBg())
      .borderRadius({ topLeft: RADIUS_CARD, topRight: RADIUS_CARD })
      .border({ width: { bottom: STROKE_HAIRLINE }, color: hairlineOf(this.pal()) })

      // ── 代码区：Prism4j 高亮 + 溢出策略 ──────────────────────────────────────
      // 溢出（P0#2）：换行模式 ⇒ 词内折行；不换行模式 ⇒ **横向滚动**。
      // ⛔ 旧的 `maxLines(1000) + TextOverflow.Clip` 会**静默裁掉**超长行（丢数据）；
      //    web 权威 = `overflow-x-auto whitespace-pre`（`MarkdownRenderer.tsx:226`）。
      // 高亮（P0#3）：复用既有引擎（`core/highlight.ets`，Prism4j）+ `ToolPopover` 同一份
      //    语义色映射（`codeTokenColor`，对代码底做对比度护栏）⇒ 全 App 只有一套"代码"长相。
      // 四周内边距 = SP_3(12)：web `MarkdownRenderer.tsx:223` `<pre className="p-3 pt-7 …">` 的 `p-3`。
      if (codeOverflow(this.wrapCode) === MdOverflow.Scroll) {
        // 不换行：外层横向滚动；内层 Text **不设 width('100%')**（宽度 = 最长行宽 ⇒ 溢出即横滑）。
        Scroll() {
          Text() {
            ForEach(highlightCode(b.code, b.lang), (sp: HlSpan, si: number) => {
              Span(sp.text).fontColor(codeTokenColor(sp.key, this.pal(), this.mdThemeNow()))
            }, (sp: HlSpan, si: number) => `hl-${b.key}-${si}-${sp.text.length}`)
          }
          .wordBreak(WordBreak.NORMAL)
          .fontFamily('monospace')
          .fontSize(MD_CODE_SIZE)
          // 代码行高显式（`MD_CODE_LEADING`=1.5；等宽字需更紧但仍要可读）——旧实现无 `.lineHeight`。
          .lineHeight(MD_CODE_SIZE * MD_CODE_LEADING)
          .padding(SP_3)
          .textAlign(TextAlign.Start)
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Auto)
        .width('100%')
        // ⛔ H0 硬红（contrast-ux 复核 + 用户截图证据）：横向滚动区**自身必须 `clip`**，
        //    否则内容按最长行撑宽父级 ⇒ 整条消息列超出视口（`.width('100%')` 只在父级有确定宽时才是约束）。
        .clip(true)
        .align(Alignment.TopStart)
      } else {
        Text() {
          ForEach(highlightCode(b.code, b.lang), (sp: HlSpan, si: number) => {
            Span(sp.text).fontColor(codeTokenColor(sp.key, this.pal(), this.mdThemeNow()))
          }, (sp: HlSpan, si: number) => `hl-${b.key}-${si}-${sp.text.length}`)
        }
        .wordBreak(WordBreak.BREAK_ALL)
        .fontFamily('monospace')
        .fontSize(MD_CODE_SIZE)
        .width('100%')
        .padding(SP_3)
        .textAlign(TextAlign.Start)
      }
    }
    .width('100%')
    // ⛔ 横向溢出护栏（2026-10-11 用户截图：代码块长行把**整条消息列**撑出视口右缘）：
    //    Scroll 模式下内层 Text 的固有宽度 = 最长行宽 ⇒ 若容器不设上界/不裁剪，**父级**会被顶宽。
    //    `constraintSize({maxWidth:'100%'})` 把宽度锁死在父级（不参与"被内容反推"），`clip(true)`
    //    保证任何残余超宽只在块内被裁（横向滚动由内层 Scroll 负责）⇒ 绝不溢出。
    .constraintSize({ maxWidth: '100%' })
    .clip(true)
    // 代码块底 = `surface.well`(sunken)（`#13` 视觉裁决：视觉以设计系统为权威，不再跟随 md 主题底；
    // md 主题降级为"语法色覆盖项"，见 `docs/REDESIGN.md §7.9`）。圆角 = `RADIUS_CARD`、边 = 发丝。
    .backgroundColor(wellOf(this.pal()))
    .borderRadius(RADIUS_CARD)
    .border({ width: 1, color: hairlineOf(this.pal()) })
    .margin({ top: SP_1, bottom: SP_1 })
  }

  /**
   * 表格：**列数决定形态**。
   *
   * - ≤4 列：等宽网格（手机上每列仍可读）
   * - ≥5 列：堆叠成「字段: 值」—— 等宽网格在手机上会把每列压成 ~40dp 的**竖条**，
   *   中文完全不可读（实测真实会话里存在 5/7/8 列表格：`{2:544,3:490,5:267,4:218,8:6,7:5}`），
   *   这正是"渲染整个都是错乱的、完全用不了"的成因之一。
   *   堆叠形态只用 Column/Row/Text —— 都是真机已验证可渲染的构件（登录页已证明）。
   */
  /**
   * 表格单元格：**行内解析 + 列对齐**（对齐 web）。
   * web 的 `COMPONENTS` 只覆盖 `code`/`a`/`img`（`MarkdownRenderer.tsx:319-338`）⇒ `td`/`th` 走
   * react-markdown **默认渲染**（单元格内的 `**粗体**`/`` `码` ``/链接**照常解析**）；
   * GFM 列对齐（`remark-gfm`，`:31`）同理。原生此前用裸 `Text(cell)` ⇒ 单元格内标记**原样上屏**。
   * ⛔ 字号用 `MD_TABLE_SIZE`（单元格自己的尺度），不能用 `MdInlineStyle.size`（默认 15=正文）。
   */
  /**
   * 块公式 `$$…$$`（web `remark-math` + KaTeX 的 `math` 节点）。
   *
   * ⛔ 原生**没有 JS 引擎** ⇒ 不跑 KaTeX：结构与边界与 web 对齐（识别 / 去定界符 / 流式裁剪），
   *    排版降级为**等宽公式块**（左侧 accent 竖条 = "这是公式"的唯一视觉标识，与引用同族但更强调）。
   * ⛔ 绝不静默丢内容：正文原样显示（含 `\\` 换行），长公式按字符断行（宁可断也不裁）。
   */
  @Builder
  MathBlock(b: MdBlock) {
    Column() {
      // 长公式（矩阵/长下标）按**横滑**处理，与代码块「不换行」档同一策略：
      // ⛔ 不用 `BREAK_ALL` —— 公式被劈开就不可读了，且 `wordbreak_policy` 判据只允许
      //    MarkdownView 里 1 处 BREAK_ALL（= 代码块换行档）。
      Scroll() {
        Text(b.code)
          .fontSize(MD_CODE_SIZE)
          .lineHeight(MD_CODE_SIZE * MD_CODE_LEADING)
          .fontFamily('monospace')
          .fontColor(this.pal().textPrimary)
          // 显式断行策略（`markdown_code_overflow ★B2`：无 wordBreak 的站点必须进豁免台账；
          // 公式不属于短常量 ⇒ 用 BREAK_WORD：有空格处可折，超长不可断串交给外层横滑）
          .wordBreak(WordBreak.BREAK_WORD)
          .textAlign(TextAlign.Start)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Auto)
      .width('100%')
      // H0：横向滚动区自身必须裁剪，否则内容按最长行撑宽父级
      .clip(true)
      .align(Alignment.TopStart)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 11, right: SP_3, top: SP_2, bottom: SP_2 })
    .backgroundColor(this.eff().glassBg)
    .borderRadius({ topRight: R_SM, bottomRight: R_SM })
    .border({ width: { left: 3, top: 0, right: 0, bottom: 0 }, color: this.pal().accent })
  }

  @Builder
  TableCellSpan(text: string, ci: number, b: MdBlock, head: boolean) {
    Text() {
      ForEach(inlineStyles(text, this.pal(), this.mdThemeNow(), this.pal().textPrimary), (s: MdInlineStyle, i: number) => {
        Span(s.text)
          .fontSize(MD_TABLE_SIZE)
          .fontColor(s.color)
          .fontWeight((s.bold || head) ? FontWeight.Bold : FontWeight.Normal)
          .fontStyle(s.italic ? FontStyle.Italic : FontStyle.Normal)
          .fontFamily(s.mono ? 'monospace' : 'sans-serif')
          .textBackgroundStyle({ color: s.bg, radius: R_SM })
          .decoration({
            type: s.strike ? TextDecorationType.LineThrough
              : (s.underline ? TextDecorationType.Underline : TextDecorationType.None),
            color: s.color,
          })
          .onClick(() => {
            if (s.link.length > 0) {
              this.openLink(s.link);
            }
          })
      }, (s: MdInlineStyle, i: number) => `tc-${b.key}-${ci}-${i}-${s.text.length}`)
    }
    // ⚠️ 2026-10-12（15f 逐面评估）：本单元格原为 `BREAK_ALL`（与移动版同批误判）。归一到
    // `BREAK_WORD`：web 权威 `.markdown-body { word-break: break-word }`（`web/src/index.css:538`）
    // 被 `th/td` 继承且**表格未覆盖** ⇒ 单元格就是 break-word；`BREAK_ALL` 会把正常词劈成
    // `impor|t()`（用户 2026-10-12 报「丑」的形态之一）。
    .wordBreak(WordBreak.BREAK_WORD)
    .fontSize(MD_TABLE_SIZE)
    .fontColor(this.pal().textPrimary)
    .textAlign(this.ta(alignOf(b.aligns, ci)))
    .layoutWeight(1)
    .padding({ left: MD_TABLE_CELL_X, right: MD_TABLE_CELL_X, top: MD_TABLE_CELL_Y, bottom: MD_TABLE_CELL_Y })
  }

  /** 列对齐码（`0`=左 / `1`=中 / `2`=右）⇒ `TextAlign`。 */
  private ta(n: number): TextAlign {
    if (n === 1) { return TextAlign.Center; }
    if (n === 2) { return TextAlign.End; }
    return TextAlign.Start;
  }

  @Builder
  TableBlock(b: MdBlock) {
    Column() {
      if (useTableGrid(b.header.length)) {
        Row() {
          ForEach(b.header, (h: string, k: number) => {
            this.TableCellSpan(h, k, b, true)
          }, (h: string, k: number) => `${b.key}-th${k}`)
        }
        .width('100%')
        .backgroundColor(this.pal().surfaceAlt)
        .borderRadius({ topLeft: R_LG, topRight: R_LG })
        .padding({ left: 2, right: 2 })

        ForEach(b.rows, (row: string[], ri: number) => {
          Row() {
            ForEach(row, (cell: string, ci: number) => {
              this.TableCellSpan(cell, ci, b, false)
            }, (cell: string, ci: number) => `${b.key}-td${ri}-${ci}`)
          }
          .width('100%')
          .border({ width: { top: 1 }, color: hairlineOf(this.pal()) })
        }, (row: string[], ri: number) => `${b.key}-tr${ri}`)
      } else {
        Row({ space: SP_1 }) {
          // 图标走系统符号（项目纪律：禁 emoji/字符图标；`square_grid_2x2` 语义 = 网格/表格，
          // 已在仓内其它处使用过，符号名已核实存在于 sys.symbol 资源）。
          SymbolGlyph($r('sys.symbol.square_grid_2x2'))
            .fontSize(ICON_SM).fontColor([this.pal().textSecondary])
            .flexShrink(0)
          Text(`表格（${b.header.length} 列 · ${b.rows.length} 行）`)
            .fontSize(11).fontColor(this.pal().textSecondary)
            // 依据：本站点内容是**纯数字标签**（列/行计数，无 URL/长 token）；本文件"正文级 Text"自
            // 15b 起已统一为 `BREAK_WORD`（旧注释"一律 BREAK_ALL"已失效）⇒ 本站点随之归一。
            .wordBreak(WordBreak.BREAK_WORD)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ left: 8, right: 8, top: 6, bottom: 4 })

        ForEach(b.rows, (row: string[], ri: number) => {
          Column({ space: 3 }) {
            ForEach(tableRowFields(b.header, row), (f: TableField, fi: number) => {
              Row({ space: 6 }) {
                Text(f.label)
                  // ⛔ 层级纪律（2026-10-11 审计）：这里是**阶梯里的 caption 档值(12)** 却写成字面量
                  //    ⇒ 绕过排版阶梯。改为走档（同号 ⇒ 1.0 下视觉零变化，但换档/审计都跟着走）。
                  .fontSize(typeOf('type.caption').size).fontColor(this.pal().textSecondary)
                  .constraintSize({ minWidth: 84 })
                  // ⚠️ 2026-10-12（15f「逐面评估」—— 15b 的遗留项）：本站点原为 `BREAK_ALL`，理由写的是
                  // "`BREAK_WORD` 对无空格超长串无效"，**该理由是错的**：15b 已用 SDK 原文（`enums.d.ts:4244-4259`
                  // "If no breakpoints are found, it breaks between any two characters"）+ 装机实证
                  // （长 token `knowledge/ohos-cann-11m-npu.md` 在 `BREAK_WORD` 下正常换行）证伪。
                  // 且 **web 权威同口径**：`.markdown-body { word-break: break-word }`（`web/src/index.css:538`）
                  // 被 `th/td` **继承**且表格未覆盖 ⇒ web 表格单元就是 break-word ⇒ 原生用 `BREAK_ALL`
                  // 属**与权威分歧**，窄列会把正常词劈成 `impor|t()`。
                  .wordBreak(WordBreak.BREAK_WORD)
                Text(f.value)
                  // 同 label（见上条）：与 web `.markdown-body` 的 break-word 同口径，⛔ 不用 `BREAK_ALL`
                  .wordBreak(WordBreak.BREAK_WORD)
                  .fontSize(MD_TABLE_SIZE).fontColor(this.pal().textPrimary)
                  .layoutWeight(1)
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)
            }, (f: TableField, fi: number) => `${b.key}-s${ri}-${fi}`)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 8, right: 8, top: 6, bottom: 6 })
          .border({ width: { top: ri === 0 ? 0 : 1 }, color: hairlineOf(this.pal()) })
        }, (row: string[], ri: number) => `${b.key}-sr${ri}`)
      }
    }
    .width('100%')
    .border({ width: 1, color: hairlineOf(this.pal()) })
    .borderRadius(R_LG)
    .clip(true)
    .margin({ top: SP_1, bottom: SP_1 })
  }

  /**
   * 标题字号（h1..h4）—— 取自**唯一尺度源** `core/design.ets:mdHeadings()`（24/20/17/15），
   * 不再用组件私有凹口值（旧 `20/18/16/15`）。h4 == 正文（web `1em` 原义）。
   */
  private headingSize(level: number): number {
    const hs: MdHeading[] = mdHeadings();
    for (let i = 0; i < hs.length; i++) {
      if (hs[i].level === level) {
        return hs[i].size;
      }
    }
    return hs[hs.length - 1].size;
  }

  /** 列表项 k 的嵌套级别（数组长度兜底 ⇒ 老数据/异常不越界）。 */
  private liLevel(b: MdBlock, k: number): number {
    return k < b.itemLevels.length ? b.itemLevels[k] : b.level;
  }

  /** 列表项 k 的**显示序号**（有序项优先用原始号  ⇒ 2；缺省回落块内下标+1）。 */
  private liNumber(b: MdBlock, k: number): number {
    const n: number = k < b.itemNumbers.length ? b.itemNumbers[k] : 0;
    return n > 0 ? n : k + 1;
  }

  /** 列表项 k 的勾选态（`-1` = 非任务项）。 */
  private liChecked(b: MdBlock, k: number): number {
    return k < b.itemChecked.length ? b.itemChecked[k] : -1;
  }
}
