/**
 * MessageNav — 「用户消息导航」（web `web/src/components/agent/MessageUserNav.tsx` 同构）。
 *
 * ── 形态（以 web 为准，**不是**侧条 / 上下按钮）────────────────────────────────
 *   消息区**右上角**一枚 32×32 的悬浮小按钮（web `absolute right-2 top-2 z-10`），
 *   点击展开用户消息列表面板（web 是 hover 展开 + click 持久展开；**原生无 hover**
 *   ⇒ 等价为点击切换 + 点浮层外收起 —— 与 `ContextRing` / `ToolVisual` 的浮层同款写法）。
 *   条目 = 序号 `01/02…` + 用户消息（2 行截断）+ 同 turn 首个 assistant 回复（1 行截断）。
 *
 * ── 显示条件 ──────────────────────────────────────────────────────────────────
 *   **< 2 个用户锚点 ⇒ 整个导航不存在**（web `:138` `if (turns.length < 2) return null`）——
 *   由 `core/msgindex.ets:shouldShowNav` 唯一判定 ⇒ 未满足时**不产出任何节点**。
 *
 * ── 当前项高亮 ────────────────────────────────────────────────────────────────
 *   `activeSeq`（1-based，0=无）由页面用 `core/msgindex.ets:nearestSeq(userRowIndexes,
 *   visibleStart)` 算出（= web `:82-89` 的 `visibleStart + ACTIVE_ANCHOR_ROWS` 容差判定）；
 *   高亮样式 = `bg-accent/10`（web `:190`）。面板打开时滚到 active 条目（web `:129-136`
 *   把它居中 ⇒ 这里 `scrollToIndex(seq-1, CENTER)`）。
 *
 * ── 边界行为 ──────────────────────────────────────────────────────────────────
 *   web 无"上一个/下一个"按钮（**不自己造形态**）；前/后跳转的边界语义在
 *   `core/msgindex.ets:prevSeq/nextSeq`（**不环绕**，与 `activeSeq` 的 clamp 同源）。
 *
 * ⛔ 会变的内容（activeSeq / anchors / open）一律走**真 `@Component` + `@Prop`/`@State`**：
 *   带参 `@Builder` 的参数是"调用那一刻的快照"、其子树不随参数重建（docs/ARKTS-GOTCHAS §4）
 *   ⇒ 高亮会卡在首帧。条目因此是**独立 `@Component`**（`NavItemView`），不是带参 @Builder。
 * ⛔ 颜色只用 `pal()/eff()` 语义色，尺度只用 `core/tokens.ets`，动效用 `components/anim.ets`
 *   —— **禁硬编码 hex / 时长**。
 */
import { Effects, effectsOf, Palette, paletteOf, shadowRadiusOf } from '../core/theme';
import { SP_1 } from '../core/tokens';
import { withAlpha } from '../core/bubble';
import {
  ELEV_OVERLAY, RADIUS_CHIP, RADIUS_FULL, HIT_TARGET_MIN, SPACE_XS, SPACE_XL,
  colorOf, elevationColorOf, surfaceFillOf,
} from '../core/design';
import { fs, lh, fw } from './SettingsRows';
import { animFast, animBase } from './anim';
import { NavAnchor, seqLabel, shouldShowNav, userTextOrPlaceholder } from '../core/msgindex';
import { SearchHit, isEmptyQuery, hitOffsetInSnippet } from '../core/rowsearch';
import { HistoryTurnOutline } from '../core/types';
import { t as i18nT } from '../core/i18n';

/**
 * 导航高亮序号（1-based，0=无）的 **AppStorage 键** —— 详见下面 `activeSeq` 的注释。
 * ⛔ 两端必须用**同一个常量**（页面写入 / 本组件订阅）；⛔ 不许任一端写字符串字面量。
 */
export const NAV_ACTIVE_SEQ_KEY: string = 'navActiveSeq';

/**
 * ⛔ 视觉盒边长 = 32（web `size-8`）；**命中区**靠**真实 44×44 外层布局盒**（= `HIT_TARGET_MIN`），
 *    不再用 `responseRegion` 外扩 —— 真机实测（SDK21）负偏移外扩**无效**（见 `AGENTS.md` GOTCHAS）。
 */
const BTN: number = 32;
/** 图标边长（web `ListTree size-4` = 16px）。 */
const ICON: number = 16;
/** 面板宽度（web `w-[min(20rem,calc(100vw-1.5rem))]`；手机取 20rem = 320px）。 */
const PANEL_W: number = 320;
/** 面板最大高度（web `max-h-[60vh]`；屏 ≈949vp ⇒ 收敛到 420，不遮满屏）。 */
const PANEL_MAX_H: number = 420;
/** 按钮常态不透明度（静息低存在感，避免压住右侧消息/工具胶囊）。 */
const BTN_IDLE_ALPHA: number = 0.4;
/** accent 底纹不透明度（web `bg-accent/10`）—— 展开态与按压态共用同一档底纹。 */
const ACCENT_TINT: number = 0.10;
const BTN_BG_ALPHA: number = 0.80;
/** 面板内边距（web `p-1.5` = 6px）。⚠️ 报备：无 6 档。 */
const PANEL_PAD: number = 6;
/** 条目纵向内边距（web `py-1.5` = 6）。⚠️ 报备：无 6 档（横向走 `SPACE_XS`，缩进走 `SPACE_XL`）。 */
const ITEM_PAD_Y: number = 6;

/**
 * 面板里**一个条目**的可观察数据（`@ObjectLink` 目标）。
 *
 * ⛔ 为什么需要它（本波修的 §12 #18）：`active` 变化若靠 **ForEach key 变化** 驱动重建
 *   （旧实现：key 含 `A|w`），滚动时 `activeSeq` 每变一次就要**销毁+重建**两项 ⇒ 闪动。
 *   web `MessageUserNav.tsx:175` 的 key 恒为 `turn.seq`、只切 className。
 *   ArkUI 的等价机制 = 把会变的字段放进 `@Observed class`、子组件用 `@ObjectLink` 观察
 *   —— **key 恒定**（身份 = rowIndex#seq）而**内容仍能穿透**（属性变更通知子组件重渲染）。
 */
@Observed
class NavRow {
  /** 1-based 序号（面板显示 `01`/`02`…）。 */
  seq: number = 1;
  /** 该用户消息在行列表中的下标（跳转目标）。 */
  rowIndex: number = 0;
  /** 序号文字（`seqLabel(seq)` 预算，避免 build 内重复拼串）。 */
  seqText: string = '';
  /** 用户消息全文（显示 2 行截断）。 */
  userText: string = '';
  /** 同 turn 首个 assistant 回复（1 行截断；空 ⇒ 不显示该行）。 */
  assistantText: string = '';
  /** 是否为"当前可视"条目（高亮 `bg-accent/10`）。**变化不换 key**（@ObjectLink 观测属性即可）。 */
  active: boolean = false;
  /** 远端大纲条目的 DB id / turn_id（未加载窗口时用 `around_id`/`around_turn_id` 随机跳转）。 */
  dbId: number = 0;
  turnId: number = 0;
  unloaded: boolean = false;
  /** 若该条目已在当前窗口内加载，记录其本地 `NavAnchor.seq`（1-based；未加载为 0），供 `applyActive()` O(n)/O(1) 高亮映射。 */
  localSeq: number = 0;
}

/**
 * 面板里的**一个条目**（web `MessageUserNav.tsx:173-204`）。
 *
 * ⛔ 必须是 `@ObjectLink`（不是 `@Prop`）：`@Prop` 对**对象**是深拷贝，且 ForEach 复用节点时
 *   不重估参数（ARKTS-GOTCHAS §3/§4）—— 旧实现只能用"key 含 active"逼重建（=闪动）。
 *   `@ObjectLink` 观察 `NavRow` 的属性变更，与 key 解耦 ⇒ **按键稳定 且 高亮正确**。
 */
@Component
struct NavItemView {
  /** 行数据（`@Observed` ⇒ 属性变更驱动本组件重渲染）。 */
  @ObjectLink row: NavRow;
  @Prop theme: string = 'dark';
  /** 点击 → 页面跳转（并收起面板）。 */
  onPick: () => void = () => {
  };

  private pal(): Palette {
    return paletteOf(this.theme);
  }

  build() {
    Column() {
      Row({ space: SP_1 + 2 }) {   // web `gap-1.5` = 6px
        Text(this.row.seqText)
          .fontSize(fs('type.micro'))
          .fontWeight(fw('type.micro'))
          .lineHeight(lh('type.micro'))
          .fontFamily('monospace')   // web `font-mono`
          // 位置指示（"我在哪"）：当前条目的序号走强调色（其余 muted）—— 只改一处颜色，
          // 不新增任何描边/色块 ⇒ 一眼可辨且不喧哗（web `:194` 恒 muted，此处是**刻意的**
          // 触屏增强：原生无 hover，仅靠 `bg-accent/10` 底纹在浅色主题下过淡）。
          // ⛔ 目标⑤：序号（`type.micro`=10，normal 字号）是**文字** ⇒ 需 AA_TEXT 4.5。
          //    `accent` 是**非文本/图形** role（3.0）⇒ 压本行激活底纹（`accent@10% over surface`）
          //    实算 porcelain 仅 **4.10**、dark 仅 **4.05** ⇒ 不足 ⇒ 改走文字 role `accentText`
          //    （porcelain 6.00 / dark 10.16 / light 7.59 / aurora 11.29 / nebula 9.27，全 ≥4.5）。
          //    非激活分支的 `textMuted` 属元信息档（AA_MUTED 2.0），不在本次越界范围。
          // ⚡ 2026-10-20 丝滑动画：当前项切换时序号文字颜色缓动
          .animation(animBase())
          .fontColor(this.row.active ? this.pal().accentText : this.pal().textMuted)
          .fontWeight(this.row.active ? FontWeight.Medium : FontWeight.Normal)
        Text(userTextOrPlaceholder(this.row.userText))
          .fontSize(fs('type.caption'))      // web `text-xs`
          .fontWeight(fw('type.caption'))
          .lineHeight(lh('type.caption'))
          .fontColor(colorOf(this.pal(), 'textPrimary'))
          .maxLines(2)               // web `line-clamp-2`
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .wordBreak(WordBreak.BREAK_ALL)   // web `break-all`（长 URL 不撑破）
          .layoutWeight(1)
          .textAlign(TextAlign.Start)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      if (this.row.assistantText.length > 0) {
        Text(this.row.assistantText)
          .fontSize(fs('type.micro'))
          .fontWeight(fw('type.micro'))
          .lineHeight(lh('type.micro'))
          .fontColor(colorOf(this.pal(), 'textMuted'))
          .maxLines(1)               // web `line-clamp-1`
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .wordBreak(WordBreak.BREAK_ALL)
          .textAlign(TextAlign.Start)
          .width('100%')
          .padding({ left: SPACE_XL })   // web `pl-6` = 24px
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .constraintSize({ minHeight: HIT_TARGET_MIN })
    .padding({ left: SPACE_XS, right: SPACE_XS, top: ITEM_PAD_Y, bottom: ITEM_PAD_Y })
    // 当前项高亮（web `bg-accent/10`）；其余透明
    // ⚡ 2026-10-20 丝滑动画：当前项切换时高亮底色缓动
    .animation(animBase())
    .backgroundColor(this.row.active ? withAlpha(this.pal().accent, ACCENT_TINT) : Color.Transparent)
    // 按压反馈：**只写 `pressed`**（⛔ 不写 `normal` —— `normal` 会**接管**被它命名的属性，
    // 本仓 `ThinkingLine` 踩过；此条目虽暂无动态 opacity，但留着 `normal` 是同一坑的隐患）。
    // 全站统一手法（DESIGN-SYSTEM §4）：按压 = opacity（触屏行不加 scale，避免整行抖动）。
    .stateStyles({ pressed: { .opacity(0.7) } })
    .onClick(() => {
      this.onPick();
    })
  }
}

/**
 * 用户消息导航（右上角悬浮按钮 + 浮层列表）。
 *
 * ⚠️ 本组件**只负责自身视觉与交互**；右上角定位、`anchors` / `activeSeq` 的派生、
 *    `scrollToIndex` 的实际执行由页面（`pages/Index.ets`）注入 —— 见文件头说明。
 */
@Component
export struct MessageNav {
  /**
   * 用户消息锚点（由页面用 `core/msgindex.ets:buildAnchors(rows, userAnchorRows(rows))` 生成）。
   * 长度 < 2 ⇒ **不渲染任何节点**。
   */
  @Prop @Watch('syncRows') anchors: NavAnchor[] = [];
  /** 当前可视锚点序号（1-based；0 = 无）—— `core/msgindex.ets:nearestSeq`。 */
  /**
   * 当前高亮序号（1-based；0 = 无）。
   *
   * ⛔ **必须是 `@StorageProp`（不是 `@Prop`）—— 这是"加载完历史后滚动掉帧"的根因修复**
   * （2026-10-15，用户实录：「加载完毕后滚动就掉帧」「感觉是列表太长」）：
   *   `activeSeq` 由页面在 `List.onScrollIndex` 里算（`nearestSeq(listStart, …)`）。若它走 `@Prop`，
   *   页面就得把它存成**页级 `@State`** ⇒ 用户每**跨过一个用户消息锚点**（长历史里就是"每隔一屏"）
   *   就写一次页级状态 ⇒ **整页 `build()` 重跑**；而页面 build 里 `LazyForEach` 的重复数据源
   *   **按需 diff**（与数据源行数=行窗口成正比）⇒ 历史越长、窗口越大，滚动越掉帧。
   *   `@StorageProp` 让**本组件自己订阅**该值 ⇒ 写入只通知订阅者，**页级 build 零参与**
   *   （与本仓既有纪律同源：AGENTS.md「凡会变的值要么让行自己订阅（AppStorage+@StorageProp）」）。
   * 键 = `NAV_ACTIVE_SEQ_KEY`（页面写入端必须 import 同一常量，⛔ 不许任一端写字面量）。
   * ⛔ 语义不变：值变 ⇒ `@Watch('syncRows')` 照样触发（就地更新 `rows[i].active` 属性驱动重渲染）。
   */
  @StorageProp('navActiveSeq') @Watch('syncRows') activeSeq: number = 0;
  /** 跳转回调：页面收到行下标后 `scrollToIndex` 并解除贴底跟随。 */
  onNavigate: (rowIndex: number) => void = (rowIndex: number) => {
  };
  @Prop theme: string = 'dark';

  /** 面板是否展开（点击切换；点浮层外由 `onWillDismiss` 收起）。 */
  @State open: boolean = false;
  /** 最近一次 popup 被系统 dismiss 的时间戳（ms），用于吞掉点锚点关闭时紧随其后的 onClick 竞态。 */
  private lastDismissMs: number = 0;

  // ── 输出搜索（web 没有——原生超越）─────────────────────────────────────────
  // query 在本组件（TextInput 双向）；hits 由**页面**算（页面才有全行 `this.rows`）：
  // onChange → onSearch(q) → 页面 rowSearchHits(rows, q) → @Prop hits 回填（小数组，
  // 深拷贝无碍）。命中条目点击 → onPickHit(rowIndex) → 页面 navToRow（纯滚动复用）。
  @State query: string = '';
  @Prop hits: SearchHit[] = [];
  onSearch: (q: string) => void = () => {};
  onPickHit: (rowIndex: number) => void = () => {};
  /** 全会话远端回合大纲（`POST /api/history/outline`），支持跨未加载窗口随机跳转。 */
  @Prop @Watch('syncRows') outlineTurns: HistoryTurnOutline[] = [];
  @Prop outlineHasMore: boolean = false;
  onOpenOutline: () => void = () => {};
  onLoadOlderOutline: () => void = () => {};
  onJumpOutline: (id: number, turnId: number) => void = () => {};
  /**
   * 面板条目（`@Observed` 行数组）—— `anchors`/`activeSeq` 变化时经 `syncRows()` **就地更新**。
   *
   * ⛔ 为什么不在 build 里直接从 `anchors` 派生：`NavItemView` 用 `@ObjectLink` 观察行对象，
   *    必须有一个**状态容器**承载并**复用同一批对象**（就地改字段 ⇒ 属性变更通知子组件），
   *    ForEach 的 key 才能与 `active` 解耦（身份 = rowIndex#seq）。
   */
  @State rows: NavRow[] = [];
  /**
   * 当前高亮行的下标（`-1` = 无）。
   * 仅供快路径 `applyActive()` 就地翻转高亮用 —— 见 `syncRows` 的性能注释。
   */
  private activeIdx: number = -1;
  /** 最近一次合并完成的大纲+锚点结构签名（供 `sameStructure()` O(1) 判定，避免大纲存在时每帧重建 rows）。 */
  private lastMergeSig: string = '';
  /** 面板滚动器（展开时把 active 条目滚到中间 —— web `:129-136`）。 */
  private panelScroller: Scroller = new Scroller();
  /** 面板展开后用户是否已手动滚动过（手动滚动后停止自动居中重试，绝不与手指对抗）。 */
  private panelUserScrolled: boolean = false;
  /** 面板展开自动聚焦的跨 vsync 定时器句柄（关闭/手动滚动时统一取消）。 */
  private panelScrollTimers: number[] = [];

  aboutToAppear(): void {
    // @Prop 初值不触发 @Watch ⇒ 首帧手动同步一次（否则首次打开面板为空）。
    this.syncRows();
  }

  private computeMergeSig(): string {
    const oLen: number = this.outlineTurns.length;
    const aLen: number = this.anchors.length;
    const oFirst: number = oLen > 0 ? (this.outlineTurns[0].db_id ?? this.outlineTurns[0].id ?? 0) : 0;
    const oLast: number = oLen > 0 ? (this.outlineTurns[oLen - 1].db_id ?? this.outlineTurns[oLen - 1].id ?? 0) : 0;
    const aFirst: NavAnchor | undefined = aLen > 0 ? this.anchors[0] : undefined;
    const aLast: NavAnchor | undefined = aLen > 0 ? this.anchors[aLen - 1] : undefined;
    const afKey: string = aFirst !== undefined
      ? `${aFirst.rowIndex}:${aFirst.turnID ?? 0}:${aFirst.dbID ?? 0}:${aFirst.userText.length}` : '-';
    const alKey: string = aLast !== undefined
      ? `${aLast.rowIndex}:${aLast.turnID ?? 0}:${aLast.dbID ?? 0}:${aLast.userText.length}` : '-';
    return `${oLen}|${oFirst}|${oLast}|${aLen}|${afKey}|${alKey}`;
  }

  /**
   * 由 `anchors` + `outlineTurns` + `activeSeq` 同步 `rows`（对齐 web `MessageUserNav.tsx:290-346`）：
   *   - 有远端大纲时：以 `outlineTurns` 为权威时间线，按 `db_id` / `turn_id` 精确对齐当前窗口内已加载的
   *     本地锚点（无论当前窗口位于开头、中间还是末尾），未加载回合（更早或更新）标记 `unloaded=true`
   *     供 `around_id`/`around_turn_id` 随机跳转；仅在末尾追加真正更新的实时/乐观锚点。
   *   - 无远端大纲时：直接使用本地 `anchors`。
   */
  private syncRows(): void {
    if (this.sameStructure()) {
      this.applyActive();
      return;
    }
    const list: NavRow[] = [];
    let nextActiveIdx: number = -1;
    if (this.outlineTurns.length > 0) {
      const loadedByTurnId: Map<number, NavAnchor> = new Map<number, NavAnchor>();
      const loadedByDbId: Map<number, NavAnchor> = new Map<number, NavAnchor>();
      for (let i = 0; i < this.anchors.length; i++) {
        const a: NavAnchor = this.anchors[i];
        const tid: number = a.turnID ?? 0;
        const did: number = a.dbID ?? 0;
        if (tid > 0) {
          loadedByTurnId.set(tid, a);
        }
        if (did > 0) {
          loadedByDbId.set(did, a);
        }
      }
      const seenTurnIds: Set<number> = new Set<number>();
      const seenDbIds: Set<number> = new Set<number>();
      const seenLocalSeqs: Set<number> = new Set<number>();
      let maxRemoteTurnId: number = 0;
      let maxRemoteDbId: number = 0;
      let maxSeq: number = 0;
      for (let i = 0; i < this.outlineTurns.length; i++) {
        const ot: HistoryTurnOutline = this.outlineTurns[i];
        const otDbId: number = ot.db_id ?? ot.id ?? 0;
        const otTurnId: number = ot.turn_id ?? 0;
        if (otTurnId > 0) {
          seenTurnIds.add(otTurnId);
          if (otTurnId > maxRemoteTurnId) {
            maxRemoteTurnId = otTurnId;
          }
        }
        if (otDbId > 0) {
          seenDbIds.add(otDbId);
          if (otDbId > maxRemoteDbId) {
            maxRemoteDbId = otDbId;
          }
        }
        const hitByDb: NavAnchor | undefined = otDbId > 0 ? loadedByDbId.get(otDbId) : undefined;
        const rawHitByTurn: NavAnchor | undefined = otTurnId > 0 ? loadedByTurnId.get(otTurnId) : undefined;
        const hitByTurn: NavAnchor | undefined = (rawHitByTurn !== undefined
          && ((rawHitByTurn.dbID ?? 0) === 0 || otDbId === 0 || (rawHitByTurn.dbID ?? 0) === otDbId))
          ? rawHitByTurn : undefined;
        const hit: NavAnchor | undefined = hitByDb !== undefined ? hitByDb : hitByTurn;
        const seqNum: number = (ot.seq !== undefined && ot.seq > 0) ? ot.seq : (i + 1);
        if (seqNum > maxSeq) {
          maxSeq = seqNum;
        }
        const otUser: string = ot.user_text ?? ot.preview ?? '';
        const otAsst: string = ot.assistant_text ?? '';
        const r: NavRow = new NavRow();
        r.seq = seqNum;
        r.seqText = seqLabel(seqNum);
        r.dbId = otDbId;
        r.turnId = otTurnId;
        if (hit !== undefined) {
          const firstClaim: boolean = !seenLocalSeqs.has(hit.seq);
          r.rowIndex = hit.rowIndex;
          r.unloaded = false;
          r.userText = otUser.length > 0 ? otUser : hit.userText;
          r.assistantText = otAsst.length > 0 ? otAsst : hit.assistantText;
          r.localSeq = firstClaim ? hit.seq : 0;
          r.active = firstClaim && hit.seq === this.activeSeq;
          seenLocalSeqs.add(hit.seq);
          if (r.active) {
            nextActiveIdx = list.length;
          }
        } else {
          r.rowIndex = -(i + 1);
          r.unloaded = true;
          r.userText = otUser;
          r.assistantText = otAsst;
          r.localSeq = 0;
          r.active = false;
        }
        list.push(r);
      }
      // 仅追加真正晚于远端大纲尾部的实时/乐观本地回合（绝不把跳转窗口里的旧回合重复拼到末尾）
      for (let i = 0; i < this.anchors.length; i++) {
        const a: NavAnchor = this.anchors[i];
        if (seenLocalSeqs.has(a.seq)) {
          continue;
        }
        const aTurn: number = a.turnID ?? 0;
        const aDb: number = a.dbID ?? 0;
        if (aTurn > 0 && seenTurnIds.has(aTurn)) {
          continue;
        }
        if (aDb > 0 && seenDbIds.has(aDb)) {
          continue;
        }
        const isNewerStructured: boolean = aTurn > 0 && maxRemoteTurnId > 0 && aTurn > maxRemoteTurnId;
        const isNewerByDb: boolean = aDb > 0 && maxRemoteDbId > 0 && aDb > maxRemoteDbId;
        const isOptimisticLive: boolean = aTurn === 0 && aDb === 0;
        if (!isNewerStructured && !isNewerByDb && !isOptimisticLive) {
          continue;
        }
        maxSeq += 1;
        const r: NavRow = new NavRow();
        r.rowIndex = a.rowIndex;
        r.seq = maxSeq;
        r.seqText = seqLabel(maxSeq);
        r.userText = a.userText;
        r.assistantText = a.assistantText;
        r.dbId = aDb;
        r.turnId = aTurn;
        r.unloaded = false;
        r.localSeq = a.seq;
        r.active = a.seq === this.activeSeq;
        if (r.active) {
          nextActiveIdx = list.length;
        }
        list.push(r);
      }
    } else {
      for (let i = 0; i < this.anchors.length; i++) {
        const a: NavAnchor = this.anchors[i];
        const r: NavRow = new NavRow();
        r.rowIndex = a.rowIndex;
        r.seq = a.seq;
        r.seqText = seqLabel(a.seq);
        r.userText = a.userText;
        r.assistantText = a.assistantText;
        r.dbId = a.dbID ?? 0;
        r.turnId = a.turnID ?? 0;
        r.unloaded = false;
        r.localSeq = a.seq;
        r.active = a.seq === this.activeSeq;
        if (r.active) {
          nextActiveIdx = list.length;
        }
        list.push(r);
      }
    }
    const prevLen: number = this.rows.length;
    const prevActiveIdx: number = this.activeIdx;
    this.rows = list;
    this.activeIdx = nextActiveIdx;
    this.lastMergeSig = this.computeMergeSig();
    // 若面板正打开且远端大纲回填或激活项变化，且用户尚未手动滚动，自动聚焦到当前可见条目
    if (this.open && !this.panelUserScrolled && (list.length !== prevLen || prevActiveIdx !== nextActiveIdx)) {
      this.scrollPanelToTarget(false);
    }
  }

  private clearPanelScrollTimers(): void {
    for (let i = 0; i < this.panelScrollTimers.length; i++) {
      clearTimeout(this.panelScrollTimers[i]);
    }
    this.panelScrollTimers = [];
  }

  private targetPanelIndex(): number {
    const headerOffset: number = this.outlineHasMore ? 1 : 0;
    const maxIdx: number = this.rows.length - 1 + headerOffset;
    if (maxIdx < 0) {
      return 0;
    }
    let idx: number = this.activeIdx;
    if (idx < 0 && this.activeSeq > 0) {
      for (let i = 0; i < this.rows.length; i++) {
        if (this.rows[i].localSeq === this.activeSeq) {
          idx = i;
          break;
        }
      }
    }
    // 兜底：若当前视口落在比已拉大纲更早/更晚的位置，按 turnId 选大纲里最近条目，确保聚焦不跑飞
    if (idx < 0 && this.anchors.length > 0 && this.rows.length > 0) {
      const aIdx: number = this.activeSeq > 0
        ? Math.min(this.anchors.length - 1, this.activeSeq - 1) : 0;
      const targetTurn: number = this.anchors[aIdx].turnID ?? 0;
      if (targetTurn > 0) {
        let bestI: number = -1;
        let bestDist: number = 0x7fffffff;
        for (let i = 0; i < this.rows.length; i++) {
          if (this.rows[i].turnId > 0) {
            const d: number = Math.abs(this.rows[i].turnId - targetTurn);
            if (d < bestDist) {
              bestDist = d;
              bestI = i;
            }
          }
        }
        if (bestI >= 0) {
          idx = bestI;
        }
      }
    }
    const rawIdx: number = idx >= 0 ? idx + headerOffset : maxIdx;
    return Math.min(maxIdx, Math.max(0, rawIdx));
  }

  private scrollPanelToTarget(smooth: boolean): void {
    const headerOffset: number = this.outlineHasMore ? 1 : 0;
    const maxIdx: number = this.rows.length - 1 + headerOffset;
    if (maxIdx < 0) {
      return;
    }
    this.clearPanelScrollTimers();
    const targetIdx: number = this.targetPanelIndex();
    const align: ScrollAlign = targetIdx >= maxIdx ? ScrollAlign.END : ScrollAlign.CENTER;
    const retries: number[] = [0, 32, 96, 180];
    for (let i = 0; i < retries.length; i++) {
      const id: number = setTimeout(() => {
        if (!this.open || this.panelUserScrolled) {
          return;
        }
        try {
          const curMax: number = this.rows.length - 1 + (this.outlineHasMore ? 1 : 0);
          const curTarget: number = this.targetPanelIndex();
          const curAlign: ScrollAlign = curTarget >= curMax ? ScrollAlign.END : ScrollAlign.CENTER;
          this.panelScroller.scrollToIndex(curTarget, smooth, curAlign);
        } catch {
          // popup 已关闭或 scroller 未绑定时忽略
        }
      }, retries[i]);
      this.panelScrollTimers.push(id);
    }
  }

  /** `anchors` + `outlineTurns` 与现有 `rows` 是否**结构一致**（一致时走 `applyActive()` 就地翻高亮）。 */
  private sameStructure(): boolean {
    if (this.rows.length === 0 && (this.anchors.length > 0 || this.outlineTurns.length > 0)) {
      return false;
    }
    if (this.outlineTurns.length > 0) {
      return this.lastMergeSig.length > 0 && this.lastMergeSig === this.computeMergeSig();
    }
    if (this.anchors.length !== this.rows.length) {
      return false;
    }
    for (let i = 0; i < this.anchors.length; i++) {
      const a: NavAnchor = this.anchors[i];
      const r: NavRow = this.rows[i];
      if (r.rowIndex !== a.rowIndex || r.seq !== a.seq
        || r.userText !== a.userText || r.assistantText !== a.assistantText) {
        return false;
      }
    }
    return true;
  }

  /**
   * 只更新"当前高亮"（就地改 `NavRow.active` ⇒ `@ObjectLink` 精准通知，不重赋 `rows`、不换 key）。
   */
  private applyActive(): void {
    let next: number = -1;
    if (this.activeSeq > 0) {
      if (this.outlineTurns.length === 0) {
        const candidate: number = this.activeSeq - 1;
        if (candidate >= 0 && candidate < this.rows.length) {
          next = candidate;
        }
      } else {
        for (let i = 0; i < this.rows.length; i++) {
          if (this.rows[i].localSeq === this.activeSeq) {
            next = i;
            break;
          }
        }
      }
    }
    if (next === this.activeIdx) {
      return;
    }
    if (this.activeIdx >= 0 && this.activeIdx < this.rows.length) {
      this.rows[this.activeIdx].active = false;
    }
    if (next >= 0 && next < this.rows.length) {
      this.rows[next].active = true;
    }
    this.activeIdx = next;
  }

  private pal(): Palette {
    return paletteOf(this.theme);
  }

  private eff(): Effects {
    return effectsOf(this.pal());
  }

  build() {
    // ⛔ 唯一显示判据（web `:138`）：全会话 < 2 个锚点 ⇒ 不产出任何节点（跳转窗口仅 1 条时仍保留目录入口）。
    if (shouldShowNav(Math.max(this.anchors.length, this.outlineTurns.length))) {
      // ⛔ 命中区 44×44（视觉仍 32）：真机实测 `responseRegion` 负偏移外扩**无效**（见 `AGENTS.md` GOTCHAS）
      //    ⇒ 用**真实 44×44 外层布局盒**包裹 32 视觉盒；`onClick`/`bindPopup`/静息不透明度落在**外层盒**
      //    （热区 = 布局盒本身）。图标视觉尺寸不变（仍 `ICON`=16，盒内居中）。
      Stack() {
        Stack() {
          // web 用 lucide `ListTree`（消息目录）；HarmonyOS 无同名符号 ⇒ 取语义最近的
          // `list_bullet`（列表目录）。**不自造图形**。
          SymbolGlyph($r('sys.symbol.list_bullet'))
            .fontSize(ICON)
            .fontColor([this.open ? this.pal().accent : this.pal().textSecondary])
        }
        .width(BTN)
        .height(BTN)
        .alignContent(Alignment.Center)
        .borderRadius(RADIUS_FULL)
        .backgroundColor(this.open
          ? withAlpha(this.pal().accent, ACCENT_TINT)
          : withAlpha(surfaceFillOf(this.pal(), 'surface.overlay'), BTN_BG_ALPHA))
        .backdropBlur(this.eff().glassBlur)
        .shadow({
          radius: shadowRadiusOf(this.pal(), 'pill'),
          color: elevationColorOf(this.pal(), ELEV_OVERLAY),
          offsetX: 0, offsetY: 2,
        })
      }
      .width(HIT_TARGET_MIN).height(HIT_TARGET_MIN)
      .alignContent(Alignment.Center)
      .borderRadius(RADIUS_CHIP)                 // 按压 accent 底纹随圆角（与 32 视觉盒同半径）
      // 静息不透明度放**外层盒**（`opacity` 向下作用于 32 视觉盒）：web `opacity-40` → 激活 100%。
      // 唯一一处 `.animation()`（动效预算 == 1，见 tools/tests/motion_budget.test.ts 台账）：
      //   它同时覆盖本盒的 `opacity`（idle 40% ↔ 激活 100%）。视觉盒的 `backgroundColor` 随 `open`
      //   变化**不单独**动画（动效只许减，不为一次"很轻的底纹切换"再开一个站点 ⇒ 与 web `transition-all`
      //   的可见部分一致：两者的 `open` 切换都由这条 opacity 过渡主导，底纹硬切被掩盖）。
      .opacity(this.open ? 1 : BTN_IDLE_ALPHA)
      .animation(animFast())
      // 强调只在**瞬时态**：按压 = web hover 的 `bg-accent/10` 底纹 + 满不透明度。
      // ⛔ **不写** `normal` 分支 —— `normal` 会**接管** opacity/backgroundColor，
      //    把上面那条动态 `open` 值钉死（同款坑已在 `ThinkingLine.ets` 踩过并修掉，
      //    见 docs/ARKTS-GOTCHAS.md §「stateStyles.normal 会接管被覆盖的属性」）。
      .stateStyles({
        pressed: {
          .backgroundColor(withAlpha(this.pal().accent, ACCENT_TINT))
          .opacity(1)
        },
      })
      .accessibilityText(i18nT('消息目录'))
      .onClick(() => {
        // 点锚点收起时 TouchDown 会先触发 onWillDismiss 把 open 置 false，随后 TouchUp
        // 触发 onClick 若直接取反会把 open 翻回 true（并与原生退场动画竞态导致下次点击无反应）。
        if (!this.open && Date.now() - this.lastDismissMs < 280) {
          return;
        }
        const nextOpen: boolean = !this.open;
        if (nextOpen) {
          // 先同步主列表当前视口对应的 activeSeq，再打开浮层并聚焦，确保首帧即命中对应条目
          this.panelUserScrolled = false;
          this.onOpenOutline();
          this.syncRows();
        } else {
          this.clearPanelScrollTimers();
        }
        this.open = nextOpen;
        if (nextOpen) {
          this.scrollPanelToTarget(false);
        }
      })
      .bindPopup(this.open, {
        builder: this.PanelBody,
        placement: Placement.BottomRight,   // 右上角按钮 ⇒ 面板向左下展开
        enableArrow: false,
        mask: false,
        popupColor: surfaceFillOf(this.pal(), 'surface.overlay'),  // web `bg-bg-elevated`（= 浮层面）
        radius: RADIUS_CHIP,
        // 柔影 = token（C4 续：系统**不给** popup 描边 ⇒ 浅色下"面板 vs 页面"的边界只能由柔影承担）。
        shadow: { radius: shadowRadiusOf(this.pal(), 'overlay'), color: elevationColorOf(this.pal(), ELEV_OVERLAY), offsetX: 0, offsetY: 0 },
        width: PANEL_W,
        onWillDismiss: (action: DismissPopupAction) => {
          this.lastDismissMs = Date.now();
          this.clearPanelScrollTimers();
          this.open = false;
          action.dismiss();
        },
        onStateChange: (e) => {
          if (e.isVisible && this.open && !this.panelUserScrolled) {
            this.scrollPanelToTarget(false);
          } else if (!e.isVisible && this.open) {
            this.lastDismissMs = Date.now();
            this.clearPanelScrollTimers();
            this.open = false;
          }
        },
      })
    }
  }

  /** 浮层内容：用户消息列表（web `:166-207` 的 panel）+ 搜索框（原生超越 web）。无参 @Builder ⇒ 读 `this` 随状态重建。 */
  @Builder
  PanelBody() {
    Column({ space: SPACE_XS }) {
      // 输出搜索框（web 没有）：空 = web 同构锚点列表；非空 = 全行搜索结果（hits 由页面算回填）。
      // ⛔ 关闭浮层即清空（open=false 时 query 复位——见 onWillDismiss/onClick 收起路径统一在 dismissQuery）。
      TextInput({ text: this.query, placeholder: i18nT('搜索对话内容…') })
        .fontSize(fs('type.caption'))
        .padding({ left: SPACE_XS, right: SPACE_XS, top: 6, bottom: 6 })
        .borderRadius(RADIUS_CHIP)
        .backgroundColor(withAlpha(this.pal().surface, 0.6))
        .onChange((v: string) => {
          this.query = v;
          this.onSearch(v);
        })
      if (isEmptyQuery(this.query)) {
        List({ scroller: this.panelScroller, initialIndex: this.targetPanelIndex() }) {
          if (this.outlineHasMore) {
            ListItem() {
              Row() {
                Text(i18nT('加载更早目录…'))
                  .fontSize(fs('type.caption'))
                  .fontColor(this.pal().accentText)
              }
              .width('100%')
              .constraintSize({ minHeight: HIT_TARGET_MIN })
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .stateStyles({ pressed: { .opacity(0.7) } })
              .onClick(() => {
                // 用户主动加载顶部更早目录后，不把浮层视角强行拉回 active 项
                this.panelUserScrolled = true;
                this.clearPanelScrollTimers();
                this.onLoadOlderOutline();
              })
            }
          }
          ForEach(this.rows, (r: NavRow) => {
        ListItem() {
          NavItemView({
            row: r,
            theme: this.theme,
            onPick: () => {
              // 跳转后收起（web `:183-187`）；未加载历史回合走随机定位跳转
              if (r.unloaded && (r.dbId > 0 || r.turnId > 0)) {
                this.onJumpOutline(r.dbId, r.turnId);
              } else {
                this.onNavigate(r.rowIndex);
              }
              this.open = false;
            },
          })
        }
      },
        // ⛔ key **恒定**（身份 = 行下标 + 序号），**不含 active**（对齐 web `:175` `key={turn.seq}`）。
        //   `active` 的变化经 `NavRow`（@Observed）+ 子组件 `@ObjectLink` 穿透 ⇒ 无需换 key
        //   ⇒ 不再"滚动时销毁重建两项"（旧实现 key 含 `A|w`，是真机闪动源）。
        (r: NavRow) => `${r.rowIndex}#${r.seq}`)
    }
    .width('100%')
    .constraintSize({ maxHeight: PANEL_MAX_H })   // web `max-h-[60vh]`
    .scrollBar(BarState.Auto)                     // web `overflow-y-auto`
    .padding(PANEL_PAD)                           // web `p-1.5`
    .onWillScroll((_offset: number, _state: ScrollState, source: ScrollSource) => {
      if (source === ScrollSource.DRAG || source === ScrollSource.FLING
        || source === ScrollSource.OTHER_USER_INPUT
        || source === ScrollSource.SCROLL_BAR || source === ScrollSource.SCROLL_BAR_FLING) {
        this.panelUserScrolled = true;
        this.clearPanelScrollTimers();
      }
    })
    .onAppear(() => {
      // 展开时把当前条目滚到中间，确保打开即落在用户可视区内
      if (!this.panelUserScrolled) {
        this.scrollPanelToTarget(false);
      }
    })
      } else {
        // ── 搜索结果模式：全行命中列表（core/rowsearch 纯函数产物，页面回填 hits）。──
        if (this.hits.length === 0) {
          Text(i18nT('无匹配'))
            .fontSize(fs('type.caption'))
            .fontColor(this.pal().textMuted)
            .padding(ITEM_PAD_Y)
        } else {
          List() {
            ForEach(this.hits, (h: SearchHit) => {
              ListItem() {
                Column({ space: 2 }) {
                  Text(h.role === 'user' ? i18nT('我') : (h.role === 'tool' ? i18nT('工具') : i18nT('回复')))
                    .fontSize(fs('type.mini'))
                    .fontColor(colorOf(this.pal(), 'textMuted'))
                  // ⛔ Text 的子组件只能是 Span 族（10905219）——命中高亮用 Span 三段。
                  //    外层 Text 给基色 textSecondary（前/尾段继承），命中段独色+粗体
                  //    （B 线 pal() 预算：两处省一处——继承而非每 Span 重复调用）。
                  Text() {
                    Span(h.snippet.slice(0, hitOffsetInSnippet(h.at)))
                    Span(h.snippet.slice(hitOffsetInSnippet(h.at), hitOffsetInSnippet(h.at) + this.query.trim().length))
                      .fontColor(this.pal().textPrimary)
                      .fontWeight(FontWeight.Bold)
                    Span(h.snippet.slice(hitOffsetInSnippet(h.at) + this.query.trim().length))
                  }
                  .fontSize(fs('type.caption'))
                  .fontColor(this.pal().textSecondary)
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                }
                .alignItems(HorizontalAlign.Start)
                .width('100%')
                .padding({ top: ITEM_PAD_Y, bottom: ITEM_PAD_Y })
                // porcelain 门禁：自定义可点元素必须有 press 反馈（NavItemView :180 同款）。
                .stateStyles({ pressed: { .opacity(0.7) } })
              }
              .onClick(() => {
                this.onPickHit(h.index);
                this.open = false;
                this.query = '';
                this.onSearch('');
              })
            }, (h: SearchHit) => `hit-${h.index}`)
          }
          .width('100%')
          .constraintSize({ maxHeight: PANEL_MAX_H })
          .scrollBar(BarState.Auto)
          .padding(PANEL_PAD)
        }
      }
    }
  }
}
