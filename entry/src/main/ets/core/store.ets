/**
 * ChatStore —— 会话/消息/实时进度/待答问题/队列/插件的唯一数据源。
 *
 * 设计取舍（与 web 前端的对应关系）：
 *   · `rows`（ChatRow）        ≈ web `deriveRows(state)`：一个 turn = 1 user 行 + 1 assistant 行
 *   · live 迭代（isLive=true） ≈ web 的 live 行 + `progress_structured`
 *   · seq 水位线               = `ProgressEvent.seq`（per-Run，丢弃重放）
 *   · `askUser` / `queue`      = 服务端权威（每 (channel,chat) 至多一个 pending）
 *
 * 为什么不用 ArkUI 的 @Observed：跨页面共享一个普通类 + 回调通知更简单可控，
 * 页面把它同步进 @State（见 pages/Index.ets 的 syncFrom）。
 */
import { EmptyBody, XbotHttp, HTTP_READ_TIMEOUT_MS, HTTP_SEND_READ_TIMEOUT_MS, HTTP_CANCEL_READ_TIMEOUT_MS } from './http';
import { log } from './applog';
import { SseClient } from './sse';
/** SSE 意图的竞态窗口（web `useSessionStore.ts` 同值 15s）。 */
import { hasFreshPhaseDone, isIdleAction, runningAfterReconcile, rowIsEmpty, sendStartsTurn, shouldReloadHistory, stripInterruptedMarker } from './streammerge';
import { arrOrEmpty, isPresent } from './guards';
import { ChatState, DomainEvent, EventSeq, initialChatState, iterNum, LegacyRow, NonEmptyS, nonEmptyStr, Turn, turnID, TurnID, UserRow } from './chat_types_full';
import { demoAnswerFor, demoFirstIteration, demoReasoningFor, demoSeedPrompt, demoSessions, demoToolFor } from './demo';
import { reduce, applySessionFields } from './reduce';
// ── 新模型（docs/STATE-MODEL.md）**影子引擎**（W1：旁听不写）───────────────────
//   为什么先影子：新引擎要替换 reduce/render/streammerge（≈5k 行），先在同一事件流上
//   并行跑、只做**结构比对**（回合数/每回合块数/工具数），差异写日志。比对为零差异后
//   才允许切换写者（W2/W3）。⛔ 影子路径**绝不写** `this.state`、绝不发网络。
import { emptyState } from './model_types';
import type { State as ModelState } from './model_types';
import { allToolCalls } from './model_project';
import { applyModel, stepEvent } from './model_bridge';
import { shouldKeepStateOnReopen } from './statekeep';
import { hydrate } from './model_hydrate';
import type { WireHistoryMessage, WireHistoryIteration } from './model_hydrate';
import { invariantViolations } from './state_invariants';
import { setDiagSink } from './diag';
import { liveRunningIn, withSessionRunning } from './chat_types_full';
import type { GoalInfo as ChatGoalInfo, TodoItem as ChatTodoItem } from './chattypes';
import { extractEventChatID, normalizeEvent } from './normalize';
import { historyToReplaced, liveProgressFromState } from './integrate';
import { ChatMessage, ChatMessageRole, EMPTY_PROGRESS_SNAPSHOT, ProgressSnapshot, WebCompaction, WebIteration } from './chattypes';
import { toHistoryCompactions } from './compaction';
import { normalizeWebIteration } from './agent_normalize';
import { canonicalChatId, channelForChat } from './sessionpick';
import { parseAgentChatID, ParsedAgentChatID } from './sessiongroup';
import {
  ChangedFileStat, ForkResult, GoalInfo, HistoryOutlineData, HistoryTurnOutline, SearchHit,
  SessionProjectStat, SessionSearchHit, SessionsListCursorData, SessionsListData,
  SessionsSearchData, SessionStatus, TodoItem, TokenUsage, UploadResult,
} from './types';
import { TurnFileContext, TurnRevertRequest } from './turnreview';
import {
  V6Artifact,
  V6ArtifactListEnvelopeWire,
  V6ArtifactSseEnvelopeWire,
  V6AskCard,
  V6AskListEnvelopeWire,
  V6AskRespondBody,
  V6AskRespondResult,
  V6AskRespondWire,
  V6AskSseEnvelopeWire,
  V6CreateCommentRequest,
  V6LineageBranch,
  V6MemoryDeleteRequest,
  V6MemoryItem,
  V6MemoryListEnvelopeWire,
  V6MemoryUpdateRequest,
  V6ModeRequest,
  V6PromoteBranchRequest,
  V6ReviewComment,
  V6ReviewCommentListEnvelopeWire,
  V6SessionLineage,
  V6SessionLineageWire,
  V6SessionSelectorBody,
  V6SideForkRequest,
  V6SideForkResponseWire,
  V6SubmitCommentsRequest,
  V6SwitchBranchRequest,
  normalizeSessionMode,
  parseArtifact,
  parseArtifactListEnvelope,
  parseAskCard,
  parseAskListEnvelope,
  parseAskSseEnvelope,
  parseMemoryListEnvelope,
  parseReviewCommentListEnvelope,
  parseSessionLineage,
  removeArtifactById,
  upsertArtifact,
  upsertAskCard,
} from './interactions';
import { FeedbackRatingsResp, FeedbackSaveResp, FeedbackSubmitReq, toggleFeedbackRating } from './msgfeedback';
import { liveProbeVerdict, probePhaseActive, PROBE_STALL } from './liveprobe';
import { normalizeLocale, setLocale, t as i18nT } from './i18n';
import { moveOrders, parseSearchHits, searchBody, SEARCH_LIMIT_DEFAULT, SearchBody, chatSwitchPath, chatSwitchChannel, ChatSwitchResult, parseChatSwitch } from './sessionops';
import { RewindReq, RewindTarget, gapTopBefore, rewindTargetDBID } from './msgops';
import { activeSubAgentNodes, allSubAgentRows, BgTask, CronJob, resolveSessionNode, KillBgTaskParams, RunnerRow, SubAgentRow, subAgentRowOf, isWidgetEvent } from './panels';
import { appendCourtMessage, CourtEventPayload, CourtGroup, CourtMember, CourtMessage, parseCourtEvent } from './court';
import { ResumeLive, ResumeMark, resumeVerdict, RESUME_GAP, RESUME_RELOAD, ResumeVerdict } from './resume';
import { gapIterationEvents, gapTailEvent } from './resume_fill';
import { PromoteShellParams, PromoteShellResult, promoteSessionKey } from './toolshell';
import { TerminalInfo } from './termproto';
import { serverKey, toLocalSettings, KEY_ACCENT, KEY_STARRED } from './settings';
import { setAppAccent } from './theme';
import { FsEntry } from './composer';
import { FsListBody, FsReadResult, FsSearchBody, FsSearchEntry, fsListBody, fsSearchBody } from './files';
import { GenuiShareBody, genuiPanelUrl, genuiShareBody } from './genui';
import { SkillItem, SkillWire, parseSkillList } from './skills';
import { ActiveProgressReq, GoalReq, RPC_GET_ACTIVE_PROGRESS, RPC_GET_GOAL, MaxContextParams, RPC_GET_SESSION_SUBSCRIPTION, RPC_GET_USER_MAX_CONTEXT, RPC_LIST_ALL_MODEL_ENTRIES, RPC_SELECT_MODEL, RPC_SET_USER_MAX_CONTEXT, SelectModelParams, RPC_SKILL_GET_CONTENT, RPC_SKILL_LIST, RPC_SKILL_SET_ENABLED, RPC_WEB_PLUGIN_LIST, RPC_GET_AGENT_SESSION_DUMP, RPC_GET_SESSION_MESSAGES, SubAgentHistoryParams, AgentSessionDump, SubAgentMsg, SessionSelectorParams, SessionSubscription, SkillContentWire, SkillGetContentParams, SkillListParams, SkillSetEnabledAck, SkillSetEnabledParams, normalizeMaxContext, readableRpcError, rpc, sessionSubscriptionId } from './rpc';
import {
  PluginCatalog,
  WebPluginListWire,
  buildPluginCatalog,
} from './pluginhost';
import {
  NOTIFY_KIND_NONE,
  NOTIFY_KIND_ASK,
  NOTIFY_KIND_TURN_DONE,
  TURN_DONE_DEDUPE_MS,
  appIsForeground,
  applyNotifyPrefs,
  clearAll,
  clearForChat,
  notifyBody,
  notifyKindForSse,
  notifyTitle,
  noteForegroundSeen,
  publishTurn,
  publishLiveView,
  cancelLiveView,
  shouldNotify,
  withinDedupeWindow,
  stripMarkdownForNotify,
} from './notify';
import {
  AskRespondReq,
  ArchiveBatchReq,
  ArchiveChatReq,
  ChannelReq,
  CreateChatReq,
  CronRemoveReq,
  EmptyReq,
  ForkReq,
  FsListReq,
  HistoryOutlineReq,
  HistoryReq,
  IterationDetailReq,
  LlmModelReq,
  MaxContextReq,
  MessageReq,
  PinChatReq,
  QueueCancelReq,
  QueueReorderReq,
  RegionsReq,
  RenameReq,
  RpcReq,
  SearchReq,
  SessionReq,
  SessionsListCursorReq,
  SessionsListReq,
  SessionsSearchReq,
  SettingsReq,
} from './reqbody';
import { LlmConfig, LlmConfigEntries, LlmModelEntry } from './llmfmt';
import {

  AskQuestion,
  AskUserPrompt,
  ChatRow,
  HistoryData,
  HistoryIteration,
  HistoryMessage,
  IterationDetailData,
  PluginPanelInfo,
  ProgressEvent,
  QueueItem,
  QueueListData,
  SessionEvent,
  SessionItem,
  RegionsData,
  SessionTreeData,
  SseEnvelope,
  SseEventType,
  ToolProgress,
  TurnArtifactRef,
  WebPluginInfo,
  WebPluginListData,
} from './types';

/** SSE 意图的竞态窗口（web `useSessionStore.ts` 同值 15s）。 */
const SSE_INTENT_TTL_MS: number = 15000;

/**
 * **发送意图窗**（唯一真源）：从 `intentBusyAt` 起这段时间内，"用户刚点发送" 的
 * 本地即时 busy 必须压住一切**滞后证据**（重载/对账看到的 running=false 早于 ack）。
 *
 * ⛔ 2026-10-21（state-gate-9-2 确证）：这个窗与 `scheduleIdleRetry` 的预算**必须同源**。
 *   旧代码窗是 8s、补判预算却是 3×2.1s≈6.3s ⇒ 窗内到达的**权威 idle** 在补判次数
 *   耗尽后被丢弃（注释承诺"排队不丢"）⇒ 极短回合/发送后立刻取消时输入框长期停在
 *   「停止/思考中」，要等探针或 30s 冷却才自愈。
 *   ⇒ 补判的**等待时长**由"窗还剩多久"算，次数上界只是防死循环的硬闸。
 */
const SEND_INTENT_MS: number = 8000;
/** 意图窗的实际下限：**不得短于发送读超时** —— 否则弱网下 ack 落在 [窗, 超时] 之间时
 *  输入框已显示空闲、气泡仍「发送中」⇒ 用户会再点一次（新 requestID 不被服务端去重）
 *  ⇒ 同一条内容发两遍、收两条回复（state-gate-10-2 确证）。 */
const SEND_INTENT_WINDOW_MS: number = Math.max(SEND_INTENT_MS, HTTP_SEND_READ_TIMEOUT_MS);

/**
 * **全局**（跨 store 实例共享）单调序号 —— 用于生成**全局唯一**的 `requestID`。
 *
 * ⛔ 为什么不能复用 per-store 的 `idSeq`（血债，2026-10-16 用户 P0「有个会话消息根本发不出去」）：
 *   服务端 `dispatchUserMessageOnce`（`channel/web/web_inbound.go:287`）按
 *   `{senderID, channel, chatID, requestID}` **去重**（`inboundRequestRetention = 10min`）——
 *   同一 requestID 在 10 分钟内**第二次**到达会被**静默吞掉**（返回上一次的缓存结果）。
 *   而 per-store 计数器在 **store 重建（池淘汰 / 重启）后重置** ⇒ 同一会话可能再次生成
 *   `req-2` ⇒ 服务端去重 ⇒ **消息未真正发送**（原生乐观行因拿到缓存回执而"看起来成功"，
 *   但 web/DB 都没有）——正是用户症状「原生显示发了、web 显示没发、重开就没了」。
 *   Web 端用 `req-${Date.now()}-${random}`（全局唯一）⇒ 原生对齐。
 */
let globalReqSeq: number = 0;

/** 全局唯一的 requestID（对齐 web `newMessageRequestID`：时间戳 + 序号 + 随机）。 */
function newRequestID(): string {
  globalReqSeq++;
  return `req-${Date.now()}-${globalReqSeq}-${Math.floor(Math.random() * 1000000)}`;
}

// 核心诊断 sink：把 core 里的 diag() 接进**应用内日志面板**（用户要求可见）。
setDiagSink((tag: string, msg: string): void => {
  log(tag, msg);
});

export class ChatStore {
  /** resync 重载的最小间隔（ms）——**合并**冗余的 `resync_required`（见 SSE 分支的注释）。 */
  private static readonly RESYNC_MIN_MS: number = 2000;
  /** 静态自增实例号：**只为诊断**（池里每个会话一个 store ⇒ 日志必须能分辨是哪一个）。 */
  private static nextSid: number = 1;
  /** 本实例的实例号（诊断用；见 `[SWITCH]` 日志）。 */
  readonly sid: number = ChatStore.nextSid++;
  /**
   * resync 重载的**合并闸门**（见 SSE `resync_required` 分支）：
   * `resyncAt` = 上次重载时间戳；`resyncInFlight` = 是否正在重载。
   * ⛔ 不合并 ⇒ 大/活跃会话会 `loadHistory` **自触发成环**（实测每 ~230ms 一次）。
   */
  resyncAt: number = 0;
  resyncInFlight: boolean = false;
  http: XbotHttp;
  sse: SseClient;
  channel: string = 'web';

  // ── 会话状态（服务端权威；/api/session/status + 结构化事件里的 goal）──
  /**
   * 会话凭据失效（任何请求或 SSE 返回 401）时回调 —— 页面据此退回登录页。
   * 汇聚点只有这一个：http 与 sse 的 401 都走这里（避免两处各自处理漏掉一个）。
   */
  onAuthExpired: () => void = () => {
  };
  /** 历史是否正在加载（骨架屏判据：只有"还没内容且正在拉"才展示骨架） */
  /** 会话树最近一次拉取时刻（busy 对账的新鲜度判据） */
  sessionsFetchedAt: number = 0;

  /**
   * **SSE 意图时间戳**（web `useSessionStore.ts:1012-1027` 的 `sseIntentsRef` 逐字移植）：
   * SSE 的 busy/idle 只是**有界 15s 竞态窗口提示**；HTTP（session-tree）是**持久权威**。
   * · 新鲜 busy 意图（≤15s）⇒ 可覆盖"矛盾的 HTTP"（刚发送/刚起跑，树数据落后一个 RTT）；
   * · 意图过期或缺失 ⇒ **HTTP 说了算**（保证即使所有 SSE 都丢也能收敛）。
   */
  private intentBusyAt: number = 0;
  private intentIdleAt: number = 0;
  /** 会话树对账轮询句柄（`-1` = 未排程）。 */
  /**
   * 会话代数：**每次 `beginSwitch` 自增**。所有异步回包（history/status/queue/sessions/
   * settings/terminals/subscription）在 await 之后必须比对它（+ currentChatId）——
   * 同一个 ChatStore 可以被重新 open 到另一个 chat（新建/切池），没有代数就会把
   * A 的响应写进 B（跨会话状态污染）。判据：`tools/tests/session_isolation_wiring.test.ts`。
   */
  private chatGen: number = 0;
  /**
   * UI 行重建挂起（滚动/触摸期由页面置 true）。
   *
   * ⛔ 2026-10-17 用户 P0「流式期滚动高度不断抖动」：`rebuildRows` 会把新的 `Row` **就地**写进
   * `rowCache` 里的 `ChatRow`，而该对象已被 `LazyForEach` 的 `MessageRowView` 以 `@ObjectLink`
   * 订阅 ⇒ **绕过了页面的 `syncFrom` 早退**：每帧 SSE 都改一次 content/iterations ⇒ 行高变化 ⇒
   * 用户滚动时高度抖动。修法：滚动/触摸期挂起 `rebuildRows`（状态机照常累加），
   * `onScrollStop/onTouchUp` 恢复后**一次性**重建 + 投影（不丢内容）。
   */
  private uiSuspended: boolean = false;
  private sessionPollTimer: number = -1;
  /** SSE 是否曾 open 过（用于区分"首次连接"与"断线重连"）。 */
  private sseOpenedOnce: boolean = false;
  /** 本次 open 之前是否发生过断线 —— 重连后必须做一次权威历史重载。 */
  private sseHadDisconnect: boolean = false;
  /** 回前台/重连后的权威 resync 节流（避免 onPageShow + onState 双触发打爆 history）。 */
  private lastResumeResyncAt: number = 0;
  /** resume resync 在飞守卫：onPageShow / onAppResumed / SSE reopen 三路只允许一份全量重载。 */
  private resumeResyncInFlight: boolean = false;
  /** 在飞期间到达的 resync 请求排队一次；不得静默丢弃（live-stall / 新迭代都靠它恢复）。 */
  private resumeResyncPending: boolean = false;
  /** resume resync 的 fail-safe 释放定时器（网络挂死也必须恢复 UI 渲染）。 */
  private resumeResyncTimer: number = -1;
  /** 当前在飞的 `/api/history` 所属 chatGen（同一代最多一份，跨代允许切换重载）。 */
  private historyLoadGen: number = -1;
  /** 是否当前页面正在展示这个 store（后台 tab 的 SSE 重连不得触发 history 重载） */
  // ⛔ 结构性：**默认 active** —— 一个被直接构造/使用的 store（页面自己持有的那个、或测试里
  //   直接 new 的）按定义就是 active；只有"进池/退到后台"才由调用方显式 `setResumeActive(false)`
  //   （`Index.ets` 的池化与挂起路径都会显式置 false）。默认 false 会造成"谁忘了置 true 就永远
  //   收不到 SSE"这一类静默失败（判据层要额外知道池的存在才能写测试 = 隐式耦合）。
  /** 会话代数（**只读**对外）：页面在定时器/异步回调里需要判断"这条回调还属不属于同一代会话"，
   *  与 store 内部守卫用同一个事实（⛔ 页面自己数一遍 = 第二个真源）。 */
  get gen(): number {
    return this.chatGen;
  }
  private resumeActive: boolean = true;

  /** 页面切到/离开本 store 时设置；只有 active store 才允许在 SSE 重连时做 history resync。 */
  setResumeActive(active: boolean): void {
    if (this.resumeActive === active) {
      return;
    }
    this.resumeActive = active;
    if (!active) {
      // 后台 tab 不再持有一条 SSE / 轮询；只保留状态，切回时再订阅。
      try {
        this.sse.close();
      } catch (e) {
        // close 幂等，失败不影响释放语义
      }
      if (this.sessionPollTimer !== -1) {
        clearTimeout(this.sessionPollTimer);
        this.sessionPollTimer = -1;
      }
      return;
    }
    if (this.currentChatId.length > 0) {
      // 切回池里已有会话：openSession 的 alreadyOpen 分支不会再 subscribe，这里补上。
      // ⛔ 审计确证（F5）：`subscribe()` 在 `sse.state ∈ {open,connecting,reconnecting}` 时直接
    //   return，且**不比对目标 chat**；`beginSwitch` 不 close ⇒ 新建/切换会话后 SSE 仍订阅
    //   **旧 chat**（事件按 currentChatId 过滤后全丢）⇒ 新会话收不到 live 事件，而 ack 又把
    //   busy 置 true ⇒ 输入框常驻"思考中"。⇒ 先 close，再让 subscribe 用新 chat 重连。
    this.sse.close();
    this.subscribe();
    }
  }
  lastSendAt: number = 0;
  historyLoading: boolean = false;
  /**
   * 在飞期间又被要求重载（gap reload / resync / 页面重试）。
   * ⛔ 审计确证（F2 后半）：`gapReloadToken` 是**在 `loadHistoryInner` 内部**由
   *   `history_replaced` 事件自增的（gap 判据在 reduce 里）⇒ 那一刻 `historyLoading===true`
   *   且 gen 相同 ⇒ `watchGapReload` 立即调用的 `loadHistory()` **必定被在飞闸门丢弃**
   *   ⇒ 会话被清空后**没有任何重载请求**（用户看到"空会话 + 空 todo + idle"）。
   *   现改为排队：在飞闸门的 finally 里消费一次。
   */
  private historyReloadPending: boolean = false;
  /**
   * 最近一次「消息状态机重置但保留 busy」的时刻。
   *
   * ⛔ 审计确证（store-audit 4）：`resetStateMachine` 保留 `sessionRunning` 却清掉 `activeTurn`
   *   ⇒ 短暂进入"busy 但没有 live turn"这一**已知状态**；而 `watchBusyWithoutLiveTurn` 把它
   *   当成"漏收 turn_started"⇒ 在等 turn_started 的这段时间里每 30s 重拉整段 history
   *   （用户可见：长回合期间周期性整表重建/掉帧）。⇒ 重置后的 15s 内豁免该看门狗。
   */
  private resetAwaitingTurnStartAt: number = 0;
  /**
   * 被"发送意图窗 / 事件静默窗"挡下的 idle —— **排队补发**，不是丢弃。
   * ⛔ 审计确证（state-final-1 确证-3）：这些闸门此前直接 `return` ⇒ 权威 idle 落进窗口就
   *   永久失效，而兜底（`watchBusyWithoutLiveTurn` / `resyncAfterResume`）**都不能关 busy**
   *   ⇒ 用户看到"输入框一直是 cancel / 思考中不消失"，直到再发一条消息或切前后台。
   */
  private pendingIdleTimer: number = -1;
  /** busy=true 但无 live turn 时的静默自愈定时器（3.2s 后轻量探针校准，消除卡 busy）。 */
  private busyWithoutLiveTimer: number = -1;
  /**
   * 最近一次历史加载的**失败原因**（已可读化；空 = 无错）。
   *
   * ⛔ 2026-10-12 P0 根因之一：`loadHistory` 之前**只有 try/finally、没有 catch** ⇒
   *   `/api/history` 失败会**炸穿到调用方**，而调用点是否 catch 并不统一 ⇒ 出现"页面空白、
   *   无任何提示"。失败必须**落地成状态**（页面据此显示可读原因 + 重试），⛔ 不许静默。
   */
  historyError: string = '';
  /** 上次打印 [SWITCH] 日志的 sid —— 避免每帧 rebuildRows 刷屏 */
  private lastLoggedSid: number = -1;
  /** SSE 连接状态（`idle|connecting|open|reconnecting`）——弱网提示用 */
  connState: string = 'idle';
  /**
   * 最近一次插件 widget 事件名与原始载荷（`web_widgets` / `plugin_widgets`）。
   *
   * 为什么在 store 里留这一份：widget 载荷**不是** `DomainEvent`（`core/normalize.ts` /
   * `core/reduce.ts` 都没有 widget 分支）⇒ 若交给状态机只会被**静默丢弃**。这里按
   * **原始串**留存（不解析、不解释），由页面把它喂给 `components/PluginWidgets`
   * （判据在 `core/widgetsview.ets` + `core/pluginview.ets`，组件只画）—— 页面据此渲染 PluginWidgets。
   * 未收到过任何 widget 事件时为空串（组件判 `visible=false` ⇒ 零节点）。
   */
  lastWidgetEvent: string = '';
  lastWidgetContent: string = '';
  /** #7-1（2026-10-17）：bg_task_output 增量的原始串（widget 同款「不解析早退」模式）+ 递增序号（防同串去重失效）。 */
  lastBgOutput: string = '';
  lastBgOutputSeq: number = 0;
  /** LLM 配置（订阅/可选模型/上下文上限；`GET /api/llm-config`） */
  llmConfig: LlmConfig | undefined = undefined;
  /**
   * LLM 配置拉取的**三态**（`idle|loading|ready|error`）—— 模型列表面板据此区分
   * 「加载中」/「加载失败(+重试)」/「已加载但空」。⛔ 旧实现把失败**静默**吞掉 ⇒ 面板只能
   * 永远显示"加载中"（**永久转圈**，用户读不出"是慢还是坏了"）。口径与 `core/llmfmt.ets:modelPanelStatus` 同源。
   */
  llmConfigState: string = 'idle';
  /** 最近一次 LLM 配置拉取的**失败原因**（已可读化；空 = 无错）—— 供模型列表面板的失败态显示。 */
  llmConfigError: string = '';
  /**
   * 当前会话的**订阅显示串**（`get_session_subscription` → `subscription_id`；空串 = 无/未取到）。
   * §会话信息面板据此显示「订阅」行；空串 ⇒ **不显示该行**（web `SessionInfo.tsx:191` 同口径）。
   */
  sessionSubscription: string = '';
  /**
   * **会话级当前模型**（`get_session_subscription.model` 的权威投影）。
   *
   * ⛔ 为什么必须单独存（用户 2026-10-17 亲报「提示成功但后端其实都没切」）：
   *   徽章原先读 `llmCfg.model`（**用户级**配置）⇒ 即便会话切成功，徽章也**不变**
   *   ⇒ 用户看着像"没切"。web 的读法同样是**会话级优先**
   *   （`SessionInfo.tsx:79`：`dump.modelName || sub.model || settings.model`）。
   */
  sessionModel: string = '';
  /**
   * 订阅查询的**三态**（`idle|loading|ready|error`）—— 与 `llmConfigState` 同口径。
   * ⛔ 现仅面板可读；失败态/加载态由 `sessionSubState`/`sessionSubError` 承载（非静默吞）。
   */
  sessionSubState: string = 'idle';
  /** 最近一次订阅查询的**失败原因**（已可读化；空 = 无错）。 */
  sessionSubError: string = '';
  /** token/上下文用量（拿不到就是 undefined，界面不显示、绝不估算） */
  usage: TokenUsage | undefined = undefined;
  /** 工作目录 */
  cwd: string = '';

  sessions: SessionItem[] = [];

  /**
   * AppGallery 审核用**纯本地演示模式**。由登录页 `isDemoLogin()` 打开：
   * 不建 SSE、不发 HTTP、不走真实会话；`send()` 只生成固定演示事件。
   */
  demoMode: boolean = false;
  private demoTurnSeq: number = 1000;
  private demoSeq: number = 1;
  /** 已 dispose 的 store 不再允许任何轮询/重连/重载（防止切会话后的旧 store 定时器泄漏）。 */
  private disposed: boolean = false;
  /** busy-without-live-turn 的权威重载节流（避免长工具/异常态每 1.2s 重拉整段 history）。 */
  private lastBusyResyncAt: number = 0;

  /**
   * 渲染行（`ChatRow`）—— **由状态机派生**，对齐 web `useChatMessages`：
   * `rows = applyRow(deriveRows(state))`。不再手写维护（手写近似 = 全部 bug 的源头）。
   */
  rows: ChatRow[] = [];
  /**
   * 行**集合结构**代数（行增删/换序时 +1；内容变化**不**自增）。
   *
   * ⛔ 为什么要它（2026-10-20 流式掉帧根因之一）：页面 `syncFrom` 每帧都会判断
   *   "要不要重投 `@State rows`"。旧判据在 busy 时恒为"要"（`contentGrew = busy || …`）
   *   ⇒ 每个 SSE 事件都写一次 @State ⇒ **整页 rebuild**（页面 build 是万行级函数）。
   *   而内容变化本来就由 `@Observed ChatRow` + `@ObjectLink` 直接送达行组件，
   *   根本不需要重投数组 ⇒ 只有**结构**变化才需要。判据是 O(1) 整数比较
   *   （docs/PERF-BOUNDS.md §3）。
   */
  rowsGen: number = 0;
  /**
   * 行**内容**代数（任何一行内容变化 +1；结构变化也 +1）。
   *
   * 用途：页面判断"这一帧尾部内容有没有长"——**自动跟随底部**（`shouldAutoScroll`）必须靠它。
   * ⛔ 2026-10-21 P0 回归：上一版把 `contentGrew` 收窄成"只有结构变化"⇒ 流式期**不再自动
   *   滚到底部**（用户亲报「视角无法跟随最新消息，不管怎么滑都追不上」）。正确做法是
   *   **分开两件事**：`contentGrew`（要不要滚）= 内容代数变了；`structural`（要不要重投
   *   `@State rows`）= 行集合变了。二者不再混用，O(1) 整数比较。
   */
  rowsRev: number = 0;
  /** 上次广播压缩点时的签名（见 rebuildRows 里的 compactionGen 广播）。 */
  private compactionSig: string = '';
  /** 最近一次 SSE/store 事件时刻（毫秒）—— 非权威 idle 的"事件静默"闸门用。 */
  lastEventAtMs: number = 0;
  /** 最近一次真实活动事件时刻（仅 turn_started/stream/iteration/compaction/session(busy) 刷新；不被 history_replaced/session_running 污染）。 */
  private lastLiveEventAtMs: number = 0;
  /** 最近一次收到任意 SSE 帧（含 heartbeat）的时刻 —— 防止 15s 正常心跳反复误触发 `silence-gap`。 */
  private lastSseFrameAtMs: number = 0;
  /** 静默 busy 兜底看门狗节流时刻。 */
  private lastBusyWatchdogAt: number = 0;
  // ── 连续性（后台恢复 / SSE 重连的唯一判据底座）────────────────────────────────
  //   用户 2026-10-22：「转后台要记录当前 iter + turn id，转回来请求 live 信息对比，
  //   gap 补 hole、换 turn 重加载」+「重新连接也必须看情况触发 resync」。
  /** 转后台那一刻的基线（`null` = 没有基线）。 */
  private bgMark: ResumeMark | null = null;
  /**
   * 「帧间隔 ≥ 这个值」⇒ 判定为**恢复边沿**（被冻结/断流过），触发一次连续性对账。
   * 取值依据：服务端 SSE 心跳 15s 一发 ⇒ 必须大于 15s（取 25s = 15s 心跳 + 10s 抖动宽限），
   * 否则健康连接上的每次 15s 心跳都会误触发 `silence-gap` 对账风暴。
   * ⛔ 这是**阈值**，不是轮询周期：没有任何定时器按这个周期醒来。
   */
  private static readonly SSE_GAP_RESUME_MS: number = 25000;
  /**
   * 用户**按下取消**时正在跑的那一轮（turn-less cancel ack 的**唯一**合法归属）。
   * ⛔ 2026-10-24：归属不明时"取最早未收尾"会杀掉刚出队的新轮（排队消息静默消失）。
   * 这里记的是**已知事实**，不是启发式；被消费或新一轮开始后自动清零。
   */
  private cancelTargetTurn: number = 0;
  /** `silence` 分支的节流时刻（见 `resumeContinuity`）。 */
  private lastSilenceResumeAt: number = 0;
  /** `get_active_progress` 的**共享**缓存（探针/恢复同一枪 ⇒ 回前台只打一次 RPC）。 */
  private snapCacheAt: number = 0;
  private snapCacheFor: string = '';
  private snapCacheVal: ProgressEvent | null = null;
  /** 本次 `get_active_progress` 是否成功返回（网络失败/旧服务端为 false，绝不把失败误判为 idle）。 */
  private snapCacheOk: boolean = false;
  /** **最近一次 busy/running 迁移的原因**（事件类型或路径名）—— 页面迁移日志用它。 */
  lastBusyCause: string = '';
  /** `busy-without-live-turn` 只读重载的冷却时间戳（30s 一次，防与重载形成抽搐）。 */
  private busyWithoutLiveReloadAt: number = 0;

  /**
   * 单会话**唯一事实源**：`ChatState`（逐字移植 web `chat/types.ts` / `reduce.ts`）。
   *
   * 所有进度事件经 `normalizeEvent → reduce` 落入它；渲染行由 `deriveRows` 得出、
   * busy 由 AgentPanel 三元公式得出。打开会话时**整体复位**（会话隔离，见 openSession）。
   */
  private state: ChatState = initialChatState('');

  /**
   * 「无法追赶的 gap」重载令牌的**观察点**（web `AgentPanel.tsx:446-462` 的
   * `gapReloadSeenRef` 逐字移植：key 变 ⇒ 只记录；token 变 ⇒ 重载）。
   */
  private gapReloadSeenKey: string = '';
  private gapReloadSeenToken: number = 0;
  /** 本地乐观改 goal 后的**抑制窗**（同 `pendingTodos` 的 TTL 纪律）：窗内把本地提交值盖回去，
   *  否则"点 ✕ / 保存"后横幅会"消失→又出现→再消失"（旧帧把它顶回去，至少 1 个 RTT）。
   *  ⛔ 类型必须用 `chattypes.GoalInfo`（= `ChatState.goal` 的类型），否则 ArkTS 报结构不兼容。 */
  private pendingGoalUntilMs: number = 0;
  /** todos 的内容签名（`text#status` 串联）：跨 `initialChatState` 重建仍可比（引用会变）。 */
  private todosSig(): string {
    let out: string = '';
    const list = this.state.todos;
    for (let i = 0; i < list.length; i++) {
      out += `${list[i].text}#${list[i].status};`;
    }
    return out;
  }

  /** 行对象缓存（id → ChatRow）——就地更新，保住 @ObjectLink 恒等。 */
  private rowCache: Map<string, ChatRow> = new Map();
  /**
   * live 行缓存的**生命周期键**（turn 代数/迭代号）。
   * ⛔ 行 id 可能跨 turn 复用（缺 turn id 时 `turn-0-live`）；若只按 id 命中 `rowCache`，
   *    新 turn/新迭代会拿到**旧 ChatRow**，`applyRow` 的 `appliedRowByRow` 会误判未变化
   *    ⇒ 新迭代的 reasoning 不落行，页面停在「思考中…」。key 变 ⇒ 删除所有 live 缓存行。
   */
  private liveCacheKey: string = '';

  /** 已拉取的历史消息累积（对齐 web `useChatMessages` 的 messages 数组）——
   *  分页只追加更早段，每次派发 `history_replaced(全量)` 让 reduce 做 merge。 */
  private history: ChatMessage[] = [];

  currentChatId: string = '';

  // ── Unified v6 Interaction State (AskCard / Artifact / ReviewComments / Lineage / Side / Memory / PlanMode) ──
  v6Asks: V6AskCard[] = [];
  v6Artifacts: V6Artifact[] = [];
  /** 是否已完成至少一次当前会话的 `/api/artifacts` 拉取（用于已删除产物守卫）。 */
  v6ArtifactsLoaded: boolean = false;
  v6Comments: V6ReviewComment[] = [];
  v6Branches: V6LineageBranch[] = [];
  v6SideSessions: V6LineageBranch[] = [];
  v6Memories: V6MemoryItem[] = [];
  sessionMode: string = 'normal';

  /** 当前会话的 live 进度快照（对齐 web `liveProgressFromState`）。页面 live 尾块读它。 */
  /**
   * **todo 列表唯一真源** = `state.todos`（progress 事件 + `/api/session/status` 都汇入它）。
   *
   * ⛔ 审计（2026-10-21）：此前页面读 `store.todos`（一个独立字段，只由 REST 赋值），
   *   而事件驱动的 `state.todos` **没有任何出口** ⇒ 「todo_write 立刻更新」那条修复
   *   在界面上完全看不见。现在两者合一：REST 的快照也经 `applySessionFields` 写进状态机。
   */
  todosNow(): readonly TodoItem[] {
    return this.state.todos;
  }

  liveProgress(): ProgressSnapshot {
    return liveProgressFromState(this.state);
  }

  /**
   * **会话级 goal**（横幅的唯一真源）—— 映射成协议形状 `{objective, status}`。
   *
   * ⛔ 用户 2026-10-21 P0（「发一条消息 goal 立马消失，过一会又出来」）：横幅此前读
   *   `liveProgress().goal` —— 那是**当前 live turn 快照的** goal，**回合级、短命**：
   *   发消息 ⇒ 新 turn 的 live 快照从空开始（首帧 progress 还没带 goal）⇒ 横幅消失；
   *   下一帧 progress 带上 goal ⇒ 又出现 ⇒ **抽搐**。而 `state.goal` 是**会话级**权威
   *   （`applySessionFields` 维护，跨回合存活，`get_goal` 兜底刷新）⇒ 必须读它。
   *   字段映射：`types.GoalInfo{text,status}` → `chattypes.GoalInfo{objective,status}`。
   */
  goalText(): string {
    const g = this.state.goal;
    if (g === null || g === undefined || g.objective === undefined) {
      return '';
    }
    return g.objective;
  }

  goalStatusText(): string {
    const g2 = this.state.goal;
    if (g2 === null || g2 === undefined || g2.status === undefined || g2.status.length === 0) {
      return 'active';
    }
    return g2.status;
  }

  /**
   * **本地乐观清除目标** —— `clear_goal` RPC 成功后由页面调用（对齐 web
   * `web/src/workspace/panels/AgentPanel.tsx:864-874` 的 `goalEditRef.current.commit(null, seq)`）。
   *
   * ⛔ 为什么必须有：服务端**会**推 `{objective:"",status:"cleared"}` 的显式清除标记
   *   （`core/reduce.ts:88-97` 的 goal 三态语义已支持），但**只靠它不行** —— RPC 已成功而
   *   推送延迟/丢失时，界面会一直显示一个**后端已删掉的目标**（用户 2026-10-13 亲报
   *   「goal 的删除按钮点击后前端还显示 goal，虽然后端已经删掉了」）。web 的做法就是
   *   本地先覆盖（乐观），推送到达即同值收敛（幂等）。
   * ⛔ 走 `applySessionFields(s, undefined, null)`（reduce 的**同一个**会话级字段更新器）：
   *   `null` = 显式清除、`undefined` = todos 不动 ⇒ **不另写一套 state 更新语义**。
   * ⚠️ 只在**成功**后调用：失败时保留 banner（配合页面的 toast，用户能分清"没删掉"）。
   */
  clearGoalLocal(): void {
    this.pendingGoalUntilMs = Date.now() + 3000;
    if (this.state.goal === null) {
      return;
    }
    this.state = applySessionFields(this.state, undefined, null);
    this.onUpdate();
  }

  /**
   * **本地乐观设置/更新目标** —— `set_goal` RPC 成功后由页面调用（与 `clearGoalLocal` 对称）。
   *
   * ⛔ 为什么必须有：服务端在 `set_goal` 成功后**不保证**立即推结构化 progress；只等推送时，
   *   编辑保存后 banner 仍显示旧 objective（用户 2026-10-17 亲报「goal 编辑保存后文字不变」）。
   *   web `AgentPanel.tsx` 的 `goalEditRef.commit(...)` 就是本地先覆盖（推送到达即同值收敛）。
   * ⛔ 走 reduce 的**同一个** `applySessionFields`：不另写 state 更新语义。
   */
  setGoalLocal(objective: string): void {
    this.pendingGoalUntilMs = Date.now() + 3000;
    const goal: ChatGoalInfo = { objective: objective, status: 'active' };
    this.state = applySessionFields(this.state, undefined, goal);
    this.onUpdate();
  }

  /**
   * 忙碌 —— 逐字对齐 web `AgentPanel.tsx:713` 的三元公式：
   *   `currentSession.running || progressSnapshot.streaming || busyFallback(activeTurn!==null)`
   * 再叠加 AskUser-pending 的互斥（web 同款：等待用户回答时回合是 PAUSED，不得显示 busy）。
   */
  get busy(): boolean {
    const snap: ProgressSnapshot = liveProgressFromState(this.state);
    // ⛔ `activeTurn !== null` **不再**计入 busy：权威 idle 现在只把 live 的
    //   `streaming` 置 false（不再转 frozen/清 activeTurn）⇒ 若仍用 activeTurn
    //   当 busy 兜底，权威 idle 之后会**永久卡 busy**。`snap.streaming` 本身就是
    //   "live turn 仍在产出"的唯一同源判据（EMPTY_LIVE.streaming=true，
    //   任何被应用的事件都会把它恢复 true），足以覆盖 REST ack→turn_started 窗口。
    // ★ 发送意图窗（用户 2026-10-18 P0「有概率发送后不立刻出现思考中」）：
    //   `turn_started`/ack 是网络往返，ack 还可能没有 turn_id；用户点发送后的**本地
    //   即时反馈**不能等它。发送前先置 `intentBusyAt`，get busy 立刻为 true。
    return (this.state.sessionRunning || snap.streaming || this.sendIntentActive()) && this.askUser === null;
  }

  /** 发送意图窗（≥8s 且 ≥ 发送读超时）：在 REST ack/turn_started 到达前给 composer/占位符即时反馈。 */
  private sendIntentActive(): boolean {
    return this.intentBusyAt > 0 && Date.now() - this.intentBusyAt < SEND_INTENT_WINDOW_MS;
  }

  /** 本会话是否有在飞取消（身份三元组：chat + gen + promise）。 */
  private cancelInFlightHere(): boolean {
    return this.cancelInFlight !== null
      && this.cancelInFlightChat === this.currentChatId
      && this.cancelInFlightGen === this.chatGen;
  }

  /**
   * **身份判据（唯一）**：`await` 之后判断"这个回包还属于发起时的那个会话吗"。
   *
   * ⛔ 2026-10-21 第十二轮审计确证：全仓的异步回包守卫写法不统一 —— 有的只比 `currentChatId`
   *   （**同 chat 重开**这条真实路径下失效：游标自愈/`openSession(同一 chat)` 会 `beginSwitch`
   *   使 gen++ 而 chat 不变），有的写在正路径却漏了 `finally`/`catch`，有的干脆没有。
   *   ⇒ 统一走本函数（gen + chat 双判），新增回包一律 `if (!this.stillSame(gen0, chat0)) return;`。
   */
  private stillSame(gen: number, chat: string): boolean {
    return gen === this.chatGen && chat === this.currentChatId;
  }

  /**
   * 是否已经收到某个 turn 的 finalizer，但还没看到下一个 turn_started。
   *
   * ⛔ 这是「content 后接思考中」在 **排队发送** 场景的漏网之鱼：
   *   旧 `watchBusyWithoutLiveTurn` 用 `sendIntentActive()` 直接豁免所有发送窗口；
   *   但上一 turn 已 `text_final`、用户又发/排队下一条消息时，`sessionRunning`
   *   可能已被乐观置 true，而新 turn 的 `turn_started` 丢失 ⇒ activeTurn=null +
   *   sendIntentActive=true ⇒ 旧守卫直接 return ⇒ 永远不 resync。
   *   只有「刚发送、还没有任何 turn 结束」才允许豁免。
   */
  private finalizedAwaitingTurnStart: boolean = false;

  /** 服务端会话树给出的权威 running（`sessions[i].running`，经 session_running 入状态机）。 */
  get serverRunning(): boolean {
    return this.state.sessionRunning;
  }

  /** 是否有一条在飞的 live turn（会话隔离判据：只读当前 store 的 state）。 */
  hasLiveTurn(): boolean {
    // ⛔ 审计：与 `watchBusyWithoutLiveTurn` 的判据统一 —— 「live 但已停流」
    //   （粗粒度 idle 只停流、保留 activeTurn）**不算**在飞，否则页面会一直画「思考中…」。
    // ⛔ 唯一实现（与 reduce 同源）：见 `chat_types_full.liveRunningIn` 的注释。
    return liveRunningIn(this.state);
  }

  /** 当前是否有尚未被 ack/turn_started 确认的乐观 user 行（发送中）。 */
  hasSendingUser(): boolean {
    for (let i = 0; i < this.state.pendingUsers.length; i++) {
      if (this.state.pendingUsers[i].sending) return true;
    }
    if (this.state.activeTurn !== null) {
      const t = this.state.turns.get(this.state.activeTurn);
      if (t !== undefined && t.user !== null && t.user.sending) return true;
    }
    return false;
  }

  /** 当前是否持有带产出的 live 行（尾块/占位符让位判据）。 */
  hasLiveRowWithContent(): boolean {
    if (this.state.activeTurn === null) {
      return false;
    }
    const snap: ProgressSnapshot = liveProgressFromState(this.state);
    // ⛔ 必须要求 `streaming`：权威 idle 现在只停流、保留 activeTurn（为了不丢同迭代
    //   后续帧）⇒ 若仍以"有内容"当 busy 信号，idle 之后 composer 会永久显示 cancel
    //   （用户症状：cancel 无效/卡死）。`sessionRunning` 由 `get busy` 单独覆盖。
    if (!snap.streaming) {
      return false;
    }
    return snap.streamContent.length > 0 || snap.reasoningStreamContent.length > 0
      || snap.activeTools.length > 0 || snap.streamingTools.length > 0
      || snap.iterationHistory.length > 0;
  }

  /** 状态机自愈：busy=false 却残留空壳 live turn（迟到的进度事件造的）⇒ 由 reduce 的
   *  idle 分支收尾；此处仅保留旧接口名给页面调用（对齐 web 无此步 —— 见对照表）。 */
  pruneEmptyLiveRowIfIdle(): boolean {
    return false;
  }

  /**
   * **「无法追赶的 gap」⇒ 重新加载该会话**（web `AgentPanel.tsx:446-462` 逐字移植）。
   *
   * ⛔ 2026-10-17 P0（用户亲报）：历史停在 `迭代1 迭代2`、在飞已到 50 时"看起来正常"，
   *   50 一结束合成块消失 ⇒ "又只剩旧窗口"。根因不是判据缺失（`reduce.ts:liveAheadGapSig`
   *   一直在自增 `gapReloadToken`），而是**原生侧 0 消费方**——判据触发、没人重载 ⇒
   *   洞永久补不上（典型"死消费"）。web 侧消费方：`markHistoryStale` + `reset` + `reloadChat`。
   *
   * 计数器语义（与 web 同款）：同一缺口形状只触发一次 ⇒ 不可能重载风暴；
   * 重载后状态机归零（token 回 0），**新的**缺口形状才会再次触发。
   */
  private watchGapReload(): void {
    const key: string = `${this.channel}:${this.currentChatId}`;
    const token: number = this.state.gapReloadToken;
    if (this.gapReloadSeenKey !== key) {
      // 新会话首帧只记录（否则切会话会因历史 token 立刻重载一次）
      this.gapReloadSeenKey = key;
      this.gapReloadSeenToken = token;
      return;
    }
    if (token === this.gapReloadSeenToken) {
      return;
    }
    this.gapReloadSeenToken = token;
    console.debug(`[SESSION_RELOAD] 出现无法追赶的 gap ⇒ 重新加载会话 chat=${this.currentChatId} token=${token}`);
    // ① 丢弃带洞的本地窗口（web `agentChat.reset()` —— 同一出口 `initialChatState`）
    // ⛔ 审计确证（确证-3）：`resetStateMachine()` 内部**已经**用 `initialChatState` 重建，
    //   并**保留**同会话的 sessionRunning/goal/todos；紧跟其后的这行 `initialChatState` 会把
    //   那份保留**全部抹掉**（gap 重载恰好发生在长 turn/切回落后会话时 ⇒ goal 横幅消失、
    //   todo 清空、composer 从 cancel 变 send）。⇒ 删除该行，只用单一出口。
    this.gapReloadSeenToken = this.state.gapReloadToken;
    // ⛔ 审计确证（state-final-7 #1）：这里**必须**真正丢弃带洞的本地窗口 —— 此前注释声称
    //   "只用 `resetStateMachine()` 单一出口"，但函数体里**根本没有调用它** ⇒ `history_replaced`
    //   对本地窗口是 **union** ⇒ 带洞的旧迭代一个都不会被丢 ⇒ 历史依旧停在洞处；且同一缺口
    //   形状签名不再变化 ⇒ 不会再次触发 ⇒ 只有切会话才能恢复。
    //   （`resetStateMachine` 内部保留同会话的 running/goal/todos，见其注释。）
    this.resetStateMachine();
    this.rebuildRows();
    // ② 权威重载（web `reloadChat()`）；失败态由 `loadHistory` 自身三态暴露，不静默吞
    this.loadHistory().catch(() => {
    });
  }

  /**
   * 不变量：**一个已结束的 turn 不可能继续持有 busy**。
   *
   * `text_final` 是该 turn 的权威 finalizer；如果它结束时 `sessionRunning` 仍为 true，
   * 只允许两种解释：① 服务端已有**下一个** turn（`activeTurn` 指向别的 turn）；
   * ② 前端状态机丢了事件，当前 busy 是幽灵。②不能等下一个 idle/轮询慢慢自愈——
   * 用户看到的就是「回复已经结束，输入框还在转圈/思考中」。这里直接请求一次权威
   * resync（`resyncAfterResume` 自带 in-flight 合并，不会风暴）。
   *
   * ⛔ 不能把「`sessionRunning` 为 true」直接清零：它可能是后一个 turn 的权威 busy；
   * 判据必须是 **结束的 turn 是否仍是 activeTurn（或已无 activeTurn）**。
   */
  private watchTurnEndedWhileBusy(prev: ChatState, next: ChatState, ev: DomainEvent): void {
    if (ev.type !== 'text_final') {
      return;
    }
    if (ev.commandReply === true || !next.sessionRunning) {
      return;
    }
    const ended: TurnID | null = ev.turnID !== null ? ev.turnID : prev.activeTurn;
    if (ended === null) {
      return;
    }
    // 已有后续 turn 占有 busy（activeTurn 指向另一个 turn）⇒ 合法。
    if (next.activeTurn !== null && next.activeTurn !== ended) {
      return;
    }
    log('resync', `turn 已结束但仍 busy chat=${this.currentChatId} turn=${String(ended)} active=${String(next.activeTurn)}`);
    this.resyncAfterResume('turn-end-while-busy', true);
  }

  /**
   * 兜底不变量：**busy=true 时必须有 live turn 承载它**。
   *
   * 用户 2026-10-20 原话：「一个 turn 已经结束了，会话还是 busy ⇒ 一定要 resync；
   * busy 只能是之后的 turn。」若 finalizer/事件丢失导致 `sessionRunning` 残留，
   * `activeTurn` 已为 null（或指向 committed/frozen）⇒ 本地没有任何 turn 能解释
   * 这个 busy ⇒ 请求权威 history 校准。
   *
   * ⛔ 发送意图窗内 activeTurn 尚未由 turn_started 建立，这是合法的本地反馈，
   * 不能 resync（否则每次发送都会多打一次 history）。
   */
  private clearBusyWithoutLiveTimer(): void {
    if (this.busyWithoutLiveTimer >= 0) {
      clearTimeout(this.busyWithoutLiveTimer);
      this.busyWithoutLiveTimer = -1;
    }
  }

  private watchBusyWithoutLiveTurn(next: ChatState): void {
    if (!next.sessionRunning) {
      this.clearBusyWithoutLiveTimer();
      return;
    }
    if (Date.now() - this.resetAwaitingTurnStartAt < 15000) {
      return;
    }
    if (this.sendIntentActive()) {
      return;
    }
    let hasLive: boolean = false;
    if (next.activeTurn !== null) {
      const t = next.turns.get(next.activeTurn);
      hasLive = t !== undefined && t.phase.kind === 'live' && t.phase.data.streaming === true;
    }
    if (hasLive) {
      this.clearBusyWithoutLiveTimer();
      return;
    }
    const silent: boolean = Date.now() - this.lastEventAtMs >= 3000;
    const cooled: boolean = Date.now() - this.busyWithoutLiveReloadAt >= 15000;
    if (silent && cooled) {
      this.clearBusyWithoutLiveTimer();
      this.busyWithoutLiveReloadAt = Date.now();
      log('resync', `会话 busy 但没有 live turn chat=${this.currentChatId} active=${String(next.activeTurn)} ⇒ 轻量探针校准`);
      this.probeActiveStall('busy-without-live-turn').catch(() => {});
      return;
    }
    if (this.busyWithoutLiveTimer < 0) {
      const gen: number = this.chatGen;
      const chat: string = this.currentChatId;
      this.busyWithoutLiveTimer = setTimeout(() => {
        this.busyWithoutLiveTimer = -1;
        if (this.disposed || !this.stillSame(gen, chat)) {
          return;
        }
        if (!this.state.sessionRunning || this.hasLiveTurn() || this.sendIntentActive()) {
          return;
        }
        if (Date.now() - this.lastEventAtMs < 3000) {
          this.watchBusyWithoutLiveTurn(this.state);
          return;
        }
        this.busyWithoutLiveReloadAt = Date.now();
        log('resync', `静默 3s 后仍 busy 且无 live turn chat=${chat} ⇒ 轻量探针校准`);
        this.probeActiveStall('busy-without-live-turn').catch(() => {});
      }, 3200);
    }
  }

  /** 把一批 DomainEvent 依次喂给状态机，然后重建渲染行。 */
  /**
   * **发送意图窗内的 `session_running(false)` 是滞后证据** —— 必须丢弃，不得进状态机。
   *
   * ⛔ 为什么（2026-10-21 结构性收口，与 `applyLocalIdle` 同一条规则）：
   *   客户端的 `sending` 证据集里有 `session_running`（第 7-8 轮为了让"卡住的发送中"能收敛）。
   *   但用户**刚点发送**时，REST 对账/乐观状态可能立刻推一条 `session_running(false)`
   *   （turn 还没 announce，session-tree 仍是 idle）⇒ 状态机据此把**所有** pending 的
   *   `sending` 清掉 ⇒ 气泡提前显示"已发送"；若那条 POST 随后失败，`user_fail` 删行
   *   ⇒ **消息静默消失**（用户以为已发出）。
   *   ⇒ 唯一真源判断在 store（它知道 POST 在飞）：窗内的 `running=false` 一律不进状态机。
   *   真实收尾不会丢：窗结束后 ack/turn_started/text_final/对账都会再来。
   */
  private staleRunningFrame(ev: DomainEvent): boolean {
    // ⛔ 2026-10-21（state-gate-12-2 确证）：服务端真正的 idle 归一为 **`session(busy=false)`**
    //   （`normalize.ts`），而不是 `session_running(false)`（后者前后端都由客户端合成）
    //   ⇒ 只拦前者的旧实现把真正的 idle 放行，且 `settleIntentOnAuthoritative` 还会**把窗清零**
    //   ⇒ 发送后 1 个 RTT 内一条上一轮/重放的 coarse idle 就把刚点亮的 busy 关掉（输入框
    //   「停止」→「发送」、气泡仍「发送中」），随后 ack 又点亮 ⇒ 2s 级抽搐；窗被销毁后
    //   所有窗内守卫全部失效。⇒ 两种形态都在窗内丢弃（idle 只是滞后证据，回合真结束会有
    //   ack/turn_started/text_final/对账再来）。
    if (ev.type === 'session_running') {
      return !ev.running && this.sendIntentActive();
    }
    if (ev.type === 'session') {
      return !ev.busy && this.sendIntentActive();
    }
    return false;
  }

  /** 仅真实服务端活动事件才刷新 `lastLiveEventAtMs`，防止 `history_replaced`/`session_running` 污染静默判定。 */
  private static isLiveActivityEvent(ev: DomainEvent): boolean {
    if (ev.type === 'turn_started' || ev.type === 'stream' || ev.type === 'iteration'
      || ev.type === 'turn_compacted' || ev.type === 'notification_injected') {
      return true;
    }
    if (ev.type === 'session' && ev.busy === true) {
      return true;
    }
    return false;
  }

  private pushEvents(evs: readonly DomainEvent[] | null): void {
    // ⛔ 审计确证（确证-1）：主 SSE 入口是**批量** `pushEvents`（单条 `pushEvent` 只是其中一支）。
    //   此前只有单条入口刷新 `lastEventAtMs` ⇒ 三处「事件静默」闸门（探针/看门狗/迟到 idle）
    //   在事件正在流时也恒判"静默" ⇒ 会误关 busy、每 30s 重拉整段 history。
    if (evs !== null && evs.length > 0) {
      this.lastEventAtMs = Date.now();
      for (let k = 0; k < evs.length; k++) {
        if (ChatStore.isLiveActivityEvent(evs[k])) {
          this.lastLiveEventAtMs = this.lastEventAtMs;
          break;
        }
      }
    }
    if (evs === null) {
      return;
    }
    let next: ChatState = this.state;
    let lastEndedTurn: TurnID | null = null;
    const goalSuppressed: boolean = this.pendingGoalUntilMs > Date.now();
    const goalLocal: ChatGoalInfo | null = this.state.goal;
    for (let i = 0; i < evs.length; i++) {
      const prev: ChatState = next;
      this.settleIntentOnAuthoritative(evs[i]);
      // ⛔ 发送意图窗内的 `session_running(false)` 是滞后证据（见 `staleRunningFrame`）：
      //   不丢给状态机，否则在途气泡会被提前标成"已发送"（POST 失败后删行 = 消息消失）。
      if (this.staleRunningFrame(evs[i])) {
        continue;
      }
      next = reduce(next, evs[i]);
      // ⛔ 影子引擎必须**与主路径同源**：主 SSE 入口是**批量** `pushEvents`（单条 `pushEvent`
      //   只是一支），此前只在单条路径喂影子 ⇒ 影子缺绝大多数事件（行级对照会假红、切行源必丢）。
      this.runShadowModel(evs[i]);
      // 记录本批最后一个 turn finalizer；最终统一用 next 的 activeTurn 判定
      // 「busy 是否属于后续 turn」，避免一批里 turn A 结束 + turn B 启动时误 resync。
      // ⛔ 必须先落成局部变量：`evs[i]` 的重复索引访问在 TS 里不做判别联合收窄。
      const ev: DomainEvent = evs[i];
      if (ev.type === 'text_final' && ev.commandReply !== true) {
        lastEndedTurn = ev.turnID !== null ? ev.turnID : prev.activeTurn;
      }
    }
    if (goalSuppressed) {
      next = applySessionFields(next, undefined, goalLocal);
    }
    this.state = next;
    this.checkStateInvariants('batch');
    this.rebuildRows();
    if (lastEndedTurn !== null && next.sessionRunning
      && (next.activeTurn === null || next.activeTurn === lastEndedTurn)) {
      log('resync', `turn 已结束但仍 busy chat=${this.currentChatId} turn=${String(lastEndedTurn)} active=${String(next.activeTurn)}`);
      this.resyncAfterResume('turn-end-while-busy', true);
    }
    this.watchBusyWithoutLiveTurn(next);
    // ⛔ 洞检测的**唯一消费点**（见 `watchGapReload`）
    this.watchGapReload();
  }

  /**
   * **生产侧不变量体检** —— 把 `core/state_invariants.ts` 的同一份判据接进运行时。
   *
   * 为什么（用户 2026-10-21：「状态变化必打日志 + 原因」，「不许再出新问题」）：
   *   `tools/tests/state_fuzz.test.ts` 只在 CI 里穷举；真机上如果某个**没被穷举到的**
   *   路径写出非法状态，现场只能靠肉眼。把判据接到唯一出口 ⇒ 真机日志里直接出现
   *   `不变量违反(I1): busy=true 与 sessionRunning=false 相反`，可归因、可复现。
   *   ⛔ 与测试同一份函数：两处判据永不漂移（结构/成本都只有一份）。
   *   成本：只在**生命周期类**事件后跑（O(回合数)），不进入流式热路径。
   */
  private checkStateInvariants(tag: string): void {
    const v: string[] = invariantViolations(this.state);
    if (v.length > 0) {
      log('state', `不变量违反(${tag}) chat=${this.currentChatId} :: ${v.join(' | ')}`);
    }
  }

  /** 单事件便捷。 */
  private pushEvent(ev: DomainEvent): void {
    // ⛔ 发送意图窗内的 `session_running(false)` 是滞后证据（见 `staleRunningFrame`）。
    if (this.staleRunningFrame(ev)) {
      return;
    }
    // ⛔ 审计确证（state-audit-8）：`lastEventAtMs` 曾是**死字段**（只读不写）⇒ 两处
    //   "事件静默 ≥3s"闸门恒成立（`Date.now() - 0` 永远很大）⇒
    //   ① `watchBusyWithoutLiveTurn` 的静默判据失效；② 探针的"服务端明确 idle 才收尾"
    //   在事件正流时也会生效（会误关 busy）。必须在这里（所有事件的唯一入口）刷新。
    this.lastEventAtMs = Date.now();
    if (ChatStore.isLiveActivityEvent(ev)) {
      this.lastLiveEventAtMs = this.lastEventAtMs;
    }
    const prev: ChatState = this.state;
    const wasRunning: boolean = prev.sessionRunning;
    const goalSuppressed: boolean = this.pendingGoalUntilMs > Date.now();
    const goalLocal: ChatGoalInfo | null = this.state.goal;
    this.settleIntentOnAuthoritative(ev);
    this.state = reduce(this.state, ev);
    this.runShadowModel(ev);
    // ⛔ 2026-10-21（state-gate-12-6 确证-2）：goal 乐观抑制窗此前只写在**批量**入口
    //   `pushEvents`，而 `historyToReplaced` 走**单条** `pushEvent` ⇒ 用户点 ✕ 之后，
    //   一条在清除前发起的 `/api/history` 回包（落在 3s 窗内）会把旧目标写回 state
    //   ⇒ **已删除的目标横幅重新出现**。⇒ 两条入口同一条规则（窗内把本地 goal 盖回去）。
    if (goalSuppressed) {
      this.state = applySessionFields(this.state, undefined, goalLocal);
    }
    // ⛔ 状态迁移日志（用户 2026-10-21：「每次状态变化必须要打印日志还有原因」）：
    //   任何 running 0↔1 都必须留下"是哪条事件/哪条路径"的证据，否则抽搐无法归因。
    // todos 变化日志（用户 2026-10-21：「todo_write 之后 todo 没立刻更新」—— 必须能看出
    // 到底是**状态机没收到**、还是**页面投影被拦**）。
    let todosChanged: boolean = prev.todos.length !== this.state.todos.length;
    if (!todosChanged) {
      for (let ti = 0; ti < this.state.todos.length; ti++) {
        if (prev.todos[ti].text !== this.state.todos[ti].text
          || prev.todos[ti].status !== this.state.todos[ti].status) {
          todosChanged = true;
          break;
        }
      }
    }
    if (todosChanged) {
      log('todos', `state.todos ${prev.todos.length}→${this.state.todos.length} cause=ev:${ev.type}`);
    }
    if (wasRunning !== this.state.sessionRunning) {
      this.lastBusyCause = `ev:${ev.type}`;
      log('state', `running ${wasRunning ? 1 : 0}→${this.state.sessionRunning ? 1 : 0}`
        + ` cause=${this.lastBusyCause} turn=${this.state.activeTurn !== null ? this.state.activeTurn : 0}`);
    }
    // 与批量入口同源的不变量体检（真机上单事件路径同样要能抓到非法终态）。
    this.checkStateInvariants(`ev:${ev.type}`);
    this.rebuildRows();
    this.watchTurnEndedWhileBusy(prev, this.state, ev);
    this.watchBusyWithoutLiveTurn(this.state);
    // ⛔ 洞检测的**唯一消费点**（见 `watchGapReload`）
    this.watchGapReload();
  }

  /** `pullIter` 的合并（同一 (turn,iter) 在 2s 内只拉一次；跨会话回包由 `fetchIterationDetail` 守卫）。 */
  private pullIterAt: Map<string, number> = new Map<string, number>();

  private pullIterationDetail(turn: number, iter: number): void {
    if (turn <= 0 || iter <= 0) {
      return;
    }
    const key: string = `${turn}#${iter}`;
    const now: number = Date.now();
    const last: number | undefined = this.pullIterAt.get(key);
    if (last !== undefined && now - last < 2000) {
      return;
    }
    this.pullIterAt.set(key, now);
    // 已有的权威拉取入口：结果经 `iterations_loaded` 回到**同一条**事件管道
    this.fetchIterationDetail(turn, iter).catch(() => {
      // 失败静默：下一帧仍会再发 effect（合并窗过后）
    });
  }

  /** `pullTurn` 的合并（同一轮 3s 内只重载一次；-1 = 整体不可信，走 10s 冷却）。 */
  private pullTurnAt: Map<number, number> = new Map<number, number>();

  private pullTurnAuthoritative(turn: number): void {
    const now: number = Date.now();
    const win: number = turn > 0 ? 3000 : 10000;
    const last: number | undefined = this.pullTurnAt.get(turn);
    if (last !== undefined && now - last < win) {
      return;
    }
    this.pullTurnAt.set(turn, now);
    if (this.pullTurnAt.size > 32) {
      this.pullTurnAt.clear();
      this.pullTurnAt.set(turn, now);
    }
    log('model', `effect⇒权威重载 turn=${turn}（合并窗 ${win}ms）`);
    this.resyncAfterResume(`model-pull-turn-${turn}`, true);
  }

  /**
   * **新模型影子引擎**（`docs/STATE-MODEL.md` §8 W1）。
   * 同一事件流并行跑 `adapt → stepAll`，把结果投影成行（`applyModel`），与旧管线的
   * 结构比对（回合数 / 每回合块数 / 工具数）。**只记日志，不写状态、不发网络**。
   * ⛔ effects 只在这里被**记录**（`pullIter`/`pullTurn`/`snapshot`）——接线期由 W2 落地。
   */
  private runShadowModel(ev: DomainEvent): void {
    if (ev.type === 'history_replaced') {
      const ids: number[] = [];
      for (let i = 0; i < ev.turns.length; i++) { ids.push(ev.turns[i].id as number); }
      log('diag', `HR act=${ev.active === null || ev.active === undefined ? -1 : (ev.active.turnID as number)}`
        + ` turns=${ids.length} ids=${ids.length > 0 ? `${ids[0]}..${ids[ids.length - 1]}` : '-'}`
        + ` legacy=${ev.legacy.length}`);
    } else if (ev.type === 'iterations_loaded') {
      log('diag', `IL turn=${ev.turnID as number} its=${ev.iterations.length} activeTurn=${this.state.activeTurn === null ? -1 : this.state.activeTurn as number}`);
    } else if (ev.type === 'turn_started') {
      log('diag', `TS turn=${ev.turnID as number}`);
    }

    // ⛔ demo 模式也必须喂影子：行源是模型 ⇒ 不喂则 demo 会话空白（判据 `demo_account` 抓）。
    if (this.currentChatId.length === 0) {
      return;
    }
    if (this.shadow.chat !== this.currentChatId) {
      this.shadow = emptyState(this.currentChatId, 1, 0);
      this.shadowRows = new Map<string, ChatRow>();
    }
    // ⛔ 唯一入口 `stepEvent`：`history_replaced` = 权威水合（构造），其余 = wire 帧。
    const cancelTarget: number = this.cancelTargetTurn;
    const res = stepEvent(this.shadow, ev, this.currentChatId, cancelTarget);
    // turn-less 收尾帧用掉归属后清零（幂等：目标轮已收尾时 bridge 会丢弃，这里同样清零）
    if (this.cancelTargetTurn > 0 && ev.type === 'text_final'
      && (ev.turnID === undefined || ev.turnID === null)) {
      this.cancelTargetTurn = 0;
    }
    if (this.cancelTargetTurn > 0 && ev.type === 'turn_started'
      && (ev.turnID as number) > this.cancelTargetTurn) {
      this.cancelTargetTurn = 0;
    }
    this.shadow = res.state;
    for (let i = 0; i < res.effects.length; i++) {
      const e = res.effects[i];
      if (e.kind === 'pullIter') {
        log('model', `effect=pullIter turn=${e.turn} iter=${e.iteration}`);
        // ⛔ **必须真的去拉**（2026-10-22 真机：「重连后卡死在老 turn 不 resync」的主根因）：
        //   模型对外只有一个通道 = effect（`docs/STATE-MODEL.md` §8 W1）；旧实现只打日志
        //   ⇒ 缺口永远补不上 ⇒ 模型每帧重复发出同一个 effect（真机日志 `effect=pullTurn
        //   turn=1127` 刷屏）、`live` 永远停在旧轮。按 (turn,iter) 合并，防每次重放都打一枪。
        this.pullIterationDetail(e.turn as number, e.iteration as number);
      } else if (e.kind === 'pullTurn') {
        log('model', `effect=pullTurn turn=${e.turn}`);
        // 整轮不可信 ⇒ 走唯一权威重载出口（按 turn 合并：同一轮 3s 内只重载一次）
        this.pullTurnAuthoritative(e.turn as number);
      } else {
        log('model', 'effect=snapshot（整体不可信）');
        this.pullTurnAuthoritative(-1);
      }
    }
    // ── 结构比对（零差异才算通过 W1）──
    let oldBlocks: number = 0;
    this.state.turns.forEach((t) => {
      oldBlocks += t.phase.kind === 'committed' ? t.phase.payload.iterations.length
        : (t.phase.kind === 'live' ? t.phase.data.iterations.length : 0);
    });
    let newBlocks: number = 0;
    this.shadow.turns.forEach((t) => {
      newBlocks += t.blocks.length;
    });
    const liveNew: number = this.shadow.live !== null ? 1 : 0;
    const liveOld: number = this.state.activeTurn !== null ? 1 : 0;
    // 迭代号水位 + 工具数：能把"块数相同但内容错位"也钓出来（只读诊断）
    let liveIterOld: number = 0;
    if (this.state.activeTurn !== null) {
      const t0 = this.state.turns.get(this.state.activeTurn);
      if (t0 !== undefined && t0.phase.kind === 'live') {
        liveIterOld = t0.phase.data.iter;
      }
    }
    const liveIterNew: number = this.shadow.live !== null ? this.shadow.live.iteration : 0;
    const toolCountNew: number = allToolCalls(this.shadow).length;
    if (oldBlocks !== newBlocks || liveOld !== liveNew || liveIterOld !== liveIterNew) {
      this.shadowDiff++;
      // 投影一次（同时验证 ArkTS 桥接可用；只在差异时做，避免每帧开销）
      const rows = applyModel(this.shadow, this.shadowRows);
      // ⛔ 行级对照（ROWDIFF）已完成使命：行源已切到模型并在真机验证通过，
      //   这里不再每帧跑旧 `deriveRows`（省 O(rows)/帧 的诊断开销）。
      log('model', `DIFF#${this.shadowDiff} ev=${ev.type} blocks=${oldBlocks}->${newBlocks}`
        + ` live=${liveOld}->${liveNew} iter=${liveIterOld}->${liveIterNew}`
        + ` tools=${toolCountNew} rows=${rows.length}`);
    }
  }

  /**
   * 发送意图窗（8s）只用于 ack/turn_started 到达前的本地反馈；**任何权威回合事件**
   * 都必须终止它，否则 ack 里续期后 turn 在 8s 内收尾 ⇒ 幽灵 busy（页面显示思考中）。
   */
  private settleIntentOnAuthoritative(ev: DomainEvent): void {
    if (ev.type === 'turn_started') {
      // 新 turn 真正开始了：之前 finalizer 留下的“等待新 turn”窗口结束。
      this.finalizedAwaitingTurnStart = false;
      this.intentBusyAt = 0;
      return;
    }
    if (ev.type === 'text_final') {
      // 正常 turn 的权威收尾。命令回复（commandReply）不属于 turn 生命周期。
      if (ev.commandReply !== true) {
        this.finalizedAwaitingTurnStart = true;
      }
      this.intentBusyAt = 0;
      return;
    }
    if (ev.type === 'phase_done') {
      this.intentBusyAt = 0;
      return;
    }
    if (ev.type === 'session' && ev.busy === false) {
      this.finalizedAwaitingTurnStart = false;
      this.intentBusyAt = 0;
    }
  }

  private rebuildRows(): void {
    // ⛔ 滚动/触摸期挂起：状态机继续累加，但**不碰** `rowCache` 里的 ChatRow（@ObjectLink
    //   会绕过页面 syncFrom 早退，每帧改 content/iterations ⇒ 行高抖动）。恢复时一次重建。
    if (this.uiSuspended) {
      return;
    }
    const next: ChatRow[] = applyModel(this.shadow, this.rowCache);
    for (let i = 0; i < next.length; i++) {
      const r: ChatRow = next[i];
      if (r.role === 'assistant') {
        const cf: ChangedFileStat[] | undefined = r.turnID > 0 ? this.turnChangedFilesMap.get(r.turnID) : undefined;
        if (cf !== undefined && cf.length > 0) {
          r.changedFiles = cf;
        }
        const artRefs: TurnArtifactRef[] | undefined = r.turnID > 0 ? this.turnArtifactsMap.get(r.turnID) : undefined;
        if (artRefs !== undefined && artRefs.length > 0) {
          r.artifacts = artRefs;
        }
        const ts: string | undefined = r.turnID > 0 ? this.turnTimestampMap.get(r.turnID) : undefined;
        if (ts !== undefined && ts.length > 0 && r.timestamp.length === 0) {
          r.timestamp = ts;
        } else if (!r.isLive && r.timestamp.length === 0) {
          const nowIso: string = new Date().toISOString();
          r.timestamp = nowIso;
          if (r.turnID > 0) {
            this.turnTimestampMap.set(r.turnID, nowIso);
          }
        }
        const rated: number | undefined = this.feedbackRatings.get(r.id);
        r.feedbackRating = rated !== undefined ? rated : 0;
      }
    }
    let structural: boolean = this.rows.length !== next.length;
    if (!structural) {
      for (let i = 0; i < next.length; i++) {
        if (this.rows[i] !== next[i]) { structural = true; break; }
      }
    }
    if (structural) { this.rowsGen = this.rowsGen + 1; }
    this.rowsRev = this.rowsRev + 1;
    this.rows = next;
    // ⛔ 压缩点代数（用户 2026-11-20：真机  仍无胶囊）：
    //    的  在本机**驱动不了 build()**（同 2026-11-18
    //   「迭代完成即消失」那条 P0）⇒ 压缩点写进持有者也不会重绘。
    //   ⇒ 这里用**组件级**代数（ 在普通组件里可靠）：压缩点集合一变就 +1，
    //     订阅它的视图自己重渲染。只在**签名变化**时发（不逐帧打扰）。
    let csig: string = '';
    for (let i = 0; i < next.length; i++) {
      const cps = next[i].compactions;
      if (cps === undefined || cps.length === 0) {
        continue;
      }
      csig += `${next[i].id}:${cps.length}`;
      for (let k = 0; k < cps.length; k++) {
        const cp = cps[k];
        const clen: number = cp.content !== undefined ? cp.content.length : 0;
        csig += `/${cp.afterIteration}:${clen}:${cp.timestamp !== undefined ? cp.timestamp : ''}`;
      }
      csig += ';';
    }
    if (csig !== this.compactionSig) {
      this.compactionSig = csig;
      const cg: number = AppStorage.get<number>('compactionGen') ?? 0;
      AppStorage.setOrCreate('compactionGen', cg + 1);
    }
    this.onUpdate();
    // ⛔ 切会话诊断：只在真正切会话时打日志，避免 rebuildRows 每帧刷屏淹没关键日志
    if (this.sid !== this.lastLoggedSid) {
      console.debug(`[SWITCH] loaded sid=${this.sid} chatId=${this.currentChatId} channel=${this.channel} rows=${this.rows.length} histErr=${this.historyError}`);
      this.lastLoggedSid = this.sid;
    }
  }

  /** 清空行缓存（切会话 / 整体复位时）。 */
  private resetRows(): void {
    this.state = initialChatState(this.currentChatId);
    this.rowCache = new Map();
    this.turnChangedFilesMap = new Map();
    this.turnArtifactsMap = new Map();
    this.turnTimestampMap = new Map();
    this.feedbackRatings = new Map();
    this.rows = [];
  }

  /** 历史分页（loadMore / loadNewer / 随机定位跳转游标） */
  hasMore: boolean = false;
  hasNewer: boolean = false;
  oldestId: number = 0;
  newestId: number = 0;
  loadingMore: boolean = false;
  loadingNewer: boolean = false;
  /** 全会话回合大纲（`POST /api/history/outline`，支持跨未加载窗口随机跳转） */
  outlineTurns: HistoryTurnOutline[] = [];
  outlineTotal: number = 0;
  outlineHasMore: boolean = false;
  loadingOutline: boolean = false;
  /** 侧边栏会话分页与筛选（唯一真源：`POST /api/sessions/list`，对齐 Web `useSessionStore.ts`） */
  sessionsHasMore: boolean = false;
  sessionsNextCursor: SessionsListCursorData | null = null;
  sessionsArchivedCount: number = 0;
  sessionsProjects: SessionProjectStat[] = [];
  sessionsArchivedFilter: string = 'exclude';
  sessionsWorkDirFilter: string = '';
  loadingMoreSessions: boolean = false;
  /** 已通过分页加载的深页会话：刷新第 1 页时保留，防止后台刷新清空已翻页内容（Web `deeperPagesRef`）。 */
  private sessionsDeeperPages: SessionItem[] = [];
  /** 侧边栏会话刷新代号（单调递增，淘汰乱序回包）。 */
  private sessionsRefreshSeq: number = 0;
  /** 第 1 页刷新并发去重句柄。 */
  private sessionsPageInflight: Promise<void> | null = null;
  /**
   * `loadMore` 的**真结果**（空串 = 无错误；`LOADMORE_ERR_NOCURSOR` = 游标失效；其余 = 可读原因）。
   *
   * ⛔ 为什么必须有（2026-10-15 用户亲报「加载不出更早」）：旧实现的三道闸门
   *    （`!hasMore || loadingMore || oldestId <= 0`）**全部静默 `return`**，且请求失败**无 catch**
   *    （异常直接抛进 `onScrollIndex` 回调、无人接）⇒ 头部提示仍写着「下拉到底部自动加载更早消息」
   *    （它按 `hasMore` 渲染）而列表**永远不动、零反馈**。真结果必须落成可读字段
   *    （页面据此 toast + 自愈），⛔ 绝不静默。
   */
  loadMoreErr: string = '';

  /** 待回答的 AskUser（服务端权威：每会话至多一个） */
  askUser: AskUserPrompt | null = null;

  /**
   * **已答/已取消**的那个 AskUser 的 `request_id`（闪回防线）。
   *
   * ⛔ 用户亲报（2026-10-16）：「ask user **提交或者 cancel 后必须立刻消失**，现在消失了**还会出现一瞬间**，
   *    严重 bug」。根因有两层，缺一不可：
   *   ① 清除时机：旧实现 `await POST` 之后才清 ⇒ 往返期间面板仍在；
   *   ② **回填**：往返期间任何在途 progress 载荷都带同一个 pending 问题 ⇒
   *      `pickAskUserFromProgress` 把它**写回** `askUser` ⇒ 面板"消失又冒出来一下"。
   *   ⇒ 记下刚答过的 `request_id`，服务端在收尾期重发**同一问题**时一律**不弹**；
   *     模型随后问**新**问题（新 `request_id`）时照常弹（⛔ 不靠时间窗，靠身份）。
   */
  private answeredAskId: string = '';

  /** 待发队列 */
  queue: QueueItem[] = [];
  /**
   * 行 id 的单调计数器。
   *
   * ⛔ 必须全局唯一：`ForEach` 的 key 一旦重复，ArkUI 会复用/错位组件 —— 表现就是"整个渲染错乱"
   * （与 Web 端 React 重复 key 的 #185 同源）。原先 id 由 消息id / turnID / Date.now() 拼接，
   * 跨命名空间会撞（`a-<消息id>` vs `a-<turnID>`），同一毫秒连发两条也会撞 ⇒ 统一用计数器。
   */
  private idSeq: number = 1;

  /** 标记行内容已变（ForEach key 随 rev 变化 ⇒ 强制重建该项，避免显示陈旧内容）。 */
  private touch(row: ChatRow): void {
    row.rev = row.rev + 1;
  }

  private nextRowID(prefix: string): string {
    this.idSeq++;
    return `${prefix}-${this.idSeq}`;
  }


  /** 变更通知（页面接到 @State 上） */
  /** 新模型影子状态（每 chat 代数重开；⛔ 只读比对，不驱动 UI）。 */
  private shadow: ModelState = emptyState('', 1, 0);
  /** 影子行的复用缓存（身份稳定；只在 DIFF 时投影一次，成本可忽略）。 */
  private shadowRows: Map<string, ChatRow> = new Map<string, ChatRow>();
  private shadowDiff: number = 0;

  onUpdate: () => void = () => {
  };

  constructor(baseUrl: string) {
    this.http = new XbotHttp(baseUrl);
    this.sse = new SseClient(baseUrl);
    this.sse.cookieProvider = (): string => this.http.cookieHeaderForStream();
    this.sse.onState = (state: string) => {
      this.connState = state;
      // 应用日志（用户要求）：连接态变化是排障第一条线索（重连风暴 / 静默死一眼可辨）。
      log('sse', state);
      if (state !== 'open' && this.sseOpenedOnce) {
        this.sseHadDisconnect = true;
      }
      if (state === 'open') {
        const reconnected: boolean = this.sseHadDisconnect;
        this.sseOpenedOnce = true;
        this.sseHadDisconnect = false;
        // 重连后必须对账：断线期间可能错过 idle/busy 事件（错过 idle ⇒ 永远"运行中"）
        // ⛔ 不能先 loadSessions 再 resyncAfterResume：后者内部**已经**先 loadSessions
        //    ⇒ 同一轮重连打两次会话树（resume 预算 = 最多一次 reopen 的成本）。
        if (reconnected && this.resumeActive) {
          // 断线期间还可能错过**已完成的通知/回合**（SSE ring 淘汰后仅靠 session-tree
          // 不会带消息正文）⇒ 重连后必须做一次权威 history 重载，不能只看连接状态。
          // ⛔ 只有当前展示中的 store 才做：后台 tab 的 store 也会重连，N 个 store
          // 同时 loadHistory 会在 UI 线程上解析 N 份大历史 ⇒ 恢复休眠时整页冻死
          //（用户 2026-10-19 实测）。后台 store 切回来时 openSession 会自己加载。
          // 重连是状态可能已分叉的边界：不能被 1.2s 节流吞掉（否则只更新
          // session-tree，正文/live 永远不重新对齐）。
          // ⛔ 2026-10-22 用户亲报「重新连接时历史推进到下一个 turn 有 bug」：
          //   旧实现**无条件**权威重载 ⇒ ①每断必重历史（慢/闪）；②与服务端快照错位时
          //   （旧轮被水合成 running）表现更糟。⇒ 重连也走**同一处连续性判据**：
          //   NONE 只对账会话树、GAP 只补洞、RELOAD（换轮/服务端要求/后台期间跑完）才重载。
          this.resumeContinuity('sse-reopen').catch(() => {
            // 恢复失败不阻断重连本身（SSE 仍会继续投递新事件）
          });
        } else {
          this.loadSessions().catch(() => {
            // 对账失败不影响连接本身
          });
        }
      }
      this.onUpdate();
    };
    // 会话凭证失效（任何请求/SSE 401）⇒ 同时清掉通知与角标：
    // 通知内容属于一个**已经进不去的会话**（点它只会再吃一次 401），且登出后也不该留未读提醒。
    const onExpired = () => {
      clearAll();
      this.onAuthExpired();
    };
    this.sse.onUnauthorized = () => {
      onExpired();
    };
    this.http.onUnauthorized = () => {
      onExpired();
    };
  }

  // ── 会话 ───────────────────────────────────────────────────────────────────

  /**
   * `loadSessions` 的**并发去重**底座（2026-10-17 P0-B）：快速频繁切会话 ⇒ 多个 openSession
   * 并发进 `loadSessions` ⇒ N 个重复 `/api/session-tree` 请求在飞（模拟器 relay backlog=8
   * 易被打满 ⇒ 请求挂死）+ 响应乱序互相覆盖。in-flight 复用：先到的请求挂 Promise，后到者
   * 直接 await 同一份；成败都会清 inflight（失败绝不缓存 ⇒ 下次重试是新请求）。
   */
  private sessionsInflight: Promise<SessionTreeData> | null = null;

  private fetchSessionsOnce(): Promise<SessionTreeData> {
    if (this.sessionsInflight !== null) {
      return this.sessionsInflight;
    }
    const p: Promise<SessionTreeData> = this.http.postAs<SessionTreeData>('/api/session-tree', new EmptyReq());
    this.sessionsInflight = p.then((d: SessionTreeData): SessionTreeData => {
      this.sessionsInflight = null;
      return d;
    }).catch((e: Object): Promise<SessionTreeData> => {
      this.sessionsInflight = null;
      throw e as Error;
    });
    return this.sessionsInflight;
  }

  /** 打开 AppGallery 本地演示模式（不连任何真实服务端）。 */
  enableDemo(): void {
    this.demoMode = true;
    // demo 没有真实 SSE；页面 sendDraft 的闸门是 connState==='open'，
    // 否则用户输入会被拦成「未连接，正在重连」。
    this.connState = 'open';
    this.sessions = demoSessions();
    this.onUpdate();
  }

  /** 跨 store 切换时继承侧边栏会话目录与分页/筛选态，彻底消除切换瞬间 `sessions=0` 闪空。 */
  seedSessionCatalogFrom(prev: ChatStore | null): void {
    if (prev === null || prev === this) {
      return;
    }
    this.sessions = prev.sessions.slice();
    this.sessionsDeeperPages = prev.sessionsDeeperPages.slice();
    this.sessionsHasMore = prev.sessionsHasMore;
    this.sessionsNextCursor = prev.sessionsNextCursor;
    this.sessionsArchivedCount = prev.sessionsArchivedCount;
    this.sessionsArchivedFilter = prev.sessionsArchivedFilter;
    this.sessionsWorkDirFilter = prev.sessionsWorkDirFilter;
    this.sessionsProjects = prev.sessionsProjects.slice();
    this.sessionsFetchedAt = prev.sessionsFetchedAt;
    if (prev.settingsFresh) {
      const copied: Record<string, string> = {};
      const sk: string[] = Object.keys(prev.settings);
      for (let i = 0; i < sk.length; i++) {
        copied[sk[i]] = prev.settings[sk[i]];
      }
      this.settings = copied;
      this.settingsFresh = true;
    }
  }

  /** 侧边栏会话唯一复合键（`channel:canonicalChatId`，避免跨渠道同 id 误去重丢会话）。 */
  private sessionItemCompositeKey(s: SessionItem): string {
    const ch: string = s.channel !== undefined && s.channel.length > 0 ? s.channel : 'web';
    const rawId: string = s.full_key !== undefined && s.full_key.length > 0 ? s.full_key : s.chat_id;
    return `${ch}\u0000${canonicalChatId(ch, rawId)}`;
  }

  /** 合并并按复合键去重会话数组（保持先见顺序）。 */
  private appendUniqueSessionItems(base: SessionItem[], extra: SessionItem[] | undefined): SessionItem[] {
    const arr: SessionItem[] = arrOrEmpty(extra);
    if (arr.length === 0) {
      return base;
    }
    const out: SessionItem[] = base.slice();
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < out.length; i++) {
      const k: string = this.sessionItemCompositeKey(out[i]);
      if (k.length > 0) {
        seen.add(k);
      }
    }
    for (let i = 0; i < arr.length; i++) {
      const item: SessionItem = arr[i];
      if (item.chat_id === undefined || item.chat_id.length === 0) {
        continue;
      }
      const k: string = this.sessionItemCompositeKey(item);
      if (!seen.has(k)) {
        seen.add(k);
        out.push(item);
      }
    }
    return out;
  }

  /** 按会话树刷新当前会话的子代理列表（无论来源是 `/api/sessions/list` 还是兜底 `/api/session-tree`）。 */
  private syncSubAgentsFromSessions(list: SessionItem[], orphans?: SessionItem[]): void {
    const node: SessionItem | null = resolveSessionNode(list, this.channel, this.currentChatId);
    const actives: SessionItem[] = activeSubAgentNodes(node);
    const subs: SubAgentRow[] = [];
    for (let i = 0; i < actives.length; i++) {
      subs.push(subAgentRowOf(actives[i]));
    }
    this.subagents = subs;
    this.subagentsAll = allSubAgentRows(node, orphans);
  }

  /**
   * 侧边栏会话刷新统一入口（唯一真源）：
   * 此前 `loadSessions()` 打 `/api/session-tree`（750 条）、`loadSessionsPage(true)` 打 `/api/sessions/list`
   * （40 条）互相覆盖同一份 `this.sessions`，造成会话时隐时现。现全部收敛到 `loadSessionsPage(true)`
   * （与 Web `useSessionStore.ts` 单一真源完全一致：60 条/页 + 保留深页 + 404 回退 `/api/session-tree`）。
   */
  async loadSessions(): Promise<void> {
    const gen: number = this.chatGen;
    await this.loadSessionsPage(true);
    if (gen !== this.chatGen) {
      return;
    }
  }

  /** 旧版服务端（无 `/api/sessions/list`）兜底走 `/api/session-tree`。 */
  private async loadSessionsLegacyTree(seq: number, gen: number, forChat: string): Promise<void> {
    const data: SessionTreeData = await this.fetchSessionsOnce();
    if (seq !== this.sessionsRefreshSeq) {
      return;
    }
    const sessionList: SessionItem[] = arrOrEmpty(data.sessions);
    const list: SessionItem[] = sessionList.length > 0 ? sessionList : arrOrEmpty(data.chats);
    if (data.sessions === null || data.sessions === undefined) {
      return;
    }
    this.sessions = list;
    this.sessionsDeeperPages = [];
    this.sessionsHasMore = false;
    this.sessionsNextCursor = null;
    if (gen === this.chatGen && forChat === this.currentChatId) {
      this.syncSubAgentsFromSessions(list, data.orphan_subagents);
    }
    this.sessionsFetchedAt = Date.now();
    void runningAfterReconcile;
    this.onUpdate();
  }

  /**
   * 权威 idle 的**本地落点**（逐字移植 web `agent-idle` → `useSessionStore.setStatus(selector,'idle')`）。
   *
   * 为什么必须本地置位、不能只靠 REST 对账：web 权威明确 —— `session(idle)` 与 PhaseDone
   *   都在**内存里**把会话标记 idle（`useSessionStore.ts:1697` 原文 *"Don't call refresh() here
   *   — it causes a race where the HTTP response (which may be stale) overwrites the SSE-driven
   *   status"*）。原生此前只发 REST `loadSessions()` ⇒ `serverRunning()` 要等一个往返才转 false
   *   ⇒ composer 的 busy 拖后（用户 2026-10-12：*"iter 结束如果最后没 tool … 应该立刻进入
   *   idle"*）。
   *
   * 两个动作**同帧**：
   *   ① 会话树内存置位（`running=false`）⇒ 页面 `serverRunning()/freshServerRunning` 立即转
   *      false（`fingerprintSessions` 含 running ⇒ 页面下一帧即同步；`busyNow` 的四路 OR 少一路）；
   *   ② 状态机 `session_running(false)` ⇒ 清权威闸门 + 把仍 live 的 turn **定格收尾**
   *      （`reduce.ts:515-533`：activeTurn=null、内容保留、streaming=false）。
   *
   * 幂等：会话树已 false + `sessionRunning` 已 false 时，reduce 返回原 state（零渲染变化）。
   */
  /**
   * 把被时间窗挡下的 idle 排到窗口之后**补判一次**（不是丢弃）。
   * 只补一次、且校验 disposed / 仍同一会话（跨会话不补）。
   */
  private scheduleIdleRetry(chatId: string, authoritative: boolean = false): void {
    if (this.pendingIdleTimer >= 0 || this.disposed) {
      return;
    }
    // ⛔ 审计确证（state-gate-7-9）：注释写"只补一次"，但被守卫再次挡下时会**无条件重排自己**
    //   ⇒ 陈旧 live 在场时每 2.1s 永久唤醒、idle 永不落地（busy 卡死 + 无谓耗电）。
    // ⛔ 审计确证（state-gate-9-2）：预算 3×2.1s≈6.3s **短于**发送意图窗 8s ⇒ 窗内到达的
    //   权威 idle 在补判次数耗尽后被丢弃（本函数上方注释承诺"不是丢弃"）。
    //   ⇒ 结构性判据：**窗内不消耗预算**、等待时长按"窗还剩多久"算（跨过窗口只需一次），
    //     窗过后最多再补 2 次；`>= 8` 只是防死循环的硬闸（与窗无关）。
    const inWindow: boolean = this.sendIntentActive();
    if (!inWindow && this.idleRetryAttempts >= 2) {
      return;
    }
    if (this.idleRetryAttempts >= 8) {
      return;
    }
    this.idleRetryAttempts++;
    // ⛔ 2026-10-21（state-gate-12-2 确证）：必须用**真窗**（`SEND_INTENT_WINDOW_MS`）。
    //   用 8s 时，`elapsed ∈ (8s,20s]` 段算出的 wait 退化成 100ms ⇒ 每次重排都消耗预算
    //   ⇒ 8 次硬闸在 ~0.8s 内耗尽 ⇒ **窗内到达的权威 idle 被丢弃**（输入框卡「停止/思考中」）。
    const wait: number = inWindow
      ? Math.max(100, SEND_INTENT_WINDOW_MS - (Date.now() - this.intentBusyAt) + 50)
      : 2100;
    this.pendingIdleTimer = setTimeout(() => {
      this.pendingIdleTimer = -1;
      if (this.disposed || this.currentChatId !== chatId) {
        return;
      }
      // ⛔ 审计确证（fe-store-audit）：补判**不能降级**权威证据 —— `PhaseDone` 是"回合已结束"
      //   的权威事实，若在这条路径上被当成非权威（`false`），2.1s 后又会因 `hasLiveTurn` 被
      //   无限期推迟 ⇒ 回合已结束但输入框仍 cancel/「思考中」。
      this.applyLocalIdle(chatId, authoritative);
    }, wait);
  }

  private applyLocalIdle(chatId: string, authoritative: boolean = false, turnHint: number = 0): void {
    // ⛔ **turn 水位闸门**（P0，2026-10-24）：这条 idle 若属于**比当前在跑更旧**的一轮 ⇒ 丢弃。
    //   为什么必须在 store 这一层再加一道：`applyLocalIdle` 被**探针/心跳**直接调用，
    //   绕过了 `reduce.session` 里已有的 idleTurn 校验 ⇒ 旧轮迟到 idle 能把在跑的新轮压成 idle
    //   （用户点名的「排队消息立刻出队 ⇒ 恢复 busy」竞态里，最容易被踩的就是这一枪）。
    if (turnHint > 0 && this.state.activeTurn !== null
      && turnHint < (this.state.activeTurn as number)) {
      log('idle', `丢弃陈旧 idle（turn=${turnHint} < active=${this.state.activeTurn as number}）`);
      return;
    }
    // ⛔ 发送意图窗口内绝不收尾：重载/对账在 turn_started 之前看到的 running=false 是
    //   **滞后证据**（用户 2026-10-21 日志：`resume(send-ack-sync)` 之后紧跟
    //   `running 1→0 cause=ev:session_running`，再被 `history_replaced` 拉回 ⇒ 抽搐）。
    if (this.sendIntentActive()) {
      this.scheduleIdleRetry(chatId, authoritative);
      return;
    }
    // ⛔ 用户 2026-10-21 P0（「busy 途中会突然 IDLE 一下然后又变回来」）：
    //   非权威 idle 只有在**事件流已经静默**时才可以收尾。否则（SSE 正在推帧）一条
    //   迟到/回放的 coarse idle 就会把 busy 闪成 idle，下一帧又拉回 busy ⇒ 抽搐。
    if (!authoritative && Date.now() - this.lastEventAtMs < 2000) {
      // ⛔ 确证-3：窗口内不能**丢**，排队到窗口结束后再判一次（否则永久 busy）。
      this.scheduleIdleRetry(chatId, authoritative);
      return;
    }
    // ② SSE 意图：idle 证据时刻（对账时用于压住"矛盾的旧 busy"）
    this.idleRetryAttempts = 0;
    log('idle', `回合结束 chat=${chatId} 权威=${authoritative ? 'PhaseDone' : 'SSE idle'}`);
    this.lastBusyCause = `local-idle:${authoritative ? 'auth' : 'sse'}`;
    // ⛔ 非权威（coarse `session(idle)` / `agent-idle`）且状态机**仍认为会话在跑 + 有 live turn**
    //   ⇒ 这条 idle 陈旧/错传 ⇒ **绝不**冻结在跑 turn（对齐 reduce `session_idle` 的
    //   `if (s.sessionRunning) return s` 闸门）。本函数此前走了**唯一没闸门**的
    //   `session_running(false)` 分支 —— 正是用户 2026-10-16 P0「长工具被误标失败 / 迭代整行
    //   消失」的根因：冻结后 `foldInFlightToIterations` 把在飞工具标 `error`，下一条事件又提回 live。
    //   权威路径（本帧 `hasFreshPhaseDone` 命中，已按 turnID 归属校验）才允许即刻收尾。
    // ⛔ 审计确证（state-check-9 C1/C2）：判据曾是「sessionRunning && activeTurn !== null」，
    //   而"已停流但指针仍在"**正是**幽灵 busy 的形态 ⇒ 唯一兜底（探针的"后端明确 idle"）
    //   被自己的闸门挡死，且这里**静默丢弃**（不排队，违反字段注释的契约）⇒ 永久「思考中」。
    //   ⇒ 判据收敛到「live 且 streaming」（与 hasLiveTurn / watchBusyWithoutLiveTurn 同源），
    //   被挡下时也排队补判。
    if (!authoritative && this.hasLiveTurn()) {
      // （权威路径不会走到这里的排队分支，见 scheduleIdleRetry 的透传）
      this.scheduleIdleRetry(chatId, authoritative);
      return;
    }
    // ⛔ 只有**真正被接受**的 idle 才写意图窗口：写在闸门之前会让一条被拒绝的陈旧 idle
    //   污染 `runningAfterReconcile`（下一轮对账把 running 判 false ⇒ 短暂假 idle 再翻回）。
    this.intentIdleAt = Date.now();
    // ⛔ ArkTS 禁对象展开（`arkts-no-spread`，门禁 ④ 实测抓到 `store.ets` 的对象字面量展开）
    //    ⇒ 原地改字段（`SessionItem` 字段可写）。页面按 `fingerprintSessions`（含 running）
    //    的**值**变化识别 ⇒ `this.sessions = store.sessions.slice()` 换新数组引用 ⇒ 重渲。
    for (let i = 0; i < this.sessions.length; i++) {
      if (this.sessions[i].chat_id === chatId && this.sessions[i].running === true) {
        this.sessions[i].running = false;
      }
    }
    // pushEvent → rebuildRows → onUpdate（页面据此同步会话树 + 行）。
    this.pushEvent({ type: 'session_running', running: false });
  }

  /**
   * 新建会话（web `useSessionStore.ts:1451-1485`）。
   *
   * `label` 可选：**空/未给 ⇒ 不发 label 字段**（服务端自动生成，与本改动前的行为逐字节一致）；
   * 非空 ⇒ 透传（web `NewSessionDialog.tsx:54` 的同口径：`label.trim() || undefined`）。
   * 判据见 `tools/tests/parity_defer.test.ts`（加性：零参调用仍成立）。
   *
   * ⛔ 2026-10-22 用户亲报「新建后不自动切过去 / 侧栏不刷新」的根因：旧实现把
   *   「建 + 刷列表 + `openSession`」揉在一起，而 `openSession` 用的渠道是**当前 store 的
   *   `this.channel`**（新建会话服务端恒落在 `web`）⇒ 非 web 会话里新建 ⇒ 打开错误租户
   *   （`/api/history` 404）⇒ 看着像"没跳"。⇒ 本方法**只建会话 + 刷列表，返回新 id**；
   *   切换身份一律走页面唯一出口 `switchSession(id, 'web')`（池/SSE/splash/当前标记同一条路）。
   * ⛔ 服务端回包是**平铺** `{ok:true, chat_id}`（`web_api.go:handleChats` POST）。
   */
  async createSession(label?: string): Promise<string> {
    const created: SessionItem = await this.http.postAs<SessionItem>(
      '/api/chats/create', new CreateChatReq(label));
    await this.loadSessions();
    // ⚠️ 外来 JSON：字段可能是 null（服务端 nil → null）⇒ 三态判空，否则 `.length` 会炸
    const newId: string | null | undefined = created.chat_id;
    // ⛔ 缺 id 不抛（历史判据 `store_null.test.ts ⑤`：服务端回 `chat_id:null` 时
    //   **绝不能抛**——旧实现 `created.chat_id.length` 直接炸）。返回空串，由调用方
    //   决定提示（页面：新建成功但没拿到 id ⇒ 给出可读 toast，绝不再"看起来切过去了"）。
    if (newId === undefined || newId === null || newId.length === 0) {
      return '';
    }
    return newId;
  }

  // ── P8 面板数据（定时任务 / 后台任务 / Runner；子代理取会话树） ──────────────

  /** 定时任务（`POST /api/cron/list` → `{tasks}`） */
  cronTasks: CronJob[] = [];
  /** 后台 shell 任务（`POST /api/tasks/list` → `{background_tasks}`） */
  bgTasks: BgTask[] = [];
  /** 终端（PTY）列表（`POST /api/terminal/list` → `{terminals}`）。 */
  terminals: TerminalInfo[] = [];
  /** 受管机器（RPC `runner_list` → `{runners}`；凭据绝不下发） */
  runners: RunnerRow[] = [];
  /** 子代理（会话树的 orphan_subagents） */
  subagents: SubAgentRow[] = [];
  /**
   * **全量**子代理行（含 idle / 完成 / 历史），带层级深度 —— 面板「代理」tab 的真源。
   * 2026-10-26 用户：「子代理视图要展示层级，也要能看到 idle 的子代理」。
   * ⛔ 与 `subagents`（仅活跃，tab 角标/侧栏用）并存：两者判据不同，别合并。
   */
  subagentsAll: SubAgentRow[] = [];

  // ── 通信视图（web `/court`）──────────────────────────────────────────────
  //   数据源 = `GET /api/groups` / `/members` / `/messages` + SSE `group.message`
  //   （`channel/web/web_group.go`）。⛔ 失败**不伪造数据**（web CourtConsole 同口径：
  //   真实页面从空态开始，只有 `/court-demo` 才用内置演示数据）。
  courtGroups: CourtGroup[] = [];
  courtMembers: CourtMember[] = [];
  courtMessages: CourtMessage[] = [];
  /** 当前选中的群组 id（空 = 无群组/未加载）。 */
  courtGroupId: string = '';
  courtLoading: boolean = false;
  /** 可读错误（空 = 无错误）。 */
  courtError: string = '';
  /** `group.message` 实时订阅是否在线。 */
  courtLive: boolean = false;
  /** 面板自己的 SSE（⛔ 不能复用主 `sse`：它按 chat 单订阅，换目标会互相踢）。 */
  private courtSse: SseClient | null = null;

  /**
   * 用户设置（服务端权威；键为**本地键名**）。
   * `POST /api/settings`（空体）→ `{settings:{服务端键:值}}` ⇒ `toLocalSettings` 本地化。
   */
  settings: Record<string, string> = {};
  /**
   * 单会话主题回退 p0（2026-10-17 用户亲报「切部分会话突然变回深色，只有那个会话深色，
   * 开设置又变浅」）：settings 副本是否经 loadSettings 确认——新建/切身份时 false
   *（旧缓存不算数），loadSettings 完成才 true。页面主题块只信 fresh 的 settings
   *（旧深值不再覆盖全局 themeName——此前只治了「空串」没治「旧值」，:2213 注释的
   * 2026-10-13 同症状修复的补刀）。
   */
  settingsFresh: boolean = false;

  async loadSettings(): Promise<void> {
    const gen: number = this.chatGen;
    const forChat: string = this.currentChatId;
    const raw: Record<string, Object> = await this.http.postAs<Record<string, Object>>(
      '/api/settings', new EmptyReq());
    // settings 是账号级（含 web:session:starred / 主题 / 语言），冷启动时在 openSession 之前发起
    // （forChat === ''）；仅在已绑定具体会话且随后切走时才丢弃旧响应。
    if (forChat.length > 0 && (gen !== this.chatGen || forChat !== this.currentChatId)) {
      return;
    }
    const srv: Object | undefined = raw['settings'];
    // 服务端 nil map → JSON null；只判 undefined 会把 null 交下去（toLocalSettings(null) 崩）。
    const map: Record<string, string> = isPresent(srv) ? srv as Record<string, string> : {};
    this.settings = toLocalSettings(map);
    const starredVal: string = this.settings[KEY_STARRED] !== undefined ? this.settings[KEY_STARRED] : '';
    log('settings', `loaded keys=${Object.keys(this.settings).length} starredLen=${starredVal.length} starred=${starredVal.slice(0, 160)}`);
    // 服务端设置里的语言是权威：启动/刷新设置时同步运行时语言（与 web `xbot-locale` 同键）。
    setLocale(normalizeLocale(this.settings['xbot-locale']));
    this.settingsFresh = true;
    this.syncAppAccent();
    this.syncNotifyPrefs();
    this.onUpdate();
  }

  /**
   * 把 settings 里的强调色同步给 `core/theme` 的**应用级覆盖**。
   *
   * 为什么在这里（2026-10-11 真机实证「强调色全局空操作」的修复）：
   *   `paletteOf(theme)` 是**唯一取色入口**，40 个组件共 80 处都走它；而"强调色叠加"此前只发生在
   *   `pages/Index.ets` 的 `pal()` 里 ⇒ 组件（含设置面板自身）拿不到 ⇒ 标签写 `湖蓝`、按钮仍是主题紫。
   *   现在覆盖值随 settings 落到 `core/theme`，`paletteOf` 据此自动叠加 ⇒ **全站一致**。
   * ⛔ 组件不得直接调 `setAppAccent`（唯一写入点 = 这里）。
   */
  private syncAppAccent(): void {
    const v: string | undefined = this.settings[KEY_ACCENT];
    setAppAccent(v !== undefined ? v : '');
  }

  /**
   * 把 settings 里的通知偏好同步给 `core/notify` 的**模块级缓存**（`applyNotifyPrefs`）。
   *
   * 为什么必须有它（2026-10-11 同批审计钓出，**与强调色同一类缺陷**）：
   *   `core/notify.ets` 的 `shouldNotify`（`:458`）与出通知正文的 `notifyBodyPlan(..., currentPrefs.detail)`
   *   （`:1035`）**都只读模块级 `currentPrefs`**；而它唯一的写入入口 `applyNotifyPrefs` 交付时写着
   *   "由页面在设置加载/变更时调用（**本文件不碰 UI**）" —— **那个接线从未发生**（全仓 0 调用）
   *   ⇒ `currentPrefs` 恒为 `notifyPrefsFrom({})` ＝**三类开关全开**，用户在设置里关掉
   *   「收到提问时通知 / 回合完成时通知 / 通知显示回复内容」**全都不生效**（死开关）。
   *   现在改在**settings 唯一落点**（本方法，与 `syncAppAccent` 同址）下沉 ⇒ 无需页面记得调。
   */
  private syncNotifyPrefs(): void {
    applyNotifyPrefs(this.settings);
  }

  /** 保存若干设置项（本地键 → 服务端键后批量写；本地缓存同步更新，界面立即生效）。 */
  async saveSettings(pairs: Record<string, string>): Promise<void> {
    const srv: Record<string, string> = {};
    const nextMap: Record<string, string> = {};
    const curKeys: string[] = Object.keys(this.settings);
    for (let i = 0; i < curKeys.length; i++) {
      nextMap[curKeys[i]] = this.settings[curKeys[i]];
    }
    const keys: string[] = Object.keys(pairs);
    for (let i = 0; i < keys.length; i++) {
      const k: string = keys[i];
      srv[serverKey(k)] = pairs[k];
      nextMap[k] = pairs[k];
    }
    this.settings = nextMap;
    this.syncAppAccent();
    this.syncNotifyPrefs();
    const body: SettingsReq = new SettingsReq(srv);
    await this.http.post('/api/settings', body);
    this.onUpdate();
  }

  /**
   * 切**当前会话**的模型（RPC `select_model`）——对齐 web `ModelSelector.handleSelect`
   * （`ModelSelector.tsx:73` → `api.ts:796 selectModel`）。
   *
   * ⛔ 2026-10-17 P0 修复：旧实现打 `POST /api/llm-config {action:'set_model'}`，
   *    那条路由只在 `channel/web/web.go:918` 注册为**配置 upsert**、不认 `action`
   *    ⇒ 请求 200 但**什么都没切**（用户亲报「所有会话里切换模型都是无效的」）。
   *    正解是 RPC `select_model {sub_id, model, chat_id, channel}` —— 服务端按
   *    (channel, chat_id) 落到该会话；`chat_id` 缺失会被服务端直接拒。
   * 切换后刷新 llm 配置与用量（模型名显示 = `currentModelText(llmCfg, modelText(usage))`）。
   */
  async setModel(subId: string, model: string): Promise<void> {
    const chatId: string = this.currentChatId;
    await rpc<void>(this.http, RPC_SELECT_MODEL,
      new SelectModelParams(subId, model, chatId, this.channel));
    await this.loadLlmConfig();
    await this.loadStatus();
    // ⛔ 会话订阅（含 `model`）**必须**一起刷：徽章的权威源是它（见 `sessionModel` 注释）
    await this.loadSessionSubscription();
    this.onUpdate();
  }

  /**
   * 列目录（`POST /api/fs/list {path, show_hidden?}` → `{entries:[{name,isDir,size,mode,modTime}]}`）。
   * 输入框 `@` 文件补全用；文件管理面板用（`showHidden` 来自面板的隐藏文件开关）。
   * 服务端已做路径安全校验（resolveSafePath）。
   *
   * ⛔ 请求体由 `core/files.ets:fsListBody` **单点**构造（键名 `show_hidden` 与服务端 query 键
   *    `showHidden` 的驼峰/下划线差异是 footgun，见该函数注释）。
   */
  async listFs(path: string, showHidden: boolean = false): Promise<FsEntry[]> {
    const body: FsListBody = fsListBody(path, showHidden);
    const raw: Record<string, Object> = await this.http.postAs<Record<string, Object>>('/api/fs/list', body);
    const arr: Object | undefined = raw['entries'];
    return arrOrEmpty(arr as FsEntry[]);
  }

  /**
   * 读文件（`POST /api/fs/read {path}` → `{content,language,size,isBinary,encoding?}`）。
   *
   * 权威契约 = 服务端 `channel/web/web_fs.go:fsReadResponse`（⛔ 不是 `/api/files/*`）。
   * 文件管理面板用；`isBinary` 为真时 `content` 无意义（面板改走图片/字节通道）。
   */
  async readFs(path: string, silent: boolean = false): Promise<FsReadResult> {
    const body: Record<string, string> = { 'path': path };
    return await this.http.postAs<FsReadResult>('/api/fs/read', body, HTTP_READ_TIMEOUT_MS, !silent);
  }

  /**
   * 递归搜索（`POST /api/fs/search {query,path?,limit?,show_hidden?}` → `{results:[{path,name,isDir}]}`）。
   *
   * 权威契约 = 服务端 `channel/web/web_rest.go:482-501`（POST 壳）+ `web_fs.go:472-548`（递归 walk）。
   * ⛔ 请求体由 `core/files.ets:fsSearchBody` **单点**构造 —— POST body 键名 `query` 与 GET query
   *    键名 `q` 的差异是 footgun（写错 ⇒ 服务端 400，不是空结果）。
   * ⛔ 响应键是 `results`（**不是** `entries`）。
   */
  async searchFs(query: string, path: string, showHidden: boolean = false): Promise<FsSearchEntry[]> {
    const body: FsSearchBody = fsSearchBody(query, path, showHidden);
    const raw: Record<string, Object> = await this.http.postAs<Record<string, Object>>('/api/fs/search', body);
    const arr: Object | undefined = raw['results'];
    return arrOrEmpty(arr as FsSearchEntry[]);
  }

  /**
   * 为一个 **GenUI（`display_html`）面板**建分享，返回可交 `WebSurface` 载入的 URL。
   *
   * ── 为什么走分享（完整依据见 `core/genui.ets` 头注释）──────────────────────────
   * 面板是 LLM 生成的 **TSX**，ArkTS 禁动态求值 ⇒ 原生**不执行**它；唯一与 web 一致的
   * 落地是把源码交给 web **自己的** shareRenderer（`xbot.genui` 插件注册的
   * `xbot.genui/tsx`）在 ArkWeb 里渲染 —— 且**只渲染这个面板**（用户点名过：
   * 不要「整屏变成 web 版的完整聊天应用」）。
   *
   * `POST /api/share/create`（后端 `channel/web/web_share.go:34`）body
   * `{plugin_id, content_type, payload, title}` ⇒ data `{token, path:'/s/<token>', …}`。
   * ⛔ 请求体由 `core/genui.genuiShareBody` **单点**构造；URL 由 `genuiPanelUrl` 拼。
   */
  async shareGenuiPanel(code: string, title: string): Promise<string> {
    const body: GenuiShareBody = genuiShareBody(code, title);
    const raw: Record<string, Object> = await this.http.postAs<Record<string, Object>>('/api/share/create', body);
    const p: Object | undefined = raw['path'];
    const path: string = p !== undefined && p !== null ? p.toString() : '';
    return genuiPanelUrl(this.http.baseUrl, path);
  }

  async loadCronTasks(): Promise<void> {
    const gen: number = this.chatGen;
    const forChat: string = this.currentChatId;
    const raw: Record<string, Object> = await this.http.postAs<Record<string, Object>>(
      '/api/cron/list', new SessionReq(this.channel, this.wireChatId()));
    // ⛔ 审计确证：await 后无身份守卫 ⇒ 切会话时旧回包写进新会话（面板串台）。
    if (gen !== this.chatGen || forChat !== this.currentChatId) {
      return;
    }
    const arr: Object | undefined = raw['tasks'];
    this.cronTasks = arrOrEmpty(arr as CronJob[]);
    this.onUpdate();
  }

  /** 删除一条定时任务（`POST /api/cron/remove` body `{channel, chat_id, job_id}`）。 */
  async removeCronTask(jobId: string): Promise<void> {
    const body: Record<string, string> = {
      'channel': this.channel, 'chat_id': this.wireChatId(), 'job_id': jobId,
    };
    await this.http.post('/api/cron/remove', body);
    await this.loadCronTasks();
  }

  async loadBgTasks(): Promise<void> {
    const gen: number = this.chatGen;
    const forChat: string = this.currentChatId;
    const raw: Record<string, Object> = await this.http.postAs<Record<string, Object>>(
      '/api/tasks/list', new SessionReq(this.channel, this.wireChatId()));
    if (gen !== this.chatGen || forChat !== this.currentChatId) {
      return;
    }
    const arr: Object | undefined = raw['background_tasks'];
    this.bgTasks = arrOrEmpty(arr as BgTask[]);
    this.onUpdate();
  }

  /**
   * 终止一条后台任务（RPC `kill_bg_task`，参数 `{task_id}`）—— web `BackgroundPanel.kill`
   * （`workspace/panels/BackgroundPanel.tsx:172` `ws.rpc('kill_bg_task', {task_id})`）同源。
   * 成功后重拉列表（web 靠 30s 轮询；这里立刻刷，用户按下去就能看到状态变化）。
   */
  async killBgTask(taskId: string): Promise<void> {
    await rpc<void>(this.http, 'kill_bg_task', new KillBgTaskParams(taskId));
    await this.loadBgTasks();
  }

  // ── 通信视图（web `/court`，`components/court/CourtConsole.tsx` 同源）──────────

  /**
   * 加载通信视图：群列表 → **首个可见群** → 成员（组织树）→ 消息（keyset 首页）。
   *
   * ⛔ 失败必须落在 `courtError` 上并**清空数据**（绝不伪造演示内容）：web 的 `/court`
   *   在 API 失败时显示错误 + 空视图，只有 `/court-demo` 才用内置 seed（用户 2026-10-20 明确要求）。
   * ⛔ await 之后必须校验**会话身份**（同 `loadCronTasks`）：面板在飞期间切会话/重开 store
   *   时，旧回包不得写进新会话。
   */
  async loadCourt(): Promise<void> {
    if (this.disposed) {
      return;
    }
    const gen: number = this.chatGen;
    const forChat: string = this.currentChatId;
    this.courtLoading = true;
    this.courtError = '';
    this.onUpdate();
    try {
      const groupsRaw: Record<string, Object> = await this.http.getAs<Record<string, Object>>('/api/groups');
      if (gen !== this.chatGen || forChat !== this.currentChatId) {
        return;
      }
      const groups: CourtGroup[] = arrOrEmpty(groupsRaw['groups'] as CourtGroup[]);
      if (groups.length === 0) {
        this.courtGroups = [];
        this.courtGroupId = '';
        this.courtMembers = [];
        this.courtMessages = [];
        this.courtError = '当前账号还没有可见群组';
        return;
      }
      const g: CourtGroup = groups[0];
      const gid: string = g.id !== undefined && g.id !== null ? g.id : '';
      const membersRaw: Record<string, Object> = await this.http.getAs<Record<string, Object>>(
        `/api/groups/${encodeURIComponent(gid)}/members`);
      const msgsRaw: Record<string, Object> = await this.http.getAs<Record<string, Object>>(
        `/api/groups/${encodeURIComponent(gid)}/messages?limit=200`);
      if (gen !== this.chatGen || forChat !== this.currentChatId) {
        return;
      }
      this.courtGroups = groups;
      this.courtGroupId = gid;
      this.courtMembers = arrOrEmpty(membersRaw['members'] as CourtMember[]);
      this.courtMessages = arrOrEmpty(msgsRaw['items'] as CourtMessage[]);
      if (this.courtMessages.length === 0) {
        this.courtError = '该群在当前会话视角没有消息';
      }
    } catch (e) {
      if (gen !== this.chatGen || forChat !== this.currentChatId) {
        return;
      }
      this.courtError = readableRpcError((e as Error).message);
      this.courtGroups = [];
      this.courtGroupId = '';
      this.courtMembers = [];
      this.courtMessages = [];
    } finally {
      if (gen === this.chatGen && forChat === this.currentChatId) {
        this.courtLoading = false;
        this.onUpdate();
      }
    }
  }

  /** 切到另一个可见群（成员 + 消息一起换；实时订阅跟着换）。 */
  async selectCourtGroup(groupID: string): Promise<void> {
    if (groupID.length === 0 || groupID === this.courtGroupId) {
      return;
    }
    const gen: number = this.chatGen;
    const forChat: string = this.currentChatId;
    this.courtGroupId = groupID;
    this.courtLoading = true;
    this.courtError = '';
    this.courtMembers = [];
    this.courtMessages = [];
    this.onUpdate();
    try {
      const membersRaw: Record<string, Object> = await this.http.getAs<Record<string, Object>>(
        `/api/groups/${encodeURIComponent(groupID)}/members`);
      const msgsRaw: Record<string, Object> = await this.http.getAs<Record<string, Object>>(
        `/api/groups/${encodeURIComponent(groupID)}/messages?limit=200`);
      if (gen !== this.chatGen || forChat !== this.currentChatId || this.courtGroupId !== groupID) {
        return;
      }
      this.courtMembers = arrOrEmpty(membersRaw['members'] as CourtMember[]);
      this.courtMessages = arrOrEmpty(msgsRaw['items'] as CourtMessage[]);
      if (this.courtMessages.length === 0) {
        this.courtError = '该群在当前会话视角没有消息';
      }
    } catch (e) {
      if (gen === this.chatGen && forChat === this.currentChatId && this.courtGroupId === groupID) {
        this.courtError = readableRpcError((e as Error).message);
      }
    } finally {
      if (gen === this.chatGen && forChat === this.currentChatId) {
        this.courtLoading = false;
        this.onUpdate();
      }
    }
    // 实时订阅必须跟着新群走（服务端按 (channel, chat) 路由，群过滤在客户端做）。
    if (this.courtLive) {
      this.openCourtLive();
    }
  }

  /**
   * 订阅 `group.message`（实时追加新群消息）。
   *
   * ⛔ 为什么必须**独立** SseClient：主 `this.sse` 是「一个 chat 一个订阅」
   *   （`SseClient.connect` 换目标会 close 旧连接 + 清续传游标）⇒ 复用会**踢掉**聊天流。
   *   与 web `components/court/api.ts:subscribeGroupMessages` 同款（它也是独立 EventSource）。
   * ⛔ 收下的消息**只按 id 幂等追加**（`appendCourtMessage`），不改历史、不合并正文。
   */
  openCourtLive(): void {
    if (this.disposed || this.courtGroupId.length === 0) {
      return;
    }
    this.closeCourtLive();
    const client: SseClient = new SseClient(this.http.baseUrl);
    this.courtSse = client;
    client.connect(this.wireChatId(), this.channel, this.http.cookieHeaderForStream(),
      (event: string, data: string) => {
        if (event !== 'group.message') {
          return;
        }
        const payload: CourtEventPayload | null = parseCourtEvent(data);
        if (payload === null) {
          return;
        }
        const p: CourtEventPayload = payload;
        if (p.group_id !== this.courtGroupId) {
          return; // 别的群：面板只画当前群
        }
        const before: CourtMessage[] = this.courtMessages;
        const next: CourtMessage[] = appendCourtMessage(before, p.message);
        if (next === before) {
          return; // 同 id 重复（SSE 重连回放）：零渲染
        }
        this.courtMessages = next;
        this.onUpdate();
      });
    this.courtLive = true;
    this.onUpdate();
  }

  /** 停止 `group.message` 订阅（面板关闭 / dispose）。 */
  closeCourtLive(): void {
    const c: SseClient | null = this.courtSse;
    this.courtSse = null;
    if (this.courtLive) {
      this.courtLive = false;
    }
    if (c !== null) {
      c.close();
    }
  }

  /**
   * 把**正在执行的前台 shell** 转入后台（RPC `promote_shell`，参数 `{session_key, tool_call_id}`）
   * —— web `ShellPromoteBar`（`components/agent/ToolRender.tsx:491-516`）同源。
   *
   * 成功后返回新后台任务 id（web 拿它显示 done 条 + task_id + toast），并**立刻**重拉后台任务
   * 列表（web 靠 `bg-task-promoted` 事件让任务面板即时刷新，否则 30s 轮询内看不到新任务）。
   *
   * ⛔ `session_key` 必须是**面板所见会话**（`channel:chatID`）—— 服务端按它查注册的
   *    `ForegroundShellHandle`（`tools/shell.go:347` / `tools/shell_promote.go`）；用 shell 自身的
   *    ctx 键在 physicalChannel override / SubAgent 场景下会落空报 `no running shell`
   *    （`docs/agent/gotchas-tools.md:18`）。
   */
  async promoteShell(toolCallId: string): Promise<string> {
    const key: string = promoteSessionKey(this.channel, this.wireChatId());
    const res: PromoteShellResult = await rpc<PromoteShellResult>(
      this.http, 'promote_shell', new PromoteShellParams(key, toolCallId));
    await this.loadBgTasks();
    // ⛔ 转后台是**服务端状态变更**：随后到达的 progress/snapshot 可能不再携带这个前台
    //    shell tool（它已变成 bg task），只靠增量 event 会让 pill 从历史里消失；用户实测
    //    「重新加载 session 才出现」。这里立即做一次权威 history 对账，把服务端已落库的
    //    tool 行拉回来，不依赖下一次手动切会话。
    await this.loadHistory();
    return res.task_id !== undefined && res.task_id !== null ? res.task_id : '';
  }

  /**
   * 终端（PTY）列表 —— 对齐 web `useTerminal` 的 refresh（同一端点 `POST /api/terminal/list`）。
   * ⚠️ body 键是 `chat_id`（**小写**），而 create 用的是 `chatID`（**大写 ID**）——
   * 服务端既有事实（`channel/web/web_pty.go` 的 `terminalListReq` / `terminalCreateReq`），照抄别"统一"。
   */
  async loadTerminals(): Promise<void> {
    const gen: number = this.chatGen;
    const forChat: string = this.currentChatId;
    const body: Record<string, string> = { 'chat_id': this.wireChatId() };
    const raw: Record<string, Object> = await this.http.postAs<Record<string, Object>>(
      '/api/terminal/list', body);
    if (gen !== this.chatGen || forChat !== this.currentChatId) {
      return;
    }
    const arr: Object | undefined = raw['terminals'];
    this.terminals = arrOrEmpty(arr as TerminalInfo[]);
    this.onUpdate();
  }

  /** 新建终端（`POST /api/terminal/create` body `{chatID, cwd}` → `{tid}`）。返回 tid（缺失时空串）。 */
  async createTerminal(cwd: string): Promise<string> {
    const body: Record<string, string> = { 'chatID': this.wireChatId(), 'cwd': cwd };
    const r: Record<string, Object> = await this.http.postAs<Record<string, Object>>(
      '/api/terminal/create', body);
    await this.loadTerminals();
    const tid: Object | undefined = r['tid'];
    return typeof tid === 'string' ? tid as string : '';
  }

  /**
   * 关闭终端（`POST /api/terminal/{tid}/delete`）。
   * 服务端 `Delete` 会一并销毁 PTY（web 侧靠卸载面板触发同一调用）—— 语义与 web **同源**。
   */
  async deleteTerminal(tid: string): Promise<void> {
    await this.http.post(`/api/terminal/${tid}/delete`, new EmptyReq());
    await this.loadTerminals();
  }

  /**
   * 受管机器列表（走 REST RPC 桥 `POST /api/rpc` body `{method, params}`）。
   * 用 RPC 而不是 `/api/runners/list`：后者是给插件面板用的包装，RPC 是同一权威数据源。
   */
  async loadRunners(): Promise<void> {
    // 只发 method：服务端对空 params 会补 `{}`（见 handleRPC）——
    // ArkTS 禁止嵌套空对象字面量 `{...: {}}`（arkts-no-untyped-obj-literals）。
    const body: Record<string, string> = { 'method': 'runner_list' };
    const raw: Record<string, Object> = await this.http.postAs<Record<string, Object>>('/api/rpc', body);
    const arr: Object | undefined = raw['runners'];
    this.runners = arrOrEmpty(arr as RunnerRow[]);
    this.onUpdate();
  }

  /**
   * 会话分支（`POST /api/chats/fork` body `{source_channel, source_chat_id, label?}`）。
   *
   * ⛔ 2026-10-22 用户亲报「分叉后不自动跳到新会话」的根因：`source_channel` 用了**当前 store
   *   的渠道**、`source_chat_id` 用了会话树里的**原值**（可能是 `web:chat_X` 幽灵键）；且调用方
   *   （页面）在清掉菜单态之后才去读源会话 ⇒ 恒拿不到源会话。⇒ 本方法显式收**源会话自己的**
   *   `sourceChannel`，并对 id 做 `canonicalChatId` 归一（剥渠道前缀，只剥一层，兼容已写坏的值）。
   * 成功后**刷新会话列表**（新行立刻进侧栏），返回新 id；切换身份由页面 `switchSession` 完成。
   */
  async forkSession(chatId: string, sourceChannel: string, label: string): Promise<string> {
    const ch: string = sourceChannel !== undefined && sourceChannel !== null && sourceChannel.length > 0
      ? sourceChannel : this.channel;
    const body: Record<string, string> = {
      'source_channel': ch,
      'source_chat_id': canonicalChatId(ch, chatId),
      'label': label,
    };
    const res: ForkResult = await this.http.postAs<ForkResult>('/api/chats/fork', body);
    const id: string | undefined = res.chat_id;
    if (id === undefined || id.length === 0) {
      throw new Error('服务端未返回新会话 id');
    }
    await this.loadSessions();
    return id;
  }

  /**
   * 会话排序（`POST /api/chats/reorder` body `{channel, orders}`）。
   * `ids` 为当前**显示顺序**的会话 id 列表；内部算好全量序号再提交。
   */
  async reorderSessions(ids: string[], movedId: string, dir: string): Promise<void> {
    const orders: Record<string, number> = moveOrders(ids, movedId, dir);
    const body: Record<string, Object> = { 'channel': this.channel, 'orders': orders };
    await this.http.post('/api/chats/reorder', body);
    await this.loadSessions();
  }

  /**
   * 在当前会话里搜索消息（`POST /api/search`；服务端只检索**当前会话**的 tenant）。
   *
   * ⛔ 请求体**只能是** `{query, limit}` —— 服务端 `handleSearchPOST`（`web_rest.go:432-449`）
   * 用 `DisallowUnknownFields()` 解码（`web_rest.go:35`），多发 `channel`/`chat_id`/`q`
   * 会直接 **400**。（曾经如此 ⇒ 该按钮恒失败。）构造/归一/解析见 `core/sessionops.ets`。
   */
  async searchMessages(q: string): Promise<SearchHit[]> {
    const body: SearchBody = searchBody(q, SEARCH_LIMIT_DEFAULT);
    const res: Record<string, Object> = await this.http.postAs<Record<string, Object>>('/api/search', body);
    return parseSearchHits(res);
  }

  /**
   * 删除会话（`POST /api/chats/{id}/delete` body `{channel}`）。
   *
   * ⛔ 2026-10-22 用户亲报「删除只有按钮没作用」的根因：`channel` 用了**当前 store 的**
   *   `this.channel`、`id` 用了会话树里的**原值**。跨渠道会话（`cli`/`agent`/`feishu`）⇒
   *   打到 `web:<other-id>` 这个不存在的租户 ⇒ 服务端 `canAccessSession` 403 / `ChatDelete`
   *   400，列表当然不变（用户观感=按钮无效）。带 `web:` 前缀的幽灵行同理。
   *   ⇒ 本方法显式收**该行自己的** `channel`，id 用 `canonicalChatId` 归一。
   *
   * @param channelHint 该会话所属渠道（页面从 `SessionItem.channel` 取；缺省回落当前渠道）
   */
  async deleteSession(chatId: string, channelHint?: string): Promise<void> {
    const ch: string = channelHint !== undefined && channelHint !== null && channelHint.length > 0
      ? channelHint : this.channel;
    const id: string = canonicalChatId(ch, chatId);
    // 服务端 handleChatDeletePOST 只认 `{channel}`（chat_id 在路径上）——
    // 严格解码下多发一个 chat_id 就是 400
    await this.http.post('/api/chats/' + encodeURIComponent(id) + '/delete',
      new ChannelReq(ch));
    if (id === canonicalChatId(this.channel, this.currentChatId)) {
      // ⛔ 2026-10-21（state-gate-12-7 S4）：删**当前**会话必须走统一身份闸 ——
      //   旧实现只 `currentChatId=''` + 清 rows + 关 SSE，**不自增 chatGen、不复位状态机、
      //   不清 rowCache** ⇒ 任何一次 onUpdate 的 `rebuildRows()` 都会从旧 state 回填 ⇒
      //   **已删会话的消息重新出现**（rowCache 还持有旧 ChatRow）；若随后打开的会话同 id
      //   （fork/同名），旧 turn 直接被继承。
      //   ⇒ 身份变更只有一条路：`beginSwitch`（自增代数 + `initialChatState` + 清缓存/队列/游标）。
      this.beginSwitch('');
    }
    // 同步从深页缓存剔除，避免刷新合并时把刚删掉的会话复活
    const victimKey: string = `${ch}\u0000${id}`;
    this.sessionsDeeperPages = this.sessionsDeeperPages.filter((s: SessionItem) => this.sessionItemCompositeKey(s) !== victimKey);
    // 权威列表刷新（侧栏据此移除该行；页面另有乐观移除，失败时会再拉回来）
    await this.loadSessions();
  }

  async renameSession(chatId: string, label: string, channelHint?: string): Promise<void> {
    const ch: string = channelHint !== undefined && channelHint !== null && channelHint.length > 0
      ? channelHint : this.channel;
    const id: string = canonicalChatId(ch, chatId);
    // 服务端 handleChatRename 只认 `{channel, label}`（chat_id 在路径上）——
    // 严格解码下多发 chat_id 就是 400（真机事故）
    await this.http.post('/api/chats/' + encodeURIComponent(id) + '/rename',
      new RenameReq(ch, label));
    const key: string = `${ch}\u0000${id}`;
    for (let i = 0; i < this.sessionsDeeperPages.length; i++) {
      if (this.sessionItemCompositeKey(this.sessionsDeeperPages[i]) === key) {
        this.sessionsDeeperPages[i].label = label;
      }
    }
    await this.loadSessions();
  }

  /** 置顶 / 取消置顶会话（`POST /api/chats/{id}/pin`，与 Web `toggleStar` 同步）。 */
  async pinSession(chatId: string, channelHint: string, pinned: boolean): Promise<void> {
    const ch: string = channelHint.length > 0 ? channelHint : this.channel;
    const id: string = canonicalChatId(ch, chatId);
    const key: string = `${ch}\u0000${id}`;
    const patchList = (list: SessionItem[]): SessionItem[] => {
      const next: SessionItem[] = list.slice();
      for (let i = 0; i < next.length; i++) {
        if (this.sessionItemCompositeKey(next[i]) === key) {
          next[i].pinned = pinned;
          if (!pinned) {
            next[i].sort_order = 0;
          }
        }
      }
      return next;
    };
    this.sessions = patchList(this.sessions);
    this.sessionsDeeperPages = patchList(this.sessionsDeeperPages);
    this.onUpdate();
    await this.http.post('/api/chats/' + encodeURIComponent(id) + '/pin', new PinChatReq(ch, pinned));
    void this.loadSessions().catch(() => {
      // 置顶已乐观更新，后台对账失败静默保留
    });
  }

  /** 归档 / 取消归档会话（`POST /api/chats/{id}/archive`，对齐 Web `archiveSession`）。 */
  async archiveSession(chatId: string, channelHint: string, archived: boolean): Promise<boolean> {
    const ch: string = channelHint.length > 0 ? channelHint : this.channel;
    const id: string = canonicalChatId(ch, chatId);
    await this.http.post('/api/chats/' + encodeURIComponent(id) + '/archive', new ArchiveChatReq(ch, archived));
    const key: string = `${ch}\u0000${id}`;
    const removeFromCurrentView: boolean =
      (archived && this.sessionsArchivedFilter === 'exclude')
      || (!archived && this.sessionsArchivedFilter === 'only');
    if (removeFromCurrentView) {
      this.sessionsDeeperPages = this.sessionsDeeperPages.filter((s: SessionItem) => this.sessionItemCompositeKey(s) !== key);
      this.sessions = this.sessions.filter((s: SessionItem) => this.sessionItemCompositeKey(s) !== key);
    }
    const delta: number = archived ? 1 : -1;
    this.sessionsArchivedCount = Math.max(0, this.sessionsArchivedCount + delta);
    this.onUpdate();
    await this.loadSessions();
    return true;
  }

  /** 批量归档闲置会话（`POST /api/sessions/archive-batch`，默认 30 天，对齐 Web `batchArchiveIdleSessions`）。 */
  async batchArchiveIdleSessions(idleDays: number = 30): Promise<number> {
    const res: Record<string, Object> = await this.http.postAs<Record<string, Object>>(
      '/api/sessions/archive-batch',
      new ArchiveBatchReq(idleDays),
    );
    this.sessionsDeeperPages = [];
    this.sessionsNextCursor = null;
    this.sessionsHasMore = false;
    this.sessionsPageInflight = null;
    await this.loadSessionsPage(true);
    const n1: Object | undefined = res['archived_count'];
    if (typeof n1 === 'number') {
      return n1 as number;
    }
    const n2: Object | undefined = res['updated'];
    return typeof n2 === 'number' ? (n2 as number) : 0;
  }

  /**
   * **点击即反馈**：把"身份 + 清空 + loading"当场落地（**无 await**）。
   *
   * 用途见 `openSession` 顶部注释（用户 2026-10-13 亲报「切换会话点击后立刻要 loading，不能看起来
   * 没变」）。与 `openSession` 里那段复位**同源**（都用 `initialChatState` 的复位口径），区别只是
   * **时机**：本方法在**任何网络往返之前**，好让页面第一帧就给出反馈。
   *
   * ⛔ 渠道解析（`channelForChat`）**不在此处**：它依赖会话列表（列表为空会回落默认渠道 ⇒
   *    非 web 会话 `/api/history` 404，真机实测），必须留在 `openSession` 的列表就绪之后。
   */
  beginSwitch(chatId: string): void {
    // ⛔ **重开同一会话不清模型**（用户 2026-10-29 P0：「重连后还是丢迭代」）：
    //   `openSession` 无条件走这里，旧实现把 `shadow` 清空 ⇒ 只能拿窗口化的 `/api/history`
    //   重建 ⇒ 窗口之外的迭代直接消失（重启才回来）。同一 chat 且模型里已有回合 ⇒ 保留，
    //   只重连 SSE + 拉历史做**增量合并**（`hydrate` 本就是回合级合并）。
    const keepState: boolean = shouldKeepStateOnReopen(this.shadow.chat, this.shadow.turns.size, chatId);
    this.currentChatId = chatId;
    // 新会话从“不挂起”开始（旧 store 可能停在滚动挂起态）。
    this.uiSuspended = false;
    // ⛔ 会话代数自增：所有在飞异步回包（history/status/queue/sessions/settings/terminals）
    //   在 await 之后都会因代数不符而丢弃（同一个 store 被重开到另一个 chat 的串台根因）。
    this.chatGen++;
    // ⛔ 审计确证（fe-store-audit）：`beginSwitch` 此前**不 close** SSE，而 `subscribe()` 只看
    //   `sse.state ∈ {open,connecting,reconnecting}` 就早退（**不比对目标 chat**）⇒ 同一个 store
    //   被重开到新会话（`createSession` 就是这条路径）时，SSE 仍订阅**旧 chat** ⇒ 新会话的事件
    //   一条都收不到：没有流式/打字机/工具 pill，「思考中」只能靠探针/看门狗收（用户症状）。
    //   ⇒ 身份切换那一刻关闭连接；随后 `openSession` 的 `subscribe()` 会用新 chat 重连
    //   （`connect` 内部负责 lastEventId 复位）。
    this.sse.close();
    // ⛔ **立刻整体复位状态机**（不是只清 rows）：从 beginSwitch 到 openSession 复位之间
    //   有一段窗口，旧实现仍持有**上一个会话**的 turns/busy/sessionRunning ⇒ 页面读到
    //   旧值（切会话瞬间按钮/进度错乱），且旧会话的迟到事件会落进"新会话身份"。            
    if (!keepState) {
      this.state = initialChatState(chatId);
      this.shadow = emptyState(chatId, 1, 0);
      this.shadowRows = new Map<string, ChatRow>();
    }
    this.gapReloadSeenKey = '';
    this.gapReloadSeenToken = 0;
    // 上一会话的 SSE 意图窗口不属于新会话：不清会让 `runningAfterReconcile` 把
    // **空闲的新会话**误判 running（最长 15s 显示 cancel）。
    this.intentBusyAt = 0;
    this.intentIdleAt = 0;
    this.lastLiveEventAtMs = 0;
    this.lastSseFrameAtMs = 0;
    this.lastBusyWatchdogAt = 0;
    this.snapCacheAt = 0;
    this.snapCacheFor = '';
    this.snapCacheVal = null;
    this.snapCacheOk = false;
    if (!keepState) {
      this.rows = [];
      this.rowCache = new Map();
      // 分页累积也必须清：否则切会话后 `loadMore` 会把旧会话的 history 与新会话混在一起。
      this.history = [];
    }
    this.hasMore = false;
    this.oldestId = 0;
    this.historyError = '';
    this.historyLoading = true;
    // 会话级**非状态机**字段也要在“身份切换那一刻”清：openSession 里清是更晚一步，
    // 中间窗口会让 B 短暂看到 A 的队列/AskUser/用量/cwd/子代理/widget（用户反馈过的串台形态）。
    this.askUser = null;
    this.queue = [];
    this.usage = undefined;
    this.cwd = '';
    this.subagents = [];
    this.subagentsAll = [];
    this.lastWidgetEvent = '';
    this.lastWidgetContent = '';
    // ⛔ 审计确证（state-gate-7-8 C2）：取消态也是**会话级**的 —— 身份切换必须复位，
    //   否则 B 会继承 A 的"取消中"（按钮一直转圈，且 B 的停止请求被跨会话早退吞掉）。
    this.cancelling = false;
    this.cancelInFlight = null;
    // ⛔ 审计确证（state-gate-8-9）：补判预算是**每会话**的；跨会话共享会让"A 用尽 3 次后
    //   B 的迟到 idle 直接被丢弃、不排队" ⇒ B 卡 busy 直到探针/重载。
    this.idleRetryAttempts = 0;
    this.cancelInFlightChat = '';
    this.cancelInFlightGen = 0;
    // 会话级订阅（模型/上下文徽章）与终端列表同属会话态 ⇒ 身份切换时清掉，
    // 否则 B 会短暂显示 A 的模型徽章/终端（load* 的代数守卫负责迟到的回包）。
    this.sessionSubState = 'idle';
    this.sessionSubError = '';
    this.sessionSubscription = '';
    this.sessionModel = '';
    this.terminals = [];
    // ⛔ 2026-10-21（state-gate-10-7 确证）：会话级字段复位**漏项**——下列每一项都属于
    //   "某个会话的事实"，跨会话复用会产生可见错乱：
    //   · loadingMore/loadMoreErr/historyReloadPending ⇒ B 头项卡在"正在加载更早…"、
    //     或弹出 A 的加载错误、或反复触发 A 的重载；
    //   · lastBgOutput/lastBgOutputSeq ⇒ B 的后台任务详情混入 A 的输出/去重失效；
    //   · pendingGoalUntilMs ⇒ B 的 goal 被 A 的抑制窗压住（最长 3s 不刷新）；
    //   · answeredAskId ⇒ B 里同一 ask 被当成"已回答"而不再弹。
    //   ⇒ 这四项按"会话级"登记在这里（与上面的队列/AskUser 同一条纪律）。
    this.loadingMore = false;
    this.loadingNewer = false;
    this.hasNewer = false;
    this.newestId = 0;
    this.outlineTurns = [];
    this.outlineTotal = 0;
    this.outlineHasMore = false;
    this.loadingOutline = false;
    this.loadMoreErr = '';
    this.historyReloadPending = false;
    this.lastBgOutput = '';
    this.lastBgOutputSeq = -1;
    this.pendingGoalUntilMs = 0;
    this.answeredAskId = '';
    this.clearBusyWithoutLiveTimer();
    this.v6ArtifactsLoaded = false;
    // 切会话身份：settings 旧缓存「不算数」——loadSettings 完成前主题不动（防旧深值回写）。
    this.settingsFresh = false;
    this.onUpdate();
  }

  /** Demo session: local state only, no `/api/history`, no SSE. */
  private openDemoSession(chatId: string): void {
    this.currentChatId = chatId;
    this.channel = 'web';
    this.state = initialChatState(chatId);
    this.rowCache = new Map();
    this.turnChangedFilesMap = new Map();
    this.turnArtifactsMap = new Map();
    this.turnTimestampMap = new Map();
    this.feedbackRatings = new Map();
    this.rows = [];
    this.askUser = null;
    this.queue = [];
    this.hasMore = false;
    this.oldestId = 0;
    this.historyLoading = false;
    this.historyError = '';
    this.lastWidgetEvent = '';
    this.lastWidgetContent = '';
    this.onUpdate();
    // 每个 demo 会话自动带一条固定示例，打开即可看到内容。
    this.demoRunTurn(demoSeedPrompt(chatId), true);
  }

  /**
   * 固定演示事件流：无论用户输入什么，正文/思考/迭代完全相同。
   * ⛔ 不走网络；仅复用真实状态机的 DomainEvent，保证 UI 与线上同构。
   */
  private demoRunTurn(text: string, seeded: boolean = false): void {
    const turn = turnID(this.demoTurnSeq++);
    const seq = this.demoSeq++;
    const chatId: string = this.currentChatId;
    const answer: string = demoAnswerFor(chatId);
    const reasoning: string = demoReasoningFor(chatId);
    const tool = demoToolFor(chatId);
    const first = demoFirstIteration(chatId);
    this.pushEvent({
      type: 'turn_started', turnID: turn, requestID: `demo-${turn}`,
      trigger: 'user', content: text,
    });
    // 迭代 1：思考 + 一个已完成工具；让 demo 会话能展示 tool pill 和迭代历史。
    this.pushEvent({
      type: 'iteration', turnID: turn, iter: iterNum(1), seq: seq as never,
      content: first.content as never,
      reasoning: reasoning as never,
      activeTools: [tool], completedTools: [tool],
      iterationsDelta: [first],
      todos: undefined, goal: undefined, subAgents: undefined,
      tokenUsage: undefined, streamStats: undefined,
    });
    // 迭代 2：最终回复（Markdown 标题/列表/链接由 MarkdownView 渲染）。
    this.pushEvent({
      type: 'iteration', turnID: turn, iter: iterNum(2), seq: (seq + 1) as never,
      content: answer as never, reasoning: reasoning as never,
      activeTools: [], completedTools: [], iterationsDelta: [],
      todos: undefined, goal: undefined, subAgents: undefined,
      tokenUsage: undefined, streamStats: undefined,
    });
    this.pushEvent({
      type: 'text_final', turnID: turn, content: answer as never,
      progressHistory: [], cancelled: false,
    });
    this.pushEvent({ type: 'session_running', running: false });
  }

  async openSession(chatId: string, channelHint: string = ''): Promise<void> {
    if (this.demoMode) {
      this.openDemoSession(chatId);
      return;
    }
    // ⛔ **点击即刻可见**（用户 2026-10-13 亲报「切换会话点击后立刻要 loading，不能看起来没变」）：
    //    `openSession()` 在拉到历史之前有**两次网络往返**（会话列表 + `/api/history`）；期间界面若
    //    原封不动仍是**上一个会话**的内容 ⇒ 用户以为"点了没反应"。⇒ 先当场切身份 + 清空 + 进 loading
    //    （页面据此立刻渲染历史骨架 `showsHistorySkeleton`），网络回来只是把内容填进来。
    //    幂等：页面池中已开路径不经此处；下面 loadHistory 还会再置一次。
    this.beginSwitch(chatId);
    // 本次 open 的代数：任何 await 之后若已被新的 openSession/beginSwitch 取代，
    // 立即放弃（否则旧请求回来会把 currentChatId/state 改回旧会话 = 串台）。
    const gen: number = this.chatGen;
    // 否则 /api/history 会返回 404 session not found（真机实测，见 core/sessionpick.ets）。
    //
    // ⚠️ 渠道解析**依赖会话列表**：列表为空时 channelForChat 会回落默认渠道 ⇒ 非 web 会话
    // 被当成 web ⇒ 404。但 **绝不能 await 会话列表**：`/api/session-tree` 一旦挂住，
    // `openSession` 永不返回 ⇒ 页面 `switchSplash` 永久停在“会话加载中…”（用户 2026-10-17
    // 真机截图实锤）。会话列表只是**渠道推断的优化** ⇒ 后台补齐；先用已有信息/全键前缀推断。
    if (this.sessions.length === 0) {
      this.loadSessions().catch((): void => {
        // 列表拉取失败不阻塞首屏（渠道已按前缀/默认推断；后续 onUpdate 会校正）
      });
    }
    // ⛔ 不能按 `chatId.indexOf(':')` 猜 channel：CLI 会话 id 本身带冒号
    //    （`/Users/bobli:Agent-swift-brook`）⇒ 会把 `/Users/bobli` 当 channel，
    //    `/api/history`/SSE 直接 404「session not found」。页面在点击会话时
    //    已经拿到 `SessionItem.channel` ⇒ 用显式 hint；列表仍作为无 hint 时的回退。
    const parsedAgent: ParsedAgentChatID | undefined = parseAgentChatID(chatId);
    // ⛔ 子代理会话的渠道是 **`agent`**（web `AgentPanel.tsx:140`:
    //   `messageChannel = params.agentChatID ? 'agent' : …`）——**不是**父会话的 parentChannel。
    //   写错 ⇒ `/api/history` 与 SSE 都去查 `web:<agentKey>` 这个不存在的租户 ⇒ 子代理窗口
    //   **只看到 user 行、任何 agent 消息都看不到**（用户 2026-10-22 亲报）。
    //   服务端 `canonicalChatID('agent', 'agent:web:chatX/explore:inst')` 会剥掉 `agent:` 前缀
    //   得到真实 tenant chatID，与 web 逐字一致。
    const agentChannel: string = parsedAgent !== undefined ? 'agent' : '';
    const listedChannel: string = this.sessions.length > 0
      ? channelForChat(this.sessions, chatId) : '';
    this.channel = channelHint.length > 0
      ? channelHint
      : (agentChannel.length > 0 ? agentChannel : (listedChannel.length > 0 ? listedChannel : 'web'));
    this.currentChatId = chatId;
    // ⛔ 切会话诊断（用户点名要的）：入口就把"切到谁 / 什么渠道 / 列表里有没有它"打出来 ——
    //    渠道解析依赖会话列表（列表为空/不含该会话 ⇒ 回落默认渠道 ⇒ `/api/history` 404）。
    console.debug(`[SWITCH] open sid=${this.sid} chatId=${chatId} channel=${this.channel} sessions=${this.sessions.length} rowsBefore=${this.rows.length} histErrBefore=${this.historyError}`);
    // ⛔ 通知服务端"当前会话"（`POST /api/chats/{chatID}/switch`）—— **fire-and-forget**。
    //   服务端的 active session（`userCurrentSession[senderID]`）是 `handleSearch`（搜消息，`:1120`）、
    //   会话树（`:1443`）、终端（`web_pty.go:557`）、WS 缺省路由/cancel 的**唯一**输入；
    //   不发 ⇒ 服务端仍指向上一次（web/别人）设的会话 ⇒ 搜消息查错会话（真机：`CI` 0 命中）。
    //   ⛔ 失败**绝不影响**切会话主流程（与下方 `loadStatus` 同款吞异常）。
    // ⛔ 审计确证（state-gate-6-5 C1）：这是旁路 RPC（无 await），回包里的 `todos` 是
    //   **请求发起那一刻**的快照；SSE 可能已在它之前推了更新的 `todos`（`session_fields`/
    //   `iteration` 帧）⇒ 旧值会覆盖新值（todo 面板"先新后旧"跳一次）。兄弟路径 `loadStatus`
    //   有 `seenTodos` + `hasLiveTurn()` 守卫、`loadGoal` 有 `seenGoal`，这里漏了 ⇒ 补齐同源守卫。
    // ⛔ 我上一版用**引用**比较（`this.state.todos`），但 `openSession` 会 `initialChatState`
    //   重建 state（`todos: []`）⇒ 引用恒变 ⇒ `todosUnchanged` 恒 false ⇒ **整段是死代码**
    //   （切到有 todo 的会话时面板先空，要等 `loadStatus` 回来才填）。⇒ 改**内容签名**比较
    //   （空数组也算一个确定的签名 —— "期间没被任何事件改过"才是守卫要表达的意思）。
    const switchTodosSeen = this.todosSig();
    const switchHadLive = this.hasLiveTurn();
    this.notifyServerSwitch(chatId).then((res: ChatSwitchResult) => {
      // 切会话即刻恢复 TODO —— 仅当**仍是当前会话**时套用（用户已切走 ⇒ 丢弃，避免串台）。
      const stillSame = this.currentChatId === chatId;
      const todosUnchanged = this.todosSig() === switchTodosSeen;
      // 有 live turn = 更权威的流式帧正在写 todos ⇒ 不采信这条旧快照。
      // ⛔ 审计确证（state-gate-7-5）：`res.todos.length > 0` 把服务端**显式清空**（`[]`）当
      //   "没有"，且 Go 的 nil slice 会序列化成 `null` ⇒ `.length` 抛 TypeError 被 `.catch` 静默吞掉。
      //   三态：`null`/缺失 = 未携带（不动）；`[]` = 显式清空；有值 = 覆盖。
      const switchTodos = Array.isArray(res.todos) ? toStateTodos(res.todos) : undefined;
      if (stillSame && !switchHadLive && !this.hasLiveTurn() && todosUnchanged
        && switchTodos !== undefined) {
        this.state = applySessionFields(this.state, switchTodos, undefined);
        this.onUpdate();
      }
    }).catch(() => {
      // 非关键路径：服务端 active session 下次切会话再补；不弹错、不阻塞
    });
    // 通知（波3）：用户**正在看这个会话** ⇒ 它的提醒已被"读到"，**只**清它（其余会话的提醒保留）。
    // 失败/不存在都在 notify.clearForChat 内部吞掉（1600007 = 本来就没有 ⇒ 视为成功）。
    clearForChat(chatId);
    // ⛔ 会话隔离（用户反复强调，真机 P0）：切会话必须**整体复位状态机**。
    //   ChatState 是**唯一事实源**，`initialChatState(chatId)` 一次重建即复位
    //   【全部】per-session 状态（turns/lastSeq/activeTurn/busy/pendingUsers/
    //   todos/goal/queue/sessionRunning/gapReloadToken/…）—— 不存在"漏重置某个
    //   字段"的可能（旧实现逐字段手写复位，先后漏过 lastTurnID/stream*/serverRunning，
    //   每漏一个就是一处串台）。
    this.state = initialChatState(chatId);
    this.rowCache = new Map();
    this.turnChangedFilesMap = new Map();
    this.turnArtifactsMap = new Map();
    this.turnTimestampMap = new Map();
    this.feedbackRatings = new Map();
    this.rows = [];
    this.askUser = null;
    this.queue = [];
    this.hasMore = false;
    this.oldestId = 0;
    // 插件 widget 载荷同属**会话态**（服务端按 chat_id 推 `web_widgets`/`plugin_widgets`）
    // ⇒ 必须随会话复位，否则切到会话 B 仍显示**会话 A** 的 widget（串台）。
    // 与 `rows`/`queue` 同档：在下面这一次 `onUpdate()` 之前生效。
    this.lastWidgetEvent = '';
    this.lastWidgetContent = '';
    this.onUpdate();
    // ⛔ **先订阅、后拉历史**（顺序不可反）：
    //   ① 拉历史是网络往返；期间到达的 turn_started/stream 若无人接收 ⇒ 打字机/迭代
    //      永久缺一段（旧实现把 subscribe 放在两次 await 之后）。
    //   ② 旧实现 `await loadHistory()` 抛错时**永不 subscribe** ⇒ 新会话永远收不到
    //      任何事件（用户症状：有网但发消息无效/cancel 无效）。
    //   先订阅后，事件与 history merge 由状态机处理（history_replaced 不覆盖 live）。
    this.subscribe();
    await this.loadHistory();
    if (gen !== this.chatGen) {
      return;
    }
    await this.loadQueue();
    if (gen !== this.chatGen) {
      return;
    }
    this.loadStatus().catch(() => {
      // 状态非关键路径
    });
    this.loadFeedbackRatings().catch(() => {
      // 评分回填非关键路径
    });
    // ⛔ 用户 2026-10-21 P0（「有一个**已完成的** goal，发消息后一开始根本不显示，第一个 toolcall
    //   被生成时才出来」）：`state.goal` 的**唯一**写入点是 progress 帧（第一次 toolcall 才有）
    //   + `loadGoal()`（我们只在回前台/resync/idle 调）⇒ **打开会话时横幅是空的**。
    //   打开会话必须像 todos 一样把 goal 也拉一次（同一个 `get_goal`，非关键路径、失败静默）。
    this.loadGoal().catch(() => {
      // 目标非关键路径
    });
    // 会话级订阅（`get_session_subscription`）：与 loadStatus 同档触发（打开会话 + 回合结束）。
    this.loadSessionSubscription().catch(() => {
      // 订阅查询非关键路径
    });
    // v6 统一交互状态（待决策提问 / 产物 / 批注 / 分支与旁白 / Plan Mode）：打开会话时后台自动拉取。
    this.loadV6SessionState().catch(() => {
      // v6 状态非关键路径（旧后端缺路由时静默回退空集）
    });
  }

  /**
   * 挂起/恢复 UI 行重建（页面在滚动/触摸期调用）。
   *
   * 恢复时必须立即 `rebuildRows()` 一次（把挂起期间累积的 state 一次性落到行对象），
   * 再 `onUpdate()` 让页面重新投影 + 投递 live 内容。挂起只影响**渲染**，不影响状态机/网络。
   */
  suspendUiUpdates(suspend: boolean): void {
    if (this.uiSuspended === suspend) {
      return;
    }
    this.uiSuspended = suspend;
    if (!suspend) {
      this.rebuildRows();
      this.onUpdate();
    }
  }

  /**
   * **出网用的规范会话 id** —— 去掉重复的渠道前缀（详见 `core/sessionpick.canonicalChatId`）。
   *
   * ⛔ 为什么出网必须规范化（2026-10-13 服务端对照实验铁证）：服务端把会话键一律组装成
   *   `channel + ":" + chat_id`（48 处），**期望 `chat_id` 是裸 id**（web 同款：`s.chatID` 裸、
   *   `${channel}:${chatID}` 才是键）。而本仓 `currentChatId` 是**全键**（`/api/session-tree` 的
   *   `is_current` 行 `chat_id` 字段自带前缀 ⇒ 客户端原样收下）⇒ 出网组装成 `web:web:chat_…`，
   *   落到**幽灵会话**上。实测（同会话两种形态直打服务端）：`/api/cron/list` 裸 ✅ / 全键 `null`；
   *   `/api/tasks/list` 裸 ✅ 返回真任务 / 全键 `[]`；`/api/session/status` 裸 ✅ 正确 cwd+todos /
   *   全键 空 todos + 默认 cwd `/Users/bobli`。
   *   ⇒ 用户可见：**定时/后台任务面板结构性永远空**（"任务管理做得很差"的真根因）、cwd 显示成
   *   默认目录、todos 丢失、历史显示空态「开始对话」。
   * ⛔ 只规范**出网参数**：`currentChatId` 自身与会话树里的值保持原样（列表内各处比较、`/` 分隔的
   *   子代理 id 都以后者为准）。
   * ⛔ **public 且必须被页面复用**：页面级 RPC（`SetCwd`/`SetGoal`/`SetTodos`/`Git` 系列/
   *   `SessionUsageStats`/`SessionUsageBuckets`、导出会话的 `chatID`）此前各自直接传
   *   `currentChatId` ⇒ 全部漏网、一律落到幽灵会话（实测：统计面板「暂无数据」而同屏状态栏有
   *   `202K/1000K`；裸 id 的 `get_session_usage_stats` 返 294 tok/s + 102 turns，全键返全 0）。
   *   页面一律走本方法，判据 `tools/tests/session_id_wire.test.ts` 钉 `Index.ets` 里这类直传为 0 处。
   */
  wireChatId(): string {
    return canonicalChatId(this.channel, this.currentChatId);
  }

  /**
   * 通知服务端"当前会话"（`POST /api/chats/{chatID}/switch`，body `{channel}`）。
   *
   * 服务端把它记为 active session（`userCurrentSession[senderID]`）——`handleSearch`/会话树/
   * 终端/WS 缺省路由都读它。⛔ 路径必须 URL-encode chatID（`chatSwitchPath`）；
   * `channel` 缺省 `web`（`chatSwitchChannel`）。**调用方负责吞异常**（fire-and-forget）。
   */
  private async notifyServerSwitch(chatId: string): Promise<ChatSwitchResult> {
    const path: string = chatSwitchPath(canonicalChatId(this.channel, chatId));
    const body: ChannelReq = new ChannelReq(chatSwitchChannel(this.channel));
    const raw: Object = await this.http.postAs<Object>(path, body);
    return parseChatSwitch(raw);
  }

  // ── 历史（含上拉分页） ─────────────────────────────────────────────────────

  async loadHistory(): Promise<void> {
    // ⛔ 2026-10-21（state-gate-12-7 S6）：已释放的 store 不得再发任何权威重载
    //   （`dispose()` 的契约如此，而主入口此前没判 —— 切会话 dispose 后，在飞的 resync
    //   链仍会打 `/api/history` + `/api/status` + `get_goal`）。
    if (this.disposed) {
      return;
    }
    // ⛔ 同一 chatGen 最多一份在飞：resume / resync_required / gap reload / 页面重试
    //    可能同帧撞车，重复请求只会重复解析 + 重建（resume 预算 = 最多一次 reopen）。
    const gen: number = this.chatGen;
    if (this.historyLoading && this.historyLoadGen === gen) {
      // ⛔ F2 后半：在飞期间的重载请求**排队**（尤其 gap reload —— 它正是在
      //   `loadHistoryInner` 内部被触发的），否则"清空后无人重载"。
      this.historyReloadPending = true;
      return;
    }
    this.historyLoadGen = gen;
    this.historyLoading = true;
    // 权威 history 重载 ⇒ 模型侧 `hydrate` 会重建 `PRow` 对象 ⇒ `applyModel` 按源对象
    // 恒等自动重填（不再需要按行 invalidate 缓存）。
    this.liveCacheKey = '';
    this.onUpdate();
    try {
      await this.loadHistoryInner();
    } catch (e) {
      // ⛔ 2026-10-12 P0：**这里此前没有 catch** ⇒ `/api/history` 的任何失败（或
      //   下方 `active_progress` 解析/归并里的一处抛错）都会**炸穿到调用方**，
      //    而部分调用点没有 `.catch` ⇒ **白屏、无任何提示**（用户实报："切特定会话
      //    必定加载不出历史"）。⇒ 失败必须**落地成可读原因 + 可重试**（fail-safe）。
      this.historyError = readableRpcError((e as Error).message);
    } finally {
      // ⛔ 审计确证（store-audit 2）：`historyLoading` 曾是**跨代无条件清除** —— 若本次在飞
      //   期间新一代已开始（切会话/重载排队），旧代的 finally 会把**新一代**的"在飞"标志清掉
      //   ⇒ 骨架屏提前退场、并发重载叠加、页面 8s/12s 超时误判（"加载中"闪一下就没了）。
      //   ⇒ 只有"仍是当代"时才清。
      if (this.historyLoadGen === gen) {
        this.historyLoading = false;
        this.historyLoadGen = -1;
      }
      this.onUpdate();
      // ⛔ F2 后半：消费排队的重载（gap reload / 在飞期间的重试）。
      if (this.historyReloadPending && !this.disposed) {
        this.historyReloadPending = false;
        this.loadHistory().catch(() => {
          // 失败态由 loadHistory 自身三态暴露（historyError）
        });
      }
    }
  }

  /**
   * **回前台 / SSE 重连后的权威重载**（用户 2026-10-18 P0：后台休眠期间通知被处理并恢复 idle，
   * 回前台后不重新打开 App 看不到新消息）。
   *
   * 为什么不能只 `probeNow/forceReconnect`：
   *   · SSE 可能仍是 `open`（半开/后台被系统冻结但状态没变），probe 阈值未到 ⇒ 不重连；
   *   · 即使重连，服务端 ring 里的事件可能已被淘汰，`session-tree` 也只有 running 没有正文；
   *   · 休眠期间服务端可能又跑完一个 notification turn 并 idle ⇒ 本地必须用 `/api/history`
   *     重新对齐，才能看到新的 user/notification 行与 assistant 输出。
   *
   * 语义：先 `loadSessions`（running 权威 + 会话列表），再 `loadHistory`（正文权威）。
   * 节流 1.2s（`onPageShow` 与 `onState(open)` 可能同帧双触发）；失败静默（旁路，不阻断 UI）。
   */
  resyncAfterResume(reason: string = '', force: boolean = false): void {
    // ⛔ 审计确证（store-audit 3）：已释放的 store 不得再发任何权威重载
    //   （401 清池后旧 store 仍会打一次 session-tree + history）。
    if (this.disposed) {
      return;
    }
    if (this.currentChatId.length === 0) {
      return;
    }
    const now: number = Date.now();
    // 回前台双触发做节流；但「turn 已结束却仍 busy」是状态机不变量被破坏，
    // 必须立刻校准，不能被上一次 send-ack 的 1.2s 节流吞掉（短 turn 会卡思考中）。
    if (!force && now - this.lastResumeResyncAt < 1200) {
      return;
    }
    // 回前台可能同时收到 onPageShow / onAppResumed / SSE reopen 三路触发；在飞期间
    // **排队一次**（不能静默丢弃：live-stall / 新迭代的恢复请求都靠它）。
    if (this.resumeResyncInFlight) {
      this.resumeResyncPending = true;
      return;
    }
    this.lastResumeResyncAt = now;
    this.resumeResyncInFlight = true;
    // ⛔ 回前台瞬时**挂起行重建**：休眠期间 SSE ring / loadHistory 可能一次回放大量事件，
    //    每个事件都 rebuildRows + onUpdate 会连续标脏整页 ⇒ 用户看到的「打开卡死、严重掉帧」。
    //    状态机/网络照常推进，两路 authoritative 数据落完后只 rebuild 一次。
    this.suspendUiUpdates(true);
    let released: boolean = false;
    const release = (): void => {
      if (released) {
        return;
      }
      released = true;
      if (this.resumeResyncTimer >= 0) {
        clearTimeout(this.resumeResyncTimer);
        this.resumeResyncTimer = -1;
      }
      this.resumeResyncInFlight = false;
      // 网络挂死也必须恢复渲染（fail-safe）：不能把 UI 永久留在挂起态。
      this.suspendUiUpdates(false);
      if (this.resumeResyncPending) {
        this.resumeResyncPending = false;
        // 排队的请求已经晚于节流窗口，直接放行。
        this.lastResumeResyncAt = 0;
        this.resyncAfterResume(`${reason}-queued`);
      }
    };
    // 旁路超时：正常请求远小于 15s；超时仍释放并 rebuild 当前已到的状态。
    this.resumeResyncTimer = setTimeout(release, 15000);
    log('resume', `权威重载 chat=${this.currentChatId} reason=${reason}`);
    // 先会话树（running/子代理），再历史正文；两步都按 chatGen/currentChatId 守卫（loadHistory 内部）。
    this.loadSessions().catch(() => {
      // 会话树失败不阻断历史重载（历史失败会落 historyError，页面可重试）
    }).then(() => {
      if (this.currentChatId.length === 0) {
        release();
        return;
      }
      // ⛔ 用户正在浏览历史碎片窗口（`hasNewer === true`）时，回前台绝不用默认尾部
      //   `loadHistory()` 覆盖当前历史片段（否则切回 App 会把用户直接拽回会话最底端）。
      //   会话列表 / status / goal 照常刷新；用户想看最新时点"回到最新"即可。
      const historyStep: Promise<void> = this.hasNewer
        ? Promise.resolve()
        : this.loadHistory().catch(() => {
          // loadHistory 已把可读错误写进 historyError；这里只防未处理 rejection
        });
      historyStep.then(() => {
        // ⛔ 权威**会话状态**也必须一起对齐（用户 2026-10-21：切后台回来 todo/goal 常不同步）：
        //   todos / token 用量走 `/api/session/status`，goal 走 `get_goal` RPC。两者都非关键路径
        //   （失败保留本地值），但**必须**在每次 resync 时发一次，否则后台期间的目标/todo 变更
        //   永远补不回来（旧实现只有 idle 事件时才拉 todos，且 goal 完全没有主动读取路径）。
        this.loadStatus().catch(() => {
          // 状态非关键路径
        });
        this.loadGoal().catch(() => {
          // 目标非关键路径
        });
        release();
      });
    });
  }

  /**
   * 子代理会话历史加载（逐字对齐 web `useChatMessages.ts:489-522`）。
   *
   * Live SubAgent（`parseAgentChatID` 命中）从后端**内存 registry** 取数据：
   *   ① `get_agent_session_dump`（含 iterations） → ② 兜底 `get_session_messages`（只 role/content）
   * Persisted Agent Tab（`channel=agent`）走正常 `/api/history`（由 `loadHistoryInner` 处理）。
   */
  private async loadSubAgentHistory(): Promise<void> {
    const forChat: string = this.currentChatId;
    // ⛔ 2026-10-21（state-gate-12-7 S3）：子代理路径是 `loadHistoryInner` 的分支出口，
    //   它只比 chat（主流是 gen+chat 双判）⇒「同 chat 重开」（游标自愈/`openSession(同一 chat)`
    //   会 beginSwitch 使 gen++ 而 chat 不变）时旧回包仍通过 ⇒ `this.history = chatMsgs`
    //   **硬覆盖**新一代历史并串入 `oldestId/hasMore` 游标。⇒ 与主流同一条纪律。
    const gen: number = this.chatGen;
    const parsed: ParsedAgentChatID | undefined = parseAgentChatID(this.currentChatId);
    if (parsed === undefined) {
      console.info(`[SUBAGENT] loadSubAgentHistory: parseAgentChatID returned undefined for ${this.currentChatId}`);
      return;
    }
    console.info(`[SUBAGENT] loadSubAgentHistory: chatId=${this.currentChatId} parentChannel=${parsed.parentChannel} parentChatID=${parsed.parentChatID} role=${parsed.role} instance=${parsed.instance}`);
    const params: SubAgentHistoryParams = new SubAgentHistoryParams(
      parsed.parentChannel, parsed.parentChatID, parsed.role, parsed.instance);
    // ① 先试 get_agent_session_dump（内存 registry，含 iterations）
    let messages: Object[] = [];
    // ⛔ 子代理的**正文在 `iterations` 里**（v55 数据模型：assistant.content 常为空）⇒
    //   它在 dump 里必须一起取出来并交给 parse（否则窗口只剩 user 行，用户 2026-10-22 亲报）。
    let dumpIts: Object[] = [];
    try {
      const dump: AgentSessionDump = await rpc<AgentSessionDump>(this.http, RPC_GET_AGENT_SESSION_DUMP, params);
      if (!this.stillSame(gen, forChat)) { return; }
      console.info(`[SUBAGENT] get_agent_session_dump response: dump=${dump !== null ? 'non-null' : 'null'} messages=${dump !== null && dump.messages !== undefined ? dump.messages.length : 0} iterations=${dump !== null && dump.iterations !== undefined ? dump.iterations.length : 0}`);
      const dumpMsgs: Object[] = dump !== null && dump.messages !== undefined && dump.messages !== null ? dump.messages : [];
      dumpIts = dump !== null && dump.iterations !== undefined && dump.iterations !== null ? dump.iterations : [];
      if (dumpMsgs.length > 0 || dumpIts.length > 0) {
        messages = dumpMsgs;
      }
    } catch (e) {
      console.info(`[SUBAGENT] get_agent_session_dump failed: ${(e as Error).message}`);
    }
    // ② 兜底：get_session_messages（只 role/content）
    if (messages.length === 0) {
      try {
        const msgs: SubAgentMsg[] = await rpc<SubAgentMsg[]>(this.http, RPC_GET_SESSION_MESSAGES, params);
        if (!this.stillSame(gen, forChat)) { return; }
        console.info(`[SUBAGENT] get_session_messages response: msgs=${msgs !== null ? (Array.isArray(msgs) ? msgs.length : 'not-array') : 'null'}`);
        messages = msgs !== null && msgs !== undefined && Array.isArray(msgs) ? msgs as Object[] : [];
      } catch (e) {
        console.info(`[SUBAGENT] get_session_messages failed: ${(e as Error).message}`);
      }
    }
    if (!this.stillSame(gen, forChat)) { return; }
    // 解析 SubAgentMsg[] → ChatMessage[]（逐字对齐 web `parseSubAgentMessages`）
    const chatMsgs: ChatMessage[] = ChatStore.parseSubAgentMessages(messages, dumpIts);
    console.info(`[SUBAGENT] parsed ${chatMsgs.length} messages from ${messages.length} raw`);
    this.history = chatMsgs;
    this.pushEvent(historyToReplaced(chatMsgs, null));
    this.onUpdate();
  }

  /**
   * **按 role/instance 加载子代理转录**（web `useChatMessages.ts:489-522` 的同源入口）。
   *
   * ⛔ 用户 2026-10-26 P0：「子代理历史视图只看得到 user 消息，看不到任何 agent 消息」。
   *   根因：运行面板点一行是 `switchSession(chat_id)` ⇒ 走 `/api/history`；而子代理会话在
   *   v55 数据模型里 **assistant 正文存在 iteration_history**、session_messages 只留**空壳占位**，
   *   且子代理会话常常没有 turn 结构（`turnIterMap` 取不到）⇒ 回来的 assistant 行
   *   `content==='' && iterations==[]` ⇒ 被 `toChatMessages` 的空行规则丢掉 ⇒ **只剩 user 行**。
   *   web 的权威做法正是：`role/instance` 型子代理**不走** `/api/history`，而是
   *   `get_agent_session_dump`（含 `messages` + `iterations`），失败再退 `get_session_messages`。
   *   ⇒ 这里把同一条路径暴露成**按 role/instance 打开**（不需要把 `currentChatId` 编码成
   *   `agent:` 伪键，那条路只服务历史遗留的 chat 键）。
   *
   * @param parentChatID 宿主会话（子代理的父 chat，dump 的查询键）
   */
  async loadSubAgentTranscript(parentChatID: string, role: string, instance: string,
    liveTail: boolean = false): Promise<boolean> {
    if (parentChatID.length === 0 || role.length === 0) {
      return false;
    }
    const gen: number = this.chatGen;
    const forChat: string = this.currentChatId;
    const params: SubAgentHistoryParams = new SubAgentHistoryParams(
      this.channel, parentChatID, role, instance);
    let messages: Object[] = [];
    let dumpIts: Object[] = [];
    try {
      const dump: AgentSessionDump = await rpc<AgentSessionDump>(this.http, RPC_GET_AGENT_SESSION_DUMP, params);
      if (!this.stillSame(gen, forChat)) { return false; }
      const dumpMsgs: Object[] = dump !== null && dump.messages !== undefined && dump.messages !== null
        ? dump.messages : [];
      dumpIts = dump !== null && dump.iterations !== undefined && dump.iterations !== null
        ? dump.iterations : [];
      if (dumpMsgs.length > 0 || dumpIts.length > 0) {
        messages = dumpMsgs;
      }
    } catch (e) {
      // registry 不在（已完成/oneshot）⇒ 走下面的持久化兜底
    }
    if (messages.length === 0) {
      try {
        const msgs: SubAgentMsg[] = await rpc<SubAgentMsg[]>(this.http, RPC_GET_SESSION_MESSAGES, params);
        if (!this.stillSame(gen, forChat)) { return false; }
        messages = msgs !== null && msgs !== undefined && Array.isArray(msgs) ? msgs as Object[] : [];
      } catch (e) {
        return false;
      }
    }
    if (!this.stillSame(gen, forChat)) { return false; }
    // liveTail=true（该子代理**正在运行**）⇒ 尾部在飞迭代交给 SSE；idle ⇒ 全保留。
    const chatMsgs: ChatMessage[] = ChatStore.parseSubAgentMessages(messages, dumpIts, liveTail);
    if (chatMsgs.length === 0) {
      return false;   // 没拿到任何东西 ⇒ 调用方回落到常规 `/api/history`
    }
    this.history = chatMsgs;
    this.pushEvent(historyToReplaced(chatMsgs, null));
    this.onUpdate();
    log('subagent', `转录加载完成 parent=${parentChatID} role=${role}/${instance} msgs=${chatMsgs.length} iters=${dumpIts.length}`);
    return true;
  }

  /**
   * `SubAgentMsg[]`（role/content 对）+ dump 的 `iterations` → `ChatMessage[]`。
   *
   * ⛔ 逐字对齐 web `useChatMessages.ts:303-326 parseSubAgentMessages`：
   *   ① **空正文行不渲染**（工具调用行等 `content === ''` 的消息）；
   *   ② 角色：`user` 保持 user，其余（assistant/agent/…）一律 assistant；
   *   ③ `turnID: 0` —— 子代理会话没有 turn 概念，整批走 `historyToReplaced` 的 legacy 段；
   *   ④ **`iterations` 挂到最后一条 assistant 行**；没有任何 assistant 行 ⇒ 追加一条
   *      只带 iterations 的行（`content: ''`）。
   *   ⛔ ④ 是「子代理窗口只看得到 user 行」的根因（用户 2026-10-22 亲报）：v55 数据模型里
   *      子代理的正文/思考/工具都在 `iterations`，`messages[].content` 常常为空 —— 丢掉
   *      iterations 就等于把 agent 的全部输出丢了。
   */
  /**
   * `SubAgentMsg[]`（role/content 对）+ dump 的 `iterations` → `ChatMessage[]`。
   *
   * ⛔ 用户 2026-10-27 P0：「agent 历史渲染在用户消息**上方**，正确应是 用户消息 → agent 历史」。
   *   根因：旧实现把所有行 `turnID: 0`（整批进 `historyToReplaced` 的 **legacy 段**），而 legacy
   *   在渲染上**排在 turns 之前**（锚点无效即沉底）⇒ 顺序必然错。
   *   ⇒ 必须按 dump 的行序**建 turn**：`user` 开一轮（`turnSeq++`），其后的 `assistant` 归该轮；
   *     连续多条 assistant 合并进同一条（同一 turn 只渲染一个 assistant 槽）。
   *   `iterations` 挂最后一条 assistant；该轮没有 assistant（v55 空壳被跳过）⇒ **追加到当前 turn**，
   *   保证顺序是「user → assistant(iterations)」而不是反过来。
   *   ⛔ 逐字纪律保留：空正文行不渲染（工具调用空壳）；`dbID` 必须给（否则 `historyToReplaced`
   *     会把整批当乐观/echo 副本丢弃）；`role` 非 user 一律 assistant。
   */
  static parseSubAgentMessages(raw: Object[], rawIterations?: Object[], liveTail: boolean = false): ChatMessage[] {
    const iters: WebIteration[] = [];
    const srcIts: Object[] = rawIterations !== undefined && rawIterations !== null ? rawIterations : [];
    for (let i = 0; i < srcIts.length; i++) {
      const w: WebIteration | null = normalizeWebIteration(srcIts[i] as HistoryIteration);
      if (w !== null) {
        iters.push(w);
      }
    }
    const out: ChatMessage[] = [];
    let turnSeq: number = 0;
    // 当前 turn 的 assistant 槽（连续多条 assistant 合并进它；user 行会把它清空）
    let curAssistant: ChatMessage | null = null;
    for (let i = 0; i < raw.length; i++) {
      const m: Record<string, Object> = raw[i] as Record<string, Object>;
      const role: string = m['role'] !== undefined && m['role'] !== null ? m['role'] as string : '';
      const content: string = m['content'] !== undefined && m['content'] !== null ? m['content'] as string : '';
      if (content.trim().length === 0) {
        // 空壳行（v55 只留占位）不渲染；其正文在 iterations 里，由下面的挂载逻辑承载。
        continue;
      }
      // ⛔ **只认 user / assistant 两种角色**（用户 2026-11-04 真机截图：user 任务跑到最下面）。
      //   根因：后端 `formatAgentSessionMessages` 会把 **system prompt 作为第一条消息**下发
      //   （`agent/interactive.go:3093-3096`）。旧实现"非 user 一律当 assistant" ⇒
      //   system 变成 `assistant@1` ⇒ user 任务被挤到 turn 2 ⇒ iterations 挂到 turn 1 的
      //   assistant 上 ⇒ 渲染成「迭代在前、user 任务在最后」。
      //   ⇒ `system` / `tool` / 其它角色**直接跳过**（它们的语义已在 iterations 里）。
      if (role !== 'user' && role !== 'assistant') {
        continue;
      }
      if (role === 'user') {
        turnSeq += 1;
        curAssistant = null;
        out.push({
          id: `sa-${i}`,
          role: 'user',
          content: content,
          iterations: [],
          turnID: turnSeq,
          isNotification: false,
          timestamp: '',
          isPartial: false,
          dbID: i + 1,
        });
        continue;
      }
      // assistant（agent 的任何非 user 角色）
      if (turnSeq === 0) {
        turnSeq = 1;   // 首行就是 assistant ⇒ 也要有 turn 身份（否则又回 legacy）
      }
      if (curAssistant !== null) {
        // 同一 turn 的多条 assistant 合并（一个 turn 只渲染一个 assistant 槽）
        curAssistant.content = curAssistant.content.length > 0
          ? `${curAssistant.content}\n\n${content}` : content;
        continue;
      }
      const row: ChatMessage = {
        id: `sa-${i}`,
        role: 'assistant',
        content: content,
        iterations: [],
        turnID: turnSeq,
        isNotification: false,
        timestamp: '',
        isPartial: false,
        dbID: i + 1,
      };
      out.push(row);
      curAssistant = row;
    }
    if (iters.length === 0) {
      return out;
    }
    // ⛔ 用户 2026-11-04 Bug 1：「子代理视图不会渲染 live progress」。
    //   根因：dump 的 `iterations` 包含**当前在飞迭代** ⇒ 被 `hydrate` 提交成块后，SSE 的 `onTick`
    //     看到 `f.iteration <= last` ⇒ 丢弃 ⇒ live 永远不被设置。
    //   修法：**丢掉最后一个迭代**——SSE 会接管它；已完成的迭代会在下次 resync 时补回。
    //   ⚠️ 如果只有一个迭代且它有正文（已完成）⇒ 保留（否则用户看到空壳）。
    // ⛔ 只有**该子代理正在运行**（liveTail）才丢弃尾部迭代 —— 它由 SSE 接管。
    //    idle（跑完/无 SSE）必须**全部保留**，否则最终回复会永久丢失
    //    （用户 2026-11-14：「打开 idle 的子代理视图，看不到最后输出的最后回复」）。
    const safeIters: WebIteration[] = liveTail && iters.length > 1
      ? iters.slice(0, iters.length - 1)
      : iters;
    if (safeIters.length === 0) {
      return out;
    }
    // ⛔ iterations 必须挂在**最后一个 user 所在的 turn**（用户 2026-11-04 截图实证：
    //   「子代理视图 user 消息无条件出现在最后」——整段迭代在 user 上面）。
    //   旧实现挂"最后一条 assistant"：若那条 assistant 属于**更早的 turn**（dump 里 assistant
    //   排在 user 之前 / 存在多条 user），iterations 就落在较早 turn ⇒ 渲染在 user 之前
    //   ⇒ 用户看到"任务消息跑到了最后"。
    //   子代理语义固定为：任务(user) → 全部 iterations ⇒ 一律并入**最后一个 user 的 turn**。
    let lastUserTurn: number = 0;
    let lastUserIdx: number = -1;
    for (let i = out.length - 1; i >= 0; i--) {
      if (out[i].role === 'user') {
        lastUserTurn = out[i].turnID;
        lastUserIdx = i;
        break;
      }
    }
    const targetTurn: number = lastUserTurn > 0 ? lastUserTurn : (turnSeq > 0 ? turnSeq : 1);
    // 该 turn 内已有 assistant 槽 ⇒ 复用（同一 turn 不出现两条 assistant）
    for (let i = out.length - 1; i > lastUserIdx; i--) {
      if (out[i].role === 'assistant' && out[i].turnID === targetTurn) {
        out[i].iterations = safeIters;
        return out;
      }
    }
    // 追加到**最后一个 user 的 turn**（顺序 = user → assistant(iterations)）
    out.push({
      id: 'sub-iterations',
      role: 'assistant',
      content: '',
      iterations: safeIters,
      turnID: targetTurn,
      isNotification: false,
      timestamp: '',
      isPartial: false,
      dbID: 900000 + out.length,
    });
    return out;
  }

  private async loadHistoryInner(): Promise<void> {
    // ⛔ 切会话竞态：`await` 期间用户可能已切走 ⇒ 旧响应**绝不能**写进新会话
    //   （否则就是"切 A→B 后看到 A 的内容"的串台）。会话号变了 ⇒ 整个丢弃。
    // ⚡ 2026-10-20 子代理历史：Live SubAgent（parseAgentChatID 命中）走 RPC 路径，
    //   不走 /api/history（服务端对 channel=agent 租户返回 messages:null）。
    if (parseAgentChatID(this.currentChatId) !== undefined) {
      await this.loadSubAgentHistory();
      return;
    }
    const forChat: string = this.currentChatId;
    const gen: number = this.chatGen;
    const data: HistoryData = await this.http.postAs<HistoryData>('/api/history', new HistoryReq(
      // 30 → **100**（2026-10-14，C 线审计口径对齐）：web 权威首屏一次拉 100 条
      // （useChatMessages.ts:525 `limit: 100`）；渲染窗口（rowLimit=12 首屏）不受此影响。
      this.channel, this.wireChatId(), 100, 0));
    if (gen !== this.chatGen || this.currentChatId !== forChat) {
      return;
    }
    this.recordHistoryMeta(data.messages);
    this.history = ChatStore.toChatMessages(data.messages, 0);
    this.applyHistoryMeta(data, false);
    this.pushEvent(historyToReplaced(this.history, data.active_progress));
    // ⛔ 权威收敛：`/api/history` 的 `processing` 来自服务端纯内存 `IsProcessingByChannel`。
    //   当服务端明确声明 `processing === false` 且 `active_progress` 无在飞态、本端不在发送意图窗
    //   且最近 2s 无真实活动帧时，任何残留的 `sessionRunning` / 僵尸 `live` turn（如 `reqerr`/断连
    //   漏 `text_final`）必须立刻收口并按 DB 权威退场，绝不允许在 idle 会话上永久卡 busy。
    const ap: ProgressEvent | null | undefined = data.active_progress;
    const apActive: boolean = isPresent(ap) && probePhaseActive(ap !== undefined && ap !== null ? ap.phase : undefined);
    const liveSilentForHistory: boolean = Date.now() - this.lastLiveEventAtMs >= 2000;
    if (data.processing === false && !apActive && !this.sendIntentActive() && liveSilentForHistory
      && (this.state.sessionRunning || this.hasLiveTurn() || this.state.activeTurn !== null)) {
      log('state', `history 权威校准：processing=false 且无在飞快照 ⇒ 收口残留 busy chat=${this.currentChatId}`);
      this.applyLocalIdle(this.currentChatId, true);
      // 再次喂入同一份权威历史快照，将刚停流的残留 live turn 归并进 DB committed 并清空 activeTurn
      this.pushEvent(historyToReplaced(this.history, data.active_progress));
    }
    // ⚠️ `active_progress` 在"没有在飞进度"的会话上是 **JSON null**（真机实测）⇒ 必须三态判空。
    // ⛔ 且这一支**不得**炸掉整次历史加载：它只是"顺带恢复在飞态"，失败必须降级为"无在飞态"，
    //    否则**正在跑的会话**（active_progress 非空）会整页白屏（2026-10-12 P0 的形态）。
    if (isPresent(ap)) {
      try {
        this.pickAskUserFromProgress(ap);
      } catch (e) {
        // 降级：AskUser 恢复失败不影响历史本身（历史已在上面喂进状态机）。
      }
    }
    this.onUpdate();
    void this.fetchOutline(0, 60);
  }

  /** 上拉加载更早历史（`before_id` 游标）。 */
  async loadMore(): Promise<void> {
    // ⛔ 入口状态快照（**诊断锚**，一行）：用户亲报的「滑到顶不加载」有三种可能——① 触发点
    //    压根没调到这里（`onScrollIndex`/`onReachStart` 未触发）② 被守卫挡住
    //    （`hasMore` / `loadingMore` 陈旧）③ 游标失效（`oldestId <= 0`）。三者处置完全不同，
    //    而远程无法推断 ⇒ 必须留下"到这里时三个标志各是什么"的可观测证据（`hdc hilog` 可读）。
    console.debug(`[LM] enter hasMore=${this.hasMore ? 1 : 0} loading=${this.loadingMore ? 1 : 0} oldest=${this.oldestId} hist=${this.history.length} rows=${this.rows.length}`);
    if (!this.hasMore || this.loadingMore) {
      return;
    }
    // ── 游标失效：**不静默**，落哨兵码由页面自愈（P0 2026-10-15「加载不出更早」）─────────
    // 旧实现此处直接 `return`（且三道闸门全部静默）⇒ 头部提示按 `hasMore` 渲染
    // 「下拉到底部自动加载更早消息」⇒ 用户看到"还有更早"却**永远加载不出来、零反馈**。
    // `oldest_id` 来自 `/api/history`（`applyHistoryMeta` 三态判空：服务端 nil 时不写入）
    // ⇒ 冷启首帧缺字段 / 历史重载未回带 / 响应异常都会留下 `0`。
    // 处置 = 哨兵码 + 页面**重拉首页**重建游标（用户口径"清除状态重新拉 api"）⇒ 自愈。
    if (this.oldestId <= 0) {
      this.loadMoreErr = LOADMORE_ERR_NOCURSOR;
      console.debug(`[LM] nocursor oldest=${this.oldestId} hist=${this.history.length}`);
      this.onUpdate();
      return;
    }
    if (this.loadMoreErr.length > 0) {
      this.loadMoreErr = '';
    }
    this.loadingMore = true;
    const forChat: string = this.currentChatId;
    const gen: number = this.chatGen;
    try {
      const data: HistoryData = await this.http.postAs<HistoryData>('/api/history', new HistoryReq(
        // 30 → **100**（2026-10-14，C 线审计口径对齐）：web 权威每批 100 条
        // （useChatMessages.ts:607）；渲染窗口逐步放开（12/次）的预算不受影响。
        this.channel, this.wireChatId(), 100, this.oldestId));
      // ⛔ 切会话竞态：`await` 期间用户可能已切走 ⇒ 旧分页响应**绝不能**写进新会话
      //   （否则旧会话的更早消息会被 pushEvent 到新会话状态 = 串台）。
      if (gen !== this.chatGen || this.currentChatId !== forChat) {
        return;
      }
      this.recordHistoryMeta(data.messages);
      const older: ChatMessage[] = ChatStore.toChatMessages(data.messages, this.oldestId);
      // ⛔ 「全是重复 ⇒ 到底」停止条件（对齐 web `useChatMessages.ts:620-639` 的 `noExactDups`）：
      //    服务端 `has_more` 只保证「这批之后还有行」，但若这批**全部**是与本地已持有的同
      //    一行（游标未前进 / 边界对齐回带已加载行），说明已到尾部 —— 停止分页，绝不重复
      //    前插（重复行 id 撞 `LazyForEach` key ⇒ 该子树不建项 = 用户「更早的加载不出来」）。
      //    ⛔ 刻意**不**用「长度不变」当停止条件：一个超长 turn 跨多批时中间批只增迭代不增
      //    行槽 ⇒ 长度不变但服务端仍有更早数据（web 同注释）。只认「精确 id 全重复」。
      const existing: Set<string> = new Set<string>();
      for (let i = 0; i < this.history.length; i++) {
        existing.add(this.history[i].id);
      }
      const fresh: ChatMessage[] = [];
      for (let i = 0; i < older.length; i++) {
        if (!existing.has(older[i].id)) {
          fresh.push(older[i]);
        }
      }
      if (fresh.length === 0) {
        this.hasMore = false;
        return;
      }
      this.history = fresh.concat(this.history);
      this.applyHistoryMeta(data, true);
      console.debug(`[LM] ok fresh=${fresh.length} hasMore=${this.hasMore ? 1 : 0} oldest=${this.oldestId} hist=${this.history.length}`);
      // 分页只增量喂历史（active 快照传 null —— 不得动 live turn）。
      this.pushEvent(historyToReplaced(this.history, null));
    } catch (e) {
      // ⛔ 失败**绝不静默**（同族缺陷：`loadLlmConfig` 曾把失败吞掉 ⇒ 面板永久转圈）：
      //    旧实现无 catch ⇒ 异常直接抛进 `onScrollIndex` 回调（无人接）⇒ 用户只看到
      //    "划不动、没反应"，而头部提示仍在承诺"会自动加载更早"。这里落**可读原因**，
      //    页面据此 toast（并保留同一入口重试）。
      // ⛔ 2026-10-21（state-gate-12-7 S2）：catch 也必须带身份 —— 否则 A 的分页失败
      //   会在切到 B 之后把错误写进 **B** 的 `loadMoreErr`（B 头部立刻显示 A 的失败提示，
      //   或哨兵码触发页面对 B 重开），正路径有守卫、catch 没有 = 同一规则漏了一处。
      if (!this.stillSame(gen, forChat)) {
        return;
      }
      const err: Error = e as Error;
      const msg: string = err !== undefined && err !== null && err.message !== undefined
        ? err.message : '';
      this.loadMoreErr = msg.length > 0 ? msg : '加载更早失败';
      console.debug(`[LM] fail oldest=${this.oldestId} err=${msg}`);
      this.onUpdate();
    } finally {
      // ⛔ 同上（S1）：`finally` 无条件清 `loadingMore` 会清掉**新会话**的在飞标志
      //   （B 可以在上一批未回时再发一批 ⇒ 重复请求 + 两批 oldestId 竞争 = 分页错乱）。
      if (this.stillSame(gen, forChat)) {
        this.loadingMore = false;
        this.onUpdate();
      }
    }
  }

  private async runSessionsPageOne(seq: number, gen: number, forChat: string): Promise<void> {
    try {
      const data: SessionsListData = await this.http.postAs<SessionsListData>(
        '/api/sessions/list',
        new SessionsListReq(60, undefined, '', this.sessionsWorkDirFilter, this.sessionsArchivedFilter),
      );
      if (seq !== this.sessionsRefreshSeq) {
        return;
      }
      if (typeof data.archived_count === 'number') {
        this.sessionsArchivedCount = data.archived_count;
      }
      if (Array.isArray(data.projects)) {
        const cleanProjects: SessionProjectStat[] = [];
        for (let i = 0; i < data.projects.length; i++) {
          const p: SessionProjectStat = data.projects[i];
          if (p.work_dir !== undefined && p.work_dir.trim().length > 0 && p.count > 0) {
            cleanProjects.push(p);
          }
        }
        this.sessionsProjects = cleanProjects;
      }
      if (this.sessionsDeeperPages.length === 0) {
        this.sessionsHasMore = data.has_more === true;
        this.sessionsNextCursor = data.next_cursor !== undefined && data.next_cursor !== null
          ? data.next_cursor : null;
      }
      const liveRows: SessionItem[] = arrOrEmpty(data.active_live);
      const pinnedRows: SessionItem[] = arrOrEmpty(data.pinned);
      const streamRows: SessionItem[] = arrOrEmpty(data.sessions);
      // 服务端 `data.pinned` 里的行可能因 `sort_order > 0` 进入（pinned 字段省略）⇒ 显式标 pinned=true
      for (let i = 0; i < pinnedRows.length; i++) {
        pinnedRows[i].pinned = true;
      }
      let page1: SessionItem[] = [];
      page1 = this.appendUniqueSessionItems(page1, liveRows);
      page1 = this.appendUniqueSessionItems(page1, pinnedRows);
      page1 = this.appendUniqueSessionItems(page1, streamRows);
      const merged: SessionItem[] = this.sessionsDeeperPages.length > 0
        ? this.appendUniqueSessionItems(page1, this.sessionsDeeperPages)
        : page1;
      const pinSample: string[] = [];
      for (let i = 0; i < pinnedRows.length && i < 6; i++) {
        pinSample.push(`${pinnedRows[i].channel ?? 'web'}:${pinnedRows[i].chat_id}`);
      }
      log('sessions', `list live=${liveRows.length} pinned=${pinnedRows.length} stream=${streamRows.length} merged=${merged.length} hasMore=${this.sessionsHasMore ? 1 : 0} pins=[${pinSample.join(',')}]`);
      this.sessions = merged;
      if (gen === this.chatGen && forChat === this.currentChatId) {
        this.syncSubAgentsFromSessions(merged, data.orphan_subagents);
      }
      this.sessionsFetchedAt = Date.now();
      this.onUpdate();
    } catch (err) {
      if (seq !== this.sessionsRefreshSeq) {
        return;
      }
      const msg: string = err instanceof Error ? err.message : String(err);
      // 仅旧版服务端不支持 `/api/sessions/list`（404）时回退 `/api/session-tree`
      if (msg.indexOf('404') >= 0) {
        await this.loadSessionsLegacyTree(seq, gen, forChat);
      } else {
        throw err as Error;
      }
    } finally {
      if (seq === this.sessionsRefreshSeq) {
        this.sessionsPageInflight = null;
      }
    }
  }

  /** 侧边栏会话 keyset 分页 + 归档/项目筛选（`POST /api/sessions/list`，1:1 对齐 Web `useSessionStore.ts`）。 */
  async loadSessionsPage(reset: boolean): Promise<void> {
    if (this.demoMode) {
      this.sessions = demoSessions();
      this.sessionsDeeperPages = [];
      this.sessionsHasMore = false;
      this.sessionsNextCursor = null;
      this.onUpdate();
      return;
    }
    if (reset) {
      if (this.sessionsPageInflight !== null) {
        return this.sessionsPageInflight;
      }
      const seq: number = ++this.sessionsRefreshSeq;
      const gen: number = this.chatGen;
      const forChat: string = this.currentChatId;
      const p: Promise<void> = this.runSessionsPageOne(seq, gen, forChat);
      this.sessionsPageInflight = p;
      return p;
    }

    // loadMore（下一页）
    if (this.loadingMoreSessions || !this.sessionsHasMore || this.sessionsNextCursor === null) {
      return;
    }
    const seq: number = this.sessionsRefreshSeq;
    const prevCursor: SessionsListCursorData = this.sessionsNextCursor;
    this.loadingMoreSessions = true;
    this.onUpdate();
    try {
      const cur: SessionsListCursorReq = new SessionsListCursorReq(
        prevCursor.last_active_ns,
        prevCursor.chat_id,
        prevCursor.channel,
      );
      const data: SessionsListData = await this.http.postAs<SessionsListData>(
        '/api/sessions/list',
        new SessionsListReq(60, cur, '', this.sessionsWorkDirFilter, this.sessionsArchivedFilter),
      );
      if (seq !== this.sessionsRefreshSeq) {
        return;
      }
      const nextCursor: SessionsListCursorData | null = data.next_cursor !== undefined && data.next_cursor !== null
        ? data.next_cursor : null;
      if (
        nextCursor !== null
        && nextCursor.last_active_ns === prevCursor.last_active_ns
        && nextCursor.chat_id === prevCursor.chat_id
        && (nextCursor.channel ?? '') === (prevCursor.channel ?? '')
      ) {
        this.sessionsHasMore = false;
        this.onUpdate();
        return;
      }
      this.sessionsNextCursor = nextCursor;
      this.sessionsHasMore = data.has_more === true && nextCursor !== null;
      let incoming: SessionItem[] = [];
      incoming = this.appendUniqueSessionItems(incoming, data.active_live);
      incoming = this.appendUniqueSessionItems(incoming, data.pinned);
      incoming = this.appendUniqueSessionItems(incoming, data.sessions);
      this.sessionsDeeperPages = this.appendUniqueSessionItems(this.sessionsDeeperPages, incoming);
      this.sessions = this.appendUniqueSessionItems(this.sessions, incoming);
      this.sessionsFetchedAt = Date.now();
      this.onUpdate();
    } finally {
      this.loadingMoreSessions = false;
      this.onUpdate();
    }
  }

  /** 切换侧边栏归档筛选（`'exclude'` | `'only'`）并重拉首页（对齐 Web `setArchivedView`）。 */
  async setSessionsArchivedFilter(mode: string): Promise<void> {
    const next: string = mode === 'only' || mode === 'all' ? mode : 'exclude';
    if (this.sessionsArchivedFilter === next) {
      return;
    }
    this.sessionsArchivedFilter = next;
    this.sessionsDeeperPages = [];
    this.sessionsNextCursor = null;
    this.sessionsHasMore = false;
    this.sessionsPageInflight = null;
    this.onUpdate();
    await this.loadSessionsPage(true);
  }

  /** 切换侧边栏项目目录筛选（空串 = 全部项目；对齐 Web `setWorkDirFilter`）。 */
  async setSessionsWorkDirFilter(dir: string): Promise<void> {
    const next: string = dir.trim();
    if (this.sessionsWorkDirFilter === next) {
      return;
    }
    this.sessionsWorkDirFilter = next;
    this.sessionsDeeperPages = [];
    this.sessionsNextCursor = null;
    this.sessionsHasMore = false;
    this.sessionsPageInflight = null;
    this.onUpdate();
    await this.loadSessionsPage(true);
  }

  /** 跨会话全历史搜索（`POST /api/sessions/search`，对齐 Web `SessionSearchBox`）。 */
  async searchAllSessions(query: string, deep: boolean = false, channel: string = ''): Promise<SessionSearchHit[]> {
    const q: string = query.trim();
    if (q.length === 0 || this.demoMode) {
      return [];
    }
    const data: SessionsSearchData = await this.http.postAs<SessionsSearchData>(
      '/api/sessions/search',
      new SessionsSearchReq(
        q,
        24,
        deep,
        channel,
        this.sessionsArchivedFilter !== 'exclude',
        this.sessionsWorkDirFilter,
        this.sessionsArchivedFilter === 'only',
      ),
    );
    return arrOrEmpty(data.hits);
  }

  /** 拉取全会话回合大纲（`POST /api/history/outline`），支撑历史消息随机跳转。 */
  async fetchOutline(beforeId: number = 0, limit: number = 60): Promise<void> {
    if (this.demoMode || this.loadingOutline || this.currentChatId.length === 0) {
      return;
    }
    const gen: number = this.chatGen;
    const forChat: string = this.currentChatId;
    this.loadingOutline = true;
    try {
      const data: HistoryOutlineData = await this.http.postAs<HistoryOutlineData>(
        '/api/history/outline',
        new HistoryOutlineReq(this.channel, this.wireChatId(), beforeId, limit),
      );
      if (!this.stillSame(gen, forChat)) {
        return;
      }
      const turns: HistoryTurnOutline[] = arrOrEmpty(data.turns);
      if (beforeId <= 0) {
        if (this.outlineTurns.length > 0 && turns.length > 0) {
          const freshIds: Set<number> = new Set<number>();
          for (let i = 0; i < turns.length; i++) {
            const fid: number = turns[i].db_id ?? turns[i].id ?? 0;
            if (fid > 0) {
              freshIds.add(fid);
            }
          }
          const firstFreshId: number = turns[0].db_id ?? turns[0].id ?? 0;
          const olderKeep: HistoryTurnOutline[] = [];
          for (let i = 0; i < this.outlineTurns.length; i++) {
            const oid: number = this.outlineTurns[i].db_id ?? this.outlineTurns[i].id ?? 0;
            if (oid > 0 && firstFreshId > 0 && oid < firstFreshId && !freshIds.has(oid)) {
              olderKeep.push(this.outlineTurns[i]);
            }
          }
          this.outlineTurns = olderKeep.length > 0 ? olderKeep.concat(turns) : turns;
          this.outlineHasMore = olderKeep.length > 0 ? this.outlineHasMore : (data.has_more === true);
        } else {
          this.outlineTurns = turns;
          this.outlineHasMore = data.has_more === true;
        }
      } else {
        const seen: Set<number> = new Set<number>();
        for (let i = 0; i < this.outlineTurns.length; i++) {
          const oid: number = this.outlineTurns[i].db_id ?? this.outlineTurns[i].id ?? 0;
          if (oid > 0) {
            seen.add(oid);
          }
        }
        const prepend: HistoryTurnOutline[] = [];
        for (let i = 0; i < turns.length; i++) {
          const tid: number = turns[i].db_id ?? turns[i].id ?? 0;
          if (tid <= 0 || !seen.has(tid)) {
            prepend.push(turns[i]);
          }
        }
        this.outlineTurns = prepend.concat(this.outlineTurns);
        this.outlineHasMore = data.has_more === true;
      }
      if (typeof data.total === 'number') {
        this.outlineTotal = data.total;
      }
      this.onUpdate();
    } catch {
      // 大纲失败降级使用本地已加载行，不阻断主界面
    } finally {
      this.loadingOutline = false;
      this.onUpdate();
    }
  }

  /** 防止并发 jumpToHistory 竞态覆写较新跳转结果。 */
  private jumpReqSeq: number = 0;

  /** 随机定位跳转至任意历史消息窗口（`around_id` / `around_turn_id`，对齐 web `jumpToHistory`）。 */
  async jumpToHistory(aroundId: number, aroundTurnId: number): Promise<boolean> {
    if (this.demoMode || this.currentChatId.length === 0) {
      return false;
    }
    const gen: number = this.chatGen;
    const forChat: string = this.currentChatId;
    const seq: number = ++this.jumpReqSeq;
    const data: HistoryData = await this.http.postAs<HistoryData>(
      '/api/history',
      new HistoryReq(this.channel, this.wireChatId(), 60, 0, 0, aroundId, aroundTurnId),
    );
    if (!this.stillSame(gen, forChat) || seq !== this.jumpReqSeq) {
      return false;
    }
    const rawMsgs: HistoryMessage[] = arrOrEmpty(data.messages);
    if (rawMsgs.length === 0) {
      return false;
    }
    // ⛔ 必须先破坏性复位状态机与影子（对齐 web `store.clear()`）：
    //   跳转窗口可能早于当前本地最大 turn，若不清空 shadow，`isStaleSnapshot` 会因
    //   `incMaxTurn < maxLocal` 整批丢弃跳转窗口，表现为点击大纲毫无反应。
    this.resetStateMachine();
    this.recordHistoryMeta(rawMsgs);
    this.history = ChatStore.toChatMessages(rawMsgs, aroundId > 0 ? aroundId : aroundTurnId);
    this.applyHistoryMeta(data, false);
    this.refreshNewestId(rawMsgs);
    this.pushEvent(historyToReplaced(this.history, null));
    return true;
  }

  /** 历史跳转窗口内向下加载更新消息（`after_id` 游标，对齐 web `loadNewer`）。 */
  async loadNewer(): Promise<boolean> {
    if (this.demoMode || !this.hasNewer || this.loadingNewer || this.newestId <= 0) {
      return false;
    }
    const gen: number = this.chatGen;
    const forChat: string = this.currentChatId;
    const afterId: number = this.newestId;
    this.loadingNewer = true;
    this.onUpdate();
    try {
      const data: HistoryData = await this.http.postAs<HistoryData>(
        '/api/history',
        new HistoryReq(this.channel, this.wireChatId(), 60, 0, afterId),
      );
      if (!this.stillSame(gen, forChat)) {
        return false;
      }
      const rawMsgs: HistoryMessage[] = arrOrEmpty(data.messages);
      if (rawMsgs.length === 0) {
        this.hasNewer = false;
        this.onUpdate();
        return false;
      }
      this.recordHistoryMeta(rawMsgs);
      const newer: ChatMessage[] = ChatStore.toChatMessages(rawMsgs, afterId);
      const existing: Set<string> = new Set<string>();
      for (let i = 0; i < this.history.length; i++) {
        existing.add(this.history[i].id);
      }
      const fresh: ChatMessage[] = [];
      for (let i = 0; i < newer.length; i++) {
        if (!existing.has(newer[i].id)) {
          fresh.push(newer[i]);
        }
      }
      const maxBatchId: number = ChatStore.maxDbIdOf(rawMsgs, newer);
      if (fresh.length === 0 && maxBatchId <= afterId) {
        this.hasNewer = false;
        this.onUpdate();
        return false;
      }
      if (fresh.length > 0) {
        this.history = this.history.concat(fresh);
        this.pushEvent(historyToReplaced(this.history, null));
      }
      if (maxBatchId > afterId) {
        this.newestId = maxBatchId;
      } else {
        this.refreshNewestId(rawMsgs);
      }
      this.hasNewer = data.has_newer === true;
      this.onUpdate();
      return true;
    } catch {
      return false;
    } finally {
      if (this.stillSame(gen, forChat)) {
        this.loadingNewer = false;
        this.onUpdate();
      }
    }
  }

  /** 从历史跳转窗口一键回到最新消息尾部。 */
  async jumpToLatest(): Promise<void> {
    if (this.demoMode) {
      return;
    }
    this.resetStateMachine();
    this.hasNewer = false;
    this.newestId = 0;
    await this.loadHistoryInner();
  }

  private static maxDbIdOf(rawMsgs?: HistoryMessage[] | null, msgs?: ChatMessage[]): number {
    let maxId: number = 0;
    if (rawMsgs !== undefined && rawMsgs !== null) {
      for (let i = 0; i < rawMsgs.length; i++) {
        const rid: number | null | undefined = rawMsgs[i].id;
        if (rid !== undefined && rid !== null && rid > maxId) {
          maxId = rid;
        }
      }
    }
    if (msgs !== undefined) {
      for (let i = 0; i < msgs.length; i++) {
        const db: number | undefined = msgs[i].dbID;
        if (db !== undefined && db > maxId) {
          maxId = db;
        }
        const raw: string = msgs[i].id;
        const stripped: string = raw.startsWith('m-') ? raw.slice(2) : raw;
        const n: number = Number.parseInt(stripped, 10);
        if (!Number.isNaN(n) && n > maxId) {
          maxId = n;
        }
      }
    }
    return maxId;
  }

  private refreshNewestId(rawMsgs?: HistoryMessage[] | null): void {
    const maxId: number = ChatStore.maxDbIdOf(rawMsgs, this.history);
    if (maxId > 0) {
      this.newestId = maxId;
    }
  }

  private applyHistoryMeta(data: HistoryData, preserveNewer: boolean = false): void {
    this.hasMore = data.has_more === true;
    if (!preserveNewer) {
      this.hasNewer = data.has_newer === true;
      this.refreshNewestId(data.messages);
    }
    // ⚠️ 外来 JSON：`oldest_id` 可能是 null（服务端 nil → null）；直接赋值会把 null 塞进
    //    数值字段，之后当 `before_id` 发出去就是脏请求 ⇒ 必须三态判空
    const oldest: number | null | undefined = data.oldest_id;
    if (oldest !== undefined && oldest !== null) {
      this.oldestId = oldest;
    }
    // ⚠️ 绝不把 history 的 `last_seq` 写进 progress 水位（本次真机 P0 根因）：
    // 它是 **SSE 回放游标**（全局计数，几百量级），而 ProgressEvent.Seq 是 **per-Run**
    // 从 1 计数 —— 混用后新回合的全部事件被 `seq <= lastSeq` 整批丢弃
    // （表现：SSE 事件完全不渲染、思考中消失后永远空白）。web 的 lastSeq 属于
    // activeTurn、turn_started 重置、从不从 history 设置。SSE 回放游标由
    // SseClient 的 lastEventId 单独负责。
    //
    // ── 但对账备忘**要用**它（2026-10-11 死消费修复）─────────────────────────────
    // 上面那条"绝不写进 ChatState"**不适用于**对账备忘：备忘只跟"后台扩展的 turnKey"比对，
    // 而扩展 `fetchMark` 用的就是 `/api/history` 的 `chat_id` + `last_seq` —— **同一字段**，
    // ⇒ 两处 turnKey 必然一致。前台**看到**了这个会话的最新回合 ⇒ 记下"已见"
    // ⇒ 后台对账不会把用户**已看过**的回合误报成"新消息"。
    // 旁路：`noteForegroundSeen` 自带前台闸 + 落盘端口（见 `core/notify.ets`）。
    const seenSeq: number | null | undefined = data.last_seq;
    if (seenSeq !== undefined && seenSeq !== null) {
      noteForegroundSeen(this.currentChatId, seenSeq);
    }
  }

  /** 历史消息 → web `ChatMessage[]`（`historyToReplaced` 的输入形状）。 */
  static toChatMessages(messages: HistoryMessage[] | null | undefined, batchTag: number = 0): ChatMessage[] {
    const out: ChatMessage[] = [];
    // 服务端 messages 可能为流式 payload/历史快照的缺失字段 —— null 与 undefined 一律归一为空。
    const src: HistoryMessage[] = arrOrEmpty(messages);
    // ⛔ **行 id 必须全局唯一**（本仓血债：`store.ets` 下方 `idSeq` 的注释已警告同类事故）。
    //    ArkUI 的 `ForEach`/`LazyForEach` key 一旦重复，会抛**应用级错误**
    //    `Ids generated by the ForEach id gen function must be unique` ⇒ **该列表子树整体不渲染**
    //    ⇒ 切到这种会话就是**白屏**（真机实证 2026-10-12：`hilog` 里 `AceStateMgmt` 报
    //    `Duplicated index: [45,273,316,...]`）。服务端历史里 `id` **可能缺省/为 null**
    //    （工具行、迭代行、内部记录）⇒ 旧写法 `m-${m.id}` 会让**多条记录同一个 `m-undefined`**
    //    ⇒ 撞 key。本处在**同一批**内去重：缺 id 用下标兜底；重复再补一次序号。
    //    ⚠️ 稳定 id 的语义不变：正常（有 id 且不重复）时输出仍逐字为 `m-<id>`。
    const seen: Map<string, number> = new Map<string, number>();
    // 同一批内唯一化（见上「行 id 必须全局唯一」血债）。turn_user 还原行与常规行走**同一张表**
    // ⇒ 两行永不撞 key。
    const mkID = (base: string): string => {
      const dup: number | undefined = seen.get(base);
      if (dup !== undefined) {
        seen.set(base, dup + 1);
        return `${base}~${dup + 1}`;
      }
      seen.set(base, 0);
      return base;
    };
    for (let i = 0; i < src.length; i++) {
      const m: HistoryMessage = src[i];
      // ── `turn_user` 边缘还原（后端 `5c3aec7b`；对齐 web `hooks/useChatMessages.ts:200-221`）──
      // 窗口化 turn（`regions_before > 0`，只下发了尾部区域窗口）的 user 行被服务端**从消息流里
      // 摘下**、改挂到该 turn 的 assistant 行的 `turn_user` 上（⛔ 消息不连续零容忍）。这里在
      // **边缘**还原成常规 user 行，且**插在该 assistant 行之前** —— 下游（`historyToReplaced`
      // 建 turn / derive / rewind / 加载更多）**零改动**；是否渲染仍由 derive 的「窗口未覆盖
      // 迭代 1 ⇒ user 行不渲染」规则决定（`core/derive.ts:287 userHiddenByFold`：该 assistant 行
      // 已经承载 `regionsBefore>0` ⇒ 还原出的 user 行在窗口补齐前**不渲染**，补齐后自然出现）。
      const tu: HistoryMessage | undefined = m.turn_user;
      if (tu !== undefined && tu !== null && tu.role === 'user'
        && tu.content !== undefined && tu.content !== null) {
        const tuID: number | undefined = tu.id !== undefined && tu.id !== null ? tu.id : undefined;
        const tuTurn: number | undefined = tu.turn_id !== undefined && tu.turn_id !== null
          ? tu.turn_id : undefined;
        const tuTs: string | undefined = tu.timestamp !== undefined && tu.timestamp !== null
          ? tu.timestamp : undefined;
        const parentTurn: number | undefined = m.turn_id !== undefined && m.turn_id !== null
          ? m.turn_id : undefined;
        const uRow: ChatMessage = {
          id: mkID(tuID !== undefined ? `m-${tuID}` : `tu-${batchTag}-${i}`),
          role: 'user',
          content: tu.content,
          iterations: [],
          turnID: tuTurn !== undefined ? tuTurn
            : (parentTurn !== undefined ? parentTurn : 0),
          timestamp: tuTs !== undefined ? tuTs : '',
          isPartial: false,
          isNotification: tu.is_notification === true || tu.notification !== undefined ? true : undefined,
          notification: tu.notification,
          // ⛔ dbID 必须取 **user 行自己**的 id —— 绝不能回落成 assistant 行的 id，
          //    否则 rewind 会把这条 user msg 回滚到 assistant 行上（web 同处 CR 抓到的 bug）。
          dbID: tuID !== undefined ? tuID : (i + 1),
        };
        out.push(uRow);
      }
      const role: ChatMessageRole = m.role === 'user' ? 'user'
        : (m.role === 'system' ? 'system' : 'assistant');
      const hasID: boolean = m.id !== undefined && m.id !== null;
      const mid: string = mkID(hasID ? `m-${m.id}` : `hist-${batchTag}-${i}`);
      // turn 内压缩点（`protocol/events.go:317`，后端早已下发 —— 本仓此前**零消费**）：
      // 空 ⇒ 不设键（保持既有行对象形状，渲染层零产出）。
      const comps: WebCompaction[] = toHistoryCompactions(m.compactions);
      // ── 中断标记：正文**开头**的 `[interrupted]` 不是用户可见正文（web 权威同口径）───────────
      // 语义与真机缺陷见 `core/streammerge.ets:INTERRUPTED_MARKER` 的长注释。
      const rawContent: string = m.content !== undefined && m.content !== null ? m.content : '';
      const content: string = stripInterruptedMarker(rawContent);
      const iters: WebIteration[] = ChatStore.toWebIterations(m.iterations);
      // 剥完**空**且**无迭代** ⇒ 该行没有任何可见信息（web 文档规则 1/5：跳过纯标记行）；
      // 留着只会是一张空气泡卡片。⛔ 只可能命中 `assistant`（用户正文不含该标记）。
      if (role === 'assistant' && content.length === 0 && iters.length === 0) {
        continue;
      }
      const msg: ChatMessage = {
        id: mid,
        role,
        // ⚠️ 外来 JSON（`/api/history` 的 messages 元素）：字符串/数值字段都可能是
        //    JSON null（Go nil → null）⇒ 必须**显式三态**（`isPresent` 不做类型收窄，
        //    用在赋值/成员访问位置会因 `| null` 而编译不过）
        content,
        iterations: iters,
        turnID: m.turn_id !== undefined && m.turn_id !== null ? m.turn_id : 0,
        timestamp: m.timestamp !== undefined && m.timestamp !== null ? m.timestamp : '',
        isPartial: false,
        isNotification: m.is_notification === true || m.notification !== undefined ? true : undefined,
        notification: m.notification,
        dbID: m.id,
        compactions: comps.length > 0 ? comps : undefined,
        // ⛔ 压缩标记的回落形态靠这两个字段定位（`protocol/events.go` 的 standalone /
        //   anchor_turn_id）；不搬 ⇒ 压缩点挂到 turn 0 ⇒ 整段消失（用户 2026-11-20 亲报）。
        standalone: m.standalone === true ? true : undefined,
        anchorTurnID: m.anchor_turn_id !== undefined && m.anchor_turn_id !== null
          && (m.anchor_turn_id as number) > 0 ? (m.anchor_turn_id as number) : undefined,
        regionsBefore: m.regions_before !== undefined && m.regions_before !== null
          ? m.regions_before : undefined,
      };
      out.push(msg);
    }
    return out;
  }

  /** 原生 HistoryIteration[] → web WebIteration[]（经 normalizeWebIteration 归一，web 同一函数）。 */
  static toWebIterations(iters: HistoryIteration[] | null | undefined): WebIteration[] {
    const out: WebIteration[] = [];
    const src: HistoryIteration[] = arrOrEmpty(iters);
    for (let i = 0; i < src.length; i++) {
      const w: WebIteration | null = normalizeWebIteration(src[i]);
      if (w !== null) {
        out.push(w);
      }
    }
    return out;
  }

  /**
   * 历史消息 → 渲染行（**走状态机**：`historyToReplaced → reduce → deriveRows → applyRow`）。
   * 与页面渲染同一条路径（不再是独立的手写映射）。live 诊断测试用。
   */
  static rowsFromHistory(messages: HistoryMessage[]): ChatRow[] {
    // ⛔ **走新模型**：历史 = 权威水合（`hydrate`，含块/压缩点）→ 投影（`project`）→ 桥接。
    const wire: WireHistoryMessage[] = [];
    // 已有的 user 行 id 集合（`turn_user` 只在**该行确实没被单独下发**时才补 —— 否则同一
    //  user 会渲染两行：判据 `user_row_integrity`「历史合并后仍恰 1 条 user 行」）。
    const userIds: Set<string> = new Set<string>();
    for (let i = 0; i < messages.length; i++) {
      const mm: HistoryMessage = messages[i];
      if (mm.role === 'user') {
        userIds.add(`${mm.id}`);
      }
      const tu0: HistoryMessage | undefined = mm.turn_user;
      if (tu0 !== undefined && tu0 !== null) {
        userIds.add(`${tu0.id}`);
      }
    }
    for (let i = 0; i < messages.length; i++) {
      const m: HistoryMessage = messages[i];
      // ⛔ `turn_user` 边缘还原（后端 `5c3aec7b`，对齐 web `hooks/useChatMessages.ts:200-221`）：
      //   窗口化历史把该 turn 的 user 行挂 assistant 行上 ⇒ 水合时必须**摘下来当独立的 user 行**，
      //   否则 `regions_before` 归零后时间线里没有 user（判据 `turn_user_restore` G3/G4/G5）。
      const tu: HistoryMessage | undefined = m.turn_user;
      // ⛔ `turn_user` 只为"窗口把 user 行挤掉了"服务：本批**已经有任何 user 行**就说明没被挤掉，
      //   再补一条就是重复渲染（判据 `user_row_integrity`「历史合并后仍恰 1 条 user 行」）。
      const alreadyListed: boolean = tu !== undefined && tu !== null && ChatStore.batchHasUserRow(messages);
      if (tu !== undefined && tu !== null && !alreadyListed) {
        wire.push({
          id: `${tu.id}`, role: 'user', content: tu.content === undefined ? '' : tu.content,
          turnID: m.turn_id === undefined ? 0 : m.turn_id,
          timestamp: tu.timestamp === undefined ? '' : tu.timestamp,
          dbID: typeof tu.id === 'number' ? tu.id as number : undefined,
        });
      }
      wire.push({
        id: `${m.id}`, role: m.role, content: m.content === undefined ? '' : m.content,
        turnID: m.turn_id === undefined ? 0 : m.turn_id,
        timestamp: m.timestamp === undefined ? '' : m.timestamp,
        iterations: ChatStore.toWireIters(m.iterations),
        regionsBefore: m.regions_before,
        compactions: m.compactions,
      });
    }
    const st: ModelState = hydrate(emptyState('history', 1, 0), wire, 0, null);
    return applyModel(st, new Map<string, ChatRow>());
  }

  /** 该批历史里是否**存在任何 user 行**（存在 ⇒ `turn_user` 无需再补；⛔ 不比内容）。 */
  private static batchHasUserRow(messages: HistoryMessage[]): boolean {
    for (let i = 0; i < messages.length; i++) {
      if (messages[i].role === 'user') {
        return true;
      }
    }
    return false;
  }

  /** `HistoryIteration[] → WireHistoryIteration[]`（逐字段搬运；⛔ ArkTS 禁 unknown 断言）。 */
  private static toWireIters(its: readonly HistoryIteration[] | undefined): WireHistoryIteration[] {
    const out: WireHistoryIteration[] = [];
    if (its === undefined) {
      return out;
    }
    for (let i = 0; i < its.length; i++) {
      out.push({
        iteration: its[i].iteration, content: its[i].content, reasoning: its[i].reasoning,
        tools: its[i].tools,
        // ⛔ 子代理树一起水合（逐迭代冻结）：漏了它，历史重载后卡片全丢。
        subAgents: its[i].subAgents,
      });
    }
    return out;
  }

  /**
   * 加载该 turn **更早的展示区域**（REST 历史是折叠视图：每 turn 只下发尾部 100 个区域）。
   *
   * 契约（channel/web/web_api.go handleRegions）：POST /api/regions
   *   body {channel, chat_id, turn_id, before_iteration, region_limit}
   *   data {iterations, regions_before}
   * `before_iteration` 取该 turn 当前**最小**迭代号 ⇒ 取回更早一段；新区段前插并去重，
   * `regions_before` 归零前可反复加载。与 Web 端同源语义（"⌃ 更早的 N 个区域"）。
   */
  async loadEarlierRegions(row: ChatRow): Promise<void> {
    if (row.regionsBefore <= 0) {
      return;
    }
    // ⛔ 取段游标 = 洞的上边界（有洞时），否则最小迭代号（web `AssistantMessage.tsx:104-117`）。
    //    旧实现恒取 minIter ⇒ 有洞时请求到已持有的段、**洞永远填不上**。
    const before: number = gapTopBefore(row.iterations);
    if (before <= 0) {
      return;
    }
    // ⛔ 审计确证（state-check-6/8）：await 之后**无任何身份守卫** ⇒ 切会话后旧回包会把
    //   `iterations_loaded(turnID=旧)` 推进**新会话**状态机；turn_id 是小整数，极易撞号 ⇒
    //   按"同号 incoming 权威"覆盖 ⇒ 新会话的块显示成别的会话的内容。
    const rgGen: number = this.chatGen;
    const rgChat: string = this.currentChatId;
    const data: RegionsData = await this.http.postAs<RegionsData>('/api/regions', new RegionsReq(
      this.channel, this.wireChatId(), row.turnID, before, 100));
    if (rgGen !== this.chatGen || rgChat !== this.currentChatId) {
      return;
    }
    const older: HistoryIteration[] = arrOrEmpty(data.iterations);
    // 段边界去重后经 `iterations_loaded` 交给状态机 —— reduce 做 union 合并（同号权威
    // 覆盖、轻字段永不覆盖完整数据），与 web `iterations_loaded` 同一语义。
    const seen: Set<number> = new Set();
    const merged: WebIteration[] = [];
    for (let i = 0; i < older.length; i++) {
      const n: number = older[i].iteration;
      if (seen.has(n)) {
        continue;
      }
      seen.add(n);
      const w: WebIteration | null = normalizeWebIteration(older[i]);
      if (w !== null) {
        merged.push(w);
      }
    }
    this.pushEvent({
      type: 'iterations_loaded',
      turnID: row.turnID,
      iterations: merged,
      regionsBefore: isPresent(data.regions_before) ? data.regions_before : 0,
    });
    // ⛔ 同一个'详情代数'：任何一条详情进模型都要唤醒等详情的浮层（用户 2026-11-18 P0）。
    const rGen: number = AppStorage.get<number>('toolDetailGen') ?? 0;
    AppStorage.setOrCreate('toolDetailGen', rGen + 1);
  }

  /** 按需拉取某迭代的完整工具详情（折叠视图下 summary/args/detail 默认不下发）。 */
  async fetchIterationDetail(turnID: number, iteration: number): Promise<HistoryIteration | null> {
    // ⛔ 审计确证：本函数本身只返回数据，但其调用方会把结果 push 进状态机 ⇒ 这里在 await 后
    //   校验身份，跨会话一律返回 null（调用方按"未取到"处理，不会污染当前会话）。
    const fdGen: number = this.chatGen;
    const fdChat: string = this.currentChatId;
    try {
      const data: IterationDetailData = await this.http.postAs<IterationDetailData>(
        '/api/iteration_detail', new IterationDetailReq(
          this.channel, this.wireChatId(), turnID, iteration));
      // ⛔ 身份守卫：跨会话回包一律按"未取到"处理（调用方本就会跳过 null）。
      if (fdGen !== this.chatGen || fdChat !== this.currentChatId) {
        return null;
      }
      const it: HistoryIteration | undefined = data.iteration;
      if (it === undefined) {
        return null;
      }
      const w: WebIteration | null = normalizeWebIteration(it);
      if (w !== null) {
        // ⛔ 详情**覆盖层**（用户 2026-11-17：「+N 第一次点开看不到参数/输出，关闭再打开才有」）：
        //   `bindPopup` 的子内容在**打开那一刻**构建，之后模型换了新工具对象也不会重建 ⇒
        //   只能关闭重开。⇒ 把刚取回的详情按身份记进 `core/streammerge` 的覆盖层，并自增
        //   `AppStorage('toolDetailGen')`：浮层组件自己订阅这个代数 ⇒ 自渲染时合上覆盖层。
        // 同号权威覆盖（regionsBefore 缺省 = 不变 —— 详情 hydrate 不动区域计数）。
        // ⛔ **先** push（`onDetail` 会把详情写进覆盖层），**再**自增代数（浮层订阅它 ⇒ 自渲染时
        //   覆盖层已就绪 ⇒ 一次渲染就拿到数据；顺序颠倒会出现"先渲染、后写入"的一次空帧）。
        this.pushEvent({ type: 'iterations_loaded', turnID, iterations: [w] });
        // ⛔ **同步重建行**（用户 2026-11-18 批注：严禁轮询）：`await fetchIterationDetail()`
        //   决议时必须保证**投影已更新** ⇒ 调用方可以直接捕获/打开浮层，不需要任何等待/轮询。
        this.rebuildRows();
        const gen: number = AppStorage.get<number>('toolDetailGen') ?? 0;
        AppStorage.setOrCreate('toolDetailGen', gen + 1);
      }
      return it;
    } catch (e) {
      return null;
    }
  }

  // ── 发送 / 取消 ────────────────────────────────────────────────────────────

  /**
   * 发送消息。
   *
   * 事件全部交给状态机（对齐 web `useChatMessages` 的 user_sent/user_ack/user_fail）：
   *  · user_sent —— 乐观 user 行进 pendingUsers（`sending=true`）；
   *  · user_ack  —— REST 成功：清 sending、回填 turnHint/dbID/queued/command；
   *  · user_fail —— REST 失败：移除乐观行（对齐旧 removeById 语义）。
   *
   * `interrupt=true` ⇒ **⚡ 插话**：服务端把它注入正在跑的 turn（下一个工具边界作为
   * 合成 `user_interrupt` 工具结果喂给模型），**不排队、不产生 user 行、不带 turn_id** ——
   * 因此插话路径**不发 user_sent**（否则会留下永远等不到后端确认的幽灵消息）。
   * 会话空闲时服务端会退化为普通发送，返回值会如实反映（`interrupted=false`）。
   *
   * @returns 是否真的插话成功（true=已注入当前回合）
   */
  async send(text: string, uploadKeys?: string[], fileNames?: string[], fileSizes?: number[],
    interrupt?: boolean): Promise<boolean> {
    if (this.demoMode) {
      this.lastSendAt = Date.now();
      this.demoRunTurn(text, false);
      return false;
    }
    const isInterrupt: boolean = interrupt === true;
    this.lastSendAt = Date.now();
    // ★ 用户 P0（2026-10-18）「有概率发送后不立刻出现思考中」：在**任何网络 await 之前**
    //   置本地发送意图窗（非命令、非插话）。旧实现只在 ack 且 ack.turn_id>0 后才乐观置
    //   running ⇒ ack 慢/缺 turn_id 时用户点了发送却毫无反馈，直到 turn_started。
    //   命令（!cmd / slash）没有 turn 生命周期，不得进入该窗口。
    const commandLike: boolean = text.startsWith('!') || text.startsWith('/');
    const intentStamp: number = Date.now();
    if (!isInterrupt && !commandLike) {
      this.intentBusyAt = intentStamp;
      this.onUpdate();
      // 兜底止损：8s 内既没有 turn_started 也没有 ack 的 running ⇒ 不永久卡 busy。
      setTimeout(() => {
        if (this.intentBusyAt === intentStamp) {
          this.intentBusyAt = 0;
          this.onUpdate();
        }
      }, 8500);
    }
    // 全局唯一 requestID...
    const requestID: string = newRequestID()
    console.info(`[SEND] enter: textLen=${text.length} channel=${this.channel} chatId=${this.currentChatId} interrupt=${isInterrupt} rid=${requestID}`)
    log('send', `发送 chat=${this.currentChatId} len=${text.length}${isInterrupt ? ' (插话)' : ''} rid=${requestID}`);
    if (!isInterrupt) {
      const c: NonEmptyS | null = nonEmptyStr(text);
      if (c !== null) {
        const row: UserRow = {
          id: `local-${requestID}`,
          content: c,
          timestamp: new Date().toISOString(),
          isNotification: false,
          queued: false,
          sending: true,
          requestID,
          turnHint: undefined,
          dbID: undefined,
        };
        this.pushEvent({ type: 'user_sent', row });
      }
    }
    // ⛔ 审计确证（F4）：await 期间 store 可能被**重开到另一个 chat**（新建会话 / 切换 /
    //   池 rekey）⇒ ack 的 `turn_id` 会把**新会话**乐观标成 busy；而 `history_replaced` 只
    //   `||` 打开 running（不会关）⇒ 新会话出现幽灵 busy，只能等它自己的 SSE idle。
    const sendGen: number = this.chatGen;
    const sendChat: string = this.currentChatId;
    try {
      // ⛔ **出网会话键必须规范化**（与 cancel/history/queue 同一 `wireChatId()`）：
      //   旧实现用 `currentChatId` 原值 —— 当它是全键（`web:chat_X`）时服务端按
      //   `channel + ':' + chat_id` 组键 ⇒ 落到 `web:web:chat_X` **幽灵会话**
      //   （send 与 cancel 打不同会话；用户症状：有网但发消息无效 / cancel 无效）。
      const wireID: string = this.wireChatId();
      if (wireID.length === 0) {
        throw new Error('会话未就绪（chat_id 为空）');
      }
      // ⛔ 发送走**短读超时**（`HTTP_SEND_READ_TIMEOUT_MS`，非默认 120s）：切后台后半开连接会让
      //    乐观行无反馈地挂 2 分钟（用户 2026-10-16 P0「显示已发、实际没发」）。短超时 ⇒
      //    快速抛错 ⇒ `sendDraft` 回滚乐观行 + 明确报错（而不是静默挂着）。
      const raw: string = await this.http.post('/api/message', new MessageReq(
        this.channel, wireID, text, uploadKeys, fileNames, fileSizes, isInterrupt,
        requestID), HTTP_SEND_READ_TIMEOUT_MS);
      // ⛔ F4：回包落状态前必须校验身份（跨会话回包一律丢弃，不写任何状态）。
      if (sendGen !== this.chatGen || sendChat !== this.currentChatId) {
        return false;
      }
      if (isInterrupt) {
        // 对齐 web（`sseConnection.ts:473` → 服务端 `web_rest.go:95-104`）：插话成功的**唯一判据**是
        // 响应里的 `interrupted === true`。旧实现无条件 `return true` ⇒ 服务端在"会话已空闲"时
        // 把插话**降级成普通发送**（`session_queue.go:484`），前端却报"插话成功"，随后
        // `turn_started.content` 在回复之后又冒出一条**独立 user 气泡**（用户看到的就是这个 bug）。
        let ack: SendAck = {};
        try {
          ack = JSON.parse(raw) as SendAck;
        } catch (e) {
          ack = {};
        }
        return ack.interrupted === true;
      }
      let ack: SendAck = {};
      try {
        ack = JSON.parse(raw) as SendAck;
      } catch (e) {
        ack = {};
      }
      // ★ 乐观置 running（**根因修复**，用户 2026-10-17 P0「mid-turn idle 冻结」）——
      //   逐字对齐 web `AgentPanel.tsx:177-180` 的 `store.setStatus(selector,'running')`：
      //   发送成功后**立刻**把会话标为 running（`state.sessionRunning=true`）。
      //   必要性：服务端 `/api/session-tree` 的 `running` 字段是 `omitempty`（false 缺字段、
      //   只有**处理中**才回 true）⇒ 落库对账是**慢路径**；不乐观置位时，整个 turn 期间
      //   `sessionRunning` 恒为 false ⇒ 状态机的粗粒度 idle 闸门（`reduce.ts`
      //   `if (s.sessionRunning) return s`；`store.ets` `applyLocalIdle` 的非权威闸门）
      //   **恒失效** ⇒ 一条迟到/回放的 `session(idle)`/`agent-idle` 就把在飞 turn 冻结，
      //   同迭代 stream 紧接着被静默丢弃（用户症状：「live 进度消失且永不再更新」）。
      //   真结束由权威路径收尾（PhaseDone ⇒ `applyLocalIdle(true)` ⇒ `session_running(false)`）。
      //   ⛔ 命令（`!cmd`/slash）无 turn 生命周期 ⇒ 不置位（`sendStartsTurn` 门控 —— 否则永久卡 busy）。
      if (sendStartsTurn(ack.turn_id, ack.queued)) {
        // ⛔ 2026-10-21（state-gate-10-2 确证）：迟到的 ack **不得**把已结束/已取消的回合
        //   重新点亮 —— 旧实现无条件乐观置 running ⇒ 发送后立刻点停止、或回合 <2s 时，
        //   迟到的 ack 把 busy 又拉回 true（输入框从「发送」回弹成「停止·思考中」），
        //   只能靠 3s 后的 ack-sync 重载纠正；该重载失败则前台常驻不再自愈。
        //   判据：① 该轮在状态机里已不是 live（committed/frozen）⇒ 不点亮；
        //        ② 本会话有在飞取消 ⇒ 不点亮。
        const ackTurn: number = ack.turn_id !== undefined && ack.turn_id !== null ? ack.turn_id : 0;
        const t = ackTurn > 0 ? this.state.turns.get(turnID(ackTurn)) : undefined;
        const alreadyEnded: boolean = t !== undefined && t.phase.kind !== 'live';
        if (!alreadyEnded && !this.cancelInFlightHere()) {
          this.intentBusyAt = Date.now();
          this.pushEvent({ type: 'session_running', running: true });
        }
      } else if (ack.command === true) {
        // 命令无 turn：清发送意图，避免 composer 假 busy。
        this.intentBusyAt = 0;
      } else if (!isInterrupt) {
        // 200 但没有 turn_id/queued 不等于“服务端没受理”：普通消息可能由 worker 异步
        // 启动（远端实测 user 已落库、assistant 已产出，但客户端没收到 SSE）。
        // 不在这里 user_fail；统一由下方的 post-ack history 对账拉回真实回合。
      }
      this.pushEvent({
        type: 'user_ack',
        requestID,
        // ⚠️ `/api/message` 回执是外来 JSON：字段可能 null ⇒ 显式三态（null 落进 dbID 会污染后续分页游标）
        dbID: ack.id !== undefined && ack.id !== null ? ack.id : 0,
        turnHint: ack.turn_id !== undefined && ack.turn_id !== null ? ack.turn_id : undefined,
        queued: ack.queued === true,
        command: ack.command === true,
      });
      // ★ 所有普通发送：短延迟做一次权威 history 对账。SSE 可能半开/丢 turn_started，
      //   只靠事件会让 user 行永远停在“已发送但无回复”；history 是服务端真实回合的兜底。
      //   （命令无 turn；插话由 interrupted 响应路径处理。）
      if (!isInterrupt && !commandLike) {
        const chatAtSend: string = this.currentChatId;
        setTimeout(() => {
          if (this.currentChatId === chatAtSend) {
            this.resyncAfterResume('send-ack-sync');
          }
        }, 3000);
      }
      return ack.interrupted === true;
    } catch (e) {
      // 失败：清掉本次发送意图窗（成功路径由 turn_started/8s 兜底接管）。
      if (this.intentBusyAt === intentStamp) {
        this.intentBusyAt = 0;
      }
      this.pushEvent({ type: 'user_fail', requestID });
      throw e as Error;
    }
  }

  /**
   * 拉取 LLM 配置（`GET /api/llm-config` → 订阅/模型条目/上下文上限）。
   * 只读；切换见 `setModel` / `setMaxContext`。
   */
  async loadLlmConfig(): Promise<void> {
    // 三态：先落"加载中"（面板立刻能读"正在读"，不是空白），再按**真结果**落 `ready`/`error`。
    // ⛔ 旧实现把失败**静默**吞掉（下方 catch 空体）⇒ 模型列表面板只能永远显示"加载中"、
    //    **永久转圈**。这里把既有取数路径的**真结果**暴露给面板（`llmConfigState`/`llmConfigError`）。
    this.llmConfigState = 'loading';
    this.llmConfigError = '';
    this.onUpdate();
    try {
      // ⛔ **为什么不再用 `GET /api/llm-config`**（2026-10-12 实测根因）：服务端
      //   `channel/web/web.go:918` 把该路由注册为 `authenticatedPOST(...)`（**只收 POST**）
      //   ⇒ **GET 恒 405**（实测 0.4ms 返回 `405 method not allowed`）⇒ 模型列**永远拉不到**；
      //   旧版还把这失败**静默吞掉** ⇒ 模型面板**永久转圈**（用户实报）。
      //   web 取模型列表从来不走走那条 REST（`useLLMSettings.ts:10`：All RPC calls go through
      //   `WSConnection.rpc` → `POST /api/rpc`）⇒ 与 web 同源的正确入口 = RPC `list_all_model_entries`。
      // ⚠️ `rpc()` 已解开信封并返回 `data`；服务端 `rpc0err` 在无条目时回 **null**
      //   ⇒ 归一成"空数组"（`arrOrEmpty`），但仍是**成功** ⇒ `ready`（面板显示**空态引导**），
      //   ⛔ **不是** `error`（那专指请求真的失败）。
      const entries: LlmModelEntry[] = await rpc<LlmModelEntry[]>(this.http, RPC_LIST_ALL_MODEL_ENTRIES);
      // 用户级**上下文上限**：与 web 同源走 RPC（⛔ 不是 `GET /api/llm-config`，那条是 POST-only
      // ⇒ 恒 405 ⇒ 面板永远显示「未设置」，2026-10-12 真机实证）。该值**单独兜底**：
      // 取不到/抛错 ⇒ 0（"未设置"），⛔ 不让它拖垮模型列表。
      let maxCtx: number = 0;
      try {
        const mc: number = await rpc<number>(this.http, RPC_GET_USER_MAX_CONTEXT);
        maxCtx = normalizeMaxContext(mc);
      } catch (e) {
        maxCtx = 0;
      }
      this.llmConfig = new LlmConfigEntries(arrOrEmpty(entries), maxCtx);
      this.llmConfigState = 'ready';
      this.onUpdate();
    } catch (e) {
      // 选择栏非关键路径：失败不打断主链路，但**记下真结果**（失败态 + 可读原因）供模型列表面板显示。
      this.llmConfigState = 'error';
      this.llmConfigError = readableRpcError((e as Error).message);
      this.onUpdate();
    }
  }

  /**
   * 拉当前会话的**订阅**（`get_session_subscription` → `{subscription_id?, model?}`）。
   *
   * 三态与 `loadLlmConfig` **同模式**（`loading` → `ready`/`error` + `readableRpcError`）；
   * ⛔ 不新造超时 / `setTimeout`（沿用 `rpc()` 既有网络语义）。
   * ⛔ **channel 必须显式传本会话渠道**：服务端缺省回落 `"cli"`（`rpc_table.go:820-822`）
   *    ⇒ 不传会读到**错的租户行**（同类坑见 `docs/WEB-PARITY.md:371`）。
   */
  async loadSessionSubscription(): Promise<void> {
    if (this.currentChatId.length === 0) {
      return;
    }
    const gen: number = this.chatGen;
    const forChat: string = this.currentChatId;
    this.sessionSubState = 'loading';
    this.sessionSubError = '';
    this.onUpdate();
    try {
      const sub: SessionSubscription = await rpc<SessionSubscription>(
        this.http, RPC_GET_SESSION_SUBSCRIPTION,
        new SessionSelectorParams(this.channel, this.wireChatId()));
      if (gen !== this.chatGen || forChat !== this.currentChatId) {
        return;
      }
      this.sessionSubscription = sessionSubscriptionId(sub);
      // 会话级模型（可能只有 `model` 没有 `subscription_id` —— 服务端两个分支，见 rpc.ets:272）
      this.sessionModel = (sub.model !== undefined && sub.model !== null) ? sub.model : '';
      this.sessionSubState = 'ready';
      this.onUpdate();
    } catch (e) {
      if (gen !== this.chatGen || forChat !== this.currentChatId) {
        return;
      }
      // 非关键路径：失败不打断主链路，但**记下真结果**（面板据此可显示失败态/可读原因）。
      this.sessionSubState = 'error';
      this.sessionSubError = readableRpcError((e as Error).message);
      this.onUpdate();
    }
  }

  /**
   * 切换模型（`POST /api/llm-config/model`，body `{sub_id, model}`）。
   *
   * ⚠️ 必须带 `sub_id` —— 项目铁律：绝不裸模型名解析（同名模型可能属于多个订阅）。
   * 服务端按 sender 生效，切换后立刻刷新配置与状态（用量里的模型名会变）。
   */
  /**
   * P0（2026-10-17 用户亲报「切换模型出错」）：`setModel` **已删** —— 它打
   * `POST /api/llm-config/model`，服务端未注册该路由（`channel/web/web.go:918` 只注册
   * 裸 `/api/llm-config`，POST 语义是配置 upsert）⇒ 恒 404。切换模型的正解 = 聊天命令
   * `/set-model <订阅名> <模型名>`（`store.send`，见 `Index.pickModel`）。
   */

  /** 设置上下文上限（`POST /api/llm-max-context`）。 */
  async setMaxContext(n: number): Promise<void> {
    // ⛔ 与 web 同源：写入口是 RPC `set_user_max_context`（`rpc_table.go:679-681`）。
    //    旧实现打 `POST /api/llm-max-context` —— `channel/web/web.go` **未注册**该路由 ⇒ 恒 404
    //    ⇒ 设置静默不生效（真机：设了 1M 却显示「未设置」，2026-10-12）。
    await rpc<void>(this.http, RPC_SET_USER_MAX_CONTEXT, new MaxContextParams(n));
    await this.loadLlmConfig();
    await this.loadStatus();
  }

  /**
   * 拉取会话状态（`/api/session/status` → `{token_usage, cwd, todos}`）。
   *
   * 为什么单独一次：它是**服务端权威**的 todos / token 用量（不做估算，见项目铁律）。
   * 在打开会话、每轮结束（idle）时各拉一次即可 —— 不做轮询。
   */
  async loadStatus(): Promise<void> {
    if (this.currentChatId.length === 0) {
      return;
    }
    const gen: number = this.chatGen;
    const forChat: string = this.currentChatId;
    // ⛔ 旧回包作废判据（见下方 `seenTodos`）
    const seenTodos = this.state.todos;
    try {
      const st: SessionStatus = await this.http.postAs<SessionStatus>(
        '/api/session/status', new SessionReq(this.channel, this.wireChatId()));
      if (gen !== this.chatGen || forChat !== this.currentChatId) {
        return;
      }
      // ⚠️ 外来 JSON：`token_usage` 可能是 JSON null（无用量时服务端给 nil 指针）⇒ 必须在这里
      //    收口成 `undefined`，否则 null 会落进 `usage: TokenUsage | undefined` 字段，
      //    下游 `usage !== undefined` 判真 ⇒ 取 `usage.prompt_tokens` 炸（同类缺陷的典型形态）。
      this.usage = st.token_usage !== undefined && st.token_usage !== null ? st.token_usage : undefined;
      this.cwd = st.cwd !== undefined && st.cwd !== null ? st.cwd : '';
      // ⛔ 审计确证（F3）：REST 快照是**请求发起时刻**的旧值；有 live turn 时事件流每帧都在
      //   更新 todos ⇒ 采信 REST 会把面板**回跳**旧列表（可见振荡）。无 live turn 才采信。
      // ⛔ 审计确证（store-audit 1.1）：判据用的是**回包到达时**的 live 状态，而快照是**请求
      //   发起时刻**的值 ⇒ 请求在 turn 结束前发出、回包在提交后到达时，`hasLiveTurn()` 已为
      //   false ⇒ 采信旧快照 ⇒ todo 面板"回跳"到旧列表（照抄 `loadGoal` 的 `seenGoal` 守卫）。
      if (this.state.todos !== seenTodos) {
        // 期间已有更新（事件/另一路 REST）⇒ 旧回包作废
      } else {
        this.state = applySessionFields(this.state, this.hasLiveTurn() ? undefined : toStateTodos(st.todos), undefined);
      }
      this.onUpdate();
    } catch (e) {
      // 状态拉取失败不影响主链路（历史/发送优先）
    }
  }

  /** 按 turnID 缓存折叠历史下发的轻量 `changed_files` 摘要与时间戳（切会话复位）。 */
  private turnChangedFilesMap: Map<number, ChangedFileStat[]> = new Map<number, ChangedFileStat[]>();
  private turnArtifactsMap: Map<number, TurnArtifactRef[]> = new Map<number, TurnArtifactRef[]>();
  private turnTimestampMap: Map<number, string> = new Map<number, string>();
  /** 当前会话每条助手消息的点赞/点踩评分（1 / -1 / 0），与 `/api/feedback` 同步。 */
  feedbackRatings: Map<string, number> = new Map<string, number>();

  private recordHistoryMeta(messages: HistoryMessage[] | null | undefined): void {
    if (!isPresent(messages)) {
      return;
    }
    for (let i = 0; i < messages.length; i++) {
      const m: HistoryMessage = messages[i];
      const tid: number = m.turn_id !== undefined ? m.turn_id : 0;
      if (tid <= 0 || m.role !== 'assistant') {
        continue;
      }
      if (m.changed_files !== undefined && m.changed_files !== null && m.changed_files.length > 0) {
        this.turnChangedFilesMap.set(tid, m.changed_files);
      }
      if (m.artifacts !== undefined && m.artifacts !== null && m.artifacts.length > 0) {
        this.turnArtifactsMap.set(tid, m.artifacts);
      }
      if (m.timestamp !== undefined && m.timestamp !== null && m.timestamp.length > 0) {
        this.turnTimestampMap.set(tid, m.timestamp);
      }
    }
  }

  /** 拉取当前会话历史点赞/点踩评分（`GET /api/feedback`），刷新 `ChatRow.feedbackRating`。 */
  async loadFeedbackRatings(): Promise<void> {
    if (this.currentChatId.length === 0) {
      return;
    }
    const gen: number = this.chatGen;
    const forChat: string = this.currentChatId;
    try {
      const q: string = `/api/feedback?channel=${encodeURIComponent(this.channel)}&chat_id=${encodeURIComponent(this.wireChatId())}`;
      const resp: FeedbackRatingsResp = await this.http.getAs<FeedbackRatingsResp>(q);
      if (gen !== this.chatGen || forChat !== this.currentChatId) {
        return;
      }
      const ratings: Record<string, number> | undefined = resp.ratings;
      if (ratings !== undefined && ratings !== null) {
        const keys: string[] = Object.keys(ratings);
        for (let i = 0; i < keys.length; i++) {
          const k: string = keys[i];
          const v: number = ratings[k];
          if (v === 1 || v === -1) {
            this.feedbackRatings.set(k, v);
          }
        }
      }
      for (let i = 0; i < this.rows.length; i++) {
        const r: ChatRow = this.rows[i];
        const v: number | undefined = this.feedbackRatings.get(r.id);
        if (v !== undefined && r.feedbackRating !== v) {
          r.feedbackRating = v;
        }
      }
      this.onUpdate();
    } catch (e) {
      // 评分加载失败不影响主链路
    }
  }

  /** 提交或取消某条助手回复的点赞/点踩（乐观更新 + `POST /api/feedback` 落库 SQLite）。 */
  async submitFeedback(row: ChatRow, target: number, promptText: string): Promise<boolean> {
    if (this.currentChatId.length === 0 || row.id.length === 0) {
      return false;
    }
    const prev: number = row.feedbackRating;
    const next: number = toggleFeedbackRating(prev, target);
    if (next === 0) {
      this.feedbackRatings.delete(row.id);
    } else {
      this.feedbackRatings.set(row.id, next);
    }
    row.feedbackRating = next;
    this.onUpdate();

    try {
      const body: FeedbackSubmitReq = new FeedbackSubmitReq(
        this.channel,
        this.wireChatId(),
        row.turnID,
        row.id,
        next,
        promptText,
        row.content,
      );
      await this.http.postAs<FeedbackSaveResp>('/api/feedback', body);
      return true;
    } catch (e) {
      // 回滚乐观态
      if (prev === 0) {
        this.feedbackRatings.delete(row.id);
      } else {
        this.feedbackRatings.set(row.id, prev);
      }
      row.feedbackRating = prev;
      this.onUpdate();
      return false;
    }
  }

  /** 按需拉取某轮次单个改动文件的完整上下文与 diff（`GET /api/turn-diff`；若无 after 则回退 `/api/fs/read`）。 */
  async fetchTurnFileContext(turnID: number, filePath: string): Promise<TurnFileContext> {
    if (this.currentChatId.length === 0 || filePath.length === 0) {
      return { available: false };
    }
    let res: TurnFileContext = { available: false };
    try {
      let q: string = `/api/turn-diff?channel=${encodeURIComponent(this.channel)}&chat_id=${encodeURIComponent(this.wireChatId())}&path=${encodeURIComponent(filePath)}`;
      if (turnID > 0) {
        q = `${q}&turn_id=${turnID}`;
      }
      res = await this.http.getAs<TurnFileContext>(q, false);
    } catch {
      res = { available: false };
    }
    // 若 /api/turn-diff 未返回完整文件 after，或被 256KiB 截断（res.truncated === true），
    // 静默回退调用 /api/fs/read（上限 2MB，silent=true 不弹 404 错误窗），确保 Review「加载更多行」可用。
    if (res.binary !== true && (res.after === undefined || res.after.length === 0 || res.truncated === true)) {
      try {
        let candidate: string = filePath;
        if (!candidate.startsWith('/') && this.cwd.length > 0) {
          const base: string = this.cwd.endsWith('/') ? this.cwd.slice(0, this.cwd.length - 1) : this.cwd;
          candidate = `${base}/${candidate}`;
        }
        const fsRes: FsReadResult = await this.readFs(candidate, true);
        if (!fsRes.isBinary && fsRes.content !== undefined && fsRes.content.length > 0) {
          res.after = fsRes.content;
          res.available = true;
          res.truncated = false;
          if (res.source === undefined || res.source.length === 0) {
            res.source = 'fs_read';
          }
        }
      } catch {
        // 文件可能已被删除、移动或不在本地工作区，静默保留已有 diff，绝不弹 404 报错窗
      }
    }
    return res;
  }

  /** 回滚某轮次单个文件的改动（`POST /api/turn-diff/revert`）。 */
  async revertTurnFile(turnID: number, filePath: string): Promise<boolean> {
    if (this.currentChatId.length === 0 || turnID <= 0 || filePath.length === 0) {
      return false;
    }
    try {
      await this.http.post('/api/turn-diff/revert',
        new TurnRevertRequest(this.channel, this.wireChatId(), turnID, filePath));
      return true;
    } catch {
      return false;
    }
  }

  /** 后台拉取当前会话全量 v6 交互状态（打开/切换会话时自动调用）。 */
  async loadV6SessionState(): Promise<void> {
    if (this.currentChatId.length === 0) {
      return;
    }
    await Promise.all([
      this.fetchV6Asks(true),
      this.fetchV6Artifacts(),
      this.fetchV6ReviewComments(),
      this.fetchSessionLineage(),
      this.fetchSessionMode(),
    ]);
  }

  /** 拉取 v6 待决策提问列表（`GET /api/asks` → `{ ok, items, global_pending }`）。 */
  async fetchV6Asks(allSessions: boolean = true): Promise<V6AskCard[]> {
    try {
      const q: string = allSessions
        ? '/api/asks?status=pending'
        : `/api/asks?channel=${encodeURIComponent(this.channel)}&chat_id=${encodeURIComponent(this.wireChatId())}&status=pending`;
      const env: V6AskListEnvelopeWire = await this.http.getAs<V6AskListEnvelopeWire>(q, false);
      this.v6Asks = parseAskListEnvelope(env);
      this.onUpdate();
      return this.v6Asks;
    } catch {
      return this.v6Asks;
    }
  }

  /** 回复 v6 AskCard（`POST /api/asks/{id}/respond`）。 */
  async respondV6Ask(askId: string, action: string, selectedIds: string[], freeText: string): Promise<V6AskRespondResult> {
    const res: V6AskRespondResult = new V6AskRespondResult();
    const wire: V6AskRespondWire = await this.http.postAs<V6AskRespondWire>(
      `/api/asks/${encodeURIComponent(askId)}/respond`,
      new V6AskRespondBody(action, selectedIds, freeText),
    );
    if (wire.ask !== undefined) {
      res.ask = parseAskCard(wire.ask);
      this.v6Asks = upsertAskCard(this.v6Asks, res.ask);
    }
    res.dispatched = wire.dispatched === true;
    res.dispatchError = wire.dispatch_error !== undefined ? wire.dispatch_error : '';
    this.onUpdate();
    return res;
  }

  /** 拉取当前会话的 v6 产物列表（`GET /api/artifacts` → `{ ok, items }`）。 */
  async fetchV6Artifacts(): Promise<V6Artifact[]> {
    if (this.currentChatId.length === 0) {
      return [];
    }
    try {
      const q: string = `/api/artifacts?channel=${encodeURIComponent(this.channel)}&chat_id=${encodeURIComponent(this.wireChatId())}`;
      const env: V6ArtifactListEnvelopeWire = await this.http.getAs<V6ArtifactListEnvelopeWire>(q, false);
      this.v6Artifacts = parseArtifactListEnvelope(env);
      this.v6ArtifactsLoaded = true;
      this.onUpdate();
      return this.v6Artifacts;
    } catch {
      return this.v6Artifacts;
    }
  }

  /** 按 ID 拉取单个 v6 产物完整文本正文（`GET /api/artifacts/{id}/content`）。 */
  async fetchV6ArtifactDetail(artifactId: string): Promise<V6Artifact | null> {
    try {
      const content: string = await this.http.getRaw(
        `/api/artifacts/${encodeURIComponent(artifactId)}/content`,
        false,
      );
      let matched: V6Artifact | null = null;
      for (let i = 0; i < this.v6Artifacts.length; i++) {
        if (this.v6Artifacts[i].id === artifactId) {
          matched = this.v6Artifacts[i];
          break;
        }
      }
      if (matched !== null) {
        matched.content = content;
        this.v6Artifacts = upsertArtifact(this.v6Artifacts, matched);
        this.onUpdate();
        return matched;
      }
      const fresh: V6Artifact = new V6Artifact();
      fresh.id = artifactId;
      fresh.content = content;
      return fresh;
    } catch {
      return null;
    }
  }

  /** 按 ID + 指定版本拉取文本正文（供 ArtifactReaderSheet 展示 Diff v(N-1)→vN）。 */
  async fetchV6ArtifactVersionText(artifactId: string, version: number): Promise<string> {
    try {
      const q: string = version > 0
        ? `/api/artifacts/${encodeURIComponent(artifactId)}/content?version=${version}`
        : `/api/artifacts/${encodeURIComponent(artifactId)}/content`;
      return await this.http.getRaw(q, false);
    } catch {
      return '';
    }
  }

  /** 批准产物并通知 Agent 继续执行（`POST /api/artifacts/{id}/proceed`）。 */
  async proceedV6Artifact(artifactId: string): Promise<void> {
    await this.http.post(`/api/artifacts/${encodeURIComponent(artifactId)}/proceed`, new EmptyBody());
    await this.fetchV6Artifacts();
  }

  /** 拉取当前会话批注列表（`GET /api/review-comments` → `{ ok, items }`）。 */
  async fetchV6ReviewComments(): Promise<V6ReviewComment[]> {
    if (this.currentChatId.length === 0) {
      return [];
    }
    try {
      const q: string = `/api/review-comments?channel=${encodeURIComponent(this.channel)}&chat_id=${encodeURIComponent(this.wireChatId())}`;
      const env: V6ReviewCommentListEnvelopeWire = await this.http.getAs<V6ReviewCommentListEnvelopeWire>(q, false);
      this.v6Comments = parseReviewCommentListEnvelope(env);
      this.onUpdate();
      return this.v6Comments;
    } catch {
      return this.v6Comments;
    }
  }

  /** 新建一条批注草稿（`POST /api/review-comments`）。 */
  async createV6ReviewComment(
    targetType: string,
    targetId: string,
    filePath: string,
    lineStart: number,
    lineEnd: number,
    body: string,
    targetVersion: number = 0,
  ): Promise<void> {
    if (this.currentChatId.length === 0 || body.trim().length === 0) {
      return;
    }
    await this.http.post(
      '/api/review-comments',
      new V6CreateCommentRequest(
        this.channel,
        this.wireChatId(),
        targetType,
        targetId,
        filePath,
        lineStart,
        lineEnd,
        body,
        targetVersion,
      ),
    );
    await this.fetchV6ReviewComments();
    if (targetType === 'artifact') {
      this.fetchV6Artifacts().catch(() => {});
    }
  }

  /** 删除一条批注草稿（`DELETE /api/review-comments/{id}`）。 */
  async deleteV6ReviewComment(commentId: string, targetType: string = 'artifact'): Promise<void> {
    if (commentId.length === 0) {
      return;
    }
    await this.http.del(`/api/review-comments/${encodeURIComponent(commentId)}`);
    await this.fetchV6ReviewComments();
    if (targetType === 'artifact') {
      this.fetchV6Artifacts().catch(() => {});
    }
  }

  /** 批量提交批注给 Agent（`POST /api/review-comments/submit`）。 */
  async submitV6ReviewComments(targetType: string, targetId: string): Promise<void> {
    if (this.currentChatId.length === 0) {
      return;
    }
    await this.http.post(
      '/api/review-comments/submit',
      new V6SubmitCommentsRequest(this.channel, this.wireChatId(), targetType, targetId),
    );
    await this.fetchV6ReviewComments();
    if (targetType === 'artifact') {
      this.fetchV6Artifacts().catch(() => {});
    }
  }

  /** 拉取 Rewind 分支树与旁白会话谱系（`POST /api/chats/lineage`）。 */
  async fetchSessionLineage(): Promise<V6LineageBranch[]> {
    if (this.currentChatId.length === 0) {
      return [];
    }
    try {
      const raw: V6SessionLineageWire = await this.http.postAs<V6SessionLineageWire>(
        '/api/chats/lineage',
        new V6SessionSelectorBody(this.channel, this.wireChatId()),
        HTTP_READ_TIMEOUT_MS,
        false,
      );
      const lin: V6SessionLineage = parseSessionLineage(raw);
      this.v6Branches = lin.branches;
      this.v6SideSessions = lin.sideSessions;
      this.onUpdate();
      return this.v6Branches;
    } catch {
      return this.v6Branches;
    }
  }

  /** 开启一条基于当前上下文指针分叉的旁白提问会话（`/btw`，`POST /api/chats/fork` mode=side）。 */
  async createSideQuestion(label: string): Promise<string> {
    if (this.currentChatId.length === 0) {
      return '';
    }
    const resp: V6SideForkResponseWire = await this.http.postAs<V6SideForkResponseWire>(
      '/api/chats/fork',
      new V6SideForkRequest(this.channel, this.wireChatId(), label.trim()),
    );
    await this.fetchSessionLineage();
    return resp.chat_id !== undefined ? resp.chat_id : '';
  }

  /** 将旁白会话提升为侧栏可见的独立主会话（`POST /api/chats/promote`）。 */
  async promoteSideQuestion(chatId: string, label: string = ''): Promise<void> {
    if (chatId.length === 0) {
      return;
    }
    await this.http.post('/api/chats/promote', new V6PromoteBranchRequest(this.channel, chatId, label));
    await this.fetchSessionLineage();
    await this.loadSessions();
  }

  /** 拉取长期记忆列表（`GET /api/memory?type=<t>&limit=100`）。 */
  async fetchMemories(memType: string = 'all'): Promise<V6MemoryItem[]> {
    try {
      const q: string = `/api/memory?channel=${encodeURIComponent(this.channel)}&chat_id=${encodeURIComponent(this.wireChatId())}&type=${encodeURIComponent(memType)}&limit=100`;
      const env: V6MemoryListEnvelopeWire = await this.http.getAs<V6MemoryListEnvelopeWire>(q);
      this.v6Memories = parseMemoryListEnvelope(env);
      this.onUpdate();
      return this.v6Memories;
    } catch {
      return this.v6Memories;
    }
  }

  /** 编辑一条长期记忆（`POST /api/memory/update`）。 */
  async updateMemory(id: number, content: string, keywords: string, tags: string, importance: number): Promise<void> {
    if (id <= 0 || content.trim().length === 0) {
      return;
    }
    await this.http.post(
      '/api/memory/update',
      new V6MemoryUpdateRequest(this.channel, this.wireChatId(), id, content.trim(), keywords, tags, importance),
    );
    await this.fetchMemories('all');
  }

  /** 删除一条长期记忆（`POST /api/memory/delete`）。 */
  async deleteMemory(id: number): Promise<void> {
    if (id <= 0) {
      return;
    }
    await this.http.post(
      '/api/memory/delete',
      new V6MemoryDeleteRequest(this.channel, this.wireChatId(), id),
    );
    await this.fetchMemories('all');
  }

  /** 切换当前会话到指定 Rewind 分支（`POST /api/chats/switch-branch`）。 */
  async switchRewindBranch(targetTenantId: number): Promise<void> {
    if (this.currentChatId.length === 0 || targetTenantId <= 0) {
      return;
    }
    await this.http.post(
      '/api/chats/switch-branch',
      new V6SwitchBranchRequest(this.channel, this.wireChatId(), targetTenantId),
    );
    await this.fetchSessionLineage();
  }

  /** 读取当前会话执行模式（`GET /api/session/mode`）。 */
  async fetchSessionMode(): Promise<string> {
    if (this.currentChatId.length === 0) {
      return this.sessionMode;
    }
    try {
      const q: string = `/api/session/mode?channel=${encodeURIComponent(this.channel)}&chat_id=${encodeURIComponent(this.wireChatId())}`;
      const text: string = await this.http.getRaw(q, false);
      const raw: Record<string, Object> = JSON.parse(text) as Record<string, Object>;
      const m: Object | undefined = raw['mode'];
      this.sessionMode = normalizeSessionMode(typeof m === 'string' ? m : 'normal');
      this.onUpdate();
      return this.sessionMode;
    } catch {
      return this.sessionMode;
    }
  }

  /** 切换当前会话执行模式（`POST /api/session/mode`：`normal` | `plan` | `autonomous`）。 */
  async setSessionMode(mode: string): Promise<string> {
    const target: string = normalizeSessionMode(mode);
    if (this.currentChatId.length === 0) {
      return this.sessionMode;
    }
    await this.http.postRaw('/api/session/mode', new V6ModeRequest(this.channel, this.wireChatId(), target));
    this.sessionMode = target;
    this.onUpdate();
    return this.sessionMode;
  }

  /** 拉取分页后台任务日志（`GET /api/tasks/log`）。 */
  async fetchBgTaskLogPage(taskId: string, tail: number = 32768, beforeOffset: number = 0): Promise<string> {
    if (taskId.length === 0) {
      return '';
    }
    try {
      let q: string = `/api/tasks/log?channel=${encodeURIComponent(this.channel)}&chat_id=${encodeURIComponent(this.wireChatId())}&task_id=${encodeURIComponent(taskId)}&tail=${tail}`;
      if (beforeOffset > 0) {
        q = `${q}&before_offset=${beforeOffset}`;
      }
      const raw: Record<string, Object> = await this.http.getAs<Record<string, Object>>(q);
      const content: Object | undefined = raw['content'];
      if (typeof content === 'string') {
        return content;
      }
      const out: Object | undefined = raw['output'];
      return typeof out === 'string' ? out : '';
    } catch {
      return '';
    }
  }

  /** 共享的 `get_active_progress` 快照（1s TTL + 按会话缓存；记录成功/失败，避免把网络失败误判为 idle）。 */
  private async activeSnapshotCached(): Promise<ProgressEvent | null> {
    const key: string = this.wireChatId();
    const now: number = Date.now();
    if (this.snapCacheFor === key && now - this.snapCacheAt < 1000) {
      return this.snapCacheVal;
    }
    let snap: ProgressEvent | null = null;
    let ok: boolean = false;
    try {
      snap = await rpc<ProgressEvent | null>(this.http, RPC_GET_ACTIVE_PROGRESS,
        new ActiveProgressReq(this.channel, key), false);
      ok = true;
    } catch (e) {
      snap = null;   // 旧服务端/弱网：当作"无快照"（判据会保守 NONE，且 snapCacheOk=false 绝不强制 idle）
      ok = false;
    }
    this.snapCacheFor = key;
    this.snapCacheAt = now;
    this.snapCacheVal = snap;
    this.snapCacheOk = ok;
    return snap;
  }

  /** 当前本地最大回合号（判据"本地领先"用；纯结构）。 */
  private localMaxTurn(): number {
    let mx: number = 0;
    this.state.turns.forEach((_t, id: TurnID) => {
      if ((id as number) > mx) {
        mx = id as number;
      }
    });
    return mx;
  }

  /**
   * 当前本地连续性基线（在飞回合 + 该轮最后落地的迭代号）。
   *
   * ⛔ **以模型影子为准**（2026-10-22 真机：「重连后卡死在老 turn 不 resync」的半个根因）：
   *   **行源是模型**（`applyModel`）；legacy `state.activeTurn` 可能已经 idle（`session/idle`
   *   早到、或 legacy 分支没接住），而模型 `shadow.live` 仍指着旧轮。旧实现只读 legacy
   *   ⇒ 基线 turnID=0 ⇒ 判据落 `!live.active && mark.turnID===0` ⇒ **NONE（不重载）**
   *   ⇒ 旧 live 永远不落定。取"两者中更新/仍在飞的那一个"即可自愈。
   */
  private currentMark(): ResumeMark {
    const m: ResumeMark = new ResumeMark();
    // ① 模型影子（行源）
    const sh: ModelState = this.shadow;
    if (sh.live !== null) {
      m.turnID = sh.live.turn as number;
      m.iter = sh.live.iteration as number;
    }
    // ② legacy 状态机（更旧的权威；模型没有 live 时才用它）
    const t: number | null = this.state.activeTurn;
    if (t !== null && (m.turnID === 0 || (t as number) > m.turnID)) {
      m.turnID = t as number;
      const rec = this.state.turns.get(turnID(t));
      m.iter = rec !== undefined && rec.phase.kind === 'live' ? rec.phase.data.iter : m.iter;
    }
    m.atMs = Date.now();
    return m;
  }

  /**
   * **转后台**：记录「当前 iter + turn id」（用户 2026-10-22 定向）。
   *
   * ⛔ 为什么必须**此刻**记：进程被冻结期间本地状态可能被丢帧污染，
   *   回前台时再"读当前本地状态"当基线就是拿被污染的值去比 ⇒ 分不清"我落后"与"服务端没进展"。
   */
  markBackground(): void {
    if (this.disposed) {
      return;
    }
    this.bgMark = this.currentMark();
    log('resume', `转后台基线 chat=${this.currentChatId} turn=${this.bgMark.turnID} iter=${this.bgMark.iter}`);
  }

  /**
   * **连续性恢复**（后台→前台 / SSE 重连**共用**；判据唯一 = `core/resume.resumeVerdict`）。
   *
   *  · NONE  ⇒ 不动历史（只做一次轻量会话树对账：重连/回前台都可能错过 `idle`）；
   *  · GAP   ⇒ **只补洞**（用快照的 `iteration_history` 走既有事件管道；⛔ 不重历史）；
   *  · RELOAD⇒ 走唯一权威重载出口 `resyncAfterResume`（换轮 / 服务端要求 / 后台期间跑完）。
   *
   * ⛔ 这里**不自己合并历史**：补洞只喂 `iteration` 帧（`adapt → step`），投影仍由状态机/模型算。
   */
  async resumeContinuity(reason: string = 'resume'): Promise<void> {
    if (this.disposed || this.currentChatId.length === 0 || this.demoMode) {
      return;
    }
    // ⛔ `silence` 由 **600ms 页级脉冲**驱动（锁屏恢复时唯一不依赖生命周期回调的入口）⇒
    //   必须自带节流，否则每跳一枪（虽然快照有 1s 缓存，但 RELOAD 会反复触发重历史）。
    const rcNow: number = Date.now();
    if (reason === 'silence' && rcNow - this.lastSilenceResumeAt < 5000) {
      return;
    }
    if (reason === 'silence') {
      this.lastSilenceResumeAt = rcNow;
    }
    const gen: number = this.chatGen;
    const forChat: string = this.currentChatId;
    const mark: ResumeMark = this.bgMark !== null ? this.bgMark : this.currentMark();
    const snap: ProgressEvent | null = await this.activeSnapshotCached();
    if (gen !== this.chatGen || forChat !== this.currentChatId) {
      return;
    }
    const hasActive: boolean = snap !== null && snap !== undefined && probePhaseActive(snap.phase);
    const live: ResumeLive = {
      turnID: snap !== null && snap !== undefined && snap.turn_id !== undefined ? snap.turn_id : 0,
      iter: snap !== null && snap !== undefined && snap.iteration !== undefined ? snap.iteration : 0,
      active: hasActive,
      resyncRequired: snap !== null && snap !== undefined && snap.resync_required === true,
    };
    const v: ResumeVerdict = resumeVerdict(mark, live, this.localMaxTurn());
    log('resume', `连续性 chat=${this.currentChatId} reason=${reason} action=${v.action} why=${v.reason}`
      + ` mark=${mark.turnID}/${mark.iter} live=${live.turnID}/${live.iter} active=${hasActive ? 1 : 0}`);
    if (v.action === RESUME_RELOAD) {
      this.bgMark = null;
      this.resyncAfterResume(`resume-${reason}-${v.reason}`, true);
      return;
    }
    if (v.action === RESUME_GAP && snap !== null && snap !== undefined) {
      const filled: number = this.fillIterationGap(snap, v);
      if (filled === 0) {
        // 服务端说"落后了 N 个迭代"却没给增量（超窗口截断）⇒ 只有权威历史能补
        log('resume', `补洞无增量 ⇒ 升级为权威重载 chat=${this.currentChatId} from=${v.fromIter} to=${v.toIter}`);
        this.resyncAfterResume(`resume-${reason}-gap-empty`, true);
        return;
      }
    }
    const resumeSilent: boolean = Date.now() - this.lastLiveEventAtMs >= 3000;
    if (this.snapCacheOk && !hasActive && !this.sendIntentActive() && resumeSilent
      && (this.state.sessionRunning || this.hasLiveTurn())) {
      log('resume', `连续性校准：服务端已无在飞 ⇒ 收口残留 busy chat=${this.currentChatId}`);
      this.applyLocalIdle(this.currentChatId, true);
    }
    // 会话树仍然对账（running / 子代理 / 列表）——轻量，且与历史无关
    this.loadSessions().catch(() => {
      // 对账失败不影响连续性本身
    });
  }

  /**
   * 用快照的 `iteration_history` 补洞（`[fromIter .. toIter]`），并把**尾部**（当前迭代的
   * 流式正文/工具）作为一次 tick 落地。
   *
   * @returns 实际补进去的迭代条数（0 ⇒ 服务端没给增量，调用方升级为权威重载）
   */
  private fillIterationGap(snap: ProgressEvent, v: ResumeVerdict): number {
    const turnIDRaw: number = snap.turn_id !== undefined ? snap.turn_id : 0;
    if (turnIDRaw <= 0) {
      return 0;
    }
    const hist: readonly HistoryIteration[] = snap.iteration_history !== undefined ? snap.iteration_history : [];
    const seq: number = snap.seq !== undefined ? snap.seq : 0;
    // ⛔ 事件构造在 `core/resume_fill.ts`（纯 TS）：`DomainEvent` 是**联合接口**，
    //   在 `.ets` 里写字面量会踩 `arkts-no-untyped-obj-literals`（门禁 ④ 实测）。
    const events: DomainEvent[] = gapIterationEvents(turnIDRaw, v.fromIter, v.toIter, hist, seq);
    for (let i = 0; i < events.length; i++) {
      this.pushEvent(events[i]);
    }
    const filled: number = events.length;
    // 尾部：当前迭代的累积正文 + 在飞工具（`content` ⇒ tick 全文替换语义）
    this.pushEvent(gapTailEvent(turnIDRaw, v.toIter,
      snap.content !== undefined ? snap.content : '',
      snap.reasoning !== undefined ? snap.reasoning : '',
      snap.tools !== undefined ? snap.tools : [], seq));
    log('resume', `补洞完成 chat=${this.currentChatId} turn=${turnIDRaw} iters=${filled} tail=${v.toIter}`);
    return filled;
  }

  /**
   * **轻量 liveness 探针**（用户 2026-10-21 定向：切回前台必须立刻查一次是否 stall）。
   *
   * 打一枪 `get_active_progress`（服务端最近一次 `ProgressEvent` 快照；O(1) 级，不读 DB），
   * 用 `core/liveprobe.liveProbeVerdict` 判定本地视图是否已落后/幽灵 busy；
   * 判 stall ⇒ 立刻 `resyncAfterResume(force=true)`（**绕过节流**：stall 是硬故障）。
   *
   * ⛔ 三条纪律：
   *   · **不**把快照直接写进状态机（快照是"事实来源之一"，写入要经过 normalize/reduce 的
   *     同一套语义）——本探针只做**判定与触发**，真投影一律交给权威重载；
   *   · 失败静默（弱网/旧服务端没有该 RPC）⇒ 不影响任何主链路；
   *   · `phase === 'done'` = 服务端明确"回合已结束"（`GetActiveProgress` 的空快照语义）
   *     ⇒ 折成"无在飞"，否则每次切回来都会误判。
   */
  async probeActiveStall(reason: string = 'probe'): Promise<void> {
    if (this.currentChatId.length === 0 || this.demoMode) {
      return;
    }
    const gen: number = this.chatGen;
    const forChat: string = this.currentChatId;
    // ⛔ 与 `resumeContinuity` **共用**同一发快照（1s TTL）：回前台/重连时探针与连续性
    //   判定是同一时刻的同一事实，打两枪既慢又会互相错位（第二枪可能已经前进一轮）。
    let snap: ProgressEvent | null = null;
    try {
      snap = await this.activeSnapshotCached();
    } catch (e) {
      return;   // 旧服务端/弱网：静默（不是 stall 的证据）
    }
    if (gen !== this.chatGen || forChat !== this.currentChatId) {
      return;
    }
    if (!this.snapCacheOk) {
      return;
    }
    // ⛔ 审计发现：`resync_required` 是服务端**唯一**的"你必须重载"信号
    //   （增量 gap 超上限时返回空 iteration_history + 本标记，见 `agent/active_progress_json.go`）。
    //   客户端此前**完全没读**该字段 ⇒ 那段历史永远缺失。这里优先处理。
    if (snap !== null && snap !== undefined && snap.resync_required === true) {
      log('resync', `服务端要求重载（resync_required）chat=${this.currentChatId} reason=${reason}`);
      this.resyncAfterResume(`server-required-${reason}`, true);
      return;
    }
    const hasActive: boolean = snap !== null && snap !== undefined && probePhaseActive(snap.phase);
    const serverTurn: number = snap !== null && snap.turn_id !== undefined ? snap.turn_id : 0;
    const serverIter: number = snap !== null && snap.iteration !== undefined ? snap.iteration : 0;
    // 本地 live turn/迭代
    let localTurn: number = 0;
    let localIter: number = 0;
    if (this.state.activeTurn !== null) {
      localTurn = this.state.activeTurn;
      const t = this.state.turns.get(this.state.activeTurn);
      if (t !== undefined && t.phase.kind === 'live') {
        localIter = t.phase.data.iter;
      }
    }
    // ⛔ 权威 idle 判据（`get_active_progress` 成功返回且无在飞态 + 真实活动流已静默 ≥3s）：
    //   服务端在任意工具执行期间 `lastProgressSnapshot` 恒在内存且 `phase="tool_exec"`，
    //   只有 `Run()` 完全结束后才返回 `null` 或 `phase="done"`。
    //   此前按 `activeTools.length === 0` 降级为非权威导致 `reqerr`/异常残留工具时永久被 `hasLiveTurn()` 拒死；
    //   且旧代码用 `lastEventAtMs` 会被 `history_replaced` 不断重置。现统一以 `lastLiveEventAtMs` + 权威收尾，
    //   若本地仍挂着未提交的 `activeTurn`/`shadow.live`，同时拉一次权威历史对齐 DB 终态。
    const silentNow: boolean = Date.now() - this.lastLiveEventAtMs >= 3000;
    if (!hasActive && this.busy && silentNow) {
      const hadStaleLive: boolean = this.state.activeTurn !== null || this.shadow.live !== null;
      log('state', `探针：服务端明确 idle（${reason}）⇒ 权威收尾 busy（活动流静默已满 3s, staleLive=${hadStaleLive ? 1 : 0}）`);
      this.applyLocalIdle(this.currentChatId, true, serverTurn);
      if (hadStaleLive) {
        this.resyncAfterResume(`probe-${reason}`, true);
      }
      return;
    }
    const verdict: string = liveProbeVerdict(this.busy, localTurn, localIter,
      hasActive, serverTurn, serverIter);
    if (verdict === PROBE_STALL) {
      log('probe', `stall chat=${this.currentChatId} local(busy=${this.busy ? 1 : 0},turn=${localTurn},iter=${localIter})`
        + ` server(active=${hasActive ? 1 : 0},turn=${serverTurn},iter=${serverIter}) reason=${reason}`);
      this.resyncAfterResume(`probe-${reason}`, true);
    }
  }

  /**
   * 拉取**权威 goal**（RPC `get_goal` → `Goal | null`）。
   *
   * ⛔ 用户 2026-10-21：「切到别的应用再回来，todo/目标常常和真实状态不同步 ⇒ **每次
   *   resync 都要同步一下会话的 todo 啊，包括 goal 的状态**」。
   *   背景：goal 此前**只**从结构化 progress 事件流入 ⇒ 后台期间错过的事件（或服务端在同
   *   一回合内被别的客户端改过目标）永远不会补 ⇒ banner 停在旧值/空白，直到下一个带
   *   `goal` 的事件（可能整个回合都没有）。
   *   语义三态（与 `core/reduce.applySessionFields` 同源）：
   *     · 返回对象 ⇒ 覆盖；
   *     · 返回 `null` ⇒ **显式清除**（服务端无目标）；
   *     · 请求失败 ⇒ `undefined`（**不动**本地值：网络问题不能当"目标被删"）。
   *   与 `loadStatus` 同一档：非关键路径，失败静默（不影响历史/发送）。
   */
  async loadGoal(): Promise<void> {
    if (this.currentChatId.length === 0) {
      return;
    }
    const gen: number = this.chatGen;
    const forChat: string = this.currentChatId;
    // ⛔ 审计确证（确证-5）：`get_goal` 的返回值是**请求发起时刻的旧快照**，本函数有三个发起
    //   点（打开会话 / resync / idle）⇒ 在飞期间用户点 ✕ 清空或保存编辑，回包会把旧目标
    //   **覆盖回来**（用户亲报"删掉的目标又出来"）。⇒ 记录发起时引用，变了就丢弃。
    const seenGoal = this.state.goal;
    try {
      // ⛔ 审计确证（2026-10-21，子代理发现）：服务端 `get_goal` 返回的是**协议形状**
      //   `{objective, status}`（`protocol.GoalInfo`），而这里此前按 `types.GoalInfo{text}`
      //   读 ⇒ `g.text` 恒 `undefined` ⇒ 每次打开会话 / idle / 回前台都把 goal 写成**空串**
      //   ⇒ 横幅消失（用户亲报「IDLE 状态下不显示 goal」的直接原因）。
      //   ⇒ 按协议形状（`chattypes.GoalInfo`）解析。
      const g: ChatGoalInfo | null = await rpc<ChatGoalInfo | null>(
        this.http, RPC_GET_GOAL, new GoalReq(this.channel, this.wireChatId()), false);
      if (gen !== this.chatGen || forChat !== this.currentChatId) {
        return;
      }
      // ⛔ 用户 2026-10-21 P0（「IDLE 状态下就不显示 goal 了」「已完成的 goal 只要返回了
      //   就要显示，不能消失」）：`get_goal` 返回 `null` **不是**"用户清除了目标"——
      //   它只代表"这次没查到"（无目标 / 服务端该 RPC 对已完成目标返回 nil / 竞态）。
      //   ⇒ 本函数**只做补写，绝不删除**：`null` 一律忽略；
      //   真正的"显式清除"唯一来源是结构化帧里的 `{objective:"", status:"cleared"}`
      //   （`core/normalize.ets:optGoal` → `applySessionFields(..., null)`）+ 用户手点清空
      //   （`clearGoalLocal`）。这样横幅不可能因为一次轮询而消失。
      if (g === null || g === undefined) {
        return;
      }
      // 期间本地已改（清空/编辑/被事件覆盖）⇒ 旧回包作废（本地更新优先）。
      if (this.state.goal !== seenGoal) {
        return;
      }
      // ⛔ 结构性（state-gate-6-5 C2）：服务端把"已清除"表达成**墓碑**
      //   `{objective:"", status:"cleared"}`（`GoalManager.Tombstone()`；`GetGoal` 也回填它）。
      //   三态：`cleared` ⇒ **清除**；空 objective 且非 cleared ⇒ 不动；有 objective ⇒ 覆盖。
      //   缺这条，别的客户端清了目标，本端重连/回前台后横幅**永远**不会消失。
      if (g.status === 'cleared') {
        if (this.state.goal === null || this.state.goal === undefined) {
          return;   // 已经是清除态 ⇒ 零通知（不产生"频繁状态变化"）
        }
        this.state = applySessionFields(this.state, undefined, null);
        this.onUpdate();
        return;
      }
      // 空 objective（服务端没给有效目标）⇒ **不动**（不能写成空串清掉横幅）。
      if (g.objective === undefined || g.objective.length === 0) {
        return;
      }
      const cur = this.state.goal;
      if (cur !== null && cur !== undefined && cur.objective === g.objective
        && cur.status === g.status) {
        return;   // 同值 ⇒ 零通知（不产生"频繁状态变化"）
      }
      this.state = applySessionFields(this.state, undefined, {
        objective: g.objective,
        status: g.status !== undefined && g.status.length > 0 ? g.status : 'active',
      });
      this.onUpdate();
    } catch (e) {
      // 非关键路径：保留本地值（⛔ 失败绝不当作"目标已删除"）
    }
  }

  /**
   * 上传一个附件，返回服务端给的 `upload_key`（发消息时放进 `upload_keys`）。
   *
   * 服务端契约（`channel/web/web_file.go` 的 writeJSON）：`{upload_key, name, size}` ——
   * 与 Web 前端读的字段一致（`res.upload_key`）。字段名写错会得到 undefined ⇒ 附件静默丢失。
   */
  async uploadAttachment(name: string, data: ArrayBuffer, mime: string): Promise<string> {
    const raw: string = await this.http.uploadBytes('/api/files/upload', name, data, mime);
    const res: UploadResult = JSON.parse(raw) as UploadResult;
    const key: string | undefined = res.upload_key;
    if (key === undefined || key.length === 0) {
      throw new Error('上传成功但响应里没有 upload_key（服务端契约变化？）');
    }
    return key;
  }

  /** `cancel` 请求在飞（web `useChatMessages.ts:101` `cancelling`）⇒ 停止按钮**转圈**。 */
  cancelling: boolean = false;

  /**
   * 取消当前回合 —— **逐字移植 web**（`useChatMessages.ts:870-884` + `AgentPanel.tsx:191-197`）：
   *   ① 置 `cancelling=true`（按钮转圈；web `MessageInput.tsx:938` `(cancelling && !canSend && busy)`）；
   *   ② 发取消请求；
   *   ③ **成功后立即乐观进 idle** —— web 原文：*"Optimistically mark the session as idle so the
   *      UI exits busy immediately — don't wait for the SSE session(idle) event"*
   *      （用户要求同款手感：*"点了 cancel，应该 spin 一下，请求成功立刻进入 idle"*）；
   *   ④ 无论成败都复位 `cancelling`（失败 ⇒ **保持 busy**，界面不假装已停）。
   *
   * 乐观 idle **复用状态机已有的两类事件**（⛔ 不新造状态机语义、不绕过 `reduce`）：
   *   · `session_running(false)`：清权威闸门 + 把仍 live 的 turn 定格（`reduce.ts:512-530`）；
   *   · `session(busy=false)`：清 coarse busy（`reduce.ts:1220-1229`）。
   *   ⛔ 顺序不可反：`session` 的 idle 分支在 `sessionRunning` 仍为 true 时是 **no-op**（`:1226`）。
   */
  private cancelInFlight: Promise<void> | null = null;
  /** `scheduleIdleRetry` 的补判次数（有界，防止"被守卫挡下 ⇒ 再排一次"的永久循环）。 */
  private idleRetryAttempts: number = 0;
  /** 在飞取消请求**属于哪个会话/代数**（⛔ 否则跨会话早退会把 B 的取消静默吞掉）。 */
  private cancelInFlightChat: string = '';
  private cancelInFlightGen: number = 0;

  cancel(): Promise<void> {
    // ⛔ 重复点击必须**复用同一个在飞 Promise**，不能静默 return：
    //   UI 的 `cancelSpinHold` 会把"立即 resolve"当成取消成功、停止转圈，
    //   但请求其实没发/没完成（用户亲报：按钮不转圈、点很多次都没用）。
    // ⛔ 审计确证（state-gate-7-8 C2）：`cancelInFlight` 是跨会话单例 —— 在 A 点停止、请求未返回
    //   时切到 B 再点停止，旧实现**无条件返回 A 的 Promise** ⇒ B 的取消请求根本没发（B 的回合
    //   继续跑，用户只能再点一次）。⇒ 早退必须带**会话/代数身份**守卫。
    const inFlight: Promise<void> | null = this.cancelInFlight;
    if (inFlight !== null && this.cancelInFlightChat === this.currentChatId
      && this.cancelInFlightGen === this.chatGen) {
      return inFlight;
    }
    const p: Promise<void> = this.performCancel();
    this.cancelInFlight = p;
    this.cancelInFlightChat = this.currentChatId;
    this.cancelInFlightGen = this.chatGen;
    return p;
  }

  private async performCancel(): Promise<void> {
    const chatAt: string = this.currentChatId;
    const genAt: number = this.chatGen;
    // ⛔ 审计确证（state-gate-7-2 A2）：取消意图是**针对某一轮**的。此前乐观 idle 不带任何
    //   身份 ⇒ 取消 A 轮期间服务端若已收尾并 dequeue 下一条（`turn_started` 已到），这条
    //   idle 会把**没被取消的新一轮**标成 idle（"思考中"被瞬间掐掉、composer 从停止翻回发送）。
    //   ⇒ 记下发起取消时的那一轮，回包后只在"它仍是当前轮"时才推乐观 idle。
    const cancelTurn: TurnID | null = this.state.activeTurn;
    // ⛔ 记下"取消的是哪一轮"（turn-less cancel ack 的归属，见 `cancelTargetTurn` 注释）
    this.cancelTargetTurn = cancelTurn !== null ? cancelTurn as number : 0;
    this.cancelling = true;
    this.onUpdate();
    try {
      // ⛔ **短超时**（8s，非默认 120s）：取消请求挂死时 `cancelling` 会锁住两层
      //   spinner 闸门（本字段 + 页面 `cancelSpinHold`）⇒ 用户看到"永久转圈"，
      //   且重复点击被静默 return（用户症状）。有界超时 ⇒ finally 必然复位。
      await this.http.post('/api/cancel', new SessionReq(this.channel, this.wireChatId()),
        HTTP_CANCEL_READ_TIMEOUT_MS);
      // 取消成功 = 权威 idle 证据（与 applyLocalIdle 同一字段）：15s 意图窗内
      // session-tree 对账不得因"发送时的 fresh busy 意图"把 busy 翻回来。
      // ⛔ 但若期间已切到别的会话/代数，旧回包绝不能把新会话标 idle。
      if (genAt !== this.chatGen || chatAt !== this.currentChatId) {
        return;
      }
      // 只有**新一轮**占住 activeTurn 时才跳过（那次取消与它无关）。activeTurn 变 null
      // （本轮已自行收尾）不该阻止推乐观 idle —— 那是幂等的，且 `cancel()` 的手感要求
      // "请求成功即进 idle"。
      const curTurn: TurnID | null = this.state.activeTurn;
      if (curTurn !== null && cancelTurn !== null && curTurn !== cancelTurn) {
        return;
      }
      this.intentIdleAt = Date.now();
      this.pushEvents([
        { type: 'session_running', running: false },
        { type: 'session', busy: false, turnID: cancelTurn !== null ? cancelTurn : undefined },
      ]);
    } finally {
      // ⛔ 2026-10-21（state-gate-11-7 确证）：`finally` 必须带身份 —— 旧实现无条件
      //   `cancelling=false; cancelInFlight=null`，而 `beginSwitch` 已把三元组清空并交给
      //   新会话 ⇒ A 的迟到 finally 会清掉 **B** 的取消态：B 的停止按钮 spinner 提前熄灭
      //   （请求仍在飞），且 `cancelInFlightHere()` 变 false ⇒ B 迟到的 ack 又把
      //   `session_running(true)` 推上去（busy 回弹）。⇒ 只在"仍是同一会话同一代"时收尾。
      if (genAt === this.chatGen && chatAt === this.currentChatId) {
        this.cancelling = false;
        this.cancelInFlight = null;
      }
      this.onUpdate();
    }
  }

  // ── AskUser ────────────────────────────────────────────────────────────────

  /**
   * 从 progress 载荷里提取 pending 问题（**自身防御**）。
   *
   * ⚠️ 入参必须收 `| null`：`POST /api/history` 对**没有在飞进度**的会话返回
   *    `"active_progress": null`（JSON **null**，不是缺字段）。类型标注 `| undefined`
   *    骗不过运行时 —— 这是 2026-10-11 真机 P0 的根因（点「＋ 新建」100% 失败，
   *    Toast `Cannot read property questions of null`；链路：`createSession → openSession
   *    → loadHistoryInner → 这里`）。
   *
   * 为什么把安全性长在**本函数里**、而不是靠调用方判空：调用方判空正是它能再犯的原因
   * （同类先例见 `:399` 的 `toLocalSettings(null)` 注释：服务端 nil map → JSON null）。
   */
  private pickAskUserFromProgress(p: ProgressEvent | null | undefined): void {
    if (p === undefined || p === null) {
      return; // 三态守卫：JSON null 与"缺字段"一视同仁（顺便让下面的 `p.xxx` 通过类型收窄）
    }
    const qs: AskQuestion[] = arrOrEmpty(p.questions);
    if (qs.length === 0) {
      return;
    }
    // ⛔ 闪回防线（用户 2026-10-16 亲报「取消/提交后消失了一瞬间又出现」）：收尾期服务端会重发
    //    **同一个** pending 问题（`request_id` 相同）⇒ 一律不弹；新问题的 id 必然不同 ⇒ 照常弹。
    const rid: string | undefined = p.request_id;
    if (rid !== undefined && rid !== null && rid.length > 0 && rid === this.answeredAskId) {
      return;
    }
    const prompt: AskUserPrompt = { request_id: p.request_id, questions: qs };
    this.askUser = prompt;
  }

  /** 回答（answers: questionId → 文本）。cancelled=true 表示"取消/跳过"。 */
  async respondAsk(answers: Record<string, string>, cancelled: boolean): Promise<void> {
    const prompt: AskUserPrompt | null = this.askUser;
    if (prompt === null) {
      return;
    }
    let firstQ: string = '';
    const qs: AskQuestion[] = arrOrEmpty(prompt.questions);
    // ⚠️ 外来 JSON（ask_user 载荷）：`id` 可能 null（Go nil → null）⇒ 显式三态，别把 null 当问题 id 发回去
    const firstId: string | null | undefined = qs.length > 0 ? qs[0].id : undefined;
    if (firstId !== undefined && firstId !== null && firstId.length > 0) {
      firstQ = firstId;
    }
    const single: string = answers[firstQ] !== undefined ? answers[firstQ] : '';
    // ⛔ **点击即清**（用户 2026-10-16 亲报「提交/cancel 后必须立刻消失」）：
    //   旧实现清在 `await POST` 之后 ⇒ 往返期间面板仍在，且期间任何在途 progress 载荷都会把它
    //   **写回** ⇒ 肉眼看到"消失了一瞬间又出现"。⇒ 先清 + 记 id 抑制回填，再发请求；
    //   失败才把问题**还回来**（可重试，并撤销抑制）—— ⛔ 不假装成功。
    const rid: string = prompt.request_id !== undefined && prompt.request_id !== null ? prompt.request_id : '';
    // ⛔ 审计确证（fe-store-audit）：失败回填必须带**会话/代数身份** —— 否则回答失败/超时期间
    //   切到别的会话，旧会话的问题面板会弹在**新会话**上，一作答就把答案发到新会话（串台）。
    const raGen: number = this.chatGen;
    const raChat: string = this.currentChatId;
    this.answeredAskId = rid;
    this.askUser = null;
    this.onUpdate();
    try {
      await this.http.post('/api/ask_user/respond', new AskRespondReq(
        this.channel, this.wireChatId(), firstQ, single, answers, cancelled));
    } catch (e) {
      if (raGen === this.chatGen && raChat === this.currentChatId) {
        this.answeredAskId = '';
        this.askUser = prompt;
        this.onUpdate();
      }
      // ⛔ ArkTS 禁 `throw <任意类型>`（arkts-limited-throw）⇒ 包成 `Error` 再抛（调用方只读 message）。
      const msg: string = e instanceof Error ? e.message : String(e);
      throw new Error(msg); // 调用方（页面）负责可读提示 —— 与既有 catch 路径一致
    }
  }

  // ── 待发队列 ───────────────────────────────────────────────────────────────

  async loadQueue(): Promise<void> {
    const gen: number = this.chatGen;
    const forChat: string = this.currentChatId;
    try {
      const data: QueueListData = await this.http.postAs<QueueListData>(
        '/api/queue/list', new SessionReq(this.channel, this.wireChatId()));
      if (gen !== this.chatGen || forChat !== this.currentChatId) {
        return;
      }
      const items: QueueItem[] = arrOrEmpty(data.items);
      const list: QueueItem[] = items.length > 0 ? items : arrOrEmpty(data.queue);
      this.queue = list;
      this.onUpdate();
    } catch (e) {
      // 队列不可用时静默（不影响主链路）
    }
  }

  async cancelQueued(msgId: string): Promise<void> {
    await this.http.post('/api/queue/cancel', new QueueCancelReq(this.channel, this.wireChatId(), msgId));
    await this.loadQueue();
  }

  /** 上/下移一格：把当前顺序投影回服务端（msg_ids 即权威顺序）。 */
  async moveQueued(msgId: string, dir: number): Promise<void> {
    const ids: string[] = [];
    for (let i = 0; i < this.queue.length; i++) {
      // ⚠️ 外来 JSON（`/api/queue/list` 的 items/queue 元素）：两个 id 字段都可能 null ⇒ 三态
      const mid: string | null | undefined = this.queue[i].msg_id;
      const qid: string | null | undefined = this.queue[i].id;
      const id: string = mid !== undefined && mid !== null ? mid
        : (qid !== undefined && qid !== null ? qid : '');
      if (id.length > 0) {
        ids.push(id);
      }
    }
    const at: number = ids.indexOf(msgId);
    if (at < 0) {
      return;
    }
    const to: number = at + dir;
    if (to < 0 || to >= ids.length) {
      return;
    }
    const tmp: string = ids[at];
    ids[at] = ids[to];
    ids[to] = tmp;
    await this.http.post('/api/queue/reorder', new QueueReorderReq(this.channel, this.wireChatId(), ids));
    await this.loadQueue();
  }

  /**
   * 清空待发队列 —— **无独立端点**（web 同款）：**逐个** `POST /api/queue/cancel`。
   *
   * ⚠️ 先快照 id 再逐个取消：`cancelQueued` 内的 `loadQueue` 会**改写** `this.queue`，
   *    边遍历边取消会漏项。
   */
  async clearQueue(): Promise<void> {
    // ⛔ 2026-10-21（state-gate-12-7 S7）：逐项 await 必须带身份 —— 旧实现循环内不校验，
    //   而 `cancelQueued` 用**当前** `wireChatId()` 发请求 ⇒ 中途切到 B 时后续请求会带
    //   A 的 `msg_id` 打到 **B 的队列**（服务端不可逆）。
    const gen: number = this.chatGen;
    const forChat: string = this.currentChatId;
    const ids: string[] = this.queuedMsgIds();
    for (let i = 0; i < ids.length; i++) {
      if (!this.stillSame(gen, forChat)) {
        break;
      }
      await this.cancelQueued(ids[i]);
    }
  }

  /** 当前队列里可寻址的 msg_id（顺序 = 队列顺序）。 */
  private queuedMsgIds(): string[] {
    const ids: string[] = [];
    for (let i = 0; i < this.queue.length; i++) {
      const id: string = queueItemId(this.queue[i]);
      if (id.length > 0) {
        ids.push(id);
      }
    }
    return ids;
  }

  /**
   * **立刻插话（interject）** —— 把队列里某条待发消息**立刻注入正在跑的 turn**。
   *
   * web `useChatMessages.ts:899-920 interjectQueued` 的原生移植（**无独立端点**）：
   *   ① `POST /api/queue/cancel {…, msg_id}` 先从队列移除；
   *   ② 以 `interrupt=true` 重发内容（`send(content, …, true)`）—— 服务端把它注入当前 turn 的
   *      下一个工具边界；会话空闲时自动退化为普通发送（返回值如实反映）。
   *
   * ⛔ 两个真坑（web CR 记档）：
   *   · **必须传完整 `content`**，绝不能用服务端截断的 `preview`（>80 runes 会丢内容，
   *     而队列原件已被取消 ⇒ 不可恢复）；
   *   · cancel 返回 `{cancelled:false, already_processing:true}` **不是错误**（消息已被
   *     dequeue 正在处理，用户"移出队列"的意图已满足）—— `http.post` 只在非 2xx 抛，
   *     故此处**不得**把 `cancelled:false` 当失败、必须继续 send。
   *
   * @returns send 是否真的插话成功（`interrupted===true`）
   */
  async interjectQueued(msgId: string, content: string): Promise<boolean> {
    // ⛔ 审计确证（state-gate-7-7）：`cancelQueued` 有网络往返；期间若切了会话，后面的 `send()`
    //   会把正文发进**新会话**，而原会话的队列项已被取消 ⇒ **那条消息永久丢失**。
    //   ⇒ 入口快照身份，回包后不符则不发送（返回 false，页面提示"会话已切换"）。
    const iqGen: number = this.chatGen;
    const iqChat: string = this.currentChatId;
    // ① 先从队列移除（already_processing=true 不是错误 —— 见上）
    await this.cancelQueued(msgId);
    if (iqGen !== this.chatGen || iqChat !== this.currentChatId) {
      return false;
    }
    // ② 以 interrupt=true 重发**完整**内容
    return await this.send(content, undefined, undefined, undefined, true);
  }

  // ── 消息编辑并重发（rewind） ────────────────────────────────────────────────

  /**
   * **消息编辑并重发（rewind）** —— web `AgentPanel.tsx:929 rewindTo` 的原生移植。
   *
   * ⛔ 铁律顺序（web `AgentPanel.tsx:959-970` 注释钉死，**一步都不能省**）：
   *   ① **REST rewind**：`POST /api/history/rewind {channel, chat_id, history_id}`
   *      （服务端删掉该 history_id 起的消息）；
   *   ② **reset 状态机**：`initialChatState` 整体重建 —— 漏了这一步，被删 assistant 的
   *      live 残渣会在下一个 `turn_started` 时提交，把**已被回退掉的回复回放**在新回合下方；
   *   ③ **reload**（= `loadHistory`）：**必须在 send 之前** —— 否则 send 的乐观 user 行会被
   *      紧随其后的新历史抹掉（web 注释：messageMutationGen 竞态）；
   *   ④ **send(editedContent)**：把编辑后的内容作为新消息发出。
   *
   * @param historyId    目标 user 行的 DB id（`resolveRewindDBID` 解出；<=0 直接拒绝 —— 服务端亦 400）
   * @param editedContent 编辑后的完整内容（非空）
   * @returns 是否执行了回退
   */
  async rewindTo(historyId: number, editedContent: string): Promise<boolean> {
    if (historyId <= 0 || editedContent.length === 0) {
      return false;
    }
    // ⛔ 审计确证（state-check-4/6/8）：本函数四步全是"当前会话"语义，而中间有 3 次 await ⇒
    //   期间切会话会**清掉新会话的历史并把编辑内容发进错会话**（数据写错，不只是显示问题）。
    //   ⇒ 入口捕获身份，每次 await 后校验，不符立即放弃。
    const rwGen: number = this.chatGen;
    const rwChat: string = this.currentChatId;
    // ① rewind（先删服务端消息）
    await this.http.post('/api/history/rewind',
      new RewindReq(this.channel, this.wireChatId(), historyId));
    if (rwGen !== this.chatGen || rwChat !== this.currentChatId || this.disposed) {
      return false;
    }
    // ② 必须先 reset 状态机（⛔ 我上一版按"loadHistory 会整体替换"删掉了它 —— **错**：
    //   `history_replaced` 是 **union 合并**（`reduce.ts` 会保留 DB 里已删的 committed turn），
    //   不是 replace ⇒ 不回退掉的消息会**留在列表里**（用户症状：编辑并重发后，被回退的几条
    //   回复仍在、时间线错乱，刷新才消失）。见 state-gate-7-7。）
    this.resetStateMachine();
    // ③ reload 必须在 send 之前（否则乐观行被新历史抹掉）。
    //    ⛔ 必须**强制**：`loadHistory()` 在"同一代已有一份在飞"时只置 `historyReloadPending`
    //    然后 return ⇒ rewind 之后历史压根没重拉 ⇒ 被删掉的消息仍在屏幕上
    //    （用户 2026-10-22：「被我 rewind 掉的消息还显示」）。
    await this.reloadHistoryNow();
    if (rwGen !== this.chatGen || rwChat !== this.currentChatId || this.disposed) {
      return false;
    }
    // ④ 发送编辑后的内容
    await this.send(editedContent);
    return true;
  }

  /**
   * **强制**权威重载（破坏性重置后用：rewind）。
   *
   * 与 `loadHistory()` 的唯一区别：清掉"同一代最多一份在飞"的去重态，保证**这一次真的发请求**。
   * 「破坏性操作之后必须重新对齐权威」——用户 2026-10-22 点名要求（不许靠合并/补丁原地修）。
   */
  private async reloadHistoryNow(): Promise<void> {
    this.historyLoading = false;
    this.historyReloadPending = false;
    this.historyLoadGen = -1;
    await this.loadHistory();
  }

  /**
   * 从当前会话的历史行解出目标 user 行的 DB id（纯逻辑见 `core/msgops.ets:rewindTargetDBID`）。
   * 找不到返回 0（= 尚未落库/不可用）。
   */
  resolveRewindDBID(target: RewindTarget): number {
    return rewindTargetDBID(this.history, target);
  }

  /**
   * rewind 的**入口**（页面用）：先解析目标 DB id，解析不到时**拉一次新鲜历史**再解析
   * （对齐 web `AgentPanel.tsx:944-948`：回声行缺 dbID 时用 `fetchHistory` 兜底），
   * 然后再走 {@link rewindTo} 的完整铁律顺序。
   *
   * @returns 是否执行了回退（false = 目标不可用/未落库）
   */
  async rewindToMessage(target: RewindTarget, editedContent: string): Promise<boolean> {
    // ⛔ 身份快照（state-gate-10-7 确证）：`loadHistory()` 是网络往返，回来后可能已经切到
    //   另一个会话（同一 store 被 `openSession` 重开）⇒ 此时 `this.history` 属**另一个 chat**，
    //   用它解出的 dbID 交给 `rewindTo` 会**删掉别的会话里的消息**（服务端不可逆）。
    //   ⇒ 与所有异步回包同一条纪律：await 之前存 gen+chat，回来比对，不符即放弃。
    const gen: number = this.chatGen;
    const forChat: string = this.currentChatId;
    let id: number = rewindTargetDBID(this.history, target);
    if (id <= 0) {
      // 新鲜快照兜底：`user_echo` 在入队时发出、dbID 只随历史重载下发。
      await this.loadHistory();
      if (gen !== this.chatGen || forChat !== this.currentChatId) {
        log('rewind', `放弃：await 期间会话已切换 gen ${gen}→${this.chatGen}`);
        return false;
      }
      id = rewindTargetDBID(this.history, target);
    }
    if (id <= 0) {
      return false;
    }
    return await this.rewindTo(id, editedContent);
  }

  /**
   * 整体复位状态机 + 行缓存 + 历史累积（rewind / 重载前用）。
   * 与 `openSession` 的复位同源（`initialChatState` —— 杜绝"漏重置某个字段"）。
   */
  private resetStateMachine(): void {
    // ⛔ 用户 2026-10-21 P0（日志实证）：「发消息后 goal 抽搐」的真根因 ——
    //   `send-ack-sync` 会走权威重载 → `resetStateMachine()` → `resetRows()` →
    //   `initialChatState()`，把**会话级**状态（goal/todos）当消息状态一起清空；
    //   而 `history_replaced` 里的 goal 取自**已清空的新 state** ⇒ 横幅空着，
    //   直到第一个 progress 帧（第一次 toolcall）把 goal 带回来 ⇒ 「先不显示，之后才出来」。
    //   语义：goal/todos 是**会话属性**，不是消息状态 ⇒ 同一会话内重置消息状态机时**必须保留**。
    //   （切到**另一个**会话时不保留 —— 由 `state.chatID !== currentChatId` 判定。）
    const sameChat: boolean = this.state.chatID === this.currentChatId;
    const keepGoal = this.state.goal;
    const keepTodos = this.state.todos;
    const keepRunning = this.state.sessionRunning;
    this.resetRows();
    // ⛔ **模型影子必须一起清**（用户 2026-10-22：「rewind 提交之后历史居然没有刷新，被我
    //   rewind 掉的消息还显示」/「不要打补丁，确保状态对」）：影子是行源的唯一状态，
    //   只清旧管线（`resetRows`）等于**状态没重置** —— `hydrate` 的 prev 仍带着被删回合，
    //   任何"保留在飞/保留本地"的判据都会把它们救回来。
    //   推进 `epoch`：旧世的迟到帧/live 判据一律失效（位置帧幂等的前提）。
    this.shadow = emptyState(this.currentChatId, this.shadow.epoch + 1, 0);
    this.shadowRows = new Map<string, ChatRow>();
    this.history = [];
    this.hasMore = false;
    this.hasNewer = false;
    this.oldestId = 0;
    this.newestId = 0;
    if (sameChat && keepRunning) {
      // ⛔ 审计：busy→idle 只允许「无 toolcall 迭代 / 后端 idle」两种证据；
      //   消息状态机重置（断洞重载、rewind）**不得**顺手把 busy 关掉。
      this.state = withSessionRunning(this.state, true);
      this.resetAwaitingTurnStartAt = Date.now();
      log('state', 'reset 保留 running（同一会话）');
    }
    // ⛔ 审计确证（state-gate-7-9）：`resetStateMachine` 把 `gapReloadToken` 归 0，却**没有**同步
    //   复位 `gapReloadSeenToken`（仍为 N）⇒ `watchGapReload` 认为"已处理过" ⇒ 该洞永远补不上
    //   （会话被清空/骨架屏来回、`[SESSION_RELOAD]` 连打）。两者是同一个事实的两半，必须同进退。
    this.gapReloadSeenToken = 0;
    if (sameChat && (keepGoal !== null || keepTodos.length > 0)) {
      this.state = applySessionFields(this.state, keepTodos, keepGoal);
      log('state', `reset 保留会话级状态 goal=${keepGoal !== null ? 1 : 0} todos=${keepTodos.length}`);
    }
  }

  // ── 插件面板 / 插件目录 ────────────────────────────────────────────────────

  /**
   * 拉取**插件目录**（消费 `web.contributes`，纯逻辑在 `core/pluginhost.ets`）。
   *
   * 服务端 RPC `web_plugin_list`（只返回声明了 `web.entry` 的插件；**无 requireAdmin**，
   * 普通用户可调 —— `serverapp/rpc_table.go:2262-2264` 的 params 只有可选 `rescan`）。
   *
   * ⭐ **URL 语义（波1b 修正，波1c 沿用）**：`module_url` 是**插件前端 ESM 模块资源**
   * （`/plugins/<id>/web/<entry>`，宿主用**同页 `import()`** 加载，见 `core/pluginhost.ets` 文件头），
   * **不是网页**。`item.url` = 权威宿主页 URL（插件在那里按 web 语义运行），ESM 地址只在 `item.moduleUrl`。
   *
   * @param locale 界面语言（清单文本是 i18n key：`manifest.name` / `view.*.title`）；
   *               缺省用仓库默认 `zh-CN`（与 `core/i18n.ets:DEFAULT_LOCALE` 一致）。
   */
  async loadPluginCatalog(locale: string = ''): Promise<PluginCatalog> {
    const lang: string = locale !== undefined && locale.length > 0 ? locale : 'zh-CN';
    try {
      const data: WebPluginListWire = await rpc<WebPluginListWire>(this.http, RPC_WEB_PLUGIN_LIST);
      return buildPluginCatalog(data, lang, this.http.baseUrl);
    } catch (e) {
      // 插件系统不可用（或未启用）⇒ 空目录（不是错误路径）
      return new PluginCatalog();
    }
  }

  /**
   * 兼容既有消费方（`pages/Index.ets:5143` 只用 id/name/url/icon）：
   * 直接投影目录条目 —— `Item` 是 `PluginPanelInfo` 的子类，列出与打开语义都不变。
   */
  async listPlugins(): Promise<PluginPanelInfo[]> {
    const catalog: PluginCatalog = await this.loadPluginCatalog();
    return catalog.items;
  }

  // ── 技能管理（`xbot.skill-manager` 的**原生等价物**；纯逻辑在 `core/skills.ets`）─────────

  /**
   * 拉取**技能列表**（RPC `skill_list` → `agent/skills.go:368 ListSkillsDetailed`）。
   *
   * `projectDir` = 会话工作区根；非空 ⇒ 一并列出 `{projectDir}/.xbot/skills` 与
   * `{projectDir}/.agents/skills` 下的**项目技能**（web 传 `cwd`，见
   * `SkillManagerPanel.tsx:52-55`；原生传 `serverUrl` 之外的会话工作区）。
   *
   * ⚠️ 与 `loadPluginCatalog`（把错误吞成空目录）**故意不同**：技能面板有**失败态 + 重试**
   *    （三态判据），必须能区分"空"与"失败" ⇒ 这里**原样抛出**（`readableRpcError` 由调用方格式化）。
   */
  async listSkills(projectDir: string): Promise<SkillItem[]> {
    const raw: SkillWire[] = await rpc<SkillWire[]>(this.http, RPC_SKILL_LIST, new SkillListParams(projectDir));
    return parseSkillList(raw);
  }

  /** 启用/禁用一条技能（RPC `skill_set_enabled`；服务端写 `disabled_skills` 黑名单并广播）。 */
  async setSkillEnabled(name: string, enabled: boolean): Promise<void> {
    await rpc<SkillSetEnabledAck>(this.http, RPC_SKILL_SET_ENABLED, new SkillSetEnabledParams(name, enabled));
  }

  /**
   * 读取技能的 `SKILL.md` 内容（RPC `skill_get_content`）。
   *
   * ⛔ `path` 是**技能目录**（不是文件）：服务端自己拼 `SKILL.md`，且只有它能解析内置技能的
   *    `embedded:<name>` 伪路径 ⇒ 客户端**不要**自己拼路径。
   */
  async getSkillContent(path: string): Promise<string> {
    const res: SkillContentWire = await rpc<SkillContentWire>(this.http, RPC_SKILL_GET_CONTENT, new SkillGetContentParams(path));
    return res.content !== undefined && res.content !== null ? res.content : '';
  }

  // ── SSE ────────────────────────────────────────────────────────────────────

  /**
   * 释放这个 store（多会话池驱逐 / 退出登录时调用）。
   *
   * 只做两件事：关掉 SSE（后端资源）与断开 UI 回调（避免已释放的 store 再驱动界面）。
   * 不清数据 —— 池里被驱逐后若用户再切回，重新 openSession 拉一次权威历史即可。
   */
  dispose(): void {
    // ⛔ 审计确证（F6）：`disposed` 此前**只声明不赋值** ⇒ 已释放的 store 仍会每 5s/30s 打
    //   `/api/session-tree`（在飞 `loadSessions` 的 `.then` 会无条件重新排程轮询）。
    this.disposed = true;
    if (this.pendingIdleTimer >= 0) {
      clearTimeout(this.pendingIdleTimer);
      this.pendingIdleTimer = -1;
    }
    this.clearBusyWithoutLiveTimer();
    try {
      this.sse.close();
    } catch (e) {
      // 关闭失败不影响释放语义
    }
    // ⛔ 会话树轮询必须随 store 一起停：被池淘汰的 store 仍持有非空 currentChatId ⇒
    //   旧实现每 30s（busy 5s）继续打 `/api/session-tree`，永不停止（定时器泄漏）。
    if (this.sessionPollTimer !== -1) {
      clearTimeout(this.sessionPollTimer);
      this.sessionPollTimer = -1;
    }
    // ⛔ 审计确证（state-check-8 F6 残留）：dispose 还漏了**回前台重载的 15s fail-safe** 与
    //   `sse.onState` 回调 —— 前者到点仍会 `release()`（解除挂起 + 重建行），后者在
    //   `sse.close()` 内部 `setState('idle')` 时仍会跑一次 `loadSessions()`。
    if (this.resumeResyncTimer >= 0) {
      clearTimeout(this.resumeResyncTimer);
      this.resumeResyncTimer = -1;
    }
    this.sse.onState = (state: string) => {
      // 已释放：不再因 SSE 状态变化触发任何拉取（幂等）
    };
    // ⛔ **解除所有外部回调**（登录/登出死循环的根因）：
    //   dispose 只 close SSE 不清回调时，**已 dispose 的 store 的 in-flight 请求/重连**
    //   仍会把 401 送回页面 → 用户重新登录成功后，又一条迟到 401 触发
    //   `handleAuthExpired`（清 cookie + 回登录页）→ 每隔一个轮询周期重复一次。
    //   这里把 401/API 错误/状态更新全部摘掉（幂等；之后再触发也只是 noop）。
    this.http.onUnauthorized = () => {
    };
    this.http.onApiError = () => {
    };
    this.sse.onUnauthorized = () => {
    };
    this.onAuthExpired = () => {
    };
    this.onUpdate = () => {
    };
  }

  subscribe(): void {
    if (this.demoMode) {
      return;
    }
    if (!this.resumeActive) {
      // 物理约束：只有页面当前 active 的 store 允许建立 SSE。
      // 后台 tab 的 store 只保留历史/草稿，一条连接都不许有。
      return;
    }
    const wireID: string = this.wireChatId();
    if (wireID.length === 0) {
      return;
    }
    // 一次只能连一个 SSE：active store 已处于 open/connecting/reconnecting 时不要重开。
    // （setResumeActive(true) 与 openSession 都会调用本方法；不设闸会在切回池中会话时
    //  同一 store 连两条，后台旧连接还抢事件。）
    if (this.sse.state === 'open' || this.sse.state === 'connecting' || this.sse.state === 'reconnecting') {
      return;
    }
    // ⛔ SSE 订阅也必须用**规范键**（与 send/cancel/history 同源）：全键（`web:chat_X`）
    //   会让服务端把连接挂到 `web:web:chat_X` 幽灵会话 ⇒ 本会话的事件一条都收不到
    //   （用户症状：历史正常、发消息无效、cancel 无效）。
    this.sse.connect(wireID, this.channel, this.http.cookieHeaderForStream(),
      (event: string, data: string) => {
        this.onSse(event, data);
      });
    // ⛔ **无条件会话树轮询**（web `useSessionStore.ts:1012-1014` 原文：
    //   "HTTP (session-tree) is the persistent authority, and the unconditional 30s poll
    //    guarantees convergence even when every SSE event is missed"）。
    //   这是"丢了一条 idle 就永久卡 busy"的唯一解药；本地 SSE 仍是快路径。
    this.scheduleSessionPoll();
  }

  /**
   * 轮询间隔：在飞 5s（收敛快，与 `useTasks` 的"running 时 2s"同族）、空闲 30s（web 基线）。
   * ⛔ 这不是"写死的假延迟"——它是**权威对账周期**，不参与任何业务判定。
   */
  private sessionPollDelayMs(): number {
    return this.busy ? 5000 : 30000;
  }

  private scheduleSessionPoll(): void {
    // ⛔ 审计确证（F6）：已释放的 store 不得再武装轮询（`disposed` 此前只声明不赋值）。
    if (this.disposed) {
      return;
    }
    if (this.sessionPollTimer !== -1) {
      clearTimeout(this.sessionPollTimer);
    }
    this.sessionPollTimer = setTimeout(() => {
      this.sessionPollTimer = -1;
      if (this.disposed || this.currentChatId.length === 0) {
        return;
      }
      this.loadSessions().catch(() => {
        // 对账失败不阻断；下一轮继续
      }).then(() => {
        if (this.disposed) {
          return;   // 在飞期间被 dispose ⇒ 不再复活轮询链（F6）
        }
        // ⛔ 独立驱动 SSE 看门狗（即使系统 Freeze 丢掉 SSE 内部定时器，轮询链仍能救活）
        this.sse.probeNow(Date.now());
        // ⛔ 静默 busy 兜底看门狗：本地以为 busy 且真实活动流已静默 ≥10s 时，
        //   打一枪 O(1) 轻量 `get_active_progress` 探针确认服务端真实状态，
        //   彻底根除 SSE 丢尾帧 / `reqerr` / 僵尸 live turn 导致永久卡 busy。
        const wdNow: number = Date.now();
        if (this.busy && !this.sendIntentActive()
          && wdNow - this.lastLiveEventAtMs >= 10000
          && wdNow - this.lastBusyWatchdogAt >= 10000) {
          this.lastBusyWatchdogAt = wdNow;
          this.probeActiveStall('busy-watchdog').catch(() => {});
        }
        this.scheduleSessionPoll();
      });
    }, this.sessionPollDelayMs());
  }

  /**
   * 原始 SSE 串的**会话归属**快速判定（不做完整 JSON 解析）。
   *
   * ⛔ 为什么需要它：widget / `bg_task_output` 在 `JSON.parse` **之前**早退，若不先过滤，
   *   别的会话的载荷会覆盖本 store 的会话态字段（widget/bg 都按 chat 推送）⇒ 跨会话串台。
   *   只做一次轻量正则（`"chat_id"` 在顶层与 `session/progress` 嵌套里都能命中），
   *   **只用于这两个低频早退分支**（流式帧仍走下面的完整解析 + `extractEventChatID`）。
   *   抓不到 chat_id ⇒ 放行（legacy 控制消息）。
   */
  private rawChatMatches(data: string): boolean {
    const marker: string = '"chat_id"';
    const i: number = data.indexOf(marker);
    if (i < 0) {
      return true;
    }
    let j: number = i + marker.length;
    while (j < data.length && (data[j] === ' ' || data[j] === '\t' || data[j] === '\n' || data[j] === '\r')) {
      j++;
    }
    if (j >= data.length || data[j] !== ':') {
      return true;
    }
    j++;
    while (j < data.length && (data[j] === ' ' || data[j] === '\t' || data[j] === '\n' || data[j] === '\r')) {
      j++;
    }
    if (j >= data.length || data[j] !== '"') {
      return true;
    }
    j++;
    let end: number = j;
    while (end < data.length && data[end] !== '"' && data[end] !== '\\') {
      end++;
    }
    if (end >= data.length || end === j) {
      return true;
    }
    const chat: string = data.substring(j, end);
    return canonicalChatId(this.channel, chat) === this.wireChatId();
  }

  private onSse(event: string, data: string): void {
    // ⛔ 2026-10-24 P0（锁屏恢复卡在旧 turn）：恢复判定的**唯一正确触发点**是「帧到达的边沿」，
    //   **不是定时器/脉冲轮询**（用户明令：轮询是最丑陋的东西）。
    //   语义：上一帧距今已隔一个"长静默"⇒ 说明我们被冻结/断流过（心跳 15s 一发 ⇒ 解锁后
    //   第一帧即命中）⇒ **这一次事件就是恢复边沿**，立刻对账一次；无事时零唤醒、零定时器。
    //   ⛔ 天然限频：判定后本帧会刷新 `lastEventAtMs`（下方统一入口），下次触发必须再隔一个长静默。
    const gapNow: number = Date.now();
    const prevSseAt: number = this.lastSseFrameAtMs;
    this.lastSseFrameAtMs = gapNow;
    if (prevSseAt > 0 && gapNow - prevSseAt >= ChatStore.SSE_GAP_RESUME_MS) {
      log('resume', `帧间隔 ${gapNow - prevSseAt}ms ≥ ${ChatStore.SSE_GAP_RESUME_MS}ms ⇒ 视为恢复边沿，对账`);
      this.resumeContinuity('silence-gap').catch(() => {
        // 失败静默：下一帧仍会按同一判据重试（长静默窗口已重置）
      });
    }
    if (event === SseEventType.heartbeat) {
      return;
    }
    // ── 插件 widget 载荷：**收下来、早退**（不给状态机，也不解析）──────────────────
    // ① 为什么必须早退：widget 载荷**不是** `DomainEvent`（`normalize.ts`/`reduce.ts` 都没有
    //    widget 分支）⇒ 落到下面只会被**静默丢弃**（页面永远不知道有 plugin widget）。
    // ② 为什么在 `JSON.parse` **之前**：保留**原始串**（**含坏 JSON**）交给消费方
    //    （`PluginWidgets` 会显式降级成"插件数据无效"），而不是在这里吞掉；且不解析 ⇒ 不可能抛。
    // ③ 只设字段 + `onUpdate()`（页面据此重渲），**不做任何业务解释**（判据在 core/widgetsview）。
    if (isWidgetEvent(event)) {
      if (!this.rawChatMatches(data)) {
        return;
      }
      this.lastWidgetEvent = event;
      this.lastWidgetContent = data;
      this.onUpdate();
      // server push 通知插件：检查 widget 中是否有 "notify" 标记的 span
      this.checkServerNotify(data);
      return;
    }
    // ── #7-1：bg_task_output 增量（web `sseConnection.ts:445` 同款早退——不是 DomainEvent，
    //    落到 reduce 只会被静默丢弃；保留原始串交 UI 层解析——详情面板实时化）。
    if (event === SseEventType.bgTaskOutput) {
      if (!this.rawChatMatches(data)) {
        return;
      }
      this.lastBgOutput = data;
      this.lastBgOutputSeq += 1;
      this.onUpdate();
      return;
    }
    // ── v6 统一交互实时事件（ask_updated / artifact_updated / review_comments_updated）──
    if (event === 'ask_updated') {
      try {
        const askEnv: V6AskSseEnvelopeWire = JSON.parse(data) as V6AskSseEnvelopeWire;
        const parsed: V6AskCard = parseAskSseEnvelope(askEnv);
        if (parsed.id.length > 0) {
          this.v6Asks = upsertAskCard(this.v6Asks, parsed);
          this.onUpdate();
        }
      } catch {
        // ignore malformed frame
      }
      return;
    }
    if (event === 'artifact_updated') {
      if (this.rawChatMatches(data)) {
        try {
          const artEnv: V6ArtifactSseEnvelopeWire = JSON.parse(data) as V6ArtifactSseEnvelopeWire;
          if (artEnv.artifact_deleted_id !== undefined && artEnv.artifact_deleted_id.length > 0) {
            this.v6Artifacts = removeArtifactById(this.v6Artifacts, artEnv.artifact_deleted_id);
            this.onUpdate();
          } else if (artEnv.artifact !== undefined && artEnv.artifact !== null) {
            const parsed: V6Artifact = parseArtifact(artEnv.artifact);
            if (parsed.id.length > 0) {
              this.v6Artifacts = upsertArtifact(this.v6Artifacts, parsed);
              this.onUpdate();
            }
          } else {
            const fallback: V6Artifact = parseArtifact(artEnv as V6ArtifactSseEnvelopeWire);
            if (fallback.id.length > 0) {
              this.v6Artifacts = upsertArtifact(this.v6Artifacts, fallback);
              this.onUpdate();
            }
          }
        } catch {
          // ignore malformed frame
        }
      }
      return;
    }
    if (event === 'review_comments_updated') {
      if (this.rawChatMatches(data)) {
        this.fetchV6ReviewComments().catch(() => {});
      }
      return;
    }
    let raw: Record<string, Object>;
    try {
      raw = JSON.parse(data) as Record<string, Object>;
    } catch (e) {
      return;
    }
    // ⛔ **会话归属过滤必须在这里（任何副作用之前）**：
    //   `normalizeEvent` 的过滤只保护走状态机的那条路；而 `ask_user` /
    //   `ask_user_resolved` / `resync_required` / `session` 四个分支**绕过**它
    //   （用户级 fan-out 会把别的会话的 idle 送到本连接）。旧实现直接执行 ⇒
    //   A 的 idle 会把 B 的在飞 turn 收尾（跨会话污染）。用与 normalize 同一份
    //   三层提取（顶层/session/progress）+ 规范键比较。
    const msgChat: string | undefined = extractEventChatID(raw);
    if (msgChat !== undefined && canonicalChatId(this.channel, msgChat) !== this.wireChatId()) {
      return;
    }
    if (event === SseEventType.askUser) {
      const env: SseEnvelope = JSON.parse(data) as SseEnvelope;
      // ⚠️ `progress` 可能是 JSON null（服务端 nil → null）⇒ 三态判空
      if (isPresent(env.progress)) {
        const prevReq: string = this.askRequestId();
        this.pickAskUserFromProgress(env.progress);
        this.onUpdate();
        // 通知旁路（新增）：**待用户回答** —— 同一 request_id 重复送达不重复提醒。
        if (this.askRequestId() !== prevReq) {
          this.notifyOnSse(event, '', null);
        }
      }
      return;
    }
    if (event === SseEventType.askUserResolved) {
      this.askUser = null;
      this.onUpdate();
      return;
    }
    if (event === SseEventType.queueState) {
      this.loadQueue();
      return;
    }
    if (event === SseEventType.resyncRequired) {
      // 环形缓冲已淘汰 ⇒ 回退 DB 权威快照（web 同款语义）。
      //
      // ⛔ **必须合并**（2026-10-12 真机 P0「永远加载不完」的真形态，实测）：大/活跃会话
      //   （真机例：`chat_D3D036023DB7` 2513 行）下，服务端因**增量窗口覆盖不了客户端缺口**
      //   会**反复**下发 `resync_required`；而每次重载只取 `limit=30` 的**快照尾部**，
      //   **缺口并没有被补上** ⇒ 服务端再发 ⇒ `loadHistory` **自触发成环**
      //   （实测：每 ~230ms 重拉一次、`rows` 每次 +8：212→220→228→…，屏幕永不落定）。
      //   ⇒ 合并策略：**在飞**或**刚拉过**（< `RESYNC_MIN_MS`）直接丢弃这一次 ——
      //   重载总是取**最新**快照，丢弃不会让画面更旧；间隔到点后仍会重新校准。
      if (this.hasNewer) {
        console.debug(`[SWITCH] resyncSkippedFragmented sid=${this.sid} chatId=${this.currentChatId}`);
        return;
      }
      const now: number = Date.now();
      if (this.resyncInFlight || now - this.resyncAt < ChatStore.RESYNC_MIN_MS) {
        console.debug(`[SWITCH] resyncCoalesced sid=${this.sid} chatId=${this.currentChatId} dt=${now - this.resyncAt} inFlight=${this.resyncInFlight ? 1 : 0}`);
        return;
      }
      this.resyncAt = now;
      this.resyncInFlight = true;
      console.debug(`[SWITCH] resyncRequired sid=${this.sid} chatId=${this.currentChatId} rows=${this.rows.length}`);
      log('resync', `服务端要求校准 chat=${this.currentChatId} rows=${this.rows.length}`);
      // `loadHistory` 自带 try/catch（不抛）⇒ 两个回调都释放闸门
      this.loadHistory().then(() => {
        this.resyncInFlight = false;
      }, () => {
        this.resyncInFlight = false;
      });
      return;
    }
    // ⛔ 事件 → DomainEvent 的**唯一入口**（逐字移植 web `normalize.ts` 的 normalizeEvent）：
    //   按**事件名**分流（raw.type）、chat 过滤、null 数组归一、数值校验全在 normalize 里。
    //   SSE 事件名 = 权威类型（web WSMessage.type 同源）——绝不按载荷字段猜分类
    //   （服务端会给流式帧盖 iteration，猜错会把 stream_* 当结构化静默丢弃）。
    raw['type'] = event;
    const evs: readonly DomainEvent[] | null = normalizeEvent(raw, this.currentChatId);
    // 水位必须在 `pushEvents` **之前**取（事件应用后 seq 会前移 ⇒ 陈旧守卫失效）。
    const lastSeqBefore: EventSeq | null = this.state.lastSeq;
    this.pushEvents(evs);
    // ── PhaseDone ⇒ **立刻**本地置 idle（逐字移植 web `useProgressStream.ts:1190-1198`
    //    的 `dispatchAgentIdle(ownChatID, ownChannel)`）─────────────────────────────
    //  服务端 `PhaseDone`（`progress.phase === 'done'`）是 turn 结束的**最快**权威信号；
    //  `session(idle)` 要等 `Run()` 完全退出后才发（`agent/agent.go:3531` 的 defer）。
    //  web 据此把会话**内存内**置 idle；原生此前只等 `session(idle)` → REST 往返 ⇒
    //  composer 的 busy 拖后（用户 2026-10-12：*"iter 结束如果最后没 tool … 应该立刻
    //  进入 idle"*）。新鲜性守卫见 `hasFreshPhaseDone`（防回放的上一回合 PhaseDone 误伤）。
    if (hasFreshPhaseDone(evs, lastSeqBefore, this.state.activeTurn)) {
      // 权威路径（已按 turnID 归属校验）⇒ 允许即刻收尾（`authoritative=true`）。
      this.applyLocalIdle(this.currentChatId, true);
    }
    // 通知旁路（新增；不改状态机语义）：回合结束取**上面同一份**归一化结果
    // （`phase_done`）——判据与状态机同源，不二次解析载荷。
    this.notifyOnSse(event, '', evs);
    // session 事件：idle 收尾后刷新权威状态（todos/用量/会话树 running）。状态机本身
    // 已按 reduce 的 session 分支定格/清 activeTurn —— 这里只是 REST 对账（web 的
    // AgentPanel 在 busy→idle 边沿重取 get_goal 的同一语义）。
    if (event === SseEventType.session) {
      const env: SseEnvelope = JSON.parse(data) as SseEnvelope;
      // ⚠️ `session` 本身也可能是 JSON null（nil 指针 → null）⇒ 先判存在再取成员
      const sess: SessionEvent | null | undefined = env.session;
      const action: string = sess !== undefined && sess !== null && sess.action !== undefined
        ? sess.action : '';
      if (shouldReloadHistory(action)) {
        // 外部 rewind（别的客户端 / 本机编辑确定后服务端广播 `history_rewound`）⇒
        // 历史已被截断，必须重载（复用 core/streammerge.ets 的判据，与 web 同源）。
        // ⛔ **必须先复位状态机**：`history_replaced` 是 merge 语义（本地 content
        //   非空优先），带着旧 committed 直接重载会让**被撤销的内容继续显示**
        //   （用户症状：rewind 后旧消息不消失）。与本地 `rewindTo` 的
        //   `resetStateMachine()` 同一处置。
        console.debug(`[SWITCH] historyRewound sid=${this.sid} chatId=${this.currentChatId} action=${action}`);
        // ⛔ 审计确证（state-final-8 C3）：这里用 `initialChatState` **整体重建** ⇒ 顺手清掉
        //   goal/todos/sessionRunning，绕过同文件 `resetStateMachine` 的保留契约
        //   （另一台设备 rewind 一次，本机横幅/面板清空、busy 丢失）。消息状态机重置走唯一出口。
        this.resetStateMachine();
        this.rowCache = new Map();
        this.rows = [];
        this.rebuildRows();
        this.loadHistory().catch(() => {
          // 重载失败不影响主链路；下一次事件/切会话会再兜底
        });
      } else if (isIdleAction(action)) {
        // 服务端 `session(idle)` 已在入口按 chat_id 过滤归属本会话；
        // 若本地已无在飞流（如 text_final 刚提交），立刻权威收口 busy，绝不因 2s 静默窗拖延后被丢弃。
        const authIdle: boolean = !this.hasLiveTurn();
        this.applyLocalIdle(this.currentChatId, authIdle);
        this.fetchV6Artifacts().catch(() => {
          // 补齐本轮新发布的产物状态
        });
        this.loadStatus().catch(() => {
          // 状态非关键路径
        });
        // 回合收尾 = 目标可能刚被置为 completed/cancelled ⇒ 同一档补一次权威 goal。
        this.loadGoal().catch(() => {
          // 目标非关键路径
        });
        this.loadSessionSubscription().catch(() => {
          // 订阅查询非关键路径
        });
        this.loadSessions().catch(() => {
          // 对账失败不影响主链路
        });
        // 通知旁路（新增）：会话空闲 = 回合结束（与 phase_done 同一档；
        // 同一回合的第二次信号被 withinDedupeWindow 吃掉）。
        this.notifyOnSse(event, action, null);
      }
    }
  }

  // ── 通知（主方案：本地通知 + 前台抑制；**旁路**，绝不参与状态机语义）─────────

  /** 上一次"回合结束"提醒的时刻（去重窗口用；0 = 从没提醒过）。 */
  private lastTurnDoneNotifyAt: number = 0;

  /**
   * 事件 + 归一化结果 → 该不该发通知 → 发。
   *
   * 判据是 `core/notify.ets` 里的**纯函数**（`notifyKindForSse` + `shouldNotify`），
   * 这里只负责取上下文（前台标志、会话名、问题文本）与调用 SDK。
   * ⚠️ 任何异常都吞掉：通知是旁路，失败不能影响聊天主链路。
   */
  private notifyOnSse(event: string, sessionAction: string, evs: readonly DomainEvent[] | null): void {
    try {
      const kind: string = notifyKindForSse(event, sessionAction, evs);
      // 实况窗（灵动岛）更新——不受 shouldNotify 限制（busy 时持续显示）
      if (kind === NOTIFY_KIND_TURN_DONE || kind === NOTIFY_KIND_NONE) {
        cancelLiveView().catch(() => {});
      } else {
        const lvStatus: string = kind === NOTIFY_KIND_ASK ? i18nT('等待你的回答…') : i18nT('思考中…');
        const lvCapsule: string = kind === NOTIFY_KIND_ASK ? i18nT('等待') : i18nT('思考');
        publishLiveView(this.currentChatId, lvStatus, lvCapsule, 0).catch(() => {});
      }
      if (!shouldNotify(appIsForeground(), kind)) {
        return;
      }
      if (kind === NOTIFY_KIND_TURN_DONE) {
        const now: number = Date.now();
        if (withinDedupeWindow(now, this.lastTurnDoneNotifyAt, TURN_DONE_DEDUPE_MS)) {
          return;
        }
        this.lastTurnDoneNotifyAt = now;
      }
      // 通知信息量（2026-10-17）：ask 档带问题文本；turn_done 档带**最后 assistant 回复**
      // （此前恒空串 ⇒ 「回合已完成」零信息文案——用户亲报「一点信息量都没有」）。
      const detail: string = kind === NOTIFY_KIND_ASK
        ? ChatStore.askDetailOf(this.askUser)
        : (kind === NOTIFY_KIND_TURN_DONE ? ChatStore.lastAssistantDigest(this.rows) : '');
      publishTurn(notifyTitle(kind, ChatStore.chatLabelOf(this.sessions, this.currentChatId)),
        notifyBody(kind, detail), this.currentChatId);
    } catch (e) {
      // 通知是旁路：静默（主链路不受影响）
    }
  }

  /**
   * server push 通知插件：检查 widget 事件中是否有 "notify" 标记的 span。
   * 如果有——调用 publishTurn 发布系统通知。
   * ⚠️ 解析失败 ⇒ 静默忽略（通知是旁路，不影响主链路）。
   */
  private checkServerNotify(data: string): void {
    try {
      const parsed: Record<string, Object> = JSON.parse(data) as Record<string, Object>;
      const spansObj: Object | undefined = parsed.spans;
      if (spansObj === undefined || spansObj === null) {
        return;
      }
      const spans: Object[] = spansObj as Object[];
      if (spans.length === 0) {
        return;
      }
      for (let i = 0; i < spans.length; i++) {
        const span: Record<string, Object> = spans[i] as Record<string, Object>;
        const notify: Object | undefined = span.notify;
        if (notify === true) {
          const titleObj: Object | undefined = span.notifyTitle;
          const title: string = titleObj !== undefined && titleObj !== null
            ? (titleObj as string) : 'xbot';
          const bodyObj: Object | undefined = span.notifyBody;
          const textObj: Object | undefined = span.text;
          const body: string = bodyObj !== undefined && bodyObj !== null
            ? (bodyObj as string)
            : (textObj !== undefined && textObj !== null ? (textObj as string) : '通知');
          publishTurn(title, body, this.currentChatId).catch(() => {});
          return;
        }
      }
    } catch (e) {
      // 解析失败 ⇒ 静默忽略
    }
  }

  /**
   * 回合完成通知的正文（纯函数）：取 rows 尾最近的 assistant 行 content。
   * 病根修复（2026-10-17 用户亲报「通知一点信息量都没有」）：此前 turn_done 的
   * detail 恒空串 ⇒ 走 defaultNotifyBody 的「回合已完成」零信息文案——而长文本
   * 3072B/多行/直达会话的管道全现成，只是没喂内容。喂上后通知直接可读回复核心。
   * 静态纯函数（与 askDetailOf 同款）：rows 由外来事件构造，脱机可直接断言。
   */
  static lastAssistantDigest(rows: readonly ChatRow[]): string {
    if (rows === undefined || rows === null) {
      return '';
    }
    for (let i = rows.length - 1; i >= 0; i--) {
      const r: ChatRow | undefined = rows[i];
      if (r !== undefined && r !== null && r.role === 'assistant'
        && r.content !== undefined && r.content.length > 0) {
        // ⚡ 2026-10-20：洗 markdown（原返回 raw content ⇒ 通知里全是 ## ** 等标记字符，
        //   用户亲报「一点信息量都没有太垃圾了」）。洗后通知可读、信息量保留。
        return stripMarkdownForNotify(r.content);
      }
    }
    return '';
  }

  /** 待回答的 `request_id`（通知去重用）：没有 pending 或缺失 ⇒ 空串。 */
  private askRequestId(): string {
    const p: AskUserPrompt | null = this.askUser;
    // ⚠️ `request_id` 来自外来 JSON，可能是 null ⇒ 三态判空（否则把 null 当 id 比对上）
    const rid: string | null | undefined = p !== null ? p.request_id : undefined;
    return rid !== undefined && rid !== null ? rid : '';
  }

  /**
   * 待回答问题的正文（通知用）：取第一问的问题文本，回落 header。
   *
   * 抽成**静态纯函数**：`askUser` 由外来 JSON 构造（`questions`/`question`/`header` 都可能是
   * JSON null），而它的唯一调用点在"通知真的发出"时才会执行（脱机测试里永远走到不到）
   * ⇒ 做成静态函数后可直接对 null 输入断言（判别力）。
   */
  static askDetailOf(p: AskUserPrompt | null | undefined): string {
    // ⚠️ 旧写法 `p.questions === undefined` 对 null 为假，紧接 `.length` 直接抛
    if (p === undefined || p === null) {
      return '';
    }
    const qs: AskQuestion[] | null | undefined = p.questions;
    if (qs === undefined || qs === null || qs.length === 0) {
      return '';
    }
    const q: AskQuestion = qs[0];
    if (q.question !== undefined && q.question !== null && q.question.length > 0) {
      return q.question;
    }
    return q.header !== undefined && q.header !== null ? q.header : '';
  }

  /**
   * 会话展示名（通知标题用）：找不到就回落 chat_id，再没有就空串。
   * 同样抽成静态纯函数（`label` 来自会话树 = 外来 JSON，可能是 null ⇒ 可测）。
   */
  static chatLabelOf(sessions: readonly SessionItem[], chatId: string): string {
    for (let i = 0; i < sessions.length; i++) {
      if (sessions[i].chat_id === chatId) {
        // ⚠️ 旧写法 `l !== undefined && l.length` 在 label 为 null 时抛 Cannot read property 'length' of null
        const l: string | null | undefined = sessions[i].label;
        return l !== undefined && l !== null && l.length > 0 ? l : chatId;
      }
    }
    return '';
  }

}

// ── 请求体（显式字段 = 协议契约，见 channel/web/web_rest.go） ─────────────────

/**
 * `loadMoreErr` 的**哨兵码**：分页游标（`oldest_id`）失效。
 *
 * 语义：`store.loadMore()` 发现 `oldestId <= 0` 却不静默 return（见该方法注释），而是落本码；
 * 页面见到本码 ⇒ **重拉首页**重建游标（用户口径"清除状态重新拉 api"）⇒ 自愈。
 * ⛔ 与"真实请求失败（可读原因）"区分开：前者要重取游标，后者只需提示 + 可重试。
 */
export const LOADMORE_ERR_NOCURSOR: string = 'nocursor';



export class HistoryBody {
  channel: string;
  chat_id: string;
  limit: number;
  before_id: number;

  constructor(channel: string, chatId: string, limit: number, beforeId: number) {
    this.channel = channel;
    this.chat_id = chatId;
    this.limit = limit;
    this.before_id = beforeId;
  }
}


/** `/api/settings` 的请求体（`{settings:{…}}`）。 */
export class SettingsBody {
  settings: Record<string, string>;

  constructor(settings: Record<string, string>) {
    this.settings = settings;
  }
}

/** 发送回执（服务端 `{interrupted, turn_id, queued, command, id}`）。 */
interface SendAck {
  interrupted?: boolean;
  /** 服务端分配的 turn_id（排队/命令消息缺省）。 */
  turn_id?: number;
  /** 消息入队（chat 忙，排队等待执行）。 */
  queued?: boolean;
  /** 后端判定这条消息是命令（`!cmd`/slash）。 */
  command?: boolean;
  /** 落库后的消息 id（DB auto-increment）。 */
  id?: number;
}


export class IterationDetailBody {
  channel: string;
  chat_id: string;
  turn_id: number;
  iteration: number;

  constructor(channel: string, chatId: string, turnId: number, iteration: number) {
    this.channel = channel;
    this.chat_id = chatId;
    this.turn_id = turnId;
    this.iteration = iteration;
  }
}

export class AskRespondBody {
  channel: string;
  chat_id: string;
  question_id: string;
  answer: string;
  answers: Record<string, string>;
  cancelled: boolean;

  constructor(channel: string, chatId: string, questionId: string, answer: string,
    answers: Record<string, string>, cancelled: boolean) {
    this.channel = channel;
    this.chat_id = chatId;
    this.question_id = questionId;
    this.answer = answer;
    this.answers = answers;
    this.cancelled = cancelled;
  }
}

export class QueueCancelBody {
  channel: string;
  chat_id: string;
  msg_id: string;

  constructor(channel: string, chatId: string, msgId: string) {
    this.channel = channel;
    this.chat_id = chatId;
    this.msg_id = msgId;
  }
}

export class QueueReorderBody {
  channel: string;
  chat_id: string;
  msg_ids: string[];

  constructor(channel: string, chatId: string, msgIds: string[]) {
    this.channel = channel;
    this.chat_id = chatId;
    this.msg_ids = msgIds;
  }
}

export class RegionsBody {
  channel: string;
  chat_id: string;
  turn_id: number;
  before_iteration: number;
  region_limit: number;

  constructor(channel: string, chatId: string, turnId: number, beforeIter: number, regionLimit: number) {
    this.channel = channel;
    this.chat_id = chatId;
    this.turn_id = turnId;
    this.before_iteration = beforeIter;
    this.region_limit = regionLimit;
  }
}

export class RpcBody {
  method: string;
  params: object;

  constructor(method: string, params: object) {
    this.method = method;
    this.params = params;
  }
}

/** 工具摘要（UI 复用）。 */
export function toolsSummary(tools: ToolProgress[]): string {
  const names: string[] = [];
  for (let i = 0; i < tools.length; i++) {
    names.push(tools[i].name);
  }
  return names.join(' · ');
}

/**
 * 队列项的可寻址 id（`msg_id` 优先，回落 `id`）。
 * ⚠️ 外来 JSON（`/api/queue/list` 的 items 元素）：两个字段都可能 null ⇒ 显式三态。
 */
export function queueItemId(item: QueueItem): string {
  const mid: string | null | undefined = item.msg_id;
  if (mid !== undefined && mid !== null && mid.length > 0) {
    return mid;
  }
  const qid: string | null | undefined = item.id;
  if (qid !== undefined && qid !== null) {
    return qid;
  }
  return '';
}

/**
 * REST `/api/session/status` 的 `todos`（`types.TodoItem{id?,text?,status?}`）→
 * 状态机形状（`chattypes.TodoItem{text,status}`，两者字段必填）。
 *
 * ⛔ 审计（2026-10-21）：`state.todos` 是**唯一真源**，REST 快照也必须经 `applySessionFields`
 *   写入；两套同名 `TodoItem` 字段可选性不同 ⇒ 必须显式映射（ArkTS 禁结构类型断言）。
 */
function toStateTodos(src: readonly TodoItem[] | undefined): ChatTodoItem[] | undefined {
  // ⛔ 用户 2026-10-21（严格区分空值和无值）：REST **缺字段** ⇒ `undefined`（状态机=保留本地）；
  //   `[]`（明确空数组）⇒ `[]`（显式清空）。旧实现把 undefined 折成 `[]` ⇒ 一次
  //   `/api/session/status` 没带 todos 就把面板清空（**空值当成无值**的典型）。
  // ⛔ 审计确证（确证-4）：`/api/session/status` 可能回 `"todos": null`（Go nil slice）。
  //   旧实现只判 `undefined`，随后读 `src.length` 抛 TypeError，被调用点的空 catch 吞掉
  //   ⇒ todo 面板**永不更新**且同批的 cwd/usage 也不 onUpdate（静默失效）。
  if (src === undefined || src === null) {
    return undefined;
  }
  const out: ChatTodoItem[] = [];
  for (let i = 0; i < src.length; i++) {
    const it: TodoItem = src[i];
    out.push({ text: it.text !== undefined ? it.text : '', status: it.status !== undefined ? it.status : 'pending' });
  }
  return out;
}
