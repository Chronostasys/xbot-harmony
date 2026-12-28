/**
 * live 进行中块（web 的 `LiveIteration` 同构）。
 *
 * ⚠️ 为什么单独成组件（真机教训）：打字机是 20Hz 的高频状态。若放在页面级 @State，
 * 每一拍都会让**整页**重跑 build（列表/合成器/系统 spinner 全被牵连）⇒ 用户看到
 * "spinner 半秒才动一次、卡得要死"。把它收进这个小组件后，高频刷新只重建这一棵子树。
 *
 * 打字机语义（用户明确要求）：
 *   · **正文任何时候都逐字**；追赶算法与 web 相同（50ms 一拍、gap/3、CJK 半速）；
 *   · **思考折叠时只让数字跳动**（不逐字）；**展开时逐字**；
 *   · 正文是 Markdown，逐字裁剪要按拍重解析整段文本（贵）⇒ 推进每拍做，
 *     **上屏节奏按文本长度自适应**（≤300 码点每拍；更长每 N 拍，N=ceil(len/300)）。
 */
import { ToolProgress  } from '../core/types';
import {
  FADE_SETTLE_MS, GLIDE_TICK_MS, GlideStep, advanceGenChars, advanceGlide, clipRunes, isCJK, isTyping, runeCount, toRunes,
} from '../core/typewriter';
import { pillView, resolveByKeys } from '../core/streammerge';
import { Palette, paletteOf, Effects, effectsOf, shadowRadiusOf } from '../core/theme';
import { BUBBLE } from '../core/bubble';
import { R_MD, R_XL, R_LG, SP_1, SP_2, SP_5, FS_CAPTION } from '../core/tokens';
import {
  ELEV_OVERLAY, GAP_PILL, INSET_PILL_Y, POPOVER_W_OVERFLOW, PRESS_OPACITY, RADIUS_CARD, RADIUS_FULL, RADIUS_PILL,
  SPACE_HAIR, SPACE_SM, SPACE_XS, SPACE_XXS, STROKE_HAIRLINE, STROKE_RAIL, elevationColorOf, surfaceFillOf,
  SURFACE_CHIP, HIT_TARGET_MIN, PILL_HALF_W,
} from '../core/design';
import { animBase } from './anim';
import { MarkdownView } from './MarkdownView';
import { ThinkingLine } from './ThinkingLine';
import { AssistantOrb, ORB_MODE_THINKING, ORB_MODE_TOOL, ORB_MODE_SECONDARY } from './AssistantOrb';
import { ToolPill, statusColorOf } from './ToolVisual';
import { extractDiffStats } from '../core/diffparse';
import { extractToolFilePath, formatApplyPatchPillLabel } from '../core/filelang';
import { formatWriteArtifactPillParam } from '../core/turnartifact';
import { SyntheticCard } from './SyntheticCard';
import { GenuiPanelCard } from './GenuiPanelCard';
import { genuiCardSubtitle, genuiCardTitle, genuiCode, genuiRenderable } from '../core/genui';
import { LlmErrorNotice } from './LlmErrorNotice';
import { isSyntheticToolName } from '../core/synthhints';
import { shouldShowThinking } from '../core/pillflow';
import { looksLikeLlmError } from '../core/llmerror';
import { reasoningKey } from '../core/reasoningopen';
import { uiIsScrolling, appIsPaused, tailIsPaused } from '../core/listfollow';
import { ST_GENERATING, isLiveStatus, isToolInProgress, renderKind, statusChip } from '../core/toolstatus';
import { AnsiSpan, ansiPaletteOf, ansiSpansIfAny } from '../core/ansi';
import { ToolDetailVM, toolDetailVM, ToolOverflowList, ToolPopoverCard } from './ToolPopover';
import { t as i18nT } from '../core/i18n';

/** 单工具浮层宽度（对齐 web 浮层 430px；手机端收窄）。 */
const LT_POP_W: number = 320;
/** "+N" 溢出浮层宽度（web 无对应；手机端窄板）。 */
const LT_OVER_W: number = 300;
/**
 * 旗舰在飞指示器（光球）的直径 —— 取**尺度 token** `SP_5`（20vp）。
 *
 * 为什么是 token 而不是裸数字：`AssistantOrb` 内部的全部几何都按 `size` 等比缩放
 * （`unit = s / ORB_DEFAULT_SIZE`，见 `AssistantOrb.draw()`），其默认 22vp 只是调校基准；
 * 20vp 与 22vp 相差 9%，不产生失真，却让尺寸落回设计系统的尺度表（见 `core/tokens.ets`）。
 */
const LT_ORB_SIZE: number = SP_5;
/** 光球相位种子：与同屏其它实例错开（本波同屏至多一枚，为多实例预留）。 */
const LT_ORB_SEED: number = 7;
/**
 * 单次打字机**追赶上限**（码点）。
 *
 * 休眠/后台期间 SSE 会一次回放大量文本；若从旧 `vis` 逐字追（50ms/字）会边追边渲染
 * 越来越长的 Markdown ⇒ 用户看到「恢复后打字机卡顿、和刚启动完全不一样」。
 * 超过上限直接快进到末尾附近，只让最后一段走打字机。
 */
const LT_MAX_CATCHUP: number = 240;
/**
 * 打字机**正文长度上限**：仅保护超长单块正文；思考长度与正文**完全解耦**（否则思考 >2000 字
 * 会直接关停正文打字机与 AGY 淡入 —— P0 回归根因之一）。
 */
const LT_TYPEWRITER_MAX_RUNES: number = 6000;
/** 思考打字机上限（折叠态只驱动整数计数，极轻）。 */
const LT_REASON_TYPEWRITER_MAX_RUNES: number = 20000;
/**
 * 首次挂载时的逐字回放阈值：新回合首帧常带 10~80 字符的初始 chunk，≤120 字从 0 起
 * 逐字淡入；>120 字（如滚动离屏后重新挂载到已生成很长的 live 块）直接显示当前全文、
 * 仅对后续增量打字机，兼顾首字 AGY 淡入与无感重挂。
 */
const LT_MOUNT_ANIMATE_MAX: number = 120;

@Component
export struct LiveTailView {
  /**
   * 在飞正文/思考/工具（**@Prop 直投**）。
   *
   * ⛔ 2026-10-21 回滚说明：曾改成 `@ObjectLink LiveTailState` + `onDidBuild` 同步，
   *   实测出现「光球动画与『思考 N 字』一起静止数秒、N 卡在 3/39」的 P0（用户亲报，
   *   打字时不定时复现）⇒ 回到**此前长期验证过的**值投递通道（页面按投递节流写 @State，
   *   本组件 `@Prop @Watch('onSource')`）。⛔ 不要再为了"省一次页面 rebuild"改回持有者：
   *   正确性/流畅性优先于那一次 rebuild。
   */
  @Prop @Watch('onSource') text: string = '';
  @Prop @Watch('onSource') reasoning: string = '';
  @Prop @Watch('onToolsChange') tools: ToolProgress[] = [];
  /** 应用是否在后台（官方性能规范 §3：后台必须挂起非必要定时器/动画） */
  @Prop @Watch('onSource') paused: boolean = false;
  /**
   * 回前台代数（AppStorage）—— 休眠期间系统会冻结 setInterval；已有 LazyForEach 行又拿不到
   * 新的 `paused` @Prop。页面每次 pause/resume 递增，本组件收到后重建/停止 timer，
   * 否则会出现"休眠后打字机卡顿、重启 App 才恢复"（用户 2026-10-20 亲报）。
   */
  @StorageLink('xbotTailEpoch') @Watch('onTailEpoch') tailEpoch: number = 0;
  /** 显式主题覆盖（测试/独立预览）；生产走 `appTheme` 全局订阅（页面不传）。 */
  @Prop theme: string = 'dark';
  /**
   * 全局主题**订阅**（生产唯一真源）—— 与 MessageRowView/UserBubbleView/MarkdownView 同根因：
   * live 行虽在 `LazyForEach` 之外（本组件通常随页面 build 重建），但为与其它主题消费者**同一机制**
   * 并覆盖"live 行进 LazyForEach"的边界，这里也自行订阅 AppStorage。
   */
  @StorageProp('appTheme') appTheme: string = '';
  /** Markdown 主题 id（透传给 MarkdownView，只影响代码块/行内码配色）。 */
  @Prop mdTheme: string = 'vscode-dark';
  @Prop fontScale: number = 1;
  @Prop wrapCode: boolean = true;
  onImage: (src: string) => void = (src: string) => {
  };
  loadImage: (src: string) => Promise<ArrayBuffer> = async (s: string) => {
    return new ArrayBuffer(0);
  };
  /**
   * **在飞 pill 打开时按需取详情**（用户 2026-10-28：「最后一个完成的工具看不到详情」）。
   *
   * ⛔ 根因：一轮**最后一次**迭代通常还挂在 `live`（提交只来轻快照或尚未提交），而 onDetail
   *   旧实现只补 `t.blocks`；同时这条渲染路径（`LiveTailView` 自带 popup）**从不通知页面去拉详情**
   *   ⇒ 该 pill 恒无参数/输出。⇒ 打开浮层时回调页面（走 `toggleToolByKey` → `fetchIterationDetail`）。
   */
  /** 打开原生文件预览器（页面注入 `openFiles + openFsFile`）。 */
  onOpenFile: (path: string) => void = (path: string) => {
  };
  onNeedDetail: (iter: number, name: string, toolIter?: number) => void = (iter: number, name: string, toolIter?: number) => {
  };
  onToolLongPress: (name: string) => void = (name: string) => {
  };
  /**
   * 打开 **GenUI（`display_html`）面板**（页面负责建分享 + 落 `WebSurface` URL）。
   * 在飞面板 ⇒ 先落一个卡片（可见性），点开由 web 自己的 shareRenderer 渲染
   * （依据见 `core/genui.ets` 头注释）。
   */
  onOpenGenui: (code: string, title: string) => void = (code: string, title: string) => {
  };
  /**
   * GenUI 面板「分享」chip（web `genui/index.tsx:122-181` ShareablePanel 对等物）——
   * 与 `onOpenGenui` 同一透传链：上层（页面）建分享并带回 URL；空串 = 失败（卡片落 error 可重试）。
   */
  onShareGenui: (code: string, title: string) => Promise<string> = (code: string, title: string): Promise<string> => {
    return Promise.resolve('');
  };
  /** 复制反馈落地（页面品牌 toast；**透传**给内部 `MarkdownView` —— B6 落点统一）。 */
  onToast: (msg: string) => void = () => {
  };
  /**
   * 「转后台」动作（页面注入：RPC `promote_shell` + toast）—— 透传给工具浮层卡片
   * （`ToolPopoverCard.onPromote`）。用户插话「跟 web 一样支持 promote shell to background」。
   */
  /** 异步取详情（浮层批量取数要 await；页面注入真实实现，默认空）。 */
  onEnsureToolDetailAsync: (iter: number, name: string, toolIter?: number) => Promise<void> =
    (iter: number, name: string, toolIter?: number): Promise<void> => Promise.resolve();

  onPromoteShell: (callId: string) => Promise<string> = async (callId: string) => {
    return '';
  };
  /**
   * 是否渲染旗舰「思考中 / 生成中」光球（`components/AssistantOrb`）。
   *
   * 默认 `true` ⇒ 与接线前行为一致（只是把在飞指示升级为光球）。
   * 这是**设置开关的接线缝**：`core/settings.ets` 的 `orbEnabled(settings)` → 由
   * `MessageRowView` 投递（`pages/**` 与 `MessageRow.ets` 本波禁改 ⇒ 端到端投递见移交项）。
   */
  @Prop orb: boolean = true;
  /**
   * live 当前**在飞迭代**的归属（`turnID` + 迭代号）—— 与 committed 侧（`MessageRow.row.turnID`
   * + `it.iteration`）**同构**，供 `reasoningKey()` 构造同一个共享键（live↔committed 展开态互通）。
   */
  @Prop turnID: number = 0;
  @Prop iteration: number = 0;

  @State vis: number = 0;
  @State visReason: number = 0;
  /** AGY 尾羽溶入进度（0 = 活跃流式羽化；0→1 = 追平后 360ms 丝滑溶入 100% 实墨）。 */
  @State fadeSettle: number = 1;
  /** 工具 `generating` 数字滚动帧号（仅当某工具 gen_chars 正在平滑滚动追赶时递增）。 */
  @State genRollTick: number = 0;
  private textCarry: number = 0;
  private reasonCarry: number = 0;
  private fadeSettleStartMs: number = 0;
  private genVisMap: Map<string, number> = new Map<string, number>();
  private genTargetMap: Map<string, number> = new Map<string, number>();
  /** 当前**浮层**对应的 live pill 下标（-1 = 无）—— 对齐 web：点 pill 弹浮层，不内联展开。 */
  @State popIdx: number = -1;
  private popReqGen: number = 0;
  /** 全局工具浮层互斥键（与 IterBlocksView 同源）。 */
  @StorageLink('xbotActiveToolPop') @Watch('onGlobalToolPop') activeToolPop: string = '';
  private myPopToken: string = '';

  private onGlobalToolPop(): void {
    if (this.activeToolPop !== this.myPopToken) {
      if (this.popIdx >= 0) {
        this.popIdx = -1;
      }
      if (this.overOpen) {
        this.overOpen = false;
        this.overList = [];
      }
      this.myPopToken = '';
    }
  }
  /** "+N" 溢出浮层开关。 */
  @State overOpen: boolean = false;
  /** 打开「+N」浮层那一刻捕获的 hidden 快照（浮层只渲染它；徽标在打开期间也用它 ⇒ 两者恒等）。 */
  @State overList: ToolProgress[] = [];
  /** 溢出列表数据持有者（`@Observed`/@ObjectLink ⇒ 源变 UI 变）。 */

  // 2026-10-17：打字机光标已整体移除（用户要求：不单独闪；逐字显示即效果）
  // ⇒ `caretAlpha` 状态与每拍计算一并删除（否则是"算了但没人消费"的死代码，
  //   仍会让判据误以为存在第二个呼吸源）。
  private runes: string[] = [];
  private reasonRunes: string[] = [];
  private timer: number = -1;
  // ⛔ 审计确证（fe-render-1 #1）：`shownText()` 的"安全回退"判据必须是
  //   **"打字机从未启动过"**，不能是 **"此刻没有定时器"** —— 暂停（滚动/浮层/后台）此前会
  //   stopTimer ⇒ 回退分支立刻把正文换成**全文**（行高跳涨）⇒ 恢复后 vis 仍是旧值
  //   ⇒ 正文又**缩回去重打**。这就是用户亲报的「滚动时高度不断抖动」。
  private startedText: boolean = false;
  private startedReason: boolean = false;
  private skip: boolean = false;
  private advanceTick: number = 0;
  /** 最近一次 tick 的时间；用于识别"定时器被系统冻结后，新迭代来了却仍沿用旧 timer"。 */
  private lastTickAtMs: number = 0;
  private lastTextLen: number = -1;
  private lastReasonLen: number = -1;

  /** 生效主题：生产走订阅，缺失时回落显式覆盖（单一口径，不产生两个真源）。 */
  private themeId(): string {
    return this.appTheme.length > 0 ? this.appTheme : this.theme;
  }

  private pal(): Palette {
    return paletteOf(this.themeId());
  }

  /** 视觉效果 token（玻璃/光晕/渐变/层级）—— 由色板派生，跨主题自动一致。 */
  private eff(): Effects {
    return effectsOf(this.pal());
  }

  /** 工具是否处于"在飞"（运行/生成中）—— 决定发光。判定收敛在 `core/toolstatus`。 */
  private live(t: ToolProgress): boolean {
return isLiveStatus(this.kind(t));
  }

  /**
   * 光球运行态（`AssistantOrb.orbMode`）。
   *
   * 在飞视觉语言的**优先级表**（见 `docs/DESIGN-SYSTEM.md §8`）：
   *   ① 任一工具在飞 ⇒ `tool`（光球=主高亮：轨道偏移+状态色）
   *   ② 只有思考在流（无工具、无正文）⇒ `secondary`（**让位**：`思考 N 字` 才是主高亮）
   *   ③ 其余在飞（正在写正文 / 刚起头）⇒ `thinking`
   * ⚠️ 只给"稳定信号"（工具在飞 ∥ 内容存在）。**不**把打字机每拍状态接进来 —— 那会让光球
   *   以 ≤20Hz 频率重建 Canvas 组件（新建 `RenderingContextSettings` + `setInterval`）。
   * ⚠️ `idle` **不在这里判**：它需要"多久没动静"（时间），父组件没有也不该有那个定时器
   *   ⇒ 交给光球按 `orbBeat` 自判（见其 `effectiveMode`，静默窗与 `思考 N 字` 同源）。
   */
  private orbMode(): string {
    if (this.hasLiveTool()) {
      return ORB_MODE_TOOL;
    }
    return this.thinkingIsPrimary() ? ORB_MODE_SECONDARY : ORB_MODE_THINKING;
  }

  /** 是否有工具在飞（稳定信号：整段工具执行期不变）。 */
  private hasLiveTool(): boolean {
    for (let i = 0; i < this.tools.length; i++) {
      if (this.live(this.tools[i])) {
        return true;
      }
    }
    return false;
  }

  /**
   * 「有工具在飞」—— **含 `pending`**（web `isToolInProgress`，`statusVisual.ts:20-22`）。
   *
   * ⛔ **只服务思考领读**（`thinkingIsPrimary` 的 `!hasToolInProgress`）：web 认为"哪怕工具还在
   *    排队，机器也已在干活" ⇒ 不该把眼睛引到「思考 N 字」。**不改 `live()`**（那是个 pill 的
   *    扫光/光球判据，`pending` 必须安静 —— 见 `core/toolstatus.ets:statusColorRole` 的 ⛔）。
   *    2026-10-11 修（WEB-PARITY §12-C）：此前用 `hasLiveTool()`（= `isLiveStatus`，不含 pending）
   *    ⇒ pending 窗口的领读身份与 web **相反**。
   */
  private hasToolInProgress(): boolean {
    for (let i = 0; i < this.tools.length; i++) {
      if (isToolInProgress(this.kind(this.tools[i]))) {
        return true;
      }
    }
    return false;
  }

  /**
   * 此刻**主高亮源**是不是 `思考 N 字` 行。
   *
   * 判据对齐 web 的 `reasoningInProgress`（`LiveIteration.tsx:186`）：
   * `streaming && phase === 'thinking' && !hasStreamContent && !hasToolInProgress`
   * ⇒ 原生等价物 = **有思考、无正文、无在飞工具**。
   * 只有这种"机器只在想、还没开始写"的窗口，眼睛才该落在思考行的字数上；其余时刻光球领读。
   */
  private thinkingIsPrimary(): boolean {
    return !this.hasToolInProgress() && this.reasoning.length > 0 && this.text.length === 0;
  }

  /**
   * 降级（reduce motion）—— **整组在飞动效的唯一开关**。
   *
   * 同一个值同时决定：光球是否停表（`AssistantOrb.reduceMotion`）、打字机光标是否呼吸
   * （固定 1 = 常亮）。**一个来源，两处生效**，不允许某个元素单独"还在动"。
   * （本波起 `思考 N 字` 已无动效 ⇒ 无需在此关断；它只是静态颜色，见 `ThinkingLine` 文件头。）
   * ⚠️ 本工程 `compatibleSdkVersion 21`：系统查询 `accessibility.isAnimationReduceEnabledSync()`
   *   是 **@since 23**（`sdk …/api/@ohos.accessibility.d.ts:658`）⇒ **当前拿不到系统值**，
   *   这里作为接线点暂时恒 false；将来 SDK 抬到 23 时只改这一个方法体。
   */
  private reduceMotion(): boolean {
    return false;
  }

  /**
   * 光球活动心跳（`AssistantOrb.orbBeat`）：正文+思考的**码点长度和**。
   *
   * 只在"内容真的前进"时变化 ⇒ 光球据此把静默计时重置；工具期内容不前进也无妨
   * （那时 `orbMode === 'tool'`，光球不判静默）。复用已算好的码点表（`runes/reasonRunes`），
   * 本方法只是两次 `.length`，零额外开销。
   */
  private orbBeat(): number {
    return this.runes.length + this.reasonRunes.length;
  }

  /**
   * 语义状态档 —— **一律以后端 `status` 为准**。
   *
   * ⛔ 不做任何"私有改判"（曾试过把 `pending` 当执行中，已回退）：工具有些并行、有些串行
   *   （服务端整批先建为 `pending`，各 goroutine 启动时逐条翻 `running`），`pending` 就是
   *   真的排队 —— 私自改判会让"排队"这一档消失，反而失真（用户 2026-10-10 明确要求
   *   「以后端数据为准」）。
   */
  private kind(t: ToolProgress): string {
return renderKind(t.status, t.exit_code, true);
  }

  /** 工具数字滚动唯一键（同一生成中调用跨帧稳定）。 */
  private toolGenKey(t: ToolProgress): string {
    const cid: string = t.call_id !== undefined && t.call_id.length > 0 ? t.call_id : t.name;
    const it: number = t.iteration !== undefined ? t.iteration : 0;
    return `${cid}#${it}`;
  }

  /** 生成中工具当前应当显示的平滑滚动字数。 */
  private shownGenChars(t: ToolProgress): number | undefined {
    if (this.kind(t) !== ST_GENERATING) {
      return t.gen_chars;
    }
    const target: number = t.gen_chars !== undefined && t.gen_chars > 0 ? t.gen_chars : 0;
    if (target <= 0) {
      return t.gen_chars;
    }
    const k: string = this.toolGenKey(t);
    const vis: number | undefined = this.genVisMap.get(k);
    return vis !== undefined && vis > 0 ? vis : target;
  }

  /** 是否有任一 generating 工具的字数正在平滑滚动追赶。 */
  private rollingGenChars(): boolean {
    let rolling: boolean = false;
    this.genTargetMap.forEach((target: number, k: string) => {
      const cur: number = this.genVisMap.get(k) ?? 0;
      if (target > 0 && cur < target) {
        rolling = true;
      }
    });
    return rolling;
  }

  /** 工具列表变化：同步 generating 工具的目标字数并按需启动 30fps 数字滚动追赶。 */
  onToolsChange(): void {
    // ⛔ 硬不变量（用户要求：「如果出现了工具，工具前的 content 必须完整」）：
    //   一旦本迭代出现工具调用，工具前的说明正文必然已经结束，立即全量吐完并实墨定格，
    //   绝不允许打字机滞后导致工具上方残留半截文字。
    if (this.tools.length > 0 && this.runes.length > 0) {
      if (this.vis < this.runes.length) {
        this.vis = this.runes.length;
      }
      this.textCarry = 0;
      this.fadeSettle = 1;
      this.fadeSettleStartMs = 0;
    }
    const activeKeys: Set<string> = new Set<string>();
    for (let i = 0; i < this.tools.length; i++) {
      const t: ToolProgress = this.tools[i];
      if (this.kind(t) !== ST_GENERATING) {
        continue;
      }
      const k: string = this.toolGenKey(t);
      activeKeys.add(k);
      const target: number = t.gen_chars !== undefined && t.gen_chars > 0 ? t.gen_chars : 0;
      this.genTargetMap.set(k, target);
      const prevVis: number | undefined = this.genVisMap.get(k);
      if (prevVis === undefined) {
        // 首次观测到带字数的 generating 工具：从较小值起步平滑滚上去（视觉连续滚动）
        this.genVisMap.set(k, target > 12 ? Math.max(1, Math.floor(target * 0.15)) : target);
      } else if (prevVis > target) {
        this.genVisMap.set(k, target);
      }
    }
    const stale: string[] = [];
    this.genTargetMap.forEach((_v: number, k: string) => {
      if (!activeKeys.has(k)) {
        stale.push(k);
      }
    });
    for (let i = 0; i < stale.length; i++) {
      this.genTargetMap.delete(stale[i]);
      this.genVisMap.delete(stale[i]);
    }
    if (this.timer >= 0 && this.lastTickAtMs > 0 && Date.now() - this.lastTickAtMs > 500) {
      this.stopTimer();
    }
    this.syncTimer();
  }

  /** 状态 chip 文案（空 = 无 chip；generating 使用 30fps 平滑滚动字数；running 带时长）。 */
  private chip(t: ToolProgress): string {
    return statusChip(this.kind(t), t.exit_code, this.shownGenChars(t), t.elapsed_ms);
  }

  /** pill 展示文本（名称/标签，**不含**状态 badge —— 状态由 chip 表达）。 */
  private labelText(t: ToolProgress): string {
    return t.label !== undefined && t.label.length > 0 ? t.label : t.name;
  }

  /**
   * live pill 标签的 **ANSI span**（与 committed 侧 `MessageRow.toolLabelSpans()` **同款**：同一
   * `core/ansi` 入口 + 同一取色函数 ⇒ live/committed 视觉一致）。
   * ⛔ 无转义 ⇒ 空数组 ⇒ `ToolPill` 走**原纯文本路径**（逐字节不变）。
   */
  private toolLabelSpans(t: ToolProgress): AnsiSpan[] {
    const s: AnsiSpan[] | null = ansiSpansIfAny(this.labelText(t), ansiPaletteOf(this.pal()));
    return s !== null ? s : [];
  }

  /** 编辑类工具 Diff 新增行数（>0 才在胶囊尾部展示 `+N`）。 */
  private toolDiffAdds(t: ToolProgress): number {
    return extractDiffStats(t.name, t.tool_hints, t.detail, t.summary, t.diff_adds, t.diff_dels, t.args).adds;
  }

  /** 编辑类工具 Diff 删除行数（>0 才在胶囊尾部展示 `-M`）。 */
  private toolDiffDels(t: ToolProgress): number {
    return extractDiffStats(t.name, t.tool_hints, t.detail, t.summary, t.diff_adds, t.diff_dels, t.args).dels;
  }

  /** 文件类工具目标路径（供 ToolPill 渲染文件语言徽标）。 */
  private toolFilePath(t: ToolProgress): string {
    return extractToolFilePath(t.name, t.label, t.args, t.summary, t.tool_hints);
  }

  aboutToAppear(): void {
    this.onSource();
    this.onToolsChange();
    // ── 若已有工具，工具前正文必须完整实墨；否则首帧小 chunk 从 0 起逐字淡入 ──
    if (this.tools.length > 0 || this.runes.length > LT_MOUNT_ANIMATE_MAX) {
      this.vis = this.runes.length;
      this.fadeSettle = 1;
    } else if (this.runes.length > 0) {
      this.vis = 0;
      this.startedText = true;
      this.fadeSettle = 0;
      this.fadeSettleStartMs = 0;
    }
    if (this.reasonRunes.length > LT_MOUNT_ANIMATE_MAX) {
      this.visReason = this.reasonRunes.length;
    } else if (this.reasonRunes.length > 0) {
      this.visReason = 0;
      this.startedReason = true;
    }
    this.syncTimer();
  }

  aboutToDisappear(): void {
    this.stopTimer();
  }

  /** 源文本变化：重算码点表 + 按需启动追赶（正文与思考上限**彻底解耦**）。 */
  onSource(): void {
    if (this.text.length !== this.lastTextLen) {
      this.lastTextLen = this.text.length;
      this.runes = toRunes(this.text);
    }
    if (this.reasoning.length !== this.lastReasonLen) {
      this.lastReasonLen = this.reasoning.length;
      this.reasonRunes = toRunes(this.reasoning);
    }
    const textOver: boolean = this.runes.length > LT_TYPEWRITER_MAX_RUNES;
    const reasonOver: boolean = this.reasonRunes.length > LT_REASON_TYPEWRITER_MAX_RUNES;
    if (this.tools.length > 0 || textOver) {
      this.vis = this.runes.length;
      this.textCarry = 0;
      this.startedText = false;
      this.fadeSettle = 1;
      this.fadeSettleStartMs = 0;
    } else {
      // 新回合文本可能变短；避免 vis 越界。
      if (this.vis > this.runes.length) {
        this.vis = this.runes.length;
      }
      // 休眠回放的大跳变：快进到末尾附近，避免逐字追几千字卡顿。
      if (this.runes.length - this.vis > LT_MAX_CATCHUP) {
        this.vis = this.runes.length - LT_MAX_CATCHUP;
      }
      if (this.typingText()) {
        this.startedText = true;
        this.fadeSettle = 0;
        this.fadeSettleStartMs = 0;
      }
    }
    if (reasonOver) {
      this.visReason = this.reasonRunes.length;
      this.startedReason = false;
    } else {
      if (this.visReason > this.reasonRunes.length) {
        this.visReason = this.reasonRunes.length;
      }
      if (this.reasonRunes.length - this.visReason > LT_MAX_CATCHUP) {
        this.visReason = this.reasonRunes.length - LT_MAX_CATCHUP;
      }
      if (this.typingReason()) {
        this.startedReason = true;
      }
    }
    // 新迭代/恢复后：timer 句柄可能仍是系统冻结前的旧值；用最后 tick 时间判定失活，强制换新 timer。
    if (this.timer >= 0 && this.lastTickAtMs > 0 && Date.now() - this.lastTickAtMs > 500) {
      this.stopTimer();
    }
    this.syncTimer();
  }

  /** 后台/回前台切换：系统可能冻结过 setInterval ⇒ 必须 stop/start 一个新 timer。 */
  private onTailEpoch(): void {
    // ⛔ 不能只 syncTimer：旧 timer 句柄仍 >=0（系统冻结了回调）⇒ syncTimer 会认为
    //    “已在跑”而直接 return，于是恢复后仍是那个被节流的定时器（用户实测打字机卡顿）。
    this.stopTimer();
    this.syncTimer();
  }

  private typingText(): boolean {
    if (this.tools.length > 0) {
      return false;
    }
    return isTyping(this.vis, this.runes.length);
  }

  /**
   * 思考打字机是否在追赶 —— **不看展开态**。
   *
   * web `LiveIteration` 的 `reasoningStreaming = isLive`（与展开无关），字数由
   * `rw.visibleChars` 平滑增长：**思考折叠时只有数字在跳动**（展开才逐字）。
   * 此前这里要求 `reasonOpen` ⇒ 折叠时定时器不启动 ⇒ **数字不跳、只在结束时突变**
   * （用户 2026-10-10 实测：「新迭代反复显示思考 N 字符、不会变化，直到思考彻底完成后
   * 跳变为真实值」）。
   */
  private typingReason(): boolean {
    return isTyping(this.visReason, this.reasonRunes.length);
  }

  /** 思考字数（对齐 web `reasoningCount`：追赶中显示**可见**字数，否则全长）。 */
  private reasonCount(): number {
    return this.typingReason() ? this.visReason : this.reasonRunes.length;
  }

  private syncTimer(): void {
    // 后台挂起：不推进、不重渲染（回前台时 @Watch 重新拉起）
    // 正文与思考上限独立判断，且工具 generating 数字滚动也可驱动同一 30fps 定时器（零额外定时器）。
    const textOver: boolean = this.runes.length > LT_TYPEWRITER_MAX_RUNES;
    const reasonOver: boolean = this.reasonRunes.length > LT_REASON_TYPEWRITER_MAX_RUNES;
    if (textOver) {
      this.startedText = false;
      this.fadeSettle = 1;
    }
    if (reasonOver) {
      this.startedReason = false;
    }
    const wantText: boolean = !textOver && (this.typingText() || this.fadeSettle < 1);
    const wantReason: boolean = !reasonOver && this.typingReason();
    const wantGenRoll: boolean = this.rollingGenChars();
    const on: boolean = !tailIsPaused() && (wantText || wantReason || wantGenRoll);
    if (on && this.timer < 0) {
      if (!textOver && this.typingText()) {
        this.startedText = true;
        this.fadeSettle = 0;
        this.fadeSettleStartMs = 0;
      }
      if (!reasonOver && this.typingReason()) {
        this.startedReason = true;
      }
      this.lastTickAtMs = Date.now();
      this.timer = setInterval(() => {
        this.tick();
      }, GLIDE_TICK_MS);
      return;
    }
    if (!on && this.timer >= 0) {
      this.stopTimer();
    }
  }

  private stopTimer(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  private tick(): void {
    if (tailIsPaused()) {
      this.lastTickAtMs = Date.now();
      return;
    }
    const now: number = Date.now();
    const dtSec: number = this.lastTickAtMs > 0 ? (now - this.lastTickAtMs) / 1000 : GLIDE_TICK_MS / 1000;
    this.lastTickAtMs = now;

    // 思考：30fps 连续指数滑行（不跳帧）
    if (this.runes.length <= LT_TYPEWRITER_MAX_RUNES || this.reasonRunes.length <= LT_REASON_TYPEWRITER_MAX_RUNES) {
      if (this.reasonRunes.length <= LT_REASON_TYPEWRITER_MAX_RUNES && this.typingReason()) {
        const rc: number = this.reasonRunes.length > 0
          ? this.reasonRunes[Math.min(this.visReason, this.reasonRunes.length - 1)].codePointAt(0) as number : 0;
        const rs: GlideStep = advanceGlide(this.visReason, this.reasonRunes.length, this.reasonCarry, dtSec, isCJK(rc));
        this.reasonCarry = rs.carry;
        if (rs.visible !== this.visReason) {
          this.visReason = rs.visible;
        }
      } else {
        this.reasonCarry = 0;
      }
    }

    // 正文：30fps 连续指数滑行 + AGY 液态墨迹尾羽溶入
    if (this.runes.length <= LT_TYPEWRITER_MAX_RUNES && this.typingText()) {
      const tc: number = this.runes.length > 0
        ? this.runes[Math.min(this.vis, this.runes.length - 1)].codePointAt(0) as number : 0;
      const ts: GlideStep = advanceGlide(this.vis, this.runes.length, this.textCarry, dtSec, isCJK(tc));
      this.textCarry = ts.carry;
      if (this.fadeSettle !== 0) {
        this.fadeSettle = 0;
      }
      this.fadeSettleStartMs = 0;
      if (ts.visible !== this.vis) {
        this.vis = ts.visible;
      }
    } else {
      this.textCarry = 0;
      if (this.fadeSettle < 1) {
        if (this.fadeSettleStartMs === 0) {
          this.fadeSettleStartMs = now;
        }
        const rawT: number = Math.min(1, (now - this.fadeSettleStartMs) / FADE_SETTLE_MS);
        // 三次缓出（cubic-bezier(0.22, 1, 0.36, 1) 近似）：先快后慢柔滑定格
        const eased: number = 1 - Math.pow(1 - rawT, 3);
        this.fadeSettle = rawT >= 1 ? 1 : eased;
      }
    }

    // 工具 generating 字数：30fps 平滑数字滚动追赶
    let genChanged: boolean = false;
    this.genTargetMap.forEach((target: number, k: string) => {
      const cur: number = this.genVisMap.get(k) ?? 0;
      if (target > 0 && cur < target) {
        const next: number = advanceGenChars(cur, target, dtSec);
        if (next !== cur) {
          this.genVisMap.set(k, next);
          genChanged = true;
        }
      }
    });
    if (genChanged) {
      this.genRollTick = this.genRollTick + 1;
    }

    const doneText: boolean = this.runes.length > LT_TYPEWRITER_MAX_RUNES || (!this.typingText() && this.fadeSettle >= 1);
    const doneReason: boolean = this.reasonRunes.length > LT_REASON_TYPEWRITER_MAX_RUNES || !this.typingReason();
    if (doneText && doneReason && !this.rollingGenChars()) {
      if (this.vis < this.runes.length) {
        this.vis = this.runes.length;
      }
      if (this.visReason < this.reasonRunes.length) {
        this.visReason = this.reasonRunes.length;
      }
      this.stopTimer();
    }
  }

  /** 可见正文（安全回退：定时器未跑或已有工具 ⇒ 全文，绝不让内容不可见或残缺）。 */
  private shownText(): string {
    if (this.tools.length > 0 || !this.startedText || this.vis >= this.runes.length) {
      return this.text;
    }
    return clipRunes(this.text, this.vis);
  }

  private shownReason(): string {
    if (!this.startedReason || this.visReason >= this.reasonRunes.length) {
      return this.reasoning;
    }
    return clipRunes(this.reasoning, this.visReason);
  }

  /**
   * 工具状态色 —— **唯一配色表**在 `components/ToolVisual.ets:statusColorOf`（语义角色 → 主题色）。
   *
   * ⛔ 本组件**不再**自带第二套"状态→颜色"判据（批次22 审计：全项目曾有 **4 份**实现，
   *   其中 `killed` 在 live 浮层被画成**绿色**）。状态→文案同理 —— 一律走 `core/toolstatus`
   *   的 `statusChip`（见 `chip()`）；本文件原先的 `badge()`/`label()` 已删。
   */
  private color(t: ToolProgress): string {
    return statusColorOf(this.kind(t), this.themeId());
  }

  // ── 工具 pill 折叠 / 浮层（对齐 web `MergedPills` + `LazyPillPopover`）──────────

  /** 假工具（注入型通知）—— 摘出 pill 行，改渲染为卡片（判据在 `core/synthhints`）。 */
  private synthList(): ToolProgress[] {
    const out: ToolProgress[] = [];
    for (let i = 0; i < this.tools.length; i++) {
      if (isSyntheticToolName(this.tools[i].name)) { out.push(this.tools[i]); }
    }
    return out;
  }

  /** 真工具的过滤结果缓存（按 `this.tools` 数组身份）—— `pillView` 靠数组身份记忆化，
   *  每帧新建数组会让它每次都全量重算（折叠 + 去重），且 `+N` 的三处取数必须命中同一份。 */
  private realMemo: WeakMap<ToolProgress[], ToolProgress[]> = new WeakMap<ToolProgress[], ToolProgress[]>();

  /** 真工具（非假工具）—— pill 折叠只作用于它们。 */
  private realList(): ToolProgress[] {
    const hit: ToolProgress[] | undefined = this.realMemo.get(this.tools);
    if (hit !== undefined) {
      return hit;
    }
    const out: ToolProgress[] = [];
    for (let i = 0; i < this.tools.length; i++) {
      if (!isSyntheticToolName(this.tools[i].name)) { out.push(this.tools[i]); }
    }
    this.realMemo.set(this.tools, out);
    return out;
  }

  /** 直出的 pill（≤8 全量；>8 前 7 枚）。 */
  private shownList(): ToolProgress[] {
    return pillView(this.realList()).shown;
  }

  /** `+N` 的 N（收起枚数）—— 浮层打开期间与浮层里那一份**同长**（见 `badgeN`）。 */
  private hideN(): number {
    return pillView(this.realList()).hideCount;
  }

  /** 徽标实际显示的数字：浮层开着 ⇒ 用捕获快照的长度（否则会出现"数字比列表多 1"）。 */
  private badgeN(): number {
    return this.overOpen && this.overList.length > 0 ? this.overList.length : this.hideN();
  }

  /** 当前浮层对应的工具（按下标从 shown 里取 —— 与 pill 的下标一致）。 */
  private popTool(): ToolProgress | undefined {
    const shown: ToolProgress[] = this.shownList();
    return this.popIdx >= 0 && this.popIdx < shown.length ? shown[this.popIdx] : undefined;
  }

  private popVM(): ToolDetailVM {
    const t: ToolProgress | undefined = this.popTool();
    const c: string = t !== undefined ? this.color(t) : this.pal().textMuted;
    const b: string = t !== undefined ? this.chip(t) : '';
    return toolDetailVM(t, c, b);
  }

  /** 单工具浮层内容（对齐 web `ToolPopoverDetail`）。 */
  @Builder
  ToolPopBody() {
    ToolPopoverCard({
      vm: this.popVM(),
      theme: this.themeId(),
      // 转后台（仅进行中的 Shell 显示；判据在卡片内 = `core/toolshell.canPromoteShell`）
      onPromote: (callId: string) => {
        return this.onPromoteShell(callId);
      },
      onOpenFile: (path: string) => {
        this.popIdx = -1;
        this.onOpenFile(path);
      },
    })
  }

  /** "+N" 徽标：被收起的工具枚数（点击弹溢出全量列表）。 */
  @Builder
  OverflowBadge() {
    Text(`+${this.badgeN()}`)
      .constraintSize({ minHeight: HIT_TARGET_MIN })
      .fontSize(FS_CAPTION)
      // 可点（点开溢出全量浮层）⇒ 弱档 `textMuted` 在 porcelain 对 chip 仅 2.27:1 < 3 ⇒ 用达标档 `textSecondary`
      .fontColor(this.pal().textSecondary)
      .padding({ left: SP_2, right: SP_2, top: INSET_PILL_Y + 1, bottom: INSET_PILL_Y + 1 })
      .margin({ top: GAP_PILL, bottom: GAP_PILL, right: GAP_PILL * 2 })
      // 展开态底 = `surface.raised`（RUNG_RAISED）—— ⛔ 原为 `pal().surfaceHi`（RUNG_ACTIVE）：
      // porcelain 下 `textSecondary` 压它仅 **4.337 < AA 4.5**（文字 role，FS_CAPTION=12）。
      // `surface.raised` porcelain = **4.696 ✓**（light/dark/aurora/nebula 均达标）。
      // 语义 = 比常态 `surface.chip`(sunken) **抬升一档**；⛔ 不再用 `surfaceHi`（porcelain 不达标）。
      // ⚡ 2026-10-20 丝滑动画：展开/收起时背景色缓动
      .animation(animBase())
      .backgroundColor(this.overOpen ? surfaceFillOf(this.pal(), 'surface.raised') : surfaceFillOf(this.pal(), SURFACE_CHIP))
      .borderRadius(RADIUS_PILL)
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      .onClick(() => {
        const next: boolean = !this.overOpen;
        this.overOpen = next;
        // ⛔ 与徽标同刻：捕获这一份 hidden，浮层只渲染它（列表不随流式逐帧变）。
        this.overList = next ? pillView(this.realList()).hidden : [];
      })
      .bindPopup(this.overOpen, {
        builder: this.OverflowPopBody,
        placement: Placement.Bottom,
        enableArrow: false,
        mask: false,
        // 浮层三件套走设计系统口径（C4 续）：面 = `surface.overlay`；圆角 = 语义档；柔影 = token。
        popupColor: surfaceFillOf(this.pal(), 'surface.overlay'),
        radius: RADIUS_CARD,
        shadow: { radius: shadowRadiusOf(this.pal(), 'overlay'), color: elevationColorOf(this.pal(), ELEV_OVERLAY), offsetX: 0, offsetY: 0 },
        width: LT_OVER_W,
        onWillDismiss: (action: DismissPopupAction) => {
          this.overOpen = false;
        },
      })
  }

  /** "+N" 溢出浮层内容：被收起的工具全量列表。 */
  @Builder
  OverflowPopBody() {
    ToolOverflowList({
      // 成员冻结（`overList`）+ 数据保鲜（按身份取当前在飞列表里的最新对象）
      tools: this.overList,
      theme: this.themeId(),
      live: true,
      // 打开即批量取详情（用户口径）；子组件 await 后自增代数刷新自己。
      onEnsure: (iter: number, name: string, toolIter?: number): Promise<void> => {
        return this.onEnsureToolDetailAsync(iter, name, toolIter);
      },
      onOpenFile: (path: string) => {
        this.overOpen = false;
        this.onOpenFile(path);
      },
    })
  }

  build() {
    // `gap-1`（web `LiveIteration` 的 `flex flex-col gap-1`）—— 思考/正文/工具之间 4px
    Column({ space: BUBBLE.blockInnerGap }) {
      // ── 旗舰「思考中 / 生成中」指示器（光球）────────────────────────────────────
      // 在飞视觉语言的**唯一主角**（见 `docs/DESIGN-SYSTEM.md §8`）：同屏**只有它一个动效**。
      //
      // ⛔ 光球挂载的判据 = 「本组件被挂载」本身（**不是**打字机每拍状态）：
      //   · `MessageRowView` 只在 live 行末尾在飞块**确有内容**时才建 `LiveTailView`
      //     （`MessageRow.ets:301-303 hasLiveContent` → `:387-389`）；
      //   · 回合离开 live 路径时页面清空 `liveText/liveReasoning/liveTools`
      //     （`pages/Index.ets:3420-3446 syncLiveTail`）⇒ 本组件被删除 ⇒ 光球随之消失。
      //   ⇒ 挂载 ⟺ 尾部确有在飞信号（与 `core/streammerge.ets:360 rowHasInFlightSignal`
      //     同源）⇒ **已提交/历史迭代不走这条路径，永远不会出现光球**。
      //
      // ⛔ 位置（2026-10-11 真机修正）：光球**不再**独占块首一行 —— 那是"消息中间飘着一个
      //    spinner"的根源（用户截图 ②）。改为：
      //     ① 有思考行 ⇒ 光球作该行的**前导图元**（并进 `ThinkingLine` 同一行，取代灯泡）
      //        —— web 的在飞指示本就是思考行自身（其 label 微光），从不是"行上方另挂一个"；
      //     ② 无思考行（正在写正文 / 工具在飞 / 刚起头）⇒ 光球才独占块首一行（回退位）。
      //   ⇒ 两种情形光球都在块首/行首，视觉锚点一致，不"跳"。
      //
      // 性能取舍（为什么**不**做"每帧 @State 推进"，也不把可见性绑到 `typingText()`）：
      //   · 绑打字机状态 ⇒ 该状态流式期以 ≤20Hz 翻转（每拍追平/落后），每次翻转都会
      //     **卸载再重建** Canvas 组件（`new RenderingContextSettings` + `setInterval`）
      //     ⇒ 抖 + 浪费，正是要避免的那种卡顿；
      //   · 绑挂载生命周期 ⇒ 一个在飞块内 Canvas 与定时器**只创建一次**；30fps 的
      //     `clearRect + 重绘` 全发生在 `AssistantOrb` 自己的画布里（其 `draw()`），
      //     **不产生任何 ArkUI 树重建**；父组件 20Hz 的重建只用**同值**重新求值这里的
      //     `if` 与 `@Prop` ⇒ 复用既有节点，画布不受打扰（思考行内的光球同理：`@Prop label`
      //     每拍变化驱动 ThinkingLine 重建，但光球的 `@Prop` 同值 ⇒ 复用节点）。
      //   · 后台（`paused`）⇒ 光球按契约**立即停表**并画一帧静息态（官规 §3）。
      if (this.reasoning.length > 0) {
        // ⛔ 必须是**组件**（`@Prop` 值变化通道）——带参 `@Builder` 的参数是"调用那一刻的快照"，
        //    其子树**不随参数重建**（docs/ARKTS-GOTCHAS §4）⇒ 症状正是用户 2026-10-10 报的：
        //    字数卡住不变、打字机不推进、**点它无法展开**。
        ThinkingLine({
          label: i18nT('思考 {{count}} 字').replace('{{count}}', String(this.reasonCount())),
          body: this.shownReason(),
          stateKey: reasoningKey(this.turnID, this.iteration),
          theme: this.themeId(),
          // 领读身份（只改色、不呼吸）—— 见 `thinkingIsPrimary()`
          live: this.thinkingIsPrimary(),
          // 旗舰光球作本行**前导图元**：同屏唯一动效（`orb` = 设置开关，缺省开）
          orb: this.orb,
          orbMode: this.orbMode(),
          orbBeat: this.orbBeat(),
          paused: this.paused,
          reduceMotion: this.reduceMotion(),
          onToggle: () => {
            // 展开态已由 ThinkingLine 自身写共享 store（`core/reasoningopen`）——
            // 这里只做 live 侧附带动作（打字机计时刷新）。
            this.syncTimer();
          },
        })
      } else if (this.orb) {
        // ⛔ 用户 2026-10-28：「思考中可能和运行中工具一起出现」。有运行中工具时不显示这条
        //    "思考中"（工具 pill 已在表达"正在干活"）；判据唯一真源 = core/pillflow。
        // 无思考行时（正在写正文 / 工具在飞 / 刚起头）：光球仍作在飞指示，独占块首一行。
        // 与思考行内的光球**同值同种子**（尺寸/相位一致）⇒ 思考到来时"就地长出文字"，不跳位置/尺寸。
        if (shouldShowThinking(this.text, this.reasoning, this.tools)) {
        Row() {
          AssistantOrb({
            theme: this.themeId(),
            orbSize: LT_ORB_SIZE,
            active: true,
            paused: this.paused,
            seed: LT_ORB_SEED,
            // 运行态（优先级表见 `orbMode()`：tool > secondary(让位) > thinking）
            orbMode: this.orbMode(),
            // 活动心跳（正文+思考的码点长度和）—— 光球据此在静默 >640ms 后转入 idle
            orbBeat: this.orbBeat(),
            // 降级：整组唯一开关（同一值也决定光球是否停表、光标是否呼吸）
            reduceMotion: this.reduceMotion(),
          })
        }
        .padding({ left: SP_1 })
        }
      }
      if (this.text.length > 0) {
        Column({ space: SPACE_HAIR }) {
          if (looksLikeLlmError(this.shownText())) {
            // 在飞正文已是 LLM 失败文本 ⇒ 摘要行 + 可展开详情（判据与渲染同源，同 MessageRow）。
            LlmErrorNotice({ text: this.shownText(), theme: this.themeId() })
          } else {
            MarkdownView({
              text: this.shownText(),
              onImage: this.onImage,
              loadImage: this.loadImage,
              // B6：复制反馈落点**透传**页面品牌 toast（同 `MessageRow` 的两处 MarkdownView）。
              onToast: this.onToast,
              fontScale: this.fontScale,
              wrapCode: this.wrapCode,
              theme: this.themeId(),
              mdTheme: this.mdTheme,
              // 在飞正文 = 流式：未闭合的 `$$`/`$` 尾部要裁掉（web `MarkdownRenderer.tsx:516` 同款）
              streaming: true,
              typing: this.tools.length === 0 && (this.typingText() || this.fadeSettle < 1),
              fadeSettle: this.tools.length > 0 ? 1 : this.fadeSettle,
            })
          }
          // 打字机光标已移除（用户要求：光标单独占一行闪烁→去掉光标，打字机逐字显示即效果）
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      if (this.tools.length > 0) {
        Column({ space: SPACE_XXS }) {
          // ── 假工具（注入型通知）⇒ 卡片（在飞时尤其可能是 `user_interrupt`）─────────
          ForEach(this.synthList(), (t: ToolProgress) => {
            SyntheticCard({ tool: t, theme: this.themeId() })
          }, (t: ToolProgress) => `lt-syn#${t.name}#${t.call_id !== undefined ? t.call_id : ''}`)
          // ── 真工具：每工具一枚 pill；>8 枚时前 7 枚 + "+N"（对齐 web `MergedPills`）──
          if (this.shownList().length > 0 || this.badgeN() > 0) {
            // 方案 A：统一零缩进双列精密胶囊网格，与 committed 块逐像素同源对齐。
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.shownList(), (t: ToolProgress, i: number) => {
                // ── GenUI（`display_html`）⇒ **面板卡**（不是 pill）────────────────
                if (genuiRenderable(t)) {
                  GenuiPanelCard({
                    title: genuiCardTitle(t),
                    subtitle: genuiCardSubtitle(t),
                    code: genuiCode(t),
                    live: this.live(t),
                    theme: this.themeId(),
                    onOpen: (code: string, title: string) => {
                      this.onOpenGenui(code, title);
                    },
                    onShare: (code: string, title: string): Promise<string> => {
                      return this.onShareGenui(code, title);
                    },
                  })
                  .margin({ top: GAP_PILL, bottom: GAP_PILL, right: GAP_PILL * 2 })
                } else {
                Stack() {
                  // 与 committed 块**共用同一套 pill 视觉**（状态标记 + 名称 + 状态 chip）。
                  // ⛔ 组件（@Prop 值变化通道）—— 带参 @Builder 会冻在第一帧（状态永不更新）。
                  ToolPill({
                    label: t.name === 'WriteArtifact' && formatWriteArtifactPillParam(t).length > 0
                      ? `WriteArtifact ${formatWriteArtifactPillParam(t)}`
                      : formatApplyPatchPillLabel(t.name, this.labelText(t), t.args, t.summary, t.tool_hints),
                    toolName: t.name,
                    filePath: this.toolFilePath(t),
                    // live pill 也逐 span 上色（与 committed 侧同款 ⇒ live/committed 视觉一致）
                    labelSpans: this.toolLabelSpans(t),
                    kind: this.kind(t),
                    chip: this.chip(t),
                    diffAdds: this.toolDiffAdds(t),
                    diffDels: this.toolDiffDels(t),
                    live: this.live(t),
                    selected: this.popIdx === i,
                    theme: this.themeId(),
                  })
                }
                // 统一精密双列半宽网格（PILL_HALF_W），单枚同样保持半宽，绝不撑满整行或居中偏移
                .width(PILL_HALF_W)
                .margin({
                  top: GAP_PILL,
                  bottom: GAP_PILL,
                  right: (i % 2 === 1) ? 0 : GAP_PILL * 2,
                })
                .clip(true)
                .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                .onClick(() => {
                  // 点 pill **弹浮层**（对齐 web），再点同枚 = 关闭；先等详情取回再打开。
                  const opening: boolean = this.popIdx !== i;
                  this.popReqGen++;
                  const myGen: number = this.popReqGen;
                  if (!opening) {
                    this.popIdx = -1;
                    return;
                  }
                  this.onNeedDetail(this.iteration, t.name, t.iteration);
                  this.onEnsureToolDetailAsync(this.iteration, t.name, t.iteration)
                    .catch((): void => {
                    })
                    .then((): void => {
                      if (this.popReqGen !== myGen) {
                        return;
                      }
                      this.popIdx = i;
                      this.myPopToken = `lt#${this.turnID}#${this.iteration}#${i}#${myGen}`;
                      this.activeToolPop = this.myPopToken;
                    });
                })
                .bindPopup(this.popIdx === i, {
                  builder: this.ToolPopBody,
                  placement: Placement.Bottom,
                  enableArrow: false,
                  mask: false,
                  // 浮层三件套走设计系统口径（C4 续）：面 = `surface.overlay`；圆角 = 语义档；柔影 = token。
                  popupColor: surfaceFillOf(this.pal(), 'surface.overlay'),
                  radius: RADIUS_CARD,
                  shadow: { radius: shadowRadiusOf(this.pal(), 'overlay'), color: elevationColorOf(this.pal(), ELEV_OVERLAY), offsetX: 0, offsetY: 0 },
                  width: POPOVER_W_OVERFLOW,
                  onWillDismiss: (action: DismissPopupAction) => {
                    this.popIdx = -1;
                  },
                })
                .gesture(LongPressGesture().onAction(() => {
                  this.onToolLongPress(t.name);
                }))
                }
              }, (t: ToolProgress, i: number) => `lt-${i}#${t.name}#${t.call_id !== undefined ? t.call_id : ''}`
                + `#${t.status !== undefined ? t.status : ''}#${t.gen_chars !== undefined ? t.gen_chars : 0}#${this.shownGenChars(t) !== undefined ? this.shownGenChars(t) : 0}#${this.genRollTick}`)
              if (this.badgeN() > 0) {
                this.OverflowBadge()
              }
            }
            .width('100%')
          }
        }
        .width('100%')
      }
    }
    // ⚠️ **无自己的气泡 chrome**（无背景/边框/圆角/外边距）：它是「同气泡内最后一个
    //    迭代块」的内容渲染器 —— 气泡由外层 MessageRowView.AssistantBlock 提供。
    //    （真机 bug ②「live 迭代是单独的气泡」的根治点：此前它自带 chrome 且是独立
    //    ListItem，于是画成第二个气泡。）
    .width('100%').alignItems(HorizontalAlign.Start)
  }
}
