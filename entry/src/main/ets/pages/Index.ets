import { common, ConfigurationConstant } from '@kit.AbilityKit';
import router from '@ohos.router';
import { fileIo, picker } from '@kit.CoreFileKit';
import { componentSnapshot, componentUtils, display, LengthMetrics, window } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { vibrator } from '@kit.SensorServiceKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { KeyCode } from '@kit.InputKit';
import { util } from '@kit.ArkTS';
import { AppConfig, ConfigStore, isValidServerUrl, normalizeServerUrl, readCachedTheme } from '../core/config';
import { webview } from '@kit.ArkWeb';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ChatStore, LOADMORE_ERR_NOCURSOR } from '../core/store';
import { DEMO_PASSWORD, DEMO_USERNAME, isDemoLogin } from '../core/demo';
import { beginTurnKeepAlive, endTurnKeepAlive, ensureEnabled, notificationsEnabled, PENDING_CHAT_KEY, PENDING_CHAT_SEQ_KEY, PENDING_ACTION_KEY, isKnownNotifyAction, NOTIFY_ACTION_STOP, NOTIFY_ACTION_CONTINUE } from '../core/notify';
// 后台对账（workScheduler 延迟任务）的取消入口（目标①：登出必须停掉它）
import { cancelReconcileScheduled } from '../workreconcile/schedule';
// 触觉「事件 → 档位」：唯一入口 `buzz(event)` 只消费本模块的**纯映射**（阶段 2）。
// ⛔ 时长不再裸写、也不再直接用单档常量 —— 一律由 `hapticFor(event)` 决定（未登记事件 ⇒ 不动）。
import {
  hapticFor, HAPTIC_NONE_MS,
  HAPTIC_EVENT_SEND, HAPTIC_EVENT_STOP, HAPTIC_EVENT_SELECT, HAPTIC_EVENT_TOGGLE, HAPTIC_EVENT_CONFIRM,
} from '../core/haptics';
// ⚠️ 2026-10-11：`isDarkThemeName` **已从这里移除** —— 本文件 3 处旧用法已全部改走**亮度口径**
//   （`isLightPalette(paletteOf(theme))`，铁律「禁按主题名硬判」）⇒ 该导入**已无消费者**（死导入）。
import { ALL_THEMES, normalizeTheme, Palette, paletteOf, renderThemeKey, themeBaseName, themeLabel, Effects, effectsOf, isLightPalette, shadowColorOf, shadowLayersOf, ShadowLayer, shadowRadiusOf, setAmbience } from '../core/theme';
// 环境（插件）值解析：`plugin_config`（**不看 `Web.Entry`**）里 `xbot.ambience` 的 `values`
// ⇒ `AmbienceValues`（只取"用户真改过"的键）。详见 `core/theme.ets` 的 2026-10-13 订正注释。
import { AMBIENCE_PLUGIN_ID, ambienceFromPluginConfig } from '../core/settingsplugins';
import { brandAccentFor } from '../core/brand';
import { ACCENT_PRESETS, accentLabel, contrastForeground, normalizeAccent, withAccent } from '../core/accent';
import { MD_THEMES, appPaletteForMdTheme, mdThemeLabel, normalizeMdTheme } from '../core/mdtheme';
import { getLocale, initLocale, localeLabel, normalizeLocale, onLocaleChanged, setLocale } from '../core/i18n';
import { isStarred, parseStarred, serializeStarred, serializeStarredJson, starredFirst, toggleStarred } from '../core/stars';
import { EASE_SPRING_DAMPING, EASE_SPRING_RESPONSE, FS_BODY, FS_BOOT_WORDMARK, FS_BRAND_WORDMARK, FS_CAPTION, FS_HERO, FS_META, FS_TITLE, R_2XL, R_LG, R_MD, R_XL, SP_1, SP_2, SP_3, SP_4, SP_5, SP_6, SP_8, THINK_ROW_H } from '../core/tokens';
// 「更早的 N 个迭代块」哨兵的**同一份**恒定行高（①三处提示同视觉语言 ⇒ 同高，⛔ 不另写字面量）。
import { MSG_BLOCK_SENTINEL_H } from '../core/rowsview';
// 抽屉重排：尺度/层级/材质一律走语义令牌层（⛔ 不新增字面量；`surfaceFillOf`/`hairlineOf`/
// `typeOf` 是唯一出口）。色值一律经 `this.pal()`（`surfaceFillOf` 的 role 是**带点**的语义面名）。
import {
  ELEV_RAISED, GAP_BLOCK, HIT_TARGET_MIN, ICON_LG, ICON_MD, ICON_SM, ICON_XL, INSET_ROW_X,
  MARKER_GUTTER,
  PRESS_OPACITY, PRESS_SCALE, RADIUS_CARD, RADIUS_CHIP, RADIUS_FULL, RADIUS_PILL, RADIUS_SHEET, SHEET_ACTION_GLYPH,
  SPACE_HAIR, SPACE_LG, SPACE_MD,
  SPACE_SM, SPACE_XL, SPACE_XS, SPACE_XXL, SPACE_XXS, STROKE_HAIRLINE, STROKE_RAIL, colorOf, elevationColorOf,
  hairlineOf, insetHairlineOf, SHEET_WIDTH, specularRimOf, surfaceFillOf, typeOf,
} from '../core/design';
import { isUnauthorized, loadErrHint, loadErrTitle, needsRelogin, needsSessionRefresh } from '../core/autherr';
import {
  canMove, MOVE_DOWN, MOVE_TOP, MOVE_UP, hitLine, sessionTitle, sessionMatches,
} from '../core/sessionops';
import {
  BgTask, bgTaskLeadCode, bgTaskMetaText, bgTaskOutputText, bgTaskPrimary, bgTaskRunning, bgTaskStatusText, bgTaskSubText,
  dynamicIslandLabel, sortBgTasksActiveFirst,
  cmdOneLine,
  bgTaskTone, CronJob, cronMessageText, cronPrimary, cronSubText, cronTargetText, fmtDateTime,
  RunnerRow, runnerPrimary, runnerSubText, runnerTone, scheduleText,
  SubAgentRow, subagentPrimary, subagentStatusText, subagentSubText, subagentTone, TONE_MUTED, LEAD_CRON,
  resolveSessionNode,
} from '../core/panels';
import { TerminalInfo, terminalPrimary, terminalSubText, terminalTone } from '../core/termproto';
import {
  activeToken, applyCommand, applyMention, clampSel, CMD_ROWS, CommandItem, completionKeyAction,
  ComposerButton, composerButtonState, composerPlaceholder, enterSends,
  FS_ROWS, FsEntry, joinPath, matchCommands, matchFiles, parentDir, selNext, selPrev, spinHoldRemainingMs,
} from '../core/composer';
// §21.122bu「一个页面只有一个形态」：能力面承载判定（唯一真源）+ 入口唯一出口 `openSurface`。
import {
  isNativeSurface, SURFACE_NATIVE, SURFACE_WEB, SURF_FILES, SURF_GENUI, SURF_PLUGINS,
  SURF_TASKS, SURF_TERMINAL, SURF_WEBUI, surfaceOf,
} from '../core/surfaces';
// §21.122bx：浮层覆盖聊天区时的 live 可见态**降频**判据（纯函数，防"开浮层特别卡"）。
import { shouldDeliverLive } from '../core/livedeliver';
import {
  clampOffset, clampScale, isZoomed, nextZoom, panLimit, saveImageName, scaleText,
} from '../core/imgops';
import {
  fontScaleFrom, fontScaleLabel, fontScalePresets, KEY_CODE_WRAP, KEY_FONT_SCALE, KEY_SURFACE,
  KEY_MD_THEME, KEY_ACCENT, KEY_LOCALE, KEY_ORB, KEY_REASONING_DEFAULT, KEY_SEND_KEY, KEY_SESSION_CATEGORY,
  KEY_STARRED, normalizeSendKey, orbEnabled, parseBool, sendKeyLabel, settingOf, settingLabel, SEND_KEY_MOD_ENTER,
  THINKING_STEP_LABELS, thinkingModeToStep, thinkingStepLabel, thinkingStepToMode,
} from '../core/settings';
// 最近工作目录（新建会话选 cwd）—— web `lib/recent-workdirs.ts` 的纯逻辑移植（`10aae43`）。
// 持久化走**服务端设置键** `RECENT_WORKDIRS_SERVER_KEY`（= web `userSettings.ts:44` 的映射目标），
// 与 web 共享同一份偏好（`core/settings.ets` 对该键原样透传 ⇒ 零丢键）。
import {
  parseRecentWorkDirs, rememberWorkDir, removeWorkDir, serializeRecentWorkDirs, RECENT_WORKDIRS_SERVER_KEY,
} from '../core/recentdirs';
// 路径选择器自动补全的纯逻辑（web `PathPicker.tsx` 的 parseInput/filter/navigateInto）——
// 新建会话弹层的 cwd 输入即消费它（E 项）。
import { childPath, filterChildDirs, parsePathInput, PathInput } from '../core/pathpick';
import {
  isInterruptSend, MODE_INTERRUPT, MODE_QUEUE, modeHint, modeLabel, sendToast, toggleMode,
} from '../core/sendmode';
import { mdCacheStats, MdCacheStats } from '../core/markdown';
import { displayContent, displayReasoning, resolveRowReply, rowHasInFlightSignal, rowIsEmpty, streamStatsText } from '../core/streammerge';
import { canRewindWhile } from '../core/ctxmenu';
import { rowById } from '../core/rowquery';
import {
  activeChannelLabel, ALL_CHANNEL_ORDER, availableChannels, channelFilterMatches,
  channelLabel, dedupeSessionItems, hiddenRowCount, sessionInChannel, visibleRows, MAX_ROWS_VISIBLE,
  canonicalChatId, channelForChat, channelForChatIndexed, channelIndex,
} from '../core/sessionpick';
import {
  applyGroupsCollapsed, basename, collapseAllPlan, collapseKey, CollapseAllPlan, compactRelativeTime, formatLastActive, groupSessionsFromItems, groupTitle,
  normalizeSessionCategory, parseAgentChatID, ParsedAgentChatID, pathGroupTooltip, relativeTimeLabel, SESSION_CATEGORIES, SessionGroup, sessionCategoryLabel,
  sessionStatusRole,
} from '../core/sessiongroup';
import { AnchorsMemo, buildAnchors, findRowIndexForJump, NavAnchor, nearestSeq, userAnchorRows } from '../core/msgindex';
import { PluginCatalog, PluginCatalogGroup, PluginCatalogItem, PluginOpenTarget, PluginViewItem, WebPluginListWire, buildPluginCatalog, embedPluginViewLink, nativeViewKind, pluginOpenTarget, pluginViewDeepLink, pluginViewTarget, primaryViewId, PLUGIN_MANAGER_VIEW_ID, webPanelDeepLink, webPanelTitle } from '../core/pluginhost';
import { hasIterStatsBadge, iterStatsText } from '../core/pluginviews';
import { SkillItem } from '../core/skills';
import { FsFileEntry, FsReadResult, FsSearchEntry, fileKindOf, baseNameOf, FK_IMAGE, fsMention, sortFsEntries, sortFsSearch } from '../core/files';
import {
  ATTACH_DONE, ATTACH_FAILED, ATTACH_UPLOADING, AttachItem, MAX_ATTACH, appendRef, attachChipText,
  attachmentRef, baseName, doneKeys, doneNames, doneRefs, doneSizes, hasRef, humanSize, mimeOf,
  patchByUid, pendingCount, removeByUid,
} from '../core/attach';
import { identityChanged, needsFullReload, rowKey, rowsFpOf, sameRowIds,
  structRowsFpOf,
  scopedFingerprint, sessionScopedRowKey, tailRows } from '../core/rowdiff';
import { BusySignals, busyLabel, busyNow, DRAWER_EMPTY_NO_MATCH, DRAWER_EMPTY_NO_SESSIONS, DRAWER_EMPTY_NONE, drawerEmptyHint, drawerEmptyKind, formatRetryBusyLabel, showsBusyPlaceholder, showsHistorySkeleton, showsJumpToLatest } from '../core/indicators';
import { anyRunning } from '../core/pillflow';
import { drawerCacheHit, drawerFingerprint } from '../core/drawerfp';
// SSE 终态（服务端明确拒绝 ⇒ 停止无限重连）——页面横幅据它显示**可解释的终态**而非"正在重连"。
import { SSE_STATE_FAILED } from '../core/sse';
// 插件 widget 数据面（页面半边）：SSE 事件名 + 载荷（判据在 `core/widgetsview.ets`）
import { WIDGET_EVENT_WEB } from '../core/widgetsview';
// 插件桥 page→native 的消息类型（协议权威 = `core/webbridge.ets`）
import { BridgeMessage, HostNavEvent, HOST_NAV_TITLE, HOST_NAV_READY, HOST_NAV_OPEN_FILE } from '../core/webbridge';
import { listItemCount, nextFollowBottom, shouldAutoScroll, followSuppressUntil, FOLLOW_SUPPRESS_MS, markUserScrollFrame, followAfterScrollStop, anchoredIndexAfterPrepend, setUiScrolling, setAppPaused, setTailPaused } from '../core/listfollow';
import {
  LiveHeightStep,
  MAX_DIP_CUSHION_VP,
  RUNWAY_MIN_FLOOR_VP,
  nextMonotonicScrollTarget,
  reconcileCommittedTailConsumed,
  shouldClearStaleRunway,
  stepLiveHeight,
} from '../core/streamscroll';
import { hasOverlay, OverlayCode, OverlayState, topOverlay } from '../core/overlays';
import {
  compactUsageText, currentTodo, modelText, shortCwdText, todoProgress, usageText,
} from '../core/statusfmt';
import { ctxHasUsage, ctxLabel, ctxPercent } from '../core/ctxring';
import {
  contextPresets, contextText, currentModelText, modelBadgeText, groupModels, LlmConfig, LlmModelEntry, ModelGroup,
  MODEL_PANEL_EMPTY, MODEL_PANEL_ERROR, MODEL_PANEL_LOADING, ModelPanelStatus, modelLabel,
  modelPanelStatus, parseContext, selectable,
} from '../core/llmfmt';
import {
  AskAnswerInput, askAllAnswered, askAnsweredFlags, COPY_RAW, COPY_REPLY, COPY_THINKING, COPY_TOOLS, CopyParts, composeCopy, linkLabel,
  linksIn, mergeAskAnswers, PendingEdit, resolveOpenable, RewindTarget, toolArgsOnly, toolCopyText,
  toolResultOnly,
} from '../core/msgops';
import { PendingSeq } from '../core/pendingedit';
import {
  AskOption,
  AskQuestion,
  AskUserPrompt,
  ChatRow,
  HistoryIteration,
  IterBlocks,
  QueueItem,
  SearchHit,
  SessionItem,
  SessionProjectStat,
  SessionSearchHit,
  TodoItem,
  TokenUsage,
  ToolProgress,
  HistoryTurnOutline,
} from '../core/types';
import { runeCount } from '../core/typewriter';
// 应用内开屏（冷启动 T1 入场 / T2 让位）—— 判据全在 `core/splash`（纯逻辑、已单测），页面只负责编排。
import {
  LAUNCH_COLD, SPLASH_T1, SPLASH_T2, SPLASH_T3,
  SPLASH_EXIT_MS, SPLASH_HYSTERESIS_MS, SPLASH_MIN_DWELL_MS, SPLASH_TIMEOUT_MS,
  shouldShowSplash, shouldStartSplash,
} from '../core/splash';
import { SplashOverlay } from '../components/SplashOverlay';
import { SessionLoadingSplash } from '../components/SessionLoadingSplash';
import { Lightbox } from '../components/Lightbox';
import { resetGenuiInlineBudget } from '../components/GenuiPanelCard';
import { Toast } from '../components/Toast';
import {
  TOAST_KIND_COPY, TOAST_KIND_NOTICE, ToastState, emptyToast, nextToast,
  toastDurationMs, toastExpired, toastVisible,
} from '../core/toast';
import { MessageRowView } from '../components/MessageRow';
import { UserBubbleView } from '../components/UserBubble';
import { SystemEventCard } from '../components/SystemEventCard';
import { appLog, log, logLineText, LogLine, logLinesNewestFirst } from '../core/applog';
import { MarkdownView } from '../components/MarkdownView';
import { WebSurface } from '../components/WebSurface';
import { ContextRing } from '../components/ContextRing';
import { ReviewSheet } from '../components/ReviewSheet';
import { V6HubSheet } from '../components/V6HubSheet';
import { HandoffSheet } from '../components/HandoffSheet';
import { ArtifactReaderSheet } from '../components/ArtifactReaderSheet';
import {
  V6_ARTIFACTS_REV_KEY,
  V6_COMMENTS_REV_KEY,
  setLiveArtifactsSnapshot,
  setLiveCommentsSnapshot,
} from '../core/turnartifact';
import { MemorySheet } from '../components/MemorySheet';
import {
  HANDOFF_SHEET_BODY_KEY,
  HANDOFF_SHEET_ITER_KEY,
  HANDOFF_SHEET_OPEN_KEY,
  HANDOFF_SHEET_TS_KEY,
} from '../core/compaction';
import {
  V6Artifact,
  V6AskCard,
  V6LineageBranch,
  V6MemoryItem,
  V6ReviewComment,
  draftCommentsForTarget,
  pendingAsksForSession,
} from '../core/interactions';
import { TurnChangedFile, TurnDiffSummary, TurnFileContext } from '../core/turnreview';
import { SettingsPanel, SETTINGS_TAB_ACCOUNT, SETTINGS_TAB_AGENT, SETTINGS_TAB_APPEARANCE, SETTINGS_TAB_ABOUT, SETTINGS_TAB_CHANNELS, SETTINGS_TAB_DEVELOPER, SETTINGS_TAB_LLM, SETTINGS_TAB_NOTIFY, SETTINGS_TAB_PLUGINS, SETTINGS_TAB_STORAGE, SETTINGS_TAB_TOOLS, SETTINGS_TAB_WEBUSERS } from '../components/SettingsPanel';
import {
  COMMAND_INPUT_FOCUS, COMMAND_SESSION_NEW, COMMAND_SETTINGS_OPEN, COMMAND_SIDEBAR_TOGGLE,
  CommandAction, PENDING_COMMAND_KEY, PENDING_COMMAND_SEQ_KEY, commandArg, commandDispatchable, parseCommandUri,
} from '../core/command';
import { MessageNav, NAV_ACTIVE_SEQ_KEY } from '../components/MessageNav';
import { SearchHit as RowHit, rowSearchHits } from '../core/rowsearch';
import { PluginHost } from '../components/PluginHost';
import { GoalBanner } from '../components/GoalBanner';
import { WidgetDock } from '../components/WidgetDock';
import { TodoPanel } from '../components/TodoPanel';
import { StagingTray } from '../components/StagingTray';
import { WelcomePromptDeck } from '../components/WelcomePromptDeck';
import { StatusSheet } from '../components/StatusSheet';
import { QueueSheet } from '../components/QueueSheet';
import { PluginsSheet } from '../components/PluginsSheet';
import { SessionStatsSheet } from '../components/SessionStatsSheet';
import { FilesSheet } from '../components/FilesSheet';
import { SkillsSheet } from '../components/SkillsSheet';
import { SelfCheckSheet } from '../components/SelfCheckSheet';
import { TaskDetailSheet } from '../components/TaskDetailSheet';
import { CronDetailSheet } from '../components/CronDetailSheet';
import { GitPanelSheet } from '../components/GitPanelSheet';
// 远程机器面板（web 内置插件 `xbot.ssh-runner` 的落地）——**自持状态 + 注入 RPC 通道**
// （同 `TerminalSheet` 先例：判据全在 `core/sshrunner.ets`，页面只给通道与 flag）。
import { SshRunnerSheet } from '../components/SshRunnerSheet';
// 原生 Git 面板（web 内置插件 `xbot.git-fancy` 的落地）——**数据模型/判据/格式化全在纯模块**，
// 页面只做取数与所有权（与 `core/panels.ets`→`CronDetailSheet` 同一分层）。
import {
  GitChange, GitCommitDetail, GitDiffData, GitLog, GitStatus, GitChatParams, GitCommitParams,
  GitDiffParams, GitLogParams, WebPluginRpcParams, GitCommitDetailWire, GitDiffWire, GitLogWire,
  GitStatusWire, gitAheadBehindText, gitBranchText, gitCommitMetaText, gitHeadline, gitMethod,
  hasMoreGitLog, mergeGitLog, parseGitCommit, parseGitDiff, parseGitLog, parseGitStatus, GIT_LOG_PAGE,
  GIT_PLUGIN_ID, RPC_WEB_PLUGIN,
} from '../core/gitpanel';
// 运行面板（任务管理）的**结构化行卡**（真 @Component；取色走 `paletteOf(theme)` ⇒ 不占页面预算）
import { PanelRowCard, ROW_TRAIL_CHEVRON, ROW_TRAIL_CLOSE, ROW_TRAIL_DELETE, ROW_TRAIL_NONE, ROW_TRAIL_STOP } from '../components/PanelRows';
import { TerminalSheet } from '../components/TerminalSheet';
import { SessSheet, SearchHitsSheet, ContextSheet } from '../components/MenuSheets';
import { AskUserSheet } from '../components/AskUserSheet';
import { animBase, animDrawerClose, animDrawerOpen, animFast, animPhysicsSpring, drawerTransition, fadeTransition, sheetTransition } from '../components/anim';
// 运行面板「运行中 @2s / 静息 @30s」的自适应轮询预算（web `useTasks.ts:117-122` + `TasksPanel.tsx:48-54` 同源）
import { panelPollMs } from '../core/panels';
// 会话面切换的入场位移档（动效数值只许从底座 `core/motion.ets` 取；⛔ 页面不写字面量）
import { MOTION_SESSION_SWITCH_SLIDE_VP } from '../core/motion';
import { readableRpcError, rpc, RpcMethod, RPC_PLUGIN_CONFIG, PluginConfigParams, RPC_WEB_PLUGIN_LIST, RPC_GET_SESSION_USAGE_STATS, RPC_GET_USER_TOKEN_USAGE, RPC_GET_DAILY_TOKEN_USAGE, RPC_GET_SESSION_USAGE_BUCKETS, SessionUsageStatsParams, DailyUsageParams, SessionUsageBucketsParams, EmptyParams, ThinkingModeParams } from '../core/rpc';
import { parseSessionUsage, SessionUsage, SessionUsageWire, parseUserUsage, parseDailyUsage, parseBuckets, UserUsage, UserUsageWire, DailyUsage, DailyUsageWire, UsageBucket, UsageBucketWire, bucketRequestCount, DAILY_DAYS_WINDOW, tzOffsetMinutesFor } from '../core/sessionstats';
import { TodoPayloadRow, removeTodoAt, renameTodoAt, todoPayloadRows, toggleTodoAt } from '../core/todos';
import { genuiPanelKey, genuiPayloadTooLarge } from '../core/genui';
import { WebSubAgentProgress } from '../core/chattypes';
import { EMPTY_BLOCKS } from '../core/render';
import { detailIterationOf, toolNeedsDetail } from '../core/toolmerge';
import { detailTargets } from '../core/toolfetch';
import { DetailFlightGate } from '../core/detailflight';
import { withAlpha } from '../core/bubble';
// 实况窗（Live View Kit）：判据/文案在 `core/liveview.ets`（纯逻辑，可脱机单测），
// 系统调用在 `components/LiveViewBridge.ets`（全仓唯一 `@kit.LiveViewKit` 引用点）。
import { LiveViewInput } from '../core/liveview';
import { LiveViewBridge } from '../components/LiveViewBridge';
// 本机 Push Token 静默登记（推送 Token 只能端侧取；设置界面由插件的
// `contributes.configuration` 经**通用渲染**生成 —— 这里**不写**任何设置 UI）。
import { PushRegState, registerPushToken } from '../core/pushreg';
import { isToolInProgress, toolStatusKind } from '../core/toolstatus';
import { t as i18nT } from '../core/i18n';

/**
 * stall 看门狗的"事件静默"阈值：超过它**没有任何 store 更新**才算真断流
 * （见 `checkLiveSignalStall`）。⛔ 不要用"有没有在飞内容"判 stall —— 迭代之间必然没有。
 */
const LIVE_STALL_SILENT_MS: number = 3000;
/** 本地 todo 编辑覆盖的存活时间：超过它一律以服务端快照为准（防无限期闩锁）。 */
const TODO_PENDING_TTL_MS: number = 3000;

/** 一个问题当前选中的答案（用类而非 Map/Record：ArkTS 下最稳，且能整体替换触发重渲染）。 */
class AskSelection {
  qid: string = '';
  labels: string[] = [];
  other: string = '';
  /**
   * 该题的**自由文本**（web `AskUserPanel.tsx:43 freeInputs`；优先级最高）。
   * ⛔ web 铁律：**每题恒有自由文本输入**（用户可以无视选项直接写）。
   */
  free: string = '';
}

/**
 * 抽屉会话列表的**分组渲染单元**（页面侧 VM）。
 *
 * ⛔ 为什么还要一层：`core/sessiongroup.ets` 的分组产物只带"分组/排序读到的字段"
 *   （`GroupSession`），而抽屉的行卡片要渲染 `label`/`running` 等**原始行字段**
 *   ⇒ 这里把 `SessionGroup` 与原始 `SessionItem` 配对（顺序仍由纯逻辑决定）。
 *   这样行体（原封不动的 `s: SessionItem` 渲染）**一个字都不用改**，也不需要把渲染字段
 *   塞回纯逻辑模块（保持 `core/` 只谈分组语义）。
 */
const PINNED_DEFAULT_VISIBLE: number = 5;

/** 抽屉列表扁平渲染行（1:1 对齐 Web `SessionList.tsx:FlatSessionRow`：主会话 / SubAgent / Fork 子会话 / 置顶展开开关）。 */
class DrawerRow {
  kind: string = 'item';
  key: string = '';
  session: SessionItem | null = null;
  isSubAgent: boolean = false;
  isForkChild: boolean = false;
  depth: number = 0;
  inPinnedGroup: boolean = false;
  hiddenCount: number = 0;
  pinnedExpanded: boolean = false;
  snippet: string = '';
}

class DrawerItemDataSource implements IDataSource {
  private items: DrawerRow[];
  private listeners: DataChangeListener[] = [];

  constructor(items: DrawerRow[]) {
    this.items = items;
  }

  replace(next: DrawerRow[]): void {
    this.items = next;
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i].onDataReloaded();
    }
  }

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): DrawerRow {
    if (index < 0 || index >= this.items.length) {
      return this.items[0];
    }
    return this.items[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const idx: number = this.listeners.indexOf(listener);
    if (idx >= 0) {
      this.listeners.splice(idx, 1);
    }
  }
}

class DrawerGroup {
  /** 组键（time = Chrono-Stream 桶名；path = 完整目录 / `__unset__`；status = 状态名）。 */
  key: string = '';
  /** 组标题（来自 `groupTitle`，不在页面里重写一套文案规则）。 */
  title: string = '';
  /** 完整路径（仅 path 分类且非 unset 时非空；原生端用作行内副标题消歧）。 */
  tip: string = '';
  /** 组成员（主会话原始行，顺序 = 纯逻辑给的顺序）。 */
  items: SessionItem[] = [];
  /** 组内扁平渲染行（含 SubAgent / Fork 子行及置顶折叠开关）。 */
  rows: DrawerRow[] = [];
  /** 虚拟化数据源（供 ListItemGroup 内 LazyForEach 按需创建/销毁可见行）。 */
  ds: DrawerItemDataSource = new DrawerItemDataSource([]);
}

/**
 * `set_goal` 的 RPC params（web `agent/api.ts:181-186`：`{channel, chat_id, objective}`）。
 * ⛔ 显式类而非对象字面量（ArkTS `arkts-no-untyped-obj-literals`）。
 */
class SetGoalParams {
  channel: string = '';
  chat_id: string = '';
  objective: string = '';

  constructor(channel: string, chatId: string, objective: string) {
    this.channel = channel;
    this.chat_id = chatId;
    this.objective = objective;
  }
}

/** `clear_goal` 的 RPC params（web `api.ts:236-241`：`{channel, chat_id}`）。 */
class ClearGoalParams {
  channel: string = '';
  chat_id: string = '';

  constructor(channel: string, chatId: string) {
    this.channel = channel;
    this.chat_id = chatId;
  }
}

/** `set_todos` 的 RPC params（web `api.ts:194-198`：`{channel, chat_id, todos}`，只发 text+status）。 */
class SetTodosParams {
  channel: string = '';
  chat_id: string = '';
  todos: TodoPayloadRow[] = [];

  constructor(channel: string, chatId: string, todos: TodoPayloadRow[]) {
    this.channel = channel;
    this.chat_id = chatId;
    this.todos = todos;
  }
}

/**
 * `set_cwd` 的 RPC params（web `agent/api.ts:168-177`：`{channel, chat_id, dir, force:true}`）。
 *
 * ⛔ `force:true` 不可省：服务端 `rpc_table.go:431-449` 据此走 `SetCWDForced`（**原样采纳**传入路径），
 *   否则会被既有 cwd / 自动推断值顶掉（用户要求原文：「我传的是什么路径就得是什么路径」）。
 */
class SetCwdParams {
  channel: string = '';
  chat_id: string = '';
  dir: string = '';
  force: boolean = true;

  constructor(channel: string, chatId: string, dir: string) {
    this.channel = channel;
    this.chat_id = chatId;
    this.dir = dir;
  }
}

/** `set_cwd` 的 RPC method 名（服务端 `agent/req_types.go:14`；⛔ 与 `set_goal` 等同址就地定义）。 */
const RPC_SET_CWD: string = 'set_cwd';

/**
 * **单个 live 迭代**的投递状态（生命周期严格等于一个迭代）。
 *
 * 旧实现把 `contentRev / lastDeliverAt / lastNonFollowAt / timer` 放在页面全局字段里，
 * 新迭代靠"重置"这些字段续命；一旦漏掉一次重置，新迭代就继承旧限频状态。
 * 这里改为**对象所有权**：迭代 key 变化 = 旧 lane 销毁（timer 一并 dispose），
 * 新 lane 是新对象，旧时间戳在物理上不存在，无法跨迭代存活。
 */
/**
 * 底部 42vh 留白跑道已吸收高度的 AppStorage 键：
 * 独立于页面 `@State`，让流式打字每次换行时只更新 5 行叶子组件 `RunwaySpacerView`，
 * 彻底消除换行瞬间触发整页 `Index.build()` 导致的掉帧。
 */
const RUNWAY_CONSUMED_KEY: string = 'xbotRunwayConsumedVp';
const RUNWAY_DIP_KEY: string = 'xbotRunwayDipCushionVp';

@Component
struct RunwaySpacerView {
  @Prop targetH: number = 280;
  @StorageProp(RUNWAY_CONSUMED_KEY) consumedVp: number = 0;
  @StorageProp(RUNWAY_DIP_KEY) dipCushionVp: number = 0;

  build() {
    Row()
      .width('100%')
      .height(
        Math.max(RUNWAY_MIN_FLOOR_VP, this.targetH - this.consumedVp)
        + Math.min(MAX_DIP_CUSHION_VP, Math.max(0, this.dipCushionVp)),
      )
  }
}

class LiveDeliveryLane {
  key: string = '';
  /** 已投递的内容代际（-1 = 尚未投递）。 */
  contentRev: number = -1;
  /** 可见态 400ms 限频的上次投递时刻。 */
  lastDeliverAtMs: number = 0;
  /** 高频限频的上次投递时刻。 */
  lastNonFollowAtMs: number = 0;
  /** 上次投递的在飞工具结构签名（工具出现/状态切换立刻直通，绝不被 100ms 文本限频吞掉 generating）。 */
  lastToolSig: string = '';
  /** 尾随补偿 timer；-1 = 无。 */
  timer: number = -1;

  constructor(key: string) {
    this.key = key;
  }
}

/**
 * 单个 turn 默认最多渲染多少个迭代。
 *
 * ⛔ 为什么必须限制：一个 turn 可能有**上千个迭代**（每次工具调用一个），若全部渲染 ——
 * 每个迭代还带完整 Markdown（含 Span/表格/代码块）—— 视口内外的 DOM 会瞬间上千，
 * 表现就是**卡到没法用 / 看起来"整个渲染错乱"**。Web 端同样的问题是用"迭代级窗口化"解决的
 * （见 xbot 仓库 docs/agent/gotchas-web-frontend.md）。这里先用**上限 + 手动展开**做等价保护。
 */
const MAX_ITER_VISIBLE: number = 16;
/** 子代理树：固定行高（⇒ 刷新/状态变化不改变布局高度）+ 每层树线槽宽。 */
const SUB_TREE_ROW_H: number = 44;
const SUB_TREE_RAIL_W: number = 16;
/** `cancelSpinHold` 的硬上限（ms）：底层 promise 无论如何都必须在此时限内收尾 spinner。 */
const CANCEL_HOLD_MAX_MS: number = 12000;

/**
 * 空态星形**圆形辉光**的直径（vp）。
 *
 * 为什么是"圆光"而不是 `.shadow`：`.shadow` 按**字形包围盒**渲染 —— 深色底上星形外面是
 * 一圈"圆角方盒"而非圆光（真机截图取证：亮区 x 恒为 556..763 的矩形）。改用径向渐变
 * （`radialGradient`，与登录页顶部光晕同一手段，见 `docs/DESIGN-SYSTEM.md §4`）裁成圆：
 * 中心 accent 辉光、边缘透明 ⇒ 是圆不是盒，且不随字形包围盒变形。
 * 尺寸取星形字号 52 的 ~2.7×（150）：足够铺开柔和过渡，又不至于把空态撑得太空。
 */
const STAR_GLOW_SIZE: number = 150;

/**
 * 诊断开关：登录后**自动**走查并上传所有页面截图。
 *
 * 为什么需要它：用户反馈"渲染错乱、完全用不了"时，可能**连 ⚙ 都点不到** ⇒
 * 交互式触发不可靠。置 true 后 App 会在登录后自行走查一遍（每页截图上传到服务端），
 * 供排查用。**排查完成应改回 false**（避免每次启动都上传）。
 */

/**
 * 本文件**唯一**的 `setTimeout` 调用点 —— 所有一次性延时都经此收敛。
 *
 * 为什么要收敛：性能预算 ⑦（`tools/perf/guard.sh`）计的是 **`setTimeout(` 调用点个数**（≤7），
 * 目的是防"定时器散落各处"。与本仓 `components/SettingsChannels.ets:663` 的同款做法
 * （那边也把 `setTimeout` 收成唯一出口）。返回定时器 id，供 `clearTimeout` 取消。
 */
function delay(fn: () => void, ms: number): number {
  return setTimeout(fn, ms);
}

// ── 分段控件（iOS segmented control）的**视觉**尺寸（用户 2026-10-12 亲报「那个项目/状态/时间 高度
//    太高了」）────────────────────────────────────────────────────────────────────────────
// 病根：此前把**命中盒**（`HIT_TARGET_MIN` = 44vp）直接当**视觉**高度用 ⇒ 轨道 44 + 上下内边距 = 48vp，
//   比 Apple 栏内控件（~32-36pt，见 iOS 分段控件/导航栏按钮）高出一大截，观感"笨重"。
// ⛔ 不能靠 `responseRegion` 负偏移外扩来"视觉小、热区大" —— 真机实测无效（本仓 GOTCHA）。
//    ⇒ 正解：**轨道画小（36）、命中外盒留大（44）**：选中芯 32 浮在 36 轨道里（Apple 的 28-in-32 同比例），
//    而每段的 `onClick` 落在 44 的布局盒上 ⇒ 视觉是 Apple 的、热区仍是 44。
/** 分段控件的视觉轨道高（vp）= 36。 */
const SEG_TRACK_H: number = SPACE_XXL + SPACE_XXS;
/** 分段控件选中芯（浮起 pill）高（vp）= 32 —— 与轨道留 2vp 内缩。 */
const SEG_PILL_H: number = SPACE_XXL;

/**
 * 会话行「运行中」状态点的**光晕半径**（vp）= 3（≈ web `boxShadow: 0 0 8px` ÷ density 3.386）。
 * 静态阴影 ⇒ 与"唯一在飞动效 = 光球"的口径不冲突（⛔ 不做呼吸/脉冲：那会进 `animateTo` 不透明度，
 * 触本仓门禁⑨ 的 B 级通道，且呼吸点会与光球抢注意力）。
 */
const DOT_GLOW_R: number = 3;

// ════════════════════════════════════════════════════════════════════════════
// 深链命令的页面落点（S1）—— 纯映射部分
// ════════════════════════════════════════════════════════════════════════════

/** composer 输入框的**焦点 id**（`input.focus` 命令靠它定位；⛔ 别在多处硬写这个字符串）。 */
export const COMPOSER_INPUT_ID: string = 'composer-input';

/**
 * 深链 `input.focus` 的**挂载后延迟**（ms）—— 让首帧先布局，`COMPOSER_INPUT_ID` 的 TextArea
 * 挂上了再聚焦。见 `dispatchCommand` 的 `COMMAND_INPUT_FOCUS` 分支（冷启动路径早于 `build()`）。
 */
export const FOCUS_AFTER_MOUNT_MS: number = 16;

/**
 * 设置分区**白名单** —— 真源 = `components/SettingsPanel.ets` 的 `SETTINGS_TAB_*` **导出**
 * （⛔ 不在此新造字符串；web 的 `settings.open?section=llm` 用的就是同一批小写名）。
 */
const SETTINGS_TABS: string[] = [
  SETTINGS_TAB_APPEARANCE, SETTINGS_TAB_TOOLS, SETTINGS_TAB_LLM, SETTINGS_TAB_AGENT,
  SETTINGS_TAB_STORAGE, SETTINGS_TAB_WEBUSERS, SETTINGS_TAB_ABOUT, SETTINGS_TAB_ACCOUNT,
  SETTINGS_TAB_DEVELOPER, SETTINGS_TAB_PLUGINS, SETTINGS_TAB_CHANNELS, SETTINGS_TAB_NOTIFY,
];

/**
 * `settings.open?section=<x>` → 设置面分区。
 * 未知 / 缺省 ⇒ `SETTINGS_TAB_APPEARANCE`（**默认首档**；⛔ 不把未知值硬塞进面板 —— 那会打开一个空面板）。
 */
function settingsTabFrom(section: string): string {
  for (let i: number = 0; i < SETTINGS_TABS.length; i++) {
    if (SETTINGS_TABS[i] === section) {
      return section;
    }
  }
  return SETTINGS_TAB_APPEARANCE;
}

/** 等待 ms 毫秒（冷启动自动登录的重试退避用）。 */
function sleepMs(ms: number): Promise<void> {
  return new Promise<void>((resolve: (v: void) => void) => {
    delay(() => {
      resolve();
    }, ms);
  });
}

/** 冷启动自动登录的最大尝试次数（首次 + 重试）。
 *  为什么要重试而不是直接掉回登录页：见 `bootstrap()` 里的注释（真机实测的"偶发登出"）。 */
const AUTO_LOGIN_ATTEMPTS: number = 3;

/** 把任意 catch 到的值变成可读文本（BusinessError 有 message/code；其它情况回落 JSON）。 */
function errText(e: Object): string {
  const err: BusinessError = e as BusinessError;
  const m: string = err.message !== undefined ? err.message : '';
  const c: string = err.code !== undefined ? `${err.code}` : '';
  if (m.length > 0) {
    return c.length > 0 ? `${m}（code ${c}）` : m;
  }
  const raw: string = JSON.stringify(e);
  return raw !== undefined && raw.length > 2 ? raw : '未知错误';
}

/**
 * 按 AskUser 载荷生成选择状态。
 * ⚠️ 模块级函数而非 `struct Index` 的 static 方法（ArkUI struct 的静态成员在真机上
 * 是 undefined，调用即 "undefined is not callable"）。
 */
function selectionsFor(ask: AskUserPrompt | null): AskSelection[] {
  const out: AskSelection[] = [];
  if (ask === null || ask.questions === undefined) {
    return out;
  }
  for (let i = 0; i < ask.questions.length; i++) {
    const q: AskQuestion = ask.questions[i];
    const sel: AskSelection = new AskSelection();
    sel.qid = q.id !== undefined ? q.id : `q${i}`;
    out.push(sel);
  }
  return out;
}

/**
 * todos 指纹（乐观覆盖层与同步**共用同一口径** —— 两处必须逐字一致，否则永不收敛）。
 * 模块级函数：ArkUI struct 的静态成员在真机上是 undefined。
 */
function todosFpOf(todos: readonly TodoItem[]): string {
  const parts: string[] = [];
  for (let i = 0; i < todos.length; i++) {
    parts.push(`${todos[i].status}#${todos[i].text}`);
  }
  return `${todos.length}|${parts.join(',')}`;
}

/**
 * markdown 解析缓存的一行摘要（**模块级函数**：ArkUI 的 struct 不是普通类，真机上静态成员会解析成
 * undefined —— 见 docs/ARKTS-GOTCHAS.md）。放在自检页是为了在真机截图上**证明**"整行反复重建
 * 不再反复解析几百 KB"这条优化确实在命中。
 */
function mdCacheText(): string {
  const st: MdCacheStats = mdCacheStats();
  const total: number = st.hits + st.misses;
  const rate: number = total > 0 ? Math.round(st.hits * 100 / total) : 0;
  return `md缓存 命中=${st.hits} 未命中=${st.misses}（命中率 ${rate}%）`
    + ` 占用=${Math.round(st.chars / 1024)}KB 条目=${st.entries}`;
}

/**
 * 该 `ScrollSource` 是否来自**用户输入** ——「是否跟随到底部」只允许被它翻转。
 *
 * 判据本体在 `core/listfollow.nextFollowBottom`（纯函数，脱机单测：`listfollow.test.ts`）；
 * 这里是**唯一的 ArkUI 胶水**（把 `ScrollSource` 映射成"是不是用户干的"），因为 core/ 不许
 * 引用 ArkUI 全局类型（run.sh 把 core/*.ets 当纯 TS 编译）。
 *
 * 程序滚动 = `SCROLLER` / `SCROLLER_ANIMATION`（`Scroller` 成员方法：`scrollEdge`/`scrollToIndex`）
 * 以及内容增删引起的钳位/索引回调 —— **绝不**能置位，否则"用户往上看历史"的意图被一次程序动作
 * 改写（真机 P0：点工具 pill 触发 store 变更 ⇒ syncFrom 的 scrollEdge(Bottom) 把视角拽到最下方，
 * 2026-10-11）。`EDGE_EFFECT` = Spring 过卷，是手指拉出来的 ⇒ 算用户输入。
 */
// ── 用户滚动意图标志（`onWillScroll` → `onScrollIndex` 一次性消费）────────────
/**
 * 「用户滚动意图」标志的推进 —— **只置位、不清位**（`core/listfollow.markUserScrollFrame` 的包装）。
 *
 * ⛔ 为什么不能"这一帧是程序滚动就清位"（上一版写法，真机缺陷）：
 *    流式期间**每帧都有程序滚动**（`shouldAutoScroll` 命中 ⇒ `scrollEdge(Edge.Bottom)`，
 *    打字机/工具 pill 每 ~50ms 长大一次）。用户手指上滑的序列是：
 *      ① `onWillScroll(DRAG/FLING)` → 置位；
 *      ② **在 `onScrollIndex` 之前**，一次流式自动滚动到达 ⇒ `onWillScroll(SCROLLER)`
 *         → 清位（**吃掉用户意图**）；
 *      ③ `onScrollIndex` 消费 ⇒ `userDriven=false` ⇒ `followBottom` 恒为 true
 *         ⇒ 自动滚动继续把视角拽回底部 ⇒ 用户**根本滚不动**（用户 2026-10-11 亲报）。
 *    清位只发生在 `onScrollIndex` 消费时（`nextFollowBottom` 之后立即复位）。
 */
function isUserScrollSource(src: ScrollSource): boolean {
  // ⛔ `EDGE_EFFECT` **不算用户输入**：SDK `component/enums.d.ts:3928-3936` 原文
  //    "Over scroll with EdgeEffect.Spring" —— 那是**弹性回弹动画帧**，不是用户手势。
  //    此前把它计入用户 ⇒ 贴底回弹/过滚动时置 `followBottom=false` ⇒「回到最新」药丸
  //    在**回弹期间闪现**、回正后才消失（用户 2026-10-12 亲报）。⛔ 别再把它加回来。
  return src === ScrollSource.DRAG || src === ScrollSource.FLING
    || src === ScrollSource.OTHER_USER_INPUT
    || src === ScrollSource.SCROLL_BAR || src === ScrollSource.SCROLL_BAR_FLING;
}

@Entry
@Component
struct Index {
  // ── 引导 / 登录 ────────────────────────────────────────────────────────────
  // `@Watch`：`booted` 变 true = 首帧内容就绪 ⇒ 通知开屏"可以撤了"（见 onBootedChanged）。
  @State @Watch('onBootedChanged') booted: boolean = false;
  @State loggedIn: boolean = false;
  @State errMsg: string = '';
  @State serverUrl: string = '';
  @State username: string = '';
  @State password: string = '';
  @State testing: boolean = false;
  @State testMsg: string = '';
  @State recentServers: string[] = [];

  // ── 应用内开屏（冷启动）────────────────────────────────────────────────────
  /**
   * 是否显示开屏 overlay。
   *
   * **初值 `false`**（用户口径「尽可能快，加载慢才展示动画」）：只在**迟滞**（`SPLASH_HYSTERESIS_MS`）
   * 到点**仍未就绪**时才由 `startSplash()` 置 `true`（快启动 ⇒ 从 T0 系统开屏**直接过渡到主界面**，
   * 开屏压根不出现）。热启动（进程存活、ability 再拉起）**不会重建本页** ⇒ 不会重开屏；
   * 若将来引入"页面级重建的热启动"，把 `splashLaunchKind` 换成 `LAUNCH_WARM` 即自动不显示。
   */
  @State showSplash: boolean = false;
  /** 自绘 in-app toast（单槽；`msg` 非空 = 可见）。唯一判据来源 = `core/toast.ets`（⛔ 不另立）。 */
  @State toastState: ToastState = emptyToast();
  /** SSE 全量录制开关（用户 2026-10-21：「日志旁边给个开关，dump 全 sse，一个不漏」）。 */
  @StorageLink('sseRecord') sseRecord: boolean = true;
  /** 详情拉取的 in-flight 合并闸门（共享并 await 同一 Promise，防止并发调用 0ms 跳过）。 */
  private detailInFlight: DetailFlightGate = new DetailFlightGate();
  /**
   * **拉详情失败待重试**的 `turn:iter` 集合（用户 2026-10-28：「永远禁止看不到详情」）。
   *
   * 为什么会有失败：`/api/iteration_detail` 读的是**已落库**的迭代 —— 回合进行中/刚提交的
   * 迭代可能 404（未落库），而用户在 busy 期间点开是常态 ⇒ 只拉一次就永远没有详情（"随机"
   * 的观感就是这么来的：早点点=空，晚点点=有）。
   * 策略：失败记账；**idle 边沿后的第一次状态更新**补拉一次（边沿触发，无定时器/无轮询）。
   */
  private detailMissed: Set<string> = new Set<string>();
  private detailRetrying: boolean = false;
  /** 「应用日志」浮层开关（用户 2026-10-16 要求「给一个看应用日志的窗口」）。 */
  @State showLog: boolean = false;
  /** 日志刷新计数（打开/清空时自增 ⇒ 让 `LogSheet` 的 ForEach key 变化、重建列表）。 */
  @State logTick: number = 0;
  /**
   * 底部栏（composer；含 `WidgetDock` 信息栏）的实测高度（vp）—— 供 `Toast` 让位，
   * 使提示浮在**输入框上方**而不是压住它（用户 2026-10-16 P0）。由 composer 容器
   * 的 `onAreaChange` 更新；初值给一个保守估计（首帧未布局时 toast 也不压输入框）。
   */
  @State composerBottomH: number = 76;
  /** 开屏阶段（T1→T2→T3）；唯一消费方是 `SplashOverlay` 的 `@Watch`。 */
  @State splashPhase: string = SPLASH_T1;

  // ── 聊天数据 ──────────────────────────────────────────────────────────────
  @State sessions: SessionItem[] = [];
  @State rows: ChatRow[] = [];
  @State busy: boolean = false;
  /**
   * 加载失败原因（网络/代理不通时最常见）。
   * 聊天页在"列表为空"时必须给出可读原因 + 重试，否则用户看到的就是一片空白，
   * 极易被误判为「渲染坏了 / 完全用不了」。
   */
  @State loadErr: string = '';
  @State currentChat: string = '';
  @State draft: string = '';
  @State hasMore: boolean = false;
  @State loadingMore: boolean = false;
  /** loadMore 期间标志：syncFrom 跳过 savedOffset 恢复（前面追加新行 → scrollToIndex 代替） */
  private loadingMoreRows: boolean = false;
  /**
   * 用户正在滚动（含惯性）——暂停打字机定时器。
   *
   * ⛔ 2026-10-20 P0 滚动粘滞修复：打字机 50ms setInterval（20Hz @State 更新）在流式期间
   *   持续运行 → 每 tick 重渲染 ListItem 内的 LiveTailView → 与滚动手势争抢主线程 → 粘滞+掉帧。
   *   修复：用户一动手滚动 ⇒ `userScrolling=true` ⇒ `paused` 变 true ⇒ 定时器停 → 滚动顺滑；
   *   `onScrollStop`（含惯性结束）⇒ `userScrolling=false` ⇒ 定时器恢复 → 打字机续上。
   *   ⚠️ 只在**真的变化**时写（`@State` 写入触发页级 build）：用户拖动每帧都进 `onWillScroll`
   *   ⇒ 同值短路 + 显式 `if (!this.userScrolling)` 防反复标脏。
   */
  @State userScrolling: boolean = false;
  /** 最近一次**用户**滚动帧的时间（看门狗：onScrollStop 丢失时 2s 后强制恢复）。 */
  private lastUserScrollAtMs: number = 0;
  /** 用户手指在列表上（onTouch Down→Up/Cancel）—— 用于在 scrollEdge(Bottom) 之前预判用户即将滚动 */
  userTouchActive: boolean = false;
  @State queue: QueueItem[] = [];

  /**
   * 会话列表的**渠道过滤**（空串 = 全部）。
   * ⚠️ 纯客户端派生（web `useSessionStore.activeChannel`）；过滤只作用于列表视图，
   *    绝不改 `channelForChat` 的"按会话取渠道"语义（真机事故：否则点开非 web 会话报
   *    `session not found`）。web 用 localStorage 持久化（`xbot:active-channel`），
   *    原生端本波未接线持久化（`core/config.ets` 不属本波可改文件）⇒ 进程内记忆。
   */
  @State activeChannel: string = '';
  /**
   * 抽屉分类的**本地首帧镜像**（`path`/`status`/`time`；`''` = 没存过）。
   *
   * 为什么要有它（用户 2026-10-12 亲报「侧边栏要能记忆上次选择的排序」）：分类的**真值**在服务端
   * settings（`web:session:category`，与 web 共读一份，读写都已核实通过），但那份要**登录后一次
   * 网络往返**才到页面 ⇒ 冷启后立刻开抽屉会先显示默认『项目』、随后跳到上次选择（观感 = "没记住"）。
   * 本地盘上镜像（`core/config.ets` 的 `sessionCategory`）让**首帧**即上次的选择；服务端值到达后
   * **服务端胜**（`sessionCategory()` 的优先级：服务端 > 本地镜像 > 默认）⇒ 跨设备一致。
   */
  @State localSessionCategory: string = '';
  /**
   * **会话面切换**的入场位移系数（`0` = 静息；切换瞬间置 `1` 再动画归零）。
   *
   * ⛔ 只动位移、绝不动不透明度：静息态恒为 0 ⇒ 动画即使被打断，内容仍在原位、**完全可读**
   * （本仓血债「可读性不能是动画的函数」+ 门禁 ⑨）。位移值 = 底座 `MOTION_SESSION_SWITCH_SLIDE_VP`。
   */
  @State switchSlide: number = 0;

  /**
   * rewind（编辑并重发）的当前编辑目标 —— 非空即处于"编辑态"。
   * 保存 row.id / 该 user 行的 turnID / **原始**正文（用于在新鲜历史里定位 DB id，
   * 用户编辑后的新正文由 `draft` 承载）。
   */
  /**
   * rewind 编辑目标 = **只存行 id**（`core/rowquery.rowById` 用时查 `turnID`/`content`）。
   * ⛔ 曾另有 `rewindEditTurnID` + `rewindEditOriginal` —— 同一行**三个来源**、三处须同步（脆）⇒ 收敛掉。
   */
  @State rewindEditRowId: string = '';

  // ── 弹层 ──────────────────────────────────────────────────────────────────
  @State @Watch('onDrawerChanged') showDrawer: boolean = false;
  @State drawerDragX: number = 0;
  private drawerOpenChatFp: string = '';
  // ── 新建会话（web `NewSessionDialog` 等价弹层：工作目录 + 最近目录候选）─────────
  /** 弹层开关。 */
  @State showNewSession: boolean = false;
  /** 工作目录输入（空 = 不设 cwd，用服务端默认 —— 与原生既有行为一致）。 */
  @State newSessionPath: string = '';
  /**
   * 最近目录候选的**渲染快照**（打开时从 settings 解析一次；删除后同步更新）。
   * ⚠️ 用独立 @State 而非每次读 settings：删除要立刻反映到界面（同 web 的 `setRecentWorkDirs`）。
   */
  @State newSessionDirs: string[] = [];
  /** 会话名称输入（web `NewSessionDialog.tsx:73-79`；空 ⇒ 不发 label 字段，服务端自动生成）。 */
  @State newSessionLabel: string = '';
  /** 路径自动补全下拉：候选（`listFs` 结果经 `filterChildDirs`）/ 加载中 / 是否展开（web `PathPicker`）。 */
  @State nsPathDirs: FsEntry[] = [];
  @State nsPathLoading: boolean = false;
  @State nsPathOpen: boolean = false;
  /**
   * 抽屉里**已折叠的分组键**（`collapseKey(category, groupKey)` 形态）。
   *
   * ⚠️ 与 web 的差异（**有据**）：web 把折叠态持久化在 `localStorage`
   *   （`useSessionStore.ts` 的 `loadCollapsedGroups/persistCollapsedGroups`）。原生端没有 localStorage，
   *   而"新增一个持久化键"需要动 `core/settings.ets`（本波禁改）⇒ 只做**进程内**记忆
   *   （切会话/刷新列表不丢；杀进程后重置）。语义与 web 一致，仅持久化范围不同。
   */
  @State collapsedGroups: string[] = [];
  @State showQueue: boolean = false;
  @State showPlugins: boolean = false;
  // ── 技能管理（目标④）——页面独占所有权；组件只收 @Prop ──────────────────────
  @State showSkills: boolean = false;
  @State skills: SkillItem[] = [];
  @State skillsLoading: boolean = false;
  @State skillsError: string = '';
  /** 阅读态：技能名非空 ⇒ 面板切到 `SKILL.md` 视图。 */
  @State skillViewName: string = '';
  @State skillViewText: string = '';
  @State skillViewLoading: boolean = false;
  // ── 文件管理（目标④）——页面独占所有权；组件只收 @Prop ──────────────────────
  @State showFiles: boolean = false;
  @State fmDir: string = '/';
  @State fmEntries: FsFileEntry[] = [];
  @State fsLoading: boolean = false;
  @State fsError: string = '';
  /** 隐藏文件开关（`/api/fs/list` 的 `show_hidden`）—— 跨开关面板保留（用户偏好级）。 */
  @State fsShowHidden: boolean = false;
  @State fsPreviewPath: string = '';
  @State fsPreviewText: string = '';
  @State fsPreviewLoading: boolean = false;
  @State fsPreviewIsImage: boolean = false;
  @State fsPreviewImageUrl: string = '';
  /** 预览语言（`/api/fs/read` 的 `language`；代码预览据此选 Prism4j 语法）。 */
  @State fsPreviewLanguage: string = '';
  /**
   * 预览通知（非空 ⇒ 面板显示居中通知态，**不显示正文**）。
   * 用于「二进制文件」「未连接服务端」「读取失败」—— 这些**不是文件内容**
   * （旧实现把它们塞进正文 Text ⇒ 看着像文件真的写着那句话）。
   */
  @State fsPreviewNotice: string = '';
  /**
   * ── 递归搜索（`/api/fs/search`）───────────────────────────────────────────────
   * 触发是**手动**（过滤框回车）而不是输入防抖：性能预算里 `setTimeout` 只剩 1 处余量，
   * 且服务端是**同步递归 walk**（`searchDir` 深度优先、最多 `maxSearchLimit` 条）⇒ 每键一搜会打爆响应。
   * `fsSearchActive` = 搜索态（面板据此切列表/空态文案）；清空查询 / 切目录 / 刷新都会退出它。
   */
  @State fsSearchActive: boolean = false;
  @State fsSearchQuery: string = '';
  @State fsSearchItems: FsSearchEntry[] = [];
  @State fsSearchLoading: boolean = false;
  @State fsSearchError: string = '';
  @State showSelfCheck: boolean = false;
  /** 各页版面几何的**屏幕可见文本**（无需网络：截一张图即可把数值带给我） */
  /**
   * 「是否跟随到底部」—— 它是**用户意图标志**（= web 的 `!userScrolledUp`），**不是位置快照**。
   *
   * ⛔ 只由**用户输入**翻转（`onWillScroll` 的 `ScrollSource`，判据见 `isUserScrollSource`）：
   *   程序滚动 / 内容增删引起的**钳位与索引回调**一律不置位。上一版把它写成"最后可见项 == 末项"
   *   的**位置快照**，由 `onScrollIndex` 无条件双向赋值 ⇒ live 行在飞⇄折叠、busy 占位符进出、
   *   行窗口放开会改变项数，ArkUI 重排时的钳位/索引回调会把它**误置 true 并粘住**，之后任意
   *   一次 store 变更（流式事件、或**点工具 pill** 触发的 `fetchIterationDetail`）就
   *   `scrollEdge(Bottom)` ⇒ 真机 P0"有时候点击工具 pill 自动把视角跳到最下方"（2026-10-11）。
   *
   * 与 xbot Web 端既有铁律一致（所有 GotoBottom 调用由 !userScrolledUp 守卫）。
   */
  @State followBottom: boolean = true;

  /**
   * 上一次**滚动停止**时是否已在末尾（`Scroller.isAtEnd()` 的页面缓存）。
   * 用途 = 「回到最新」药丸的**贴底位置闸门**（压制 `EdgeEffect.Spring` 弹性过滚动期间的**闪现**）。
   * ⛔ 为什么不直接调 `isAtEnd()`：**弹性过滚动期间它判假**（2026-10-12 实测：过滚动瞬间药丸
   *   照闪、回正才消失）⇒ 只有在**滚动停止**时采样才稳定。见 `core/indicators.ets:showsJumpToLatest`。
   */
  @State atEndUi: boolean = true;
  /** 发送后的底部留白跑道（对齐 Web `MessageList.tsx` 42vh runway cushion）。 */
  @State runwayChatId: string = '';
  /** 当前发送跑道是否经历过切后台/离开应用（回前台若回合已落盘则立即清掉过期跑道，防残留大段空白）。 */
  private runwayPausedInBg: boolean = false;
  /** 消息列表可视高度（vp），用于计算 42vh 留白跑道。 */
  @State listViewportH: number = 0;
  /** 非响应式实时行高缓存（供 onAreaChange 精确计算换行增量，零整页重建开销）。 */
  private liveRowHeightRaw: number = 0;
  /** 单调高水位线（防迭代交接瞬间短暂缩高导致 List 向下钳位抖动）。 */
  private liveRowHighWaterH: number = 0;
  /** 当前跟踪的 live 行 id（新 turn 自动重置高水位与跑道基线）。 */
  private liveRowTrackId: string = '';
  /** 流式单向向上滚动的单调递增目标 yOffset（-1 = 未激活）。 */
  private streamTargetY: number = -1;
  /** 高速流式换行期间合并待滚动的像素增量（防高频打断缓动曲线造成卡顿）。 */
  private streamScrollPendingDy: number = 0;
  /** 合并像素增量的尾随刷新定时器句柄（-1 = 无）。 */
  private streamScrollTimer: number = -1;

  /**
   * 「程序滚到底」的**就地操作抑制窗**结束时刻（毫秒；0 = 无抑制）。
   *
   * ⛔ 为什么还需要它（真机 P0，2026-10-11 用户报"点击最后一个迭代里的工具会自动滚到最下方"）：
   *   `followBottom` 只表达"用户**愿意**跟随新内容"，**无法区分**"尾部真的长出新内容"与
   *   "用户在原地展开了一张卡片" —— 后者同样会改行指纹（`rev` 自增）：点工具 pill ⇒
   *   `toggleTool` ⇒ 异步 `fetchIterationDetail` ⇒ store 变更 ⇒ 若无条件 `scrollEdge(Bottom)`，
   *   展开后更高的卡片会把用户刚点的那颗 pill **顶出视口**（"我点一下，视角被抢走"）。
   *   ⇒ 用户**自己发起**的就地内容变化（展开/折叠工具详情），在 `FOLLOW_SUPPRESS_MS` 窗内
   *   **不许**程序滚动（流式新增不受影响：它不经过这里）。
   *   判据本体在 `core/listfollow.shouldAutoScroll`（纯函数，脱机单测 + mutation 自证）。
   */
  private followSuppressUntilMs: number = 0;

  /**
   * 本帧的滚动是否来自**用户输入**（`onWillScroll` 置位、`onScrollIndex` **一次性消费**）。
   * 非 @State：只作判据传递，不驱动渲染。
   */
  private userScrollFrame: boolean = false;

  /**
   * **最近一帧** `onWillScroll` 的滚动是否来自用户输入（每次 `onWillScroll` 覆写）。
   *
   * 为什么单有 `userScrollFrame` 不够（用户 2026-10-12 真机亲报：「思考中数字滚动的时候，
   *   用户滚开会立马被拉回最下方」）：`userScrollFrame` 是**单布尔**，**任一**索引回调都会消费它；
   *   流式期间程序滚动（`scrollEdge(Bottom)`，打字机每帧触发）与用户拖动**交错** ⇒ 程序滚动的
   *   `onScrollIndex` 会**抢先消费**用户刚置的 flag，且此刻 `end` 恰为 `itemCount-1`
   *   ⇒ `followBottom` 被判回 `true` ⇒ 用户被拽回底部。
   *   ⇒ 本字段让 `onScrollIndex` 只在**本帧确属用户滚动**时才判定"是否恢复跟随"
   *   （web `MessageList.tsx` 的 `onWheel → pauseFollowing()` + `checkBottomAndResume()` 同构：
   *   程序滚动**绝不**改写用户意图）。
   */
  private lastScrollWasUser: boolean = false;

  /** 首屏渲染的行窗口（避免一次性构建几十行；点上方的「显示更早」按批放开） */
  @State rowLimit: number = MAX_ROWS_VISIBLE;

  /**
   * 列表第一个**可见列表项**下标（`onScrollIndex` 的 `start`）—— 供「用户消息导航」算当前锚点。
   * ⚠️ 它是**列表项**下标（含可选的「加载更早」头项 + busy/live 尾项），不是行下标；
   *    换算见 `navActiveSeq()`。
   *
   * ⛔ **刻意不是 `@State`**（2026-10-15 性能修复）：它每次滚动索引变化都被写，
   *    若是 `@State` ⇒ **每次滚动都让整页 build 重跑**（连带重算锚点/重拷正文、重跑全部
   *    `pal()` 分配）⇒ 掉帧且随历史变长而变重（用户亲报「固定历史还会掉帧」）。
   *    它只在**命令式**逻辑里被读（`insertRows` 的 prevTop / `navActiveSeq` 的换算），
   *    **不参与渲染** ⇒ 普通字段即可。渲染真正需要的只有 `navSeq`（见下）。
   */
  private listStart: number = 0;
  /** 列表最后一个可见列表项下标（普通字段，供平滑落底判断是否距底部过远）。 */
  private listEnd: number = 0;
  /** 流式平滑跟随节流戳（ms），防止 60fps 帧高频打断原生缓动曲线。 */
  private lastGentleScrollMs: number = 0;

  /**
   * 「用户消息导航」当前锚点序号（1-based；0 = 无）—— **渲染用**的唯一滚动状态。
   *
   * 与 `listStart` 的关键差别：**只在序号真的变化时**才写（`onScrollIndex` 里 `if (seq !== …)`）
   * ⇒ 绝大多数滚动帧**零页级状态写入** ⇒ 零整页 build（滚过锚点边界才更新一次）。
   */
  /**
   * 当前用户消息导航序号（1-based；0 = 无）—— **仅供页面做"值是否变化"的判定**（普通字段）。
   *
   * ⛔ 2026-10-15（用户实录「加载完毕后滚动就掉帧」「感觉是列表太长」）：**不许**把它写成
   *    页级 `@State`。写 `@State` ⇒ 每跨过一个用户消息锚点就整页 `build()` 重跑；而页面 build
   *    里的 `LazyForEach` 要按数据源行数（= 行窗口 `rowLimit`，**随"加载更早"逐次变大**）做
   *    重复 diff ⇒ **历史越长、窗口越大，滚动越掉帧**。真源改为 AppStorage（键见
   *    `MessageNav.NAV_ACTIVE_SEQ_KEY`）：`MessageNav` 用 `@StorageProp` 自己订阅 ⇒ 写入只通知它。
   */
  private navSeq: number = 0;

  /** 锚点表记忆化（按 `this.rows` **对象恒等**；见 `core/msgindex.ets:AnchorsMemo`）。 */
  private navMemo: AnchorsMemo = new AnchorsMemo();

  // ── 附件（web 有、原生原先没有：发文件/图片）──────────────────────────────
  /**
   * 附件列表（支持多选 + 逐条状态）。上传是并发的：**按 uid 回填，不按下标**。
   * 只有 done 的才会进发送载荷；有 uploading 时禁止发送（否则发出没有 key 的空附件）。
   */
  @State attachments: AttachItem[] = [];

  // ── 会话状态栏（todos / goal / token 用量 / cwd）──
  @State showStatus: boolean = false;
  @State showReview: boolean = false;
  @State reviewTurnLabel: string = '';
  @State reviewTurnID: number = 0;
  @State reviewFiles: TurnChangedFile[] = [];
  @State reviewTotalAdded: number = 0;
  @State reviewTotalRemoved: number = 0;
  @State reviewFocusPath: string = '';
  @State showV6Hub: boolean = false;
  @State showArtifactReader: boolean = false;
  @State activeArtifactId: string = '';
  @StorageLink(HANDOFF_SHEET_OPEN_KEY) showHandoffSheet: boolean = false;
  @StorageLink(HANDOFF_SHEET_BODY_KEY) handoffSheetBody: string = '';
  @StorageLink(HANDOFF_SHEET_ITER_KEY) handoffSheetIter: number = 0;
  @StorageLink(HANDOFF_SHEET_TS_KEY) handoffSheetTs: string = '';
  @State v6HubTab: number = 0;
  @State v6HubLoading: boolean = false;
  @State v6HubHint: string = '';
  @State v6Asks: V6AskCard[] = [];
  @State v6Artifacts: V6Artifact[] = [];
  @State v6Comments: V6ReviewComment[] = [];
  @State v6Branches: V6LineageBranch[] = [];
  @State v6SideSessions: V6LineageBranch[] = [];
  @State sessionMode: string = 'normal';
  @State showMemory: boolean = false;
  @State memoryLoading: boolean = false;
  @State v6Memories: V6MemoryItem[] = [];
  /** LLM 选择栏（订阅/模型/上下文上限；服务端权威值） */
  @State showModel: boolean = false;
  @State llmCfg: LlmConfig | undefined = undefined;
  /**
   * 模型列表**三态**（加载中 / 加载失败 / 已加载但空）—— 镜像 `store.llmConfigState`/`llmConfigError`
   * 的**真结果**（由 `syncFromStore` 同步）。判据/渲染同源：`core/llmfmt.ets:modelPanelStatus`。
   * ⛔ 旧实现只判 `llmCfg === undefined` ⇒ 拉失败**永久转圈**。
   */
  @State llmCfgState: string = 'idle';
  @State llmCfgError: string = '';
  @State ctxInput: string = '';
  /** 正在切换的模型条目（显示 loading，防连点） */
  @State modelBusy: string = '';
  /** 思考模式当前档位（step 0..3；web composer `ThinkingModeControl` 同语义）。 */
  @State thinkStep: number = 1;
  /** 思考模式写入中（防连点，同 `modelBusy` 口径）。 */
  @State thinkBusy: boolean = false;

  /**
   * 发送模式：`queue`（排队）| `interrupt`（⚡ 插话）。
   * busy=false 时**必须自动复位**（Web gotcha：否则用户以为在发普通消息，实际插进了别人的回合）。
   */
  @State sendMode: string = MODE_QUEUE;

  // 输出搜索结果（MessageNav 搜索框的回填）：只在打字时写（rowSearchHits 纯函数）。
  // ⛔ 与服务端搜索（:925 searchHits/SearchHitsSheet）是**两条链**：本地即时过滤 vs 网络 API
  //    —— 独立状态（rowHits），绝不共写（共写会互相污染对方面板）。
  @State rowHits: RowHit[] = [];

  /**
   * 取消按钮的**最短转圈驻留**窗口（§21.122bs）。
   *
   * 真机量化：本地 `/api/cancel` 非阻塞派发 ⇒ 点停止后 ≤115ms 按钮已收束，而设备侧最快截图量具
   * 周期就是 115ms/帧 ⇒ 用户**看不到**那一下 spin（用户要求②「cancel 按钮 spin 一下」形同没做）。
   * ⇒ 请求返回后补足到 `CANCEL_SPIN_MIN_MS`（见 `core/composer.spinHoldRemainingMs`）。
   * ⛔ **只**延后按钮自己的视觉收束，**不**推迟会话 idle（乐观 idle 仍在请求成功那一刻发生）。
   */
  @State cancelSpinHold: boolean = false;
  /** `cancelSpinHold` 的**硬看门狗**（-1 = 无）。保证底层 promise 永不 settle 时按钮也会退出转圈。 */
  private cancelHoldTimer: number = -1;

  // ── P11 输入体验（多行 / 补全 / 震动）──
  /** 当前正在输入的 `/` 或 `@` token（空 = 不显示补全） */
  @State cmdToken: string = '';
  /** 命令候选 */
  @State cmdItems: CommandItem[] = [];
  /** 文件候选（`@` 触发） */
  @State fsEntries: FsEntry[] = [];
  /** 当前列目录（继续下钻用） */
  @State fsDir: string = '/';
  /** 候选浮层的**选中索引**（0 基；`↓`/`↑` 环绕推进，接受键取它）。对齐 web `useCompletion.ts:157`。 */
  @State cmdSel: number = 0;

  // ── P9 设置（服务端权威：/api/settings；与 web 共用同一份偏好）──
  /**
   * 设置面（`components/SettingsPanel`，全屏）的**唯一**浮层开关。
   * ⚠️ 它**不进** `core/overlays.OverlayState`（那是给别人用的封闭枚举）—— 由 `onBackPress`
   *    在既有浮层栈之前优先关闭（见该方法），语义与"最上层浮层"一致。
   */
  @State showSettingsPanel: boolean = false;
  /** 系统通知授权状态（**只读系统真值**，不本地另记；由设置面板的开关展示）。 */
  @State notifyOn: boolean = false;
  @State settings: Record<string, string> = {};
  /** 是否已把"思考默认展开"应用过一次（避免每次同步都覆盖用户手动切换） */
  private reasoningDefaultApplied: boolean = false;

  // ── P8 面板（定时任务 / 后台任务 / 子代理 / Runner）──
  @State showPanels: boolean = false;

  /** cron | tasks | subs | runners */
  @State panelTab: string = 'cron';
  @State cronTasks: CronJob[] = [];
  @State bgTasks: BgTask[] = [];
  /**
   * 快赢 3（2026-10-17）：后台任务列表「只看运行中」过滤开关。
   * 默认 `true` = 对齐 web（`useTasks.ts:86` 只显 isRunningBgTask）；关掉 = 全量历史
   * （354 条的「事后查错」原生详情层是超集，⛔ 不砍——审计 pitfalls）。
   */
  @State panelBgOnlyRunning: boolean = true;
  /**
   * 快赢 1（2026-10-17）：终端 live 状态（tid ⇒ `status|exitCode` 复合串）——由
   * `TerminalSheet` 的 `onStatus` @Watch 上抛；列表行按此取 tone（此前恒 muted 灰点，审计病灶①）。
   */
  @State terminalLive: Map<string, string> = new Map<string, string>();
  /** #7-1：已消费的 bg_task_output 序号（store.lastBgOutputSeq 比对——增量不漏不重）。 */
  @State lastBgOutputSeen: number = 0;
  // 后台任务详情（用户点名「任务管理做的很差」：看不到输出、杀不掉 ⇒ 点列表行打开详情）
  @State showTaskDetail: boolean = false;
  @State taskDetailId: string = '';
  @State taskDetailTitle: string = '';
  @State taskDetailStatus: string = '';
  @State taskDetailMeta: string = '';
  @State taskDetailOutput: string = '';
  @State taskDetailRunning: boolean = false;

  /**
   * #7-1（2026-10-17）：bg_task_output SSE 增量 → 详情输出**尾追加**（web
   * `BackgroundPanel.tsx:159-172` 同款——此前仅 2s 轮询全量刷，长命令输出滞后一拍）。
   * 50KB 尾截断对齐 web `BackgroundPanel.tsx:97-102`；坏帧静默丢弃（SSE 主链路同口径）。
   */
  private appendBgOutput(raw: string): void {
    if (!this.showTaskDetail || this.taskDetailId.length === 0) {
      return;
    }
    try {
      const obj: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
      const tid: string = typeof obj['task_id'] === 'string' ? obj['task_id'] as string : '';
      const delta: string = typeof obj['content'] === 'string' ? obj['content'] as string : '';
      if (tid !== this.taskDetailId || delta.length === 0) {
        return;
      }
      const merged: string = this.taskDetailOutput + delta;
      const MAX_OUT: number = 51200;
      this.taskDetailOutput = merged.length > MAX_OUT ? merged.substring(merged.length - MAX_OUT) : merged;
    } catch (_e) {
      // 坏帧静默丢弃
    }
  }
  // 定时任务详情（web `TasksPanel.tsx:120-172` 展开区对齐）：cron 行**点开看全文**（此前只复制一行摘要，
  // 多行提示词被主行 `maxLines(1)` 截断 ⇒ 正文永久不可见）。
  @State showCronDetail: boolean = false;
  @State cronDetailMessage: string = '';
  @State cronDetailSchedule: string = '';
  @State cronDetailNext: string = '';
  @State cronDetailTarget: string = '';
  @State cronDetailCreated: string = '';
  @State cronDetailId: string = '';
  @State runners: RunnerRow[] = [];
  @State subagents: SubAgentRow[] = [];
  /** 全量子代理（含 idle）+ 层级深度：面板「代理」tab 的真源（2026-10-26 用户要求）。 */
  @State subagentsAll: SubAgentRow[] = [];
  @State panelBusy: boolean = false;
  /**
   * 「面板待刷新」标志（15g）：`refreshPanel()` 在**上一次拉取还在飞**时被调用 ⇒ 记下待刷新，
   * 等当前这次结束再为**当前** tab 补一次。⛔ 不许退回"直接 return 丢掉请求"的写法（真机实证见
   * `refreshPanel` 内注释：切 tab 后列表停在空态，而后端同一会话有 48 条）。
   */
  private panelRefreshQueued: boolean = false;
  // 终端（PTY）—— 用户点名「终端做的很差」：原生此前 **0 消费**（`/api/terminal` 前缀 + `/ws/terminal`）
  @State terminals: TerminalInfo[] = [];
  @State showTerminal: boolean = false;
  @State termTid: string = '';
  @State termCwd: string = '';

  // ── P7 会话管理（搜索 / 排序 / 分支）──
  /** 抽屉里的本地筛选词（只过滤显示，不打断会话） */
  @State sessQuery: string = '';
  /** 搜索框是否获得焦点（驱动边框高亮动画） */
  @State searchFocused: boolean = false;
  @State drawerSearchOpen: boolean = false;
  @State hasNewer: boolean = false;
  @State loadingNewer: boolean = false;
  private loadingNewerRows: boolean = false;
  private loadNewerCooldownUntilMs: number = 0;
  private jumpingOutline: boolean = false;
  /** 碎片跳转网络请求进行中：阻止中间帧 `syncFrom` 以旧 `rowLimit` 抢先刷新列表并触发 `onScrollIndex(0)` 二次加载。 */
  private jumpFetchInFlight: boolean = false;
  /** 程序跳转/切会话/分页保位后短期压制自动分页，杜绝 `onDataReloaded` 首帧误触 `loadMore`/`loadNewer`。 */
  private suppressAutoPageUntilMs: number = 0;
  /** 单调递增的跳转/锚点保位序号（新跳转或用户触摸立即作废旧定时器的补偿）。 */
  private activeJumpSeq: number = 0;
  private pendingJumpTimers: number[] = [];
  @State outlineTurns: HistoryTurnOutline[] = [];
  @State outlineHasMore: boolean = false;
  @State sessionsHasMore: boolean = false;
  @State sessionsArchivedCount: number = 0;
  @State sessionsArchivedFilter: string = 'exclude';
  @State sessionsWorkDirFilter: string = '';
  @State sessionsProjects: SessionProjectStat[] = [];
  @State loadingMoreSessions: boolean = false;
  @State pinnedExpanded: boolean = false;
  /** 跨会话服务端全历史搜索命中（`POST /api/sessions/search`） */
  @State sessSearchHits: SessionSearchHit[] = [];
  @State sessSearchLoading: boolean = false;
  private sessSearchTimer: number = -1;
  private sessSearchSeq: number = 0;
  /** 打开「⋯」操作菜单的会话 id（空=关闭） */
  @State sessMenuId: string = '';
  /** 删除二次确认的目标 id */
  @State sessConfirmDelete: string = '';
  /** 会话内消息搜索结果 */
  @State searchHits: SearchHit[] = [];
  @State searchBusy: boolean = false;
  @State showSearchHits: boolean = false;

  // ── 长按菜单（P5 消息操作：消息 / 迭代 / 工具 / 链接）──
  @State ctxOpen: boolean = false;
  /** user | row | iter | tool */
  @State ctxKind: string = '';
  @State ctxRowId: string = '';
  @State ctxIter: number = 0;
  @State ctxTool: string = '';
  /**
   * **工具组**菜单的项集入参（`ctxKind === 'tools'`）—— 在**开菜单那一刻**由 `ctxIteration()`
   * 派生（判据 = `core/ctxmenu.toolsMenuItems`）；与 `MenuSheets` 的 3 个 `@Prop` 对齐。
   */
  @State ctxToolNames: string[] = [];
  @State ctxToolHasText: boolean[] = [];
  @State ctxToolsAllHasText: boolean = false;
  @State usage: TokenUsage | undefined = undefined;
  @State cwd: string = '';
  @State todos: TodoItem[] = [];
  /**
   * Goal 横幅的**字符串数据源**（web `MessageInput.tsx:694` 的 `goal.objective`/`goal.status`）。
   *
   * ⛔ **单一口径**（`docs/WEB-ALIGNMENT.md §13.3`：同一状态只能有一处判据）：状态栏
   *   `goalLine()` 与「详情」gating 都读这里 —— 曾经它们读 `store.goal`
   *   （`core/types.ets` 的 `GoalInfo{text,status}`，字段名不符协议 `{objective,status}`，
   *   且 `store.ets` 无赋值点）⇒ `goalLine()` **恒空** ⇒ 只有 goal、没有 todo 的会话
   *   「详情」入口消失。现从**权威的归一化进度快照** `store.liveProgress().goal`（字段名正确）
   *   取串，绕开两个同名 `GoalInfo` 的命名碰撞。
   */
  @State goalObjective: string = '';
  @State goalStatus: string = '';
  /**
   * 顶栏**原生**「迭代指标」徽章文案（插件 `xbot.iteration-stats` 的 `status_bar_right` 视图）。
   *
   * ⛔ **必须经 `@State` 投影**（2026-10-12 真机实锤缺陷）：此前头部 builder **直读**
   *    `store.liveProgress().streamStats`（非响应式）⇒ 头部只在 `busy`/`currentChat`/
   *    `nativeCatalog` 变化时重渲，而 `busy` 在回合**开始**那一刻就置 true（此时
   *    `stream_stats` 尚为 0）⇒ 之后指标有了**却没有重渲触发** ⇒ 徽章**恒为空**
   *    （真机实测：流式中全页 0 处 `t/s`，而 web 同期显示 `190t/s · 930ms`）。
   *    ⇒ 唯一正解 = 在更新通路 `sync()` 里投影（同 `goalObjective`/`todos`/`widgetContent`），
   *    头部只读本 `@State`；取值判据仍在 `core/pluginviews.ets:iterStatsText`。
   */
  @State iterStatsBadge: string = '';
  /**
   * 忙碌占位行的**阶段**（`ProgressSnapshot.phase`）—— `core/indicators.ets:busyLabel` 的输入。
   *
   * ⛔ **必须经 `@State` 投影**（与 `iterStatsBadge` 同因，2026-10-12）：占位行曾在 builder 内
   *    直读 `store.liveProgress().phase`（非响应式）⇒ 只在建行那一刻采样；压缩开始时页面级
   *    `@State` 不一定变化 ⇒ **行不重渲** ⇒ 压缩期仍显示「思考中…」，与 web
   *    （`MessageList.tsx:1679-1686` 按 phase 二选一）分叉。
   */
  @State busyPhase: string = '';
  @State busyRetryText: string = '';
  private retryTickTimer: number = -1;
  /**
   * 「正在添加目标」内联输入（web `MessageInput.tsx:695-726` 的 `addingGoal`）——
   * 由 `TodoPanel` 的 🎯 按钮打开；输入非空并回车/失焦 ⇒ `set_goal`。
   */
  @State addingGoal: boolean = false;
  /** 添加目标的草稿（web `MessageInput` 的 `goalDraft`）。 */
  @State goalDraft: string = '';
  /**
   * live 行 SubAgent 树的**页面 @State 镜像** —— 与 `liveText`/`liveBlocks` 同款值投递
   * （行对象就地更新 ⇒ 引用恒定 ⇒ 组件读它不产生值变化 ⇒ 树不刷新）。
   */
  @State liveSubAgents: WebSubAgentProgress[] = [];

  @State geoText: string = '';
  @State geoRunning: boolean = false;
  @State auditing: boolean = false;
  @State auditLog: string = '';
  @State renamingId: string = '';
  @State renameText: string = '';

  // ── AskUser ───────────────────────────────────────────────────────────────
  @State askUser: AskUserPrompt | null = null;
  @State askSelections: AskSelection[] = [];
  @State askBusy: boolean = false;

  // ── 插件 / ArkWeb 面板 ────────────────────────────────────────────────────
  /** 能力面板的插件行（`PluginCatalogItem` ⇒ 行才画得出 description/version/state 层次）。 */
  @State plugins: PluginCatalogItem[] = [];
  /** 能力面板三态（判据在 `core/pluginview.ets:pluginPanelStatus`）：加载中 / 已可读化的失败原因。 */
  @State pluginPanelLoading: boolean = false;
  @State pluginPanelError: string = '';
  @State panelUrl: string = '';
  /**
   * GenUI（`display_html`）面板 URL **缓存**（`genuiPanelKey(code)` → `/s/<token>` 绝对地址）。
   *
   * 为什么：面板"免点击直接展示"后卡片会被反复挂载（列表复用/滚动重建）⇒ 每次挂载都
   * `POST /api/share/create` 会**制造一堆垃圾分享**。按源码键缓存 ⇒ 同一面板只建一次。
   * ⛔ 不进 `@State`（不是渲染数据，只是会话级缓存；避免无谓重建）。
   */
  private genuiUrlCache: Map<string, string> = new Map<string, string>();
  /** 同一面板的建分享请求**去重**（并发挂载只发一次；完成后清空）。 */
  private genuiUrlPending: Map<string, Promise<string>> = new Map<string, Promise<string>>();
  /**
   * 承载页顶栏的**人类标题**（`WebSurface.chromeLabel`）—— 顶栏**绝不**显示原始 URL。
   * 与 `panelUrl` **同生共死**：每次赋值 URL 时一并给出（插件名 / 「完整 Web UI」…）。
   */
  @State panelTitle: string = '';
  /** 原生「插件目录 + 宿主页」（components/PluginHost）的全屏浮层与数据。 */
  @State showPluginHost: boolean = false;
  @State pluginItems: PluginCatalogItem[] = [];
  @State pluginGroups: PluginCatalogGroup[] = [];
  /**
   * 插件目录（**常驻**一份，非"打开面板才拉"）—— 供**原生渲染插件视图**判据用
   * （`core/pluginviews.ets`：装了且声明了某视图才渲染原生徽章）。
   * 非关键路径：失败留 null ⇒ 原生徽章不显示（不是错误）。
   */
  @State nativeCatalog: PluginCatalog | null = null;
  /** 插件宿主页 URL（**与页面级 `panelUrl` 分离** ⇒ 不会同时挂载两个 WebSurface）。 */
  @State pluginPageUrl: string = '';
  /**
   * 插件宿主页顶栏的**人类标题**（透传 `PluginHost.panelTitle` → `WebSurface.chromeLabel`）。
   *
   * 来源：插件**自己声明**的视图标题（`PluginViewItem.title`，清单里是 i18n key、已在
   * `buildPluginCatalog` 解析好）——宿主零猜测。⛔ 顶栏**绝不**显示原始 URL
   * （用户 2026-10-13 亲报「你开插件，上面有个地址是不是太丑了」）。
   */
  @State pluginPageTitle: string = '';
  // ── 原生 Git 面板（web 内置插件 `xbot.git-fancy` 的原生落地）───────────────────
  // 数据全来自宿主 RPC（`web_plugin_rpc` → `xbot.git-fancy.*`），判据/解析在 `core/gitpanel.ets`。
  // ⛔ 形态机（`list`/`diff`/`commit`）与开关由**页面**持有（组件不发 RPC、不自持开关）。
  @State showGit: boolean = false;
  /** 远程机器面板（web 内置插件 `xbot.ssh-runner`，§21.117）—— 组件自持状态，此处只持 flag。 */
  @State showSsh: boolean = false;
  /** `list` | `diff` | `commit`（详情形态由它决定，⛔ 不靠"猜有没有 diff 文本"）。 */
  @State gitMode: string = 'list';
  /**
   * 本次原生 diff 面板是否由 **web 插件**请求打开（`{type:'diff'}` 桥消息）。
   * 语义差别（用户要求）：从 web 面板进来 ⇒ 返回**回 web view**（面板是覆盖层）；
   * 从原生列表进来 ⇒ 返回回原生列表。⛔ 只影响返回目标，不影响面板渲染。
   */
  @State gitFromWeb: boolean = false;
  @State gitStatus: GitStatus = new GitStatus();
  @State gitLog: GitLog = new GitLog();
  @State gitLoading: boolean = false;
  @State gitLogLoading: boolean = false;
  @State gitError: string = '';
  /** diff 详情（已归一化：`diffText` 可直接喂 `parseUnifiedDiff`）。 */
  @State gitDiffPath: string = '';
  @State gitDiffText: string = '';
  @State gitDiffAdds: number = 0;
  @State gitDiffDels: number = 0;
  @State gitDiffFromCommit: string = '';
  @State gitDiffLoading: boolean = false;
  /** commit 详情。 */
  @State gitCommitHash: string = '';
  @State gitCommitMeta: string = '';
  @State gitCommitMessage: string = '';
  @State gitCommitFiles: GitChange[] = [];
  // ── 会话统计面板（内置插件 `xbot.session-stats` 的原生落地）─────────────────────
  // 它不在服务端 `web_plugin_list`（随 web 主包打包）⇒ 只能作为**内置入口**暴露；
  // 数据全来自宿主 RPC（`get_session_usage_stats`）⇒ 原生渲染，不塞 WebView。
  @State showSessionStats: boolean = false;
  @State sessUsage: SessionUsage = new SessionUsage();
  @State sessionStatsLoading: boolean = false;
  @State sessionStatsError: string = '';
  // 15i：统计面板另三块（web 有而原生缺）—— 用户累计 / 按日 / 趋势桶。
  @State statsUser: UserUsage = new UserUsage();
  @State statsDaily: DailyUsage[] = [];
  @State statsBuckets: UsageBucket[] = [];
  /** 趋势粒度（分段控件；切换只重拉桶，不重拉其余三路）。 */
  @State statsGranularity: string = 'hour';
  /**
   * 取数在飞（⛔ 同一时刻只允许一次）。
   * §21.49 的教训（面板切 tab 请求被**静默吞掉**）在这里同样成立 ⇒ 重入**排队**而不是丢弃。
   */
  private statsBusy: boolean = false;
  private statsRefreshQueued: boolean = false;
  // ── 插件 widget 数据面（页面半边；`store` 半边在 `core/store.ets` 的 lastWidgetEvent/Content）──
  /** 当前 widget 事件名（SSE 载荷产出；空 ⇒ 回落 `WIDGET_EVENT_WEB`）。 */
  @State widgetEvent: string = WIDGET_EVENT_WEB;
  /** 当前 widget 载荷（空 ⇒ `PluginHost` 内零节点，目录视觉不变）。 */
  @State widgetContent: string = '';

  // ── 图片查看 ──────────────────────────────────────────────────────────────
  @State imagePixel: image.PixelMap | null = null;
  @State imageBusy: boolean = false;

  // ── P14 弱网与健壮性 ──
  /**
   * 会话 cookie（**应用级唯一来源**）。
   *
   * ⚠️ 教训（真机 401 事故）：cookie 属于「应用会话」，不属于某个 store 实例。
   * 任何新建的 store 都必须带上它 —— 否则该 store 的每个请求都会 401
   * （多会话池正是这样踩的：头部显示着会话名，历史加载却 401，还被误报成"网络不通"）。
   */
  private cookie: string = '';
  /** 401 只处理一次（多个请求可能同时失败，避免重复弹回登录） */
  private authExpiredHandled: boolean = false;

  /**
   * 应用主题（深/浅；与 Web 共用服务端偏好键 **`xbot-md-theme`** ⇒ `web:ui:md-theme`）—— **唯一真源**。
   *
   * ⛔ 订正（2026-10-13 取证）：本行原文写的是「与 Web 共用 … `xbot-app-theme`」，**事实错误** ——
   *   主题真走 `KEY_MD_THEME`（`core/settings.ets:78-80`），取值点见本文件 `applySettingsCached`
   *   的 `settingOf(store.settings, KEY_MD_THEME)`；web 权威 `src/providers/theme.tsx:110-111`
   *   亦然（`MARKDOWN_THEME_STORAGE_KEY = 'xbot-md-theme'` + `syncSettingToServer`）。
   *   实测 `grep -rn "app-theme" web/src/` ⇒ **零命中**（web 根本没有这个键）。
   * ⛔ 别去"接线" `KEY_APP_THEME`（`xbot-app-theme`）：它**不是**主题源 —— 它是已被删除的
   *   「原生第二套主题」遗留键，`tools/tests/settings_keys_consumed.test.ts:145-152` 把它与
   *   `KEY_UI_MODE` 一并钉为 `DELIBERATE_DEAD`（理由：保留常量只为不删服务端遗留值）。
   *   谁把它接成第二个主题源，就是 `AGENTS.md` 警告的"死消费复活"缺陷。
   *
   * ⛔ 用 `@StorageLink('appTheme')`（不是 `@State`）：把主题**同步进 AppStorage**，让每个
   *   历史行组件用 `@StorageProp('appTheme')` **各自订阅**（见 `components/MessageRow.ets`
   *   的根因说明）。为什么必须订阅：历史行由 `LazyForEach` 承载，其 item builder **只在行键
   *   （`id#rev`）变化时**执行；主题变更不改变任何行键 ⇒ `applyRows` 零通知 ⇒ 只靠页面把
   *   `themeName` 当 `@Prop` 投递，已存在行会**冻结在创建那刻**（浅色主题下取深色板 = 白底白字）。
   *   `@StorageLink` 保持本变量为唯一真源，所有既有写入点（首帧缓存 / 设置变更 / 设置面板）
   *   自动同步到 AppStorage，无需另加 @Watch。
   * ⚠️ 装饰器参数是**字面量** `'appTheme'`，与各组件的 `@StorageProp('appTheme')` 逐字一致。
   */
  /** 当前语言（热切换：locale 变化 ⇒ row 键/设置面重建）。 */
  @State appLocale: string = getLocale();
  /**
   * 应用回到前台的**代数**（EntryAbility.onForeground 写入）。
   *
   * 为什么不能只靠 `onPageShow`：休眠/后台恢复时页面不一定重新 show（尤其被系统冻结后
   * 直接恢复），但 SSE 可能仍是 `open`、休眠期间的通知/回合已处理完并 idle ⇒ 必须
   * **主动 poll + history 重载**，否则永远看不到新消息（用户 2026-10-18 P0）。
   */
  @StorageProp('appResumedAt') @Watch('onAppResumed') appResumedAt: number = 0;
  private localeWired: boolean = false;
  @StorageLink('appTheme') themeName: string = 'dark';
  /** SSE 连接状态（来自 store：idle|connecting|open|reconnecting） */
  @State connState: string = 'idle';
  /** 输入框聚焦（合成器卡片描边亮起） */
  @State composerFocused: boolean = false;
  /**
   * 聊天界面承载方式：`web`（默认，ArkWeb 内嵌**完整 web UI** ⇒ 与 web 一比一）或 `native`。
   *
   * 为什么默认 web：用户明确要求「一比一和 web 对齐」。把真实 web UI 嵌进来就是**由构造保证**的
   * 一比一（动画、打字机、样式、状态机全部同一份代码），也避免我重写渲染层时不断偏离。
   * 原生实现完整保留（切到 native 即可用），继续按 web 逐行对齐地演进。
   */
  @State useWebUI: boolean = false;
  /** 内嵌 web UI 的地址（登录成功后写入；空 = 不渲染） */
  @State webUiUrl: string = '';
  @State webCookieReady: boolean = false;
  /** 承载方式偏好是否已套用（只在首次拿到设置时套用，之后尊重用户本次切换） */
  private surfaceApplied: boolean = false;

  /** 安全区（状态栏/导航栏高度，由 EntryAbility 写入）—— 消除"内容顶到状态栏" */
  @StorageProp('safeTopVp') safeTop: number = 0;
  @StorageProp('safeBottomVp') safeBottom: number = 0;
  /**
   * 软键盘高度（**px**，由 `EntryAbility` 的 `keyboardHeightChange` 广播；键盘收起时为 0）。
   * 为什么需要它：`KeyboardAvoidMode.RESIZE` **只对"焦点在文档流输入框"生效** —— 焦点落在**浮层内**
   * 输入框（抽屉搜索框、运行面板里的输入行）时真机实测**视口一点不缩**（页面内容根恒 y2754）
   * ⇒ 浮层底栏/输入行留在窗口底、被软键盘**完全盖死**（用户点名「终端和任务管理做的很差」的硬点）。
   * 消费方式：**底部锚定的浮层**给其容器加 `.padding({ bottom: px2vp(this.kbHeightPx) })`。
   */
  @StorageProp('kbHeightPx') kbHeightPx: number = 0;

  // ── 点通知要打开的会话（通道 = AppStorage，键由 EntryAbility.captureOpenChat 写入）──
  // ⚠️ 装饰器参数必须是**字面量**（不能用导入的常量），这里的字符串与 core/notify.ets 的
  //    `PENDING_CHAT_KEY`/`PENDING_CHAT_SEQ_KEY` 逐字一致；下面的 AppStorage.get 则用导入常量
  //    （单一真值点），二者不得分叉。
  /** 目标会话 id。 */
  @StorageProp('pendingOpenChatId') @Watch('onPendingChatChanged') pendingChatId: string = '';
  /** 序号（number）：同一会话被点第二次时 id 不变，靠它察觉变化（@StorageProp 只在值变了才通知）。 */
  @StorageProp('pendingOpenChatSeq') @Watch('onPendingChatChanged') pendingChatSeq: number = 0;
  /** 通知**动作按钮**带来的动作 id（EntryAbility 从 `want.parameters.notify_action` 白名单解析后写入）。 */
  @StorageProp('pendingNotifyAction') @Watch('onPendingActionChanged') pendingAction: string = '';
  /**
   * 深链命令（S1）。键**逐字**与 `core/command.ets` 的 `PENDING_COMMAND_KEY`/`PENDING_COMMAND_SEQ_KEY` 一致
   * （与上面两个通知键同款：`@StorageProp` 只吃字面量 ⇒ 靠注释锁同源 + 单测钉常量值）。
   */
  @StorageProp('pendingCommandUri') @Watch('onPendingCommandChanged') pendingCommandUri: string = '';
  /** 序号（同一条命令被再发一次时值不变，靠它察觉变化）。 */
  @StorageProp('pendingCommandSeq') @Watch('onPendingCommandChanged') pendingCommandSeq: number = 0;

  /**
   * 设置面**初始分区**（深链 `settings.open?section=<x>` 指定；面板用 `initialTab` 消费）。
   * ⚠️ 2026-10-16（目标③「所有面板对标 Apple」）：缺省由 `SETTINGS_TAB_APPEARANCE` 改为**空串**
   *    —— 空串 = 面板停在**根列表**（分组列表 + 钻取），这才是 Apple 设置面的打开语义；
   *    深链仍可直达某个分区（`settingsTabFrom(...)`）。
   */
  @State settingsInitialTab: string = '';

  // ── live turn 的整条 assistant 消息（同气泡：已完成迭代 + 在飞块）──
  // ⚠️ 为什么**非懒**渲染（LazyForEach 之外、@State 直驱）：虚拟列表条目在真机上
  //    不可靠地重建是"流式期间什么都看不到"（无打字机、无工具、结束时内容一次性冒出）
  //    的根因。live 行整条（含其已完成迭代与末尾在飞块）由一个 ListItem 承担。
  // ⚠️ 不变量（真机 bug ①/② 根治）：**在飞迭代是这条消息气泡内的最后一块**，
  //    与已完成迭代同一气泡、同一套块渲染 —— 绝不再是独立的气泡/独立的 ListItem。
  @State hasLiveRow: boolean = false;
  @State liveRowRef: ChatRow = new ChatRow();
  /**
   * live 行**是否有在飞内容**（正文/思考/工具非空）—— 决定末尾在飞块是否挂载。
   *
   * ⛔ 这里**只放一个布尔**；逐帧正文/思考/工具走页面的 `liveText/liveReasoning/liveTools`
   *   三个 `@State`（`@Prop` 值投递，见 `LiveTailView` 的回滚说明）。
   *   历史（两次回归的根因，别再走回去）：
   *   · 「只从行对象读在飞内容」⇒ 行是就地更新的（引用恒定）⇒ ArkUI 看不到值变化 ⇒
   *     流式期间渲染输入冻结（P55：第一条 SSE 到达就消失、commit 才一次性出现）；
   *   · 「三项页面 @State + @Prop 投递」⇒ 值变化有了，但**每次投递整页 rebuild**
   *     （页面 build 是万行级函数，含会话列表/抽屉/浮层分支）⇒ 2026-10-17 用户亲报
   *     「像卡死」；后台回来内容更长时更明显。
   *   ⇒ 现在：布尔只在 0↔1 翻转时写（每迭代至多两次），内容走持有者（零页面重建）。
   */
  @State liveActive: boolean = false;
  /**
   * 在飞正文/思考/工具（**值投递**给 `MessageRowView → LiveTailView`）。
   *
   * ⛔ 2026-10-21 回滚：曾改成写独立 @Observed 持有者（@ObjectLink）以避免整页 rebuild，
   *   但实测出现「光球与『思考 N 字』一起静止数秒、N 卡在 3/39」的 P0（用户亲报）。
   *   ⇒ 回到这组经过长期验证的 `@State`：**多一点 rebuild，换正确与流畅**。
   */
  @State liveText: string = '';
  @State liveReasoning: string = '';
  @State liveTools: ToolProgress[] = [];
  /** 实况窗（Live View）用：本 turn 开始时刻（0 = 当前无 turn）。 */
  private lvStartedAt: number = 0;
  /** 实况窗字数缓存的键（串恒等）与值 —— 见 `syncLiveView`（O(1) 记忆化）。 */
  private lvTextMemo: string = '';
  private lvReasonMemo: string = '';
  private lvTextRunes: number = 0;
  private lvReasonRunes: number = 0;
  /** 本机 Push Token 登记状态（幂等上报；失败原因只落日志，不弹窗）。 */
  private pushReg: PushRegState = new PushRegState();
  /**
   * live 行**已完成迭代块列表**的页面 `@State` 镜像 —— 由 `syncLiveTail()` 从
   * **同一个** live 行（`completedBlocks(liveRowRef)`，渲染层读同一函数）派生并赋值。
   *
   * ⛔ 为什么必须要有（真机 2026-10-10「iter1 的 tool call 完成后 iter1 消失、iter2
   *   前面看不到 iter1」根因）：P58 修好「在飞块」的投递后，**已完成块**仍走带参 @Builder
   *   `AssistantBlock(this.row)` 里的 `ForEach`（参数是同一 `ChatRow` 引用，`applyRow`
   *   就地改它）⇒ 参数不变 ⇒ 其内 UI 不重建（docs/ARKTS-GOTCHAS §4）⇒ 已完成块区
   *   **冻结在创建那一瞬（空）**。tool call 完成 → iter1 进 iteration_history（模型正确）、
   *   在飞块随 @Prop 清空 ⇒ 两个区都空 ⇒ iter1 消失。此项提供「值变化」这条唯一可靠的
   *   重建驱动（对齐 web：`MessageList` 把整份 `liveProgress` 快照当 prop 传 `TurnBody`）。
   */
  @State liveBlocks: HistoryIteration[] = [];
  /** 历史加载中（骨架屏判据：只有"还没内容且正在拉"才展示） */
  @State historyLoading: boolean = false;
  /**
   * **切会话的专属加载遮罩**（用户 2026-10-14 要求：「切换会话的时候，请求历史 api 的时候要有一个
   * 会话加载中的 splash screen」）。
   *
   * 与 `historyLoading` 的分工：后者只在"**还没有任何行**"时走骨架（`showsHistorySkeleton`）；
   * 而切到**池里已有**会话时列表会立刻复用旧 store 的行、`beginSwitch` 之后行才清空 ——
   * 这段时间用户看到的可能是**上一个会话的残影**或骨架，缺乏一个明确的"正在加载这个会话"信号。
   * ⇒ 由 `switchSession()` 在**真正发生网络等待的那条路径**上置位（`!alreadyOpen`），
   *   `await openSession` 收尾（含失败）必复位 ⇒ 失败方向安全（绝不永久遮挡）。
   */
  @State switchSplash: boolean = false;

  /** 运行中工具的流光位置（纯 transform，不触发布局） */
  @State sweepX: number = -80;
  /** 上次发送失败的正文（提供一键重试） */
  @State failedSend: string = '';
  /** 上次发送失败的原因（显示在重试条内；不吞错）。 */
  @State failedSendReason: string = '';
  private draftTimer: number = -1;
  /**
   * 运行脉冲（P13）：只在有回合在跑时用 600ms 定时器翻转一次 opacity。
   * 为什么用 opacity 而不是 layout 属性：触屏设备上 layout 动画（height/width）会掉帧，
   * 这是项目里已定稿的规矩（Web 端同款）。
   */
  private pulseTimer: number = -1;
  /**
   * 运行面板的**自适应轮询**定时器（自续期 `setTimeout`，模式同 `core/sse.ets` 看门狗）。
   * 周期判据 = `core/panels.panelPollMs`（有在跑的东西 ⇒ 2s，否则 30s；web `useTasks.ts:117-122` 同源）。
   */
  private panelPollTimer: number = -1;
  // ── P12 查看器：缩放/平移（夹取逻辑在 core/imgops.ets，已单测）──
  @State imgScale: number = 1;
  @State imgTransX: number = 0;
  @State imgTransY: number = 0;
  @State imgW: number = 0;
  @State imgH: number = 0;
  @State viewW: number = 0;
  @State viewH: number = 0;
  private imgBaseScale: number = 1;
  private imgBaseX: number = 0;
  private imgBaseY: number = 0;

  // ── 工具/迭代展开 ─────────────────────────────────────────────────────────
  @State openToolKey: string = '';
  @State openReasonKey: string = '';

  // ── 显示设置 ──────────────────────────────────────────────────────────────
  @State showReasoning: boolean = true;

  /** todos 的乐观覆盖层（web `usePendingEdit.ts:57-95`）：本地勾选/改名不被更旧的快照盖掉。 */
  private pendingTodos: PendingEdit = new PendingEdit();
  /**
   * todos 乐观覆盖的**提交闸门**（web `usePendingEdit.ts` 的单调序号语义；判据/实现见
   * `core/pendingedit.ets` —— 本字段即该移植件的**真实消费点**）。
   * `begin()` 发号 → RPC 成功 `acceptSeq(seq)` 记账 → 失败 `discard()` 作废更旧提交。
   */
  private pendingSeq: PendingSeq = new PendingSeq();

  private store: ChatStore | null = null;
  /** 合并同步用：待同步的 store 与"已排帧"标志（见 scheduleSync） */
  private pendingSync: ChatStore | null = null;

  /**
   * 多会话池（P10）：最多同时保持 3 个会话的 SSE 与状态。
   *
   * 为什么要池：切会话若"关连接 + 重建 + 重拉历史"，用户会看到 loading 与重连空窗；
   * 池化后**切回已打开的会话是瞬时的**（状态一直在累积），后台会话的进度也不丢
   * （后端仍在推，它自己的 store 一直在收）。超出上限按 LRU 驱逐并 dispose（关 SSE）。
   */
  /** 打开标签的顺序（**仅 UI**；不再缓存 ChatStore，切换会话必须重新拉历史）。 */
  private poolOrder: string[] = [];
  private syncScheduled: boolean = false;
  private config: ConfigStore = new ConfigStore();
  private listScroller: Scroller = new Scroller();
  /**
   * `LazyForEach` 数据源：只有可视区附近的行会被真正构建（真虚拟化）。
   * 之前 `List` + `ForEach` 一次性构建全部行 ⇒ 几十行 × 每行多个 Markdown 迭代块 = 数千节点。
   */
  private rowDs: ChatRowDataSource = new ChatRowDataSource();

  // ── 生命周期 ──────────────────────────────────────────────────────────────

  aboutToAppear(): void {
    this.maybeOpenSseReplay();
    // 组件级订阅的**首值**：所有 `@StorageProp('appLocale')` 的文本组件靠它同步刷新。
    // EntryAbility 已在首帧前 `initLocale(本地缓存)`，这里只是把同一值放进 AppStorage。
    AppStorage.setOrCreate<string>('appLocale', getLocale());
    if (!this.localeWired) {
      this.localeWired = true;
      onLocaleChanged(() => {
        const loc: string = getLocale();
        this.appLocale = loc;
        AppStorage.setOrCreate<string>('appLocale', loc);
        // 本地持久化（冷启动首帧）：服务端 `xbot-locale` 是跨设备真值，这里只是镜像。
        // 写盘失败不影响语言切换（下次 setLocale 会重试；服务端仍是权威）。
        this.config.saveLocale(loc).catch(() => {
          // 有意吞：本地镜像失败不阻断语言切换（服务端仍是权威）
        });
        const st: ChatStore | null = this.store;
        if (st !== null) {
          this.syncFrom(st);
        }
      });
    }
    // 应用内开屏的 T1 底色 + 页面首帧底色都取自 `themeName`；而系统开屏（`startWindow`）/
    // 应用级 colorMode 已由 `EntryAbility.onCreate` 按**缓存主题**在首帧前定下（见其 onCreate）。
    // ⇒ 这里**同步**读回同一份缓存，让 `themeName` 在首帧前就与那两者**同源**：开屏 T1 与
    //   页面首帧 + 系统开屏**同色**（`docs/BRAND.md §12.1` FOLLOW_APPLICATION 的零跳色）。
    //   之后 settings（主题真值）到达会照旧覆盖（`syncFrom` 的 `normalizeTheme`）。旁路：读失败只回落默认。
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const cachedTheme: string = readCachedTheme(ctx);
      if (cachedTheme.length > 0) {
        this.themeName = normalizeTheme(cachedTheme);
      }
    } catch (e) {
      // 读缓存失败不影响启动（保留默认主题）
    }
    this.bootstrap();
    this.startSplash();
  }

  aboutToDisappear(): void {
    this.clearAllSplashTimers();
    this.clearStreamScrollTimer();
    if (this.retryTickTimer >= 0) {
      clearInterval(this.retryTickTimer);
      this.retryTickTimer = -1;
    }
    const s: ChatStore | null = this.store;
    if (s !== null) {
      s.sse.close();
    }
  }

  // ── 应用内开屏（冷启动）—— 编排；判据全在 core/splash（纯逻辑、已单测）────────────
  //
  // 口径（用户拍板「尽可能快；加载慢就展示一下动画」）：
  //   · **快启动不出现**：内容在**迟滞** `SPLASH_HYSTERESIS_MS` 内就绪 ⇒ 开屏**压根不展示**，
  //     从 T0 系统开屏**直接过渡到主界面**（判据 = `core/splash.shouldStartSplash`）；
  //   · **慢加载才播**：迟滞已过仍未就绪 ⇒ 展示，并**完整播完**（T1 入场 → T2 让位，无超调）；
  //   · `minDwell` = **展示后**"动效不半截被切"的**下限**（⛔ 不是"固定等待"，更不拖慢快启动）；
  //   · **交互打断** ⇒ `skipSplash()` **立即**进主界面（直接 T3，跳过让位动画）；
  //   · `SPLASH_TIMEOUT_MS` = 慢到离谱时**收尾**（非正常路径）；
  //   · 热启动不重建本页 ⇒ 开屏不会再次显示（见 `showSplash` 字段说明）。

  /** 启动类别（页面首次挂载 ≈ 冷启动；热启动不重建本页 ⇒ 不会走到这里）。 */
  private splashLaunchKind: string = LAUNCH_COLD;
  /** 开屏**展示**起始时刻（`Date.now()`；`0` = 尚未展示）。 */
  private splashT0: number = 0;
  /** 是否已进入出场（T2/T3）；幂等，防重复 arm。 */
  private splashExiting: boolean = false;
  private splashStartTimer: number = -1;
  private splashDwellTimer: number = -1;
  private splashCapTimer: number = -1;
  private splashExitTimer: number = -1;

  /** 冷启动开屏装表：先等**迟滞**，到点仍**未就绪**才展示（快启动直接过、开屏不出现）。 */
  private startSplash(): void {
    this.splashStartTimer = delay(() => {
      this.splashStartTimer = -1;
      // 迟滞闸门（纯函数）：就绪时间在迟滞**内** ⇒ 不展示；否则展示并**完整播完**。
      if (!shouldStartSplash(this.splashLaunchKind, SPLASH_HYSTERESIS_MS, this.booted)) {
        return;
      }
      this.showSplash = true;
      this.splashT0 = Date.now();
      // ① minDwell 下限：到点再评估"够不够撤"（保证入场动效**不半截被切**）。
      this.splashDwellTimer = delay(() => {
        this.maybeExitSplash();
      }, SPLASH_MIN_DWELL_MS);
      // ② 慢到离谱兜底：宁可显示首帧，也不无限停在开屏。
      this.splashCapTimer = delay(() => {
        this.beginExitSplash();
      }, SPLASH_TIMEOUT_MS);
    }, SPLASH_HYSTERESIS_MS);
  }

  /**
   * 首帧内容就绪（`booted` 变 true）⇒ 重新评估。
   * 尚未展示时本调用是 no-op（迟滞到点由 `startSplash` 的定时器按 `shouldStartSplash` 判定）；
   * 已展示时评估是否可撤（仍需过 minDwell，由 `shouldShowSplash` 兜住）。
   */
  private onBootedChanged(): void {
    this.maybeExitSplash();
  }

  /**
   * 是否该撤下（**仅在已展示后**）—— 判据**唯一来源** = `core/splash.shouldShowSplash`
   * （纯函数、已单测）：`elapsedMs` 自**展示**起算，`cold` 且（`elapsed < minDwell` 或 内容未就绪）
   * 且 `elapsed < timeout` ⇒ 继续显示。
   */
  private maybeExitSplash(): void {
    if (!this.showSplash || this.splashExiting || this.splashT0 === 0) {
      return;
    }
    const elapsed: number = Date.now() - this.splashT0;
    if (shouldShowSplash(this.splashLaunchKind, elapsed, this.booted)) {
      return;
    }
    this.beginExitSplash();
  }

  /** 出场：T2 让位（`animEaseOut`，`SPLASH_EXIT_MS`）→ T3 交棒（overlay `onDone` 卸载）。 */
  private beginExitSplash(): void {
    if (this.splashExiting || !this.showSplash) {
      return;
    }
    this.splashExiting = true;
    this.clearSplashTimer(this.splashDwellTimer);
    this.splashDwellTimer = -1;
    this.clearSplashTimer(this.splashCapTimer);
    this.splashCapTimer = -1;
    this.splashPhase = SPLASH_T2;
    this.splashExitTimer = delay(() => {
      this.splashPhase = SPLASH_T3;
    }, SPLASH_EXIT_MS);
  }

  /** 用户轻点 ⇒ **立即**进主界面（跳过让位动画，直接 T3 → overlay `onDone`）。 */
  private skipSplash(): void {
    if (!this.showSplash) {
      return;
    }
    this.splashExiting = true;
    this.clearAllSplashTimers();
    this.splashPhase = SPLASH_T3;
  }

  /** overlay `onDone`：撤下开屏并清表。 */
  private onSplashDone(): void {
    this.clearAllSplashTimers();
    // ⛔ **必须延到下一帧**：本回调由子组件（`SplashOverlay`）在**它的 build 期**触发 ⇒
    //    直接写 `showSplash` 就是「build 期改 @Component 状态」，ArkUI 抛**应用级错误**
    //    （真机实证 2026-10-12：`AceStateMgmt: State variable 'showSplash' has changed during
    //    render! ... New UINode objects added to update queue while re-render!`）——
    //    它会连带破坏本次渲染（列表空白的同类病灶）。`delay(…, 0)` 把写入排到当前帧之后。
    delay(() => {
      this.showSplash = false;
    }, 0);
  }

  private clearSplashTimer(id: number): void {
    if (id >= 0) {
      clearTimeout(id);
    }
  }

  private clearAllSplashTimers(): void {
    this.clearSplashTimer(this.splashStartTimer);
    this.splashStartTimer = -1;
    this.clearSplashTimer(this.splashDwellTimer);
    this.splashDwellTimer = -1;
    this.clearSplashTimer(this.splashCapTimer);
    this.splashCapTimer = -1;
    this.clearSplashTimer(this.splashExitTimer);
    this.splashExitTimer = -1;
  }

  // ── 点通知要打开的会话（主 UX：点通知回到应用 ⇒ 切到对应会话）────────────────────

  /** 已消费过的「id#seq」——防同一条待打开请求被重复消费（@Watch 可能重复触发 / 冷启动再读一次）。 */
  private pendingChatConsumed: string = '';

  /**
   * 备1 短时任务是否由本页申请在手（旁路；只为"同一次回合只 end 一次"，
   * 避免 syncFrom 每帧都调 endTurnKeepAlive）。真正的幂等在 core/notify.ets 里。
   */
  private keepAliveTurn: boolean = false;

  /**
   * `@StorageProp` 变更回调（**热启动路**）。
   *
   * 热启动：应用在后台，EntryAbility.onNewWant 写 AppStorage ⇒ 本回调触发。
   * 冷启动不会走这里（见 `openPendingChat` 的说明）—— 故它与 bootstrap 末尾各调一次同一函数。
   */
  private onPendingChatChanged(): void {
    this.openPendingChat();
  }

  /** `@StorageProp` 变更回调（**热启动路**）：通知动作按钮 → 页面动作。 */
  private onPendingActionChanged(): void {
    this.consumePendingAction();
  }

  /** `@StorageProp` 变更回调（**热启动路**）：深链命令 → 页面动作。 */
  private onPendingCommandChanged(): void {
    this.consumePendingCommand();
  }

  /**
   * 消费「深链命令」—— `core/command.ets` 的**唯一页面落点**（S1）。
   *
   * 分层：`EntryAbility.captureCommandUri` **只投递**（并负责"形状非法/未注册 ⇒ hilog 报错"），
   * 页面**只消费**。这里再走一次 `commandDispatchable` 闸门（= `null` 守卫 ∧ 形状 ∧ **已注册**）——
   * 防"AppStorage 被别的路径塞进非白名单值"（与 `consumePendingAction` 再判 `isKnownNotifyAction` 同款）。
   *
   * 冷/热两条路都要覆盖（与 `openPendingChat` 同款）：热启动靠 `@Watch`；**冷启动**时
   * `EntryAbility.onCreate` 写值可能早于本页挂载 ⇒ `@Watch` 不触发 ⇒ `bootstrap()` 完成后主动读一次。
   * 消费后 `AppStorage.delete(PENDING_COMMAND_KEY)`，防"返回页面"重复触发。
   *
   * 命令集合（真源 = `core/command.ets: registeredCommands()`，逐条对应 web `AppShell.tsx:118-152`）：
   *   `settings.open`（可带 `?section=`）· `session.new` · `sidebar.toggle` · `input.focus`。
   */
  private consumePendingCommand(): void {
    const uriV: string | undefined = AppStorage.get<string>(PENDING_COMMAND_KEY);
    const uri: string = uriV !== undefined ? uriV : '';
    if (uri.length === 0) {
      return;
    }
    try {
      AppStorage.delete(PENDING_COMMAND_KEY);
    } catch (e) {
      // 有意吞：键不存在时 `delete` 会抛；此处只想确保"消费掉"待处理命令，无键即无事可做。
    }
    const action: CommandAction | null = parseCommandUri(uri);
    if (action === null || !commandDispatchable(action)) {
      return;   // 闸门不过 ⇒ 页面不执行任何动作（EntryAbility 已就"未注册/形状非法"报过错）
    }
    if (action.id === COMMAND_SETTINGS_OPEN) {
      // ⚠️ 面板的 `initialTab` 是 `@Prop`（`@State active` 只在构造时取初值）⇒ 面板**已打开时**
      //    再发同一条命令不会切档（可接受：先关再开即可；⛔ 不为此改 SettingsPanel —— 那是 tokens-ux 域）。
      this.settingsInitialTab = settingsTabFrom(commandArg(action, 'section'));
      this.showSettingsPanel = true;
      return;
    }
    if (action.id === COMMAND_SESSION_NEW) {
      void this.newSession();
      return;
    }
    if (action.id === COMMAND_SIDEBAR_TOGGLE) {
      // ⛔ 唯一开抽屉入口 = `openDrawer()`（它做浮层互斥）；关才直接置 false。
      if (this.showDrawer) {
        this.closeDrawer();
      } else {
        this.openDrawer();
      }
      return;
    }
    if (action.id === COMMAND_INPUT_FOCUS) {
      // 聚焦 composer（`focusControl` 从 `@kit.ArkUI` 取；id 挂在下面的 TextArea 上）
      // ⛔ **必须延后一拍**：本分支会被冷启动的 `consumePendingCommand()` 在 `bootstrap()`
      //    （= `aboutToAppear`，早于 `build()`）里调到 —— 那时 `COMPOSER_INPUT_ID` 的 TextArea
      //    **尚未挂载** ⇒ 同步 `requestFocus` **静默失败**（冷启动深链 `input.focus` 聚焦不了）。
      //    复用页面**唯一**定时器出口 `delay()`（性能预算 7/7 已满 ⇒ ⛔ 不新增 `setTimeout` 调用点）。
      delay((): void => {
        focusControl.requestFocus(COMPOSER_INPUT_ID);
      }, FOCUS_AFTER_MOUNT_MS);
      return;
    }
  }

  /**
   * 消费「通知动作按钮」——把动作 id 派发到**既有**状态机入口（⛔ 不在页面就地判）。
   *
   * 判据与 `core/notify.ets` **同源**：白名单 `isKnownNotifyAction`（EntryAbility 已过滤一次，
   * 这里再判一次防注入）；未就绪（未登录 / store 未建）**不消费**（保留值，待 bootstrap 后再调）；
   * 消费后清空 `PENDING_ACTION_KEY`（与 `openPendingChat` 删 `PENDING_CHAT_KEY` 同款）。
   */
  private consumePendingAction(): void {
    if (!this.loggedIn || this.store === null) {
      return;
    }
    const v: string | undefined = AppStorage.get<string>(PENDING_ACTION_KEY);
    const action: string = v !== undefined ? v : '';
    if (action.length === 0) {
      return;
    }
    try {
      AppStorage.delete(PENDING_ACTION_KEY);
    } catch (e) {
      // 有意吞：同 PENDING_COMMAND_KEY —— 键不存在即无需清理（防注入的白名单校验在下方）。
    }
    if (!isKnownNotifyAction(action)) {
      return;   // 白名单外：不执行任何能力（防注入）
    }
    if (action === NOTIFY_ACTION_STOP) {
      this.store.cancel();
      return;
    }
    if (action === NOTIFY_ACTION_CONTINUE) {
      this.store.send('/continue').then(() => {
        this.keepAliveTurn = true;
        beginTurnKeepAlive();
      }).catch(() => {
        // 有意吞：通知栏"继续"的 keepAlive 是**旁路**（失败只记日志）；发送结果由 store 状态/列表体现 ⇒ 不重复提示。
      });
      return;
    }
    // NOTIFY_ACTION_OPEN：已由 pendingOpenChatId 覆盖 ⇒ no-op
  }

  /**
   * 消费「点通知要打开的会话」——**只切会话，绝不改会话/消息状态语义**（状态以后端为准）。
   *
   * 两条路都要覆盖（缺一不可）：
   *  · **热启动**：应用已在后台，`onNewWant` 写 AppStorage ⇒ `@Watch('onPendingChatChanged')` 触发。
   *  · **冷启动**：`EntryAbility.onCreate` 写值**可能早于 `Index` 挂载** ⇒ 挂载时值已存在，
   *    `@Watch` 不产生「变更」⇒ 永远不触发。故必须由 `bootstrap()` 完成后**主动读一次初值**。
   *
   * 就绪判定：未登录 / store 未建时**不消费**（把值留在 AppStorage 里），待 bootstrap 完成后再调一次
   * 即可打开 —— 这样冷启动那条路也不会因为"值来得太早、应用还没登录"而丢事件。
   *
   * 幂等：用 `id#seq` 去重（同一会话二次点击 seq 变、token 也变，故能再次消费）。
   * 消费后 `AppStorage.delete(PENDING_CHAT_KEY)`（EntryAbility 注释明确要求），防"返回页面"重复触发。
   */
  private openPendingChat(): void {
    if (!this.loggedIn || this.store === null) {
      // 未就绪：不消费（保留 AppStorage 值），bootstrap 完成后会再调一次
      return;
    }
    const idV: string | undefined = AppStorage.get<string>(PENDING_CHAT_KEY);
    const id: string = idV !== undefined ? idV : '';
    if (id.length === 0) {
      return;   // 无待打开会话（含"已被消费后 @Watch 再次触发"）
    }
    const seqV: number | undefined = AppStorage.get<number>(PENDING_CHAT_SEQ_KEY);
    const seq: number = seqV !== undefined ? seqV : 0;
    const token: string = `${id}#${seq}`;
    if (token === this.pendingChatConsumed) {
      return;   // 同一条请求已处理过
    }
    this.pendingChatConsumed = token;
    // 消费掉：防重复消费（"从后台返回"会再次进入，不清空就会反复切会话）
    try {
      AppStorage.delete(PENDING_CHAT_KEY);
    } catch (e) {
      // 脱机/异常：删不掉也不致命（token 去重已兜住重复消费）
    }
    if (id !== this.currentChat) {
      // 走 store 既有的选会话入口（池化 / 切草稿 / 状态机复位 / 清会话作用域前端状态）
      this.switchSession(id);
    }
  }

  private async bootstrap(): Promise<void> {
    // 兜底：即使本地存储不可用，也必须能进登录页（否则永远停在 Loading，无从排查）
    let saved: AppConfig = new AppConfig();
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      saved = await this.config.init(ctx);
    } catch (e) {
      this.errMsg = `[本地存储不可用] ${errText(e)}（可继续手填地址登录）`;
      this.booted = true;
      return;
    }
    if (saved.serverUrl.length > 0) {
      this.serverUrl = saved.serverUrl;
    }
    // 本地语言镜像：EntryAbility 首帧前已 initLocale；这里在本地存储可用后再次对齐
    // （保存值缺失时保留 EntryAbility 的缓存值，不把日文打回中文）。
    if (saved.locale.length > 0) {
      initLocale(saved.locale);
    }
    this.appLocale = getLocale();
    AppStorage.setOrCreate<string>('appLocale', this.appLocale);
    this.username = saved.username;
    // 渠道过滤：读回持久化值（`config.init` 已用 `normalizeActiveChannel` 归一化，回落单点）
    // ⇒ 用户上次选的渠道**重启后还在**（对齐 web `useSessionStore` 的 `xbot:active-channel`）。
    this.activeChannel = saved.activeChannel;
    // 分类本地镜像：**首帧就用上次的选择**（服务端值到达后由 `sessionCategory()` 接管 —— 服务端胜）
    this.localSessionCategory = saved.sessionCategory;
    this.recentServers = this.config.recentServers();
    if (saved.serverUrl.length > 0 && saved.sessionCookie.length > 0) {
      this.cookie = saved.sessionCookie;
      const store: ChatStore = this.makeStore(saved.serverUrl, saved.sessionCookie);
      // 冷启动自动登录：**必须区分「凭据失效(401)」与「瞬态连不上」**。
      //   · 401 ⇒ http/SSE 的 onUnauthorized 已经走了 handleAuthExpired（清凭证 + 回登录页 + 写明原因），正确。
      //   · 其它失败（连接被拒 / 超时 / 服务端抖动 / 装包重启窗口内端口转发未就绪）⇒ 只是"连不上"。
      //     旧实现在 catch 里直接 `loggedIn = false` ⇒ **静默掉回登录页**，用户以为"又被登出了"，
      //     而 cookie 其实完全有效（真机实测：这是最容易误判成"登出"的现象）。
      //   ⇒ 退避重试；凭证原样保留；最终失败也给可读原因，而不是一张毫无信息量的登录页。
      let ok: boolean = false;
      let lastErr: string = '';
      for (let attempt = 0; attempt < AUTO_LOGIN_ATTEMPTS && !ok; attempt++) {
        try {
          await store.loadSessions();
          ok = true;
        } catch (e) {
          lastErr = errText(e as Object);
          if (isUnauthorized(lastErr)) {
            // 401：handleAuthExpired 已处理（清凭证 + 回登录页 + "登录已过期"），不重试
            break;
          }
          if (attempt + 1 < AUTO_LOGIN_ATTEMPTS) {
            this.errMsg = `${loadErrTitle(lastErr)}：正在重试（${attempt + 2}/${AUTO_LOGIN_ATTEMPTS}）…`;
            await sleepMs(400 * (attempt + 1));
          }
        }
      }
      if (ok) {
        this.attach(store);
        this.cookie = store.http.exportSessionCookie();
        this.prepareWebUI(store);
        store.loadSettings().catch(() => {
          // 设置非关键路径
        });
        // 插件目录（**常驻一份**）：原生渲染插件视图（如迭代指标徽章）的启用判据。
        // 非关键路径——失败置 null ⇒ 原生徽章不显示（不阻塞启动，也不吞成"成功"）。
        store.loadPluginCatalog(this.localeId()).then((c: PluginCatalog) => {
          this.nativeCatalog = c;
        }).catch(() => {
          this.nativeCatalog = null;
        });
        this.authExpiredHandled = false;
        this.loggedIn = true;
        // 本机 Push Token 登记（静默、幂等；SDK 建议应用启动时报一次）
        this.syncPushReg();
        this.errMsg = '';
        // 环境（插件）值：**非关键路径** —— fire-and-forget（不再 await 阻塞启动）。
        // ⚡ 2026-10-20 启动加速：原 `await rpc(...)` 阻塞 `booted=true` ⇒ 启动等 RPC 往返。
        //   改为 fire-and-forget：值到达后 `setAmbience` 应用；未到达时用默认值（用户没改过 ⇒ null ⇒ 无变化）。
        //   用户没动过 ambience ⇒ `null` ⇒ 观感逐字节不变（只有改过的用户会看到玻璃参数晚一帧收敛）。
        rpc<Object>(store.http, RPC_PLUGIN_CONFIG, new PluginConfigParams(AMBIENCE_PLUGIN_ID)).then((ambRaw: Object) => {
          setAmbience(ambienceFromPluginConfig(ambRaw));
        }).catch(() => {
          setAmbience(null);
        });
        // ⚠️ 打开首个会话**必须**单独兜住：它有网络等待（history/queue/status/subscribe）。
        //    若让它抛出到 bootstrap 外层，`booted` 永远不置位 ⇒ **无限启动页**（真机实测过）。
        //    失败只是"这个会话没打开"，用户可在界面上另选，不该拖死整个启动。
        try {
          const first: SessionItem | undefined = this.sessions.length > 0 ? this.sessions[0] : undefined;
          if (first !== undefined && first.chat_id !== undefined) {
            await store.openSession(first.chat_id, first.channel !== undefined ? first.channel : '');
            // 启动 store 也入池并按它真正打开的会话建索引（否则切回该会话会再建一个 ⇒ 双订阅）
            this.rekeyPool(store, first.chat_id);
          }
        } catch (e) {
          this.loadErr = errText(e as Object);
        }
        // 冷启动路（点通知把**未运行**的进程拉起）：EntryAbility.onCreate 早于本页挂载，
        // `@Watch` 不会触发 ⇒ 必须在这里（已登录 + store 就绪）主动消费一次。
        // 它若命中会把界面从"默认首个会话"切到通知指向的会话（幂等，见 openPendingChat）。
        this.openPendingChat();
        // 通知**动作按钮**同款冷启动路：onCreate 写值可能早于挂载 ⇒ @Watch 不触发 ⇒ 这里补读一次
        this.consumePendingAction();
        // 深链命令同款冷启动路（`EntryAbility.onCreate` 写值早于挂载 ⇒ @Watch 不触发）
        this.consumePendingCommand();
      } else if (!this.authExpiredHandled) {
        // 网络/服务端问题：**保留凭证**（下次冷启动仍会自动登录），并给出可读原因
        this.loggedIn = false;
        this.errMsg = `${loadErrTitle(lastErr)}：${lastErr}（登录凭证已保留，可直接重试）`;
      }
    }
    this.booted = true;
    if (this.loggedIn) {
      this.snapToBottomOnMount();
    }
  }

  /**
   * 建 store —— **必须显式给 cookie**（除了"尚未登录"的探测/登录/注册场景）。
   *
   * 为什么把 cookie 做成必填参数：它是应用级凭据，而 store 是可随时新建的（多会话池、
   * 新会话、分支…）。漏传一次，那个 store 的**所有**请求都会 401，且症状会伪装成
   * "会话加载失败/网络不通"，极难定位（真机踩过一次）。显式参数让编译器帮我们兜住。
   */
  private makeStore(url: string, cookie: string): ChatStore {
    const store: ChatStore = new ChatStore(url);
    if (cookie.length > 0) {
      store.http.importSessionCookie(cookie);
    }
    store.onUpdate = () => {
      this.scheduleSync(store);
    };
    store.onAuthExpired = () => {
      this.handleAuthExpired();
    };
    return store;
  }

  /**
   * 会话凭据失效（任何请求/SSE 返回 401）⇒ 退回登录页。
   *
   * ⚠️ 绝不能把它当成网络故障（真机事故：web 会话有效，客户端却提示"网络不通"）。
   * 这里做三件事：清池（关掉所有已失效连接）、清本地凭据、回到登录页并写明原因。
   */
  /** 关掉并清空所有 store（池 + 当前）。⚠️ 幂等；dispose 会摘掉 401 回调并停轮询。 */
  private disposeAllStores(): void {
    // 不缓存 store：只 dispose 当前这个；标签顺序清空。
    this.poolOrder = [];
    const cur: ChatStore | null = this.store;
    if (cur !== null) {
      cur.setResumeActive(false);
      cur.dispose();
    }
    this.store = null;
  }

  private handleAuthExpired(): void {
    if (this.authExpiredHandled) {
      return;
    }
    this.authExpiredHandled = true;
    // 延迟投影/取消驻留也一并作废：旧 store 的 16ms flush 或 12s 看门狗不得在登录页触发。
    this.pendingSync = null;
    this.syncScheduled = false;
    this.cancelSpinHold = false;
    if (this.cancelHoldTimer !== -1) {
      clearTimeout(this.cancelHoldTimer);
      this.cancelHoldTimer = -1;
    }
    this.disposeAllStores();
    this.cookie = '';
    this.config.save(this.serverUrl, this.username, '').catch(() => {
      // 清凭据失败不影响退回登录
    });
    this.rows = [];
    this.syncRowDs();
    this.busy = false;
    this.loadErr = '';
    this.loggedIn = false;
    this.errMsg = '登录已过期，请重新登录';
  }

  /**
   * 把 store→UI 的同步**合并到每帧至多一次**。
   *
   * 为什么：流式期间每个 SSE 事件都会 onUpdate（每秒可达数十次），逐次同步会把 UI 线程打满
   * ⇒ 真机表现"渲染很卡、交互也很差"。与 xbot Web 端已定稿的结论同款：所有"每帧一次"的更新
   * 必须走同一个调度器。（切会话/首帧仍走同步路径 syncFrom，保证不迟一帧。）
   */
  /**
   * 草稿落盘（600ms 防抖）。
   * 弱网/杀进程/来电切走都不该丢掉用户正在写的内容 —— 落盘失败也不打断输入。
   */
  private scheduleDraftSave(text: string): void {
    if (this.draftTimer >= 0) {
      clearTimeout(this.draftTimer);
    }
    this.draftTimer = delay(() => {
      this.draftTimer = -1;
      if (this.currentChat.length > 0) {
        this.config.saveDraft(this.currentChat, text).catch(() => {
          // 落盘失败：静默（下次输入还会再存一次）
        });
      }
    }, 600);
  }

  /** 有回合在跑 ⇒ 开启 600ms 脉冲；空闲 ⇒ 关掉（绝不留后台定时器）。 */
  /** 应用是否在后台（官方性能规范 §3：后台挂起非必要定时器与动画）。 */
  @State appPaused: boolean = false;

  onPageHide(): void {
    // 进后台：停掉脉冲与打字机的所有定时器（降功耗；回前台自动恢复）
    this.appPaused = true;
    setAppPaused(true);
    if (this.runwayChatId.length > 0) {
      this.runwayPausedInBg = true;
    }
    // ⛔ 记基线（用户 2026-10-22：「转后台要记录当前 iter + turn id」）：
    //   冻结期间事件会丢/状态会被污染，回前台必须拿"离开那一刻"的基线去比对，
    //   而不是拿被污染后的本地状态 ⇒ 否则分不清"我落后"与"服务端没进展"。
    const bgStore: ChatStore | null = this.store;
    if (bgStore !== null) {
      bgStore.markBackground();
    }
    this.bumpTailEpoch();
    this.syncPulse(false);
    this.syncPanelPoll();
  }

  /** 通知所有 LiveTailView 重建打字机 setInterval（后台被系统冻结后必须换一个新 timer）。 */
  private bumpTailEpoch(): void {
    const v: number | undefined = AppStorage.get<number>('xbotTailEpoch');
    AppStorage.setOrCreate('xbotTailEpoch', (v === undefined ? 0 : v) + 1);
  }

  /**
   * EntryAbility.onForeground 的代数变化（即使页面没有重新 show 也触发）。
   * 与 onPageShow 同一套动作；store 内部 1.2s 节流，避免双触发。
   */
  private onAppResumed(): void {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    this.appPaused = false;
    setAppPaused(false);
    if (this.runwayChatId.length > 0) {
      this.runwayPausedInBg = true;
      this.clearStaleRunwayIfIdle();
    }
    this.userScrolling = false;
    this.userTouchActive = false;
    this.bumpTailEpoch();
    setUiScrolling(false);
    // ⛔ 严禁在回前台时重置 `followBottom = true`：
    //   若用户离开前本就在底部，`followBottom` 原本就是 `true`（后台新消息照常自动跟底）；
    //   若用户离开前已上翻阅读历史（`followBottom === false`）或身处历史碎片窗口（`hasNewer === true`），
    //   强行置 `true` 会导致切回应用瞬间被 `syncFrom` 直接拉回底部。
    if (this.hasNewer) {
      this.followBottom = false;
    }
    this.restartPulse();
    this.syncPanelPoll();
    // ⛔ **第一件事**：轻量 liveness 探针（`get_active_progress`，不读 DB）——
    //   用户 2026-10-21 定向「切回来必须立刻检查会话状态……每次切回来必须要调这种轻量接口
    //   检查自己是否 stall」。判 stall 时它会**立刻**触发权威重载（绕过节流）。
    //   放在 `loadHistory` 之前：重历史可能慢/被节流，但 stall 必须第一时间被发现。
    store.probeActiveStall('foreground').catch(() => {
      // 探针失败静默（弱网/旧服务端）
    });
    store.sse.resumeFromForeground(Date.now());
    store.sse.probeNow(Date.now());
    store.sse.forceReconnect();
    // ⛔ 连续性判据驱动（用户 2026-10-22）：NONE 只对账会话树 / GAP 只补洞 /
    //   RELOAD（换轮·后台跑完·服务端要求）才走权威重载。旧实现**无条件**重历史。
    store.resumeContinuity('foreground').catch(() => {
      // 恢复失败不阻断回前台（SSE 探活/重连已各自处理）
    });
  }

  onPageShow(): void {
    this.appPaused = false;
    setAppPaused(false);
    if (this.runwayChatId.length > 0) {
      this.runwayPausedInBg = true;
      this.clearStaleRunwayIfIdle();
    }
    // 同一枪（与 onAppResumed 幂等：探针只读 + 判定，重复调用无副作用）
    const probeStore: ChatStore | null = this.store;
    if (probeStore !== null) {
      probeStore.probeActiveStall('pageshow').catch(() => {
        // 静默
      });
    }
    this.userScrolling = false;
    this.userTouchActive = false;
    this.bumpTailEpoch();
    // 后台可能把滚动挂起标志留在 true（触摸/滚动的恢复定时器也被系统冻结）⇒
    // 回前台必须先解除，否则同步逻辑会永远早退、行内容停留在旧 turn。
    setUiScrolling(false);
    // ⛔ 保留用户离开前的阅读视角（与 onAppResumed 同口径）：不强行覆盖 `followBottom = true`。
    if (this.hasNewer) {
      this.followBottom = false;
    }
    this.restartPulse();
    this.syncPanelPoll();
    // 回前台强制探活（旁路，仅此处一处调用）：`readTimeout:0` ⇒ 连接被中间设备静默掐死时
    // **收不到 `dataEnd`**，`dataEnd→scheduleReconnect` 那条路根本不走 ⇒ 界面看着在连、其实早死
    // （表现：消息不再更新）。`SseClient.forceReconnect()` 自判（久无帧 + 非 idle + 2s 节流，
    // 见 core/sse.ets:164-203），复用 `scheduleReconnect()` ⇒ 带 `last_event_id` 续传、不清会话状态；
    // 不需要页面传上下文，任何异常它内部已吞掉（返回 false）。**只在 onPageShow 调一次**，
    // 绝不放进 build()/高频回调（避免重连风暴）。
    const store: ChatStore | null = this.store;
    if (store !== null) {
      // ⛔ 回前台**必须**显式驱动一次看门狗：`forceReconnect` 只在 `state === 'open'` 时动手
      //   （防双连接）⇒ 若切后台时停在 `connecting`/`reconnecting`（退避计时器随后被系统挂起丢弃），
      //   它就**永远 no-op** ⇒ 永久"重新连接中"（用户 2026-10-16 P0）。
      //   `probeNow` 覆盖三种卡死态：①`open`+久无帧；②尝试挂死（无帧超 stall）；③**计时器丢失**
      //   （`retryPending` 已按 `reconnectDueAt` 到期判定，见 `core/sse.ets`）⇒ 直接重开。
      store.sse.resumeFromForeground(Date.now());
      store.sse.probeNow(Date.now());
      store.sse.forceReconnect();
      // ⛔ 连接状态 `open` 不代表数据没丢：休眠期间服务端可能已处理通知/回合并 idle，
      //   SSE ring 也可能已淘汰。回前台必须做一次权威 poll（session-tree + history），
      //   否则用户不重新打开 App 就永远看不到最新内容（用户 2026-10-18 P0）。
      // 同一处连续性判据（与 onAppResumed 幂等：快照 1s 缓存 ⇒ 回前台只打一枪）
      store.resumeContinuity('page-show').catch(() => {
        // 静默：失败不影响页面恢复
      });
    }
    // 回前台补一次 Push Token 登记（静默、幂等：token 变了才真报，见 core/pushreg.pushShouldRegister）
    this.syncPushReg();
  }

  /** 当前所有浮层的状态投影（给 core/overlays 的纯函数用）。 */
  private overlayState(): OverlayState {
    return {
      drawer: this.showDrawer,
      // ⚠️ `settings` / `prefs` 是 `core/overlays.OverlayState` 的**既有字段**（该类型是给别人用的
      //    封闭契约）⇒ 两个旧设置浮层已删，这里恒 `false`（返回键链路上对应分支不再可达）。
      settings: false,
      prefs: false,
      queue: this.showQueue,
      plugins: this.showPlugins,
      selfCheck: this.showSelfCheck,
      status: this.showStatus,
      model: this.showModel,
      panels: this.showPanels,
      sessMenu: this.sessMenuId.length > 0,
      searchHits: this.showSearchHits,
      ctxMenu: this.ctxOpen,
      image: this.imagePixel !== null || this.imageBusy,
      webPanel: this.panelUrl.length > 0,
    };
  }

  /**
   * **是否有任何模态浮层打开** —— 仅用于那层统一遮罩（见 `build()` 顶部）。
   *
   * ⛔ 为什么**不能**直接用 `core/overlays.hasOverlay(this.overlayState())`（我第一版就是这么写的，
   *    装机量测当场否掉）：`overlayState()` 是**返回键链路**的契约子集，字段表由 `core/overlays`
   *    `OverlayState` 定死（drawer/settings/prefs/queue/plugins/selfCheck/status/model/panels/
   *    sessMenu/searchHits/ctxMenu/image/webPanel）⇒ **不含** `showTerminal` / `showTaskDetail` /
   *    `showCronDetail` / `showGit` / `showFiles` / `showSkills` / `showSessionStats` /
   *    `showNewSession` ⇒ 用它对终端 sheet 恒假、遮罩不出现（实测：终端打开时页面状态行仍是
   *    `#9e9fa9` 原亮度，与修复前逐像素相同）。
   *
   * ⛔ 判据同源：`tools/tests/sheet_scrim_wiring.test.ts` 静态扫描 `build()` 里**每一个**
   *    `if (this.showX)` 浮层块，断言其旗标都在本方法里被消费 ⇒ 新增浮层忘了加进来会**红**
   *    （否则就是本仓 `AGENTS.md` 反复警告的"死消费/假绿"）。
   *
   * 不含 `showSplash`：开屏是**不透明**品牌画布（`core/splash.ets`）⇒ 背后没有可见内容，
   * 加遮罩无意义（也避免与 T2 渐隐过渡抢帧）。
   */
  private anyModalOpen(): boolean {
    return this.showDrawer || this.showNewSession || this.showQueue || this.showPlugins
      || this.showFiles || this.showSkills || this.showSessionStats || this.showSelfCheck
      || this.showStatus || this.showReview || this.showV6Hub || this.showArtifactReader || this.showMemory || this.showModel || this.showPanels || this.showTaskDetail
      || this.showCronDetail || this.showGit || this.showSsh || this.showTerminal || this.showSettingsPanel
      || this.showLog
      || this.showPluginHost || this.sessMenuId.length > 0 || this.showSearchHits
      || this.ctxOpen || this.imagePixel !== null || this.imageBusy
      || this.panelUrl.length > 0 || this.askUser !== null;
  }

  /**
   * 返回键 = web 的 `Esc`：先关**最上层**浮层；没有浮层才交还系统（退出/回桌面）。
   *
   * ⛔ 此前原生端**没有**任何返回键处理 ⇒ 浮层打开时按返回直接退出应用
   * （与 web 用户按 Esc"关弹窗"的语义不一致，且会误退）。AskUser 是服务端权威
   * 的必答项，故意不在此关闭（见 core/overlays.topOverlay 的说明）。
   */
  onBackPress(): boolean {
    // 全屏插件宿主浮层：优先关"承载的宿主页"，其次关整个浮层（与 WebSurface 的 ‹ 返回同序）
    if (this.showPluginHost) {
      if (this.pluginPageUrl.length > 0) {
        this.pluginPageUrl = '';
        this.pluginPageTitle = '';
      } else {
        this.showPluginHost = false;
      }
      return true;
    }
    // 全屏设置分区面板（工具/模型/智能体）优先于既有浮层栈关闭（它是渲染在最上层的全屏层）
    if (this.showSettingsPanel) {
      this.showSettingsPanel = false;
      return true;
    }
    // 新建会话弹层（与设置面同款：不进 `OverlayState` 封闭枚举，先于既有浮层栈关闭）
    if (this.showNewSession) {
      this.showNewSession = false;
      return true;
    }
    // 任务/定时/终端详情（都从运行面板内开出 ⇒ 必须先于 `panels` 关，否则返回键会连面板一起收）
    if (this.showCronDetail) {
      this.showCronDetail = false;
      return true;
    }
    // 原生 Git 面板（顶层浮层）：**详情形态先回列表**，列表形态才关面板（与组件内返回键同序）
    if (this.showGit) {
      // ⛔ 例外（用户 2026-10-17 要求的返回栈）：本次 diff 是 **web 插件**请求的覆盖层
      // ⇒ 系统返回必须**回 web view**（关面板），不能落进原生列表（列表此时也没有上下文数据，
      //   实测会显示"当前会话的工作目录不是 Git 仓库"，纯误导）。
      if (this.gitFromWeb) {
        this.closeGitPanel();
        return true;
      }
      if (this.gitMode !== 'list') {
        this.gitMode = 'list';
      } else {
        this.showGit = false;
      }
      return true;
    }
    // 远程机器面板（顶层浮层，web 内置插件 `xbot.ssh-runner`）
    if (this.showSsh) {
      this.showSsh = false;
      return true;
    }
    if (this.showMemory) {
      this.showMemory = false;
      return true;
    }
    if (this.showArtifactReader) {
      this.showArtifactReader = false;
      return true;
    }
    if (this.showHandoffSheet) {
      this.showHandoffSheet = false;
      return true;
    }
    if (this.showV6Hub) {
      this.showV6Hub = false;
      return true;
    }
    if (this.showReview) {
      this.showReview = false;
      return true;
    }
    const code: OverlayCode = topOverlay(this.overlayState());
    if (code === '') {
      return false;
    }
    this.closeOverlay(code);
    return true;
  }

  private closeOverlay(code: OverlayCode): void {
    switch (code) {
      case 'webPanel': this.panelUrl = ''; break;
      case 'image': this.closeViewer(); break;
      case 'ctxMenu': this.ctxOpen = false; break;
      case 'searchHits': this.showSearchHits = false; break;
      case 'sessMenu': this.sessMenuId = ''; this.sessConfirmDelete = ''; break;
      case 'panels': this.closePanels(); break;
      case 'model': this.showModel = false; break;
      case 'status': this.showStatus = false; break;
      case 'selfCheck': this.showSelfCheck = false; break;
      case 'plugins': this.showPlugins = false; break;
      case 'queue': this.showQueue = false; break;
      case 'drawer': this.closeDrawer(); break;
      default: break;
    }
  }

  /** 收起会话抽屉（临界阻尼物理弹簧 + 触感反馈，支持跟手甩动初速度；一并复位改名态）。 */
  private closeDrawer(velocity: number = 0): void {
    if (!this.showDrawer) {
      return;
    }
    this.buzz(HAPTIC_EVENT_SELECT);
    this.getUIContext().animateTo(animDrawerClose(velocity), () => {
      this.showDrawer = false;
      this.renamingId = '';
      this.drawerDragX = 0;
    });
  }

  /** 计算当前聊天区轻量指纹，用于判断抽屉打开期间聊天内容是否真有变动（避免 loadSessionsPage 触发无谓整页 syncFrom）。 */
  private drawerChatFpOf(s: ChatStore | null): string {
    if (s === null) {
      return '';
    }
    const lp = s.liveProgress();
    return `${s.currentChatId}|${s.rows.length}|${s.busy ? 1 : 0}|${s.connState}|${lp.eventSeq}|${lp.phase}|${lp.streamContent.length}|${s.historyLoading ? 1 : 0}|${s.hasMore ? 1 : 0}`;
  }

  /** 回前台必须**换掉**可能被系统冻结的 pulse 定时器；否则 `pulseTimer>=0` 会让
   *  `syncPulse` 直接 return，`checkLiveSignalStall` 永不运行 ⇒ 卡在「思考中」且不 resync。 */
  private restartPulse(): void {
    if (this.pulseTimer >= 0) {
      clearInterval(this.pulseTimer);
      this.pulseTimer = -1;
    }
    this.syncPulse(this.busy);
  }

  private syncPulse(busy: boolean): void {
    // §21.122bx：浮层覆盖聊天区时**停掉装饰动效**（流光扫过 live pill；被浮层盖住 ⇒ 无人看见）
    // —— 这条 600ms 的页级 `@State` 写入会把**整页标脏**，与浮层入场动画抢帧预算。
    // 浮层关闭后随下一帧 `sync` 自动复起（`sync` 每次都会调本方法）。
    // ⛔ 审计确证（ui-state-audit #5）：此前把 `anyModalOpen()` 写进**开关** ⇒ 浮层打开
    //   定时器被清，而"关浮层"不是 `sync` 的必然触发点 ⇒ 流式中开过面板再断流，可能**永久**
    //   停在「思考中…/停止」（stall 检测也一起停了）。⇒ 开关只看 busy/后台；
    //   浮层期只跳过**装饰性写**（`sweepX`），正确性检测（stall）照跑。
    if (busy && !this.appPaused && this.pulseTimer < 0) {
      this.pulseTimer = setInterval(() => {
        // ⚡ 2026-10-20 P0 掉帧修复：用户滚动/触摸时**跳过本拍**——`sweepX` 是**页级 `@State`**，
        //   每拍写入 ⇒ 整页 build() 重跑 ⇒ 与滚动手势争主线程 ⇒ 用户可感知的周期性掉帧。
        //   本拍跳过只是装饰流光暂停（无人盯着扫光看），抬手/停滚后下一拍自然续上。
        // ⛔ 顺序：**先**做 stall 检测（正确性），**再**跳过装饰性写（性能）。
        //   旧实现在滚动/触摸时整拍 return ⇒ 手指按在屏上/标志卡住时**永不检测 stall**
        //   ⇒ busy 永久卡死（用户 2026-10-21 亲报「一直显示 busy，为什么不触发 resync」）。
        this.checkLiveSignalStall();
        // 浮层期：只跳过装饰性写（`sweepX` 是页级 @State，写它会把整页标脏）。
        if (this.anyModalOpen()) {
          return;
        }
        if (this.userScrolling || this.userTouchActive) {
          return;
        }
        // 同一拍顺手推进流光位置（避免为装饰再开一个定时器）
        this.sweepX = this.sweepX >= 300 ? -80 : this.sweepX + 110;
      }, 600);
      return;
    }
    if (!busy && this.pulseTimer >= 0) {
      clearInterval(this.pulseTimer);
      this.pulseTimer = -1;
    }
    if (!busy) {
      this.liveWaitTicks = 0;
      this.liveWaitResynced = false;
    }
  }

  /**
   * busy 状态机的不变量：**busy ⟹ 必须有 live 信号**。
   * 若连续 3 拍没有任何 live 行/在飞内容，说明 SSE 事件/行投影断了 ⇒ 请求一次权威 resync。
   * 这不是"到期重置"：不变量本身要求进入 resync 状态；live 信号恢复后立即退出等待态。
   */
  private checkLiveSignalStall(): void {
    if (!this.busy) {
      this.liveWaitTicks = 0;
      this.liveWaitResynced = false;
      return;
    }
    const sig: BusySignals = this.busySignals();
    // ⛔ 若页面已无 live 行（`!this.hasLiveRow`，用户正盯着底部「思考中…」占位），
    //   不得让 legacy `this.state` 的残留 `liveHasContent` 屏蔽 stall 检测。
    const hasLiveSignal: boolean = sig.tailShowsIndicator || (this.hasLiveRow && sig.liveHasContent);
    if (hasLiveSignal) {
      this.liveWaitTicks = 0;
      this.liveWaitResynced = false;
      return;
    }
    this.liveWaitTicks = this.liveWaitTicks + 1;
    // ⛔ 只有"**事件流停了**"才算 stall：最近 LIVE_STALL_SILENT_MS 内没有任何 store 更新。
    //   否则（事件在动、只是此刻没有在飞内容）**绝不** resync —— 那会把 busy 闪成 idle。
    const silentMs: number = Date.now() - this.lastStoreUpdateAtMs;
    if (silentMs < LIVE_STALL_SILENT_MS) {
      return;
    }
    if (this.liveWaitTicks >= 3 && !this.liveWaitResynced) {
      this.liveWaitResynced = true;
      const st: ChatStore | null = this.store;
      if (st !== null) {
        st.probeActiveStall('live-stall').catch(() => {});
        st.resyncAfterResume('live-stall');
      }
    } else if (this.liveWaitTicks >= 25 && this.liveWaitResynced) {
      // 约 15s 后仍处于无 live 信号卡死态 ⇒ 允许再次探活校准，避免一次网络抖动后永久放弃
      this.liveWaitTicks = 0;
      this.liveWaitResynced = false;
    }
  }

  /**
   * 运行面板**轮询**：补一拍 + 按**最新**数据重排下一拍（自续期 `setTimeout`，同 `core/sse.ets` 看门狗）。
   *
   * ⛔ 为什么必须有：此前面板**只在**「打开 / 切 tab / 手点刷新」取数 ⇒ 面板开着时数据是**死的**
   *    （后台任务跑完、子代理状态翻转都不会更新）—— 用户口径「任务管理做的很差」的可修点。
   * ⚠️ 周期判据走 `core/panels.panelPollMs`（与「哪条在跑」的渲染判据同一份纯函数 ⇒ 不可能不一致）。
   * ⚠️ 只补**当前 tab** 那一拍（`refreshPanel()` 自带 `panelBusy` 排队守卫、失败 toast，⛔ 不重复实现）。
   */
  private async panelPollStep(): Promise<void> {
    if (!this.showPanels || this.appPaused) {
      return;
    }
    await this.refreshPanel();
    this.syncPanelPoll();
  }

  /**
   * 布防/撤防运行面板轮询（**唯一布防点**）。
   *
   * 触发点：开面板 / 切 tab / 关面板（含 `closeOverlaysAboveDrawer`）/ 前台↔后台；另外每拍结束后
   * 由 `panelPollStep()` 重排（数据变了 ⇒ 周期从 30s 切到 2s，反之亦然 —— 与 web `useTasks.ts:117`
   * 的 `useEffect([bgTasks])` 同效果）。
   * ⛔ 幂等：先无条件清掉旧定时器再按需重排（⛔ 绝不叠加两个定时器）。
   */
  private syncPanelPoll(): void {
    if (this.panelPollTimer >= 0) {
      clearTimeout(this.panelPollTimer);
      this.panelPollTimer = -1;
    }
    if (!this.showPanels || this.appPaused) {
      return;
    }
    this.panelPollTimer = setTimeout(() => {
      this.panelPollTimer = -1;
      void this.panelPollStep();
    }, panelPollMs(this.bgTasks, this.subagents));
  }

  private scheduleSync(store: ChatStore): void {
    // ⚠️ 只有**当前会话**的 store 能驱动界面：池里后台会话的更新照常积累在它自己的
    // 状态里，但绝不能覆盖正在显示的会话（否则两个会话的事件互相打架）。
    if (store !== this.store) {
      return;
    }
    // 详情补拉（边沿触发、无定时器）：有失败记账 + 当前不在跑 ⇒ 补一次（见 `detailMissed`）。
    void this.retryMissedDetails(store);
    // #7-1（2026-10-17）：bg_task_output 增量旁路——详情面板实时化（帧内直追，不等去抖节拍）。
    if (store.lastBgOutputSeq !== this.lastBgOutputSeen) {
      this.lastBgOutputSeen = store.lastBgOutputSeq;
      this.appendBgOutput(store.lastBgOutput);
    }
    this.pendingSync = store;
    // ── 抽屉冻结（2026-10-17 用户亲报「busy 时侧边栏滚动掉帧」）────────────────────
    //    流式期每帧 syncFrom ⇒ 整棵树重渲与抽屉滚动抢帧 ⇒ 掉帧。抽屉开着：**不进 16ms
    //    派发**（连 delay 都不排——最省），数据停留在 pendingSync 积累；关闭瞬间由
    //    onDrawerChanged 一次性刷回（「关闭一瞬间刷回来」= 用户给的方案）。
    // ⛔ 2026-10-21（state-gate-10-5 确证）：冻结的必须是**行投影/流式内容**，
    //   不能连抽屉自己的数据源一起冻 —— 否则用户在抽屉里 delete/rename/reorder 之后
    //   toast 说"已删除"但行还在（再点它就切到已删会话报错），别人的新会话也永远看不见。
    //   ⇒ 抽屉开时只做 O(sessions) 的会话树镜像（会话树本来就是抽屉的数据源）。
    if (this.showDrawer) {
      this.mirrorSessions(store);
      return;
    }
    if (this.syncScheduled) {
      return;
    }
    this.syncScheduled = true;
    delay(() => {
      this.syncScheduled = false;
      const s: ChatStore | null = this.pendingSync;
      this.pendingSync = null;
      if (s !== null && s === this.store) {
        this.syncFrom(s);
      }
    }, 16);
  }

  /**
   * 抽屉开/关回调（`@Watch`）。
   *
   * ⚡ 2026-10-20 P0 掉帧修复（用户亲报「busy 时侧边栏滚动掉帧」）：
   *   打开瞬间**停掉 pulse 定时器**——`syncPulse` 只在 `syncFrom` 里调，而抽屉冻结
   *   期间 `syncFrom` 被跳过 ⇒ pulse timer 在 drawer 打开前已启动的话会**继续跑**，
   *   每 600ms 写 `@State sweepX` ⇒ 整页重渲 ⇒ DrawerSheet builder 重跑 ⇒ 掉帧。
   *   关闭瞬间由 `pendingSync` 刷回的 `syncFrom` → `syncPulse` 自动复起（busy 时）。
   *
   * 关闭瞬间：把冻结期间积累的 pendingSync **一次性刷回**（见 scheduleSync 的冻结注释）。
   * ⚠️ 只在关（false 转变）时刷——打开时不动（打开那一刻本来就没有冻结数据）。
   */
  private drawerSyncTimer: number = -1;

  onDrawerChanged(): void {
    // ⚡ 打开时停掉 pulse timer（防止 600ms @State 写入导致掉帧）
    if (this.showDrawer) {
      if (this.drawerSyncTimer >= 0) {
        clearTimeout(this.drawerSyncTimer);
        this.drawerSyncTimer = -1;
      }
      if (this.pulseTimer >= 0) {
        clearInterval(this.pulseTimer);
        this.pulseTimer = -1;
      }
      return;
    }
    // ⚡ 关键优化（消除关闭侧边栏卡顿 2s）：
    //   `closeDrawer()` 在 `animateTo` 闭包里置 `showDrawer = false`，若此处同步调用
    //   `syncFrom(s)` 会把整页状态重建与抽屉退场动画绑在同一帧里阻塞主线程。
    //   延迟到抽屉退场动画（~240ms）结束后再补一次 `syncFrom`，让收起动画满帧丝滑。
    if (!this.showDrawer && this.pendingSync !== null) {
      const s: ChatStore | null = this.pendingSync;
      this.pendingSync = null;
      // ⚡ 消除首次关闭侧边栏卡顿：若打开期间仅 loadSessionsPage 更新了会话列表
      // （mirrorSessions 已同步）而聊天区内容指纹未变，则无需跑整页 syncFrom。
      if (s !== null && this.drawerChatFpOf(s) === this.drawerOpenChatFp) {
        return;
      }
      if (this.drawerSyncTimer >= 0) {
        clearTimeout(this.drawerSyncTimer);
      }
      this.drawerSyncTimer = setTimeout(() => {
        this.drawerSyncTimer = -1;
        if (!this.showDrawer && s !== null && s === this.store) {
          this.syncFrom(s);
        }
      }, 280);
    }
  }

  private attach(store: ChatStore): void {
    const prev: ChatStore | null = this.store;
    if (prev !== null && prev !== store) {
      prev.setResumeActive(false);
    }
    store.setResumeActive(true);
    this.store = store;
    // 换 store 即作废旧 store 的延迟投影（登录/切换路径）。
    this.pendingSync = null;
    this.syncScheduled = false;
    // ⛔ **重要 API 错误 ⇒ 弹提示**（用户 2026-10-16 明确要求）。`XbotHttp` 在
    //   网络失败 / 非 2xx / 信封 `ok=false` 时回调本钩子；401 走 `onUnauthorized` 单独处理。
    //   去重：同一条文案 4s 内只弹一次（轮询/并发重复失败不刷屏）。
    store.http.onApiError = (path: string, message: string) => {
      this.toastApiError(path, message);
    };
    this.syncFrom(store);
  }

  /** 上一次 API 错误提示的文案与时刻（`toastApiError` 去重用）。 */
  private lastApiErrMsg: string = '';
  private lastApiErrAt: number = 0;

  /** API 错误 toast（同文案 4s 去重）。 */
  private toastApiError(path: string, message: string): void {
    const now: number = Date.now();
    if (message === this.lastApiErrMsg && now - this.lastApiErrAt < 4000) {
      return;
    }
    this.lastApiErrMsg = message;
    this.lastApiErrAt = now;
    log('api', `${path}: ${message}`);
    this.toast(`请求失败：${message}`);
  }

  /** 日志快照（新→旧）。 */
  /** 消费「打开 SSE 重放页」的一次性标记（`aa start --ps replay true`，调试用）。 */
  private maybeOpenSseReplay(): void {
    const want: boolean | undefined = AppStorage.get<boolean>('openSseReplay');
    if (want === true) {
      AppStorage.setOrCreate<boolean>('openSseReplay', false);
      // 延到首帧后再跳（`aboutToAppear` 里直接 pushUrl 会在页面尚未挂载时抛错 ⇒ 白屏/被弹回）
      setTimeout(() => {
        try {
          router.pushUrl({ url: 'pages/SseReplay' });
        } catch (e) {
          console.warn(`[replay] push failed: ${JSON.stringify(e)}`);
        }
      }, 300);
    }
  }

  private logLines(): LogLine[] {
    return logLinesNewestFirst();
  }

  /** 全部日志（旧→新，逐行）——「复制」按钮导出用（⛔ 与列表渲染同源）。 */
  private logAllText(): string {
    const newest: LogLine[] = this.logLines();
    const out: string[] = [];
    for (let i = newest.length - 1; i >= 0; i--) {
      out.push(logLineText(newest[i]));
    }
    return out.join('\n');
  }

  /** 「应用日志」浮层（用户 2026-10-16 要求；入口在「设置 → 开发者」）——
   *  全屏面板：标题 + 可滚动日志 + 复制/清空/关闭。 */
  @Builder
  LogSheet() {
    Column({ space: SP_2 }) {
      Row() {
        Text(`应用日志（${this.logLines().length}）`)
          .fontSize(typeOf('type.body').size)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.pal().textPrimary)
          .layoutWeight(1)
        Row({ space: SP_1 }) {
          Text('SSE REC')
            .fontSize(FS_CAPTION)
            .fontColor(this.sseRecord ? this.pal().accentText : this.pal().textMuted)
          Toggle({ type: ToggleType.Switch, isOn: this.sseRecord })
            .onChange((on: boolean) => {
              this.sseRecord = on;
              AppStorage.setOrCreate<boolean>('sseRecord', on);
              this.toast(on ? 'SSE REC ON' : 'SSE REC OFF');
            })
        }
        .margin({ right: SP_2 })
        Text('REPLAY')
          .fontSize(FS_CAPTION).fontColor(this.pal().accentText)
          .padding({ left: SP_3, right: SP_3, top: SP_2, bottom: SP_2 })
          .onClick(() => {
            router.pushUrl({ url: 'pages/SseReplay' });
          })
        Text(i18nT('复制'))
          .fontSize(FS_CAPTION).fontColor(this.pal().accentText)
          .padding({ left: SP_3, right: SP_3, top: SP_2, bottom: SP_2 })
          .onClick(() => {
            void this.copyText(this.logAllText(), i18nT('全部日志'));
          })
        Text(i18nT('清空'))
          .fontSize(FS_CAPTION).fontColor(this.pal().accentText)
          .padding({ left: SP_3, right: SP_3, top: SP_2, bottom: SP_2 })
          .onClick(() => {
            appLog.clear();
            this.logTick++;
          })
        Text(i18nT('关闭'))
          .fontSize(FS_CAPTION).fontColor(this.pal().textSecondary)
          .padding({ left: SP_3, right: SP_3, top: SP_2, bottom: SP_2 })
          .onClick(() => {
            this.showLog = false;
          })
      }
      .width('100%').alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: SP_1 }) {
          if (this.logLines().length === 0) {
            Text(i18nT('暂无日志'))
              .fontSize(FS_CAPTION).fontColor(this.pal().textMuted)
              .width('100%').textAlign(TextAlign.Start)
          }
          ForEach(this.logLines(), (l: LogLine, i: number) => {
            Text(logLineText(l))
              .fontSize(FS_CAPTION)
              .fontFamily('monospace')
              .fontColor(this.pal().textSecondary)
              .width('100%')
              .textAlign(TextAlign.Start)
              .copyOption(CopyOptions.LocalDevice)
          }, (l: LogLine, i: number) => `lg#${i}#${l.at}#${this.logTick}`)
        }
        .width('100%').alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1).width('100%').align(Alignment.TopStart)
      .scrollBar(BarState.Auto)
    }
    .width('100%').height('100%')
    .padding({ left: SP_3, right: SP_3, top: SP_3, bottom: SP_3 })
    .backgroundColor(this.pal().appBg)
  }

  private syncFrom(store: ChatStore): void {
    // 事件流活跃时间戳：stall 看门狗的唯一判据是**静默**（>=3s 无任何更新），不是“没有在飞内容”。
    this.lastStoreUpdateAtMs = Date.now();
    // ⛔ **投影身份闸**（2026-10-17 跨会话污染 P0）：延迟 flush / 旧 store 回调可能在任何
    //   时刻到达；`syncFrom` 是页面唯一投影入口，必须先确认“你还是当前 store”。
    //   否则旧 store 的 `currentChatId` 会把 `this.currentChat` 改回旧会话（页面显示 A、
    //   this.store 却是 B ⇒ 发送/取消打到 B = 状态污染）。
    if (store !== this.store) {
      return;
    }
    if (this.jumpFetchInFlight) {
      return;
    }
    // 看门狗：`onScrollStop` 若被丢（App 切后台/列表替换），`userScrolling` 会永久 true
    // ⇒ 行重建永久挂起（界面看起来卡死）。超过 2s 没有新的用户滚动帧就强制恢复一次。
    // ⛔ 审计确证（fe-render-1 #5）：判据"2s 内没有滚动帧"与"手指是否还在屏上"正交 ——
    //   手指按住**不动**（阅读常见姿势）不产生滚动帧 ⇒ 2s 后误判手势结束 ⇒ 打字机又开始推进、
    //   store 恢复就地改行 ⇒ 手指按着时行高自己变。⇒ 触摸期间一律不恢复。
    if (this.userScrolling && !this.userTouchActive && Date.now() - this.lastUserScrollAtMs > 2000) {
      this.userScrolling = false;
      setUiScrolling(false);
      const s: ChatStore | null = this.store;
      if (s !== null) {
        s.suspendUiUpdates(false);
      }
    }
    // ⛔ 休眠/手势丢失会把 `uiSuspended`/`uiIsScrolling` 留成 true；新迭代来了也必须
    //    能立刻恢复，不能等下一次 onScrollStop（它可能永远不会来）。没有滚动/触摸/后台时，
    //    每次投影都清一次（`suspendUiUpdates(false)` 在已恢复时是 O(1) 空操作）。
    if (!this.userScrolling && !this.userTouchActive && !this.appPaused) {
      setUiScrolling(false);
      const s2: ChatStore | null = this.store;
      if (s2 !== null) {
        s2.suspendUiUpdates(false);
      }
    }
    // ⚡ 2026-10-20 P0：用户滚动/触摸时跳过整个 syncFrom——避免任何 @State 更新触发
    //   re-render 与用户手势争主线程（streaming ~50fps SSE 驱动 ⇒ 逐帧整页 build ⇒ 掉帧）。
    //   store 已自行处理 SSE 事件，页面 @State 只是投影；手势结束后的下一帧 syncFrom 自然补上。
    //   会话切换必须立即处理（否则跨会话渲染错乱）。
    //   · `userScrolling`（onWillScroll 置位，含 FLING）：惯性期间不需要任何更新；
    //   · `userTouchActive`（onTouch Down 置位，**早于** onWillScroll）：覆盖"手指刚按下、
    //     滚动还没开始"的那几帧 —— 否则那几帧仍逐帧 build，用户可感知"卡一下"。
    //   ⛔ `userTouchActive` 只在 **busy**（流式）时跳过：非 busy 无高频帧，无需牺牲即时性。
    //   ⚠️ 丢字与"跳过 syncFrom"**无关**（真因是 MarkdownView 列表 ForEach key 不含内容，
    //      已单独修）：本早退只在手指在屏上时生效，抬手后立即恢复，文本不会丢。
    if ((this.userScrolling || (this.userTouchActive && this.busy)) && this.currentChat === store.currentChatId) {
      // ⛔ 只跳过**重活**（行投影/指纹/LazyForEach diff），但 O(1) 的**按钮真源**必须
      //   继续同步：否则滚动期间 `this.busy` / `connState` 冻结 ⇒ 回合结束后输入框
      //   仍显示「停止」/ 发送被陈旧连接态拦死（用户症状：点停止/发送无反应）。
      this.busy = store.busy;
    // 把"回合是否在跑"投影到 AppStorage —— `EntryAbility.onBackground` 据此决定
    // 是否在**进后台那一刻**补一次短时任务（否则进程被 Freeze ⇒ 实况窗停更，真机实证）。
    {
      const busyNow: boolean = store.busy;
      if (AppStorage.get<boolean>('turnBusy') !== busyNow) {
        AppStorage.setOrCreate<boolean>('turnBusy', busyNow);
      }
    }
      this.connState = store.connState;
      // ⛔ 2026-10-21（state-gate-9-3 确证）：`historyLoading` / `hasMore` / `loadingMore`
      //   的镜像在早退之后 ⇒ 滚动或按住屏幕期间这三项是**冻结副本**：历史已到但骨架屏不退
      //   （或该出不出现），头项一直写"更早的历史消息"而不是"正在加载更早…"。
      //   三者都是 O(1) 布尔读取（真源在 store）⇒ 与 busy/connState 同批同步，零渲染代价。
      this.historyLoading = store.historyLoading;
      this.hasMore = store.hasMore;
      this.hasNewer = store.hasNewer;
      this.loadingMore = store.loadingMore;
      this.loadingNewer = store.loadingNewer;
      this.sessionsHasMore = store.sessionsHasMore;
      this.sessionsArchivedCount = store.sessionsArchivedCount;
      this.sessionsArchivedFilter = store.sessionsArchivedFilter;
      this.sessionsWorkDirFilter = store.sessionsWorkDirFilter;
      this.sessionsProjects = store.sessionsProjects.slice();
      this.loadingMoreSessions = store.loadingMoreSessions;
      return;
    }
    // 自愈：not busy 却残留空 live 行（迟到事件造的）⇒ 先删掉再投影，避免 busy 被钉死
    store.pruneEmptyLiveRowIfIdle();
    // v6 实时交互同步（仅在变化时写 @State，零流式重绘开销）
    const nextPendingAsks: V6AskCard[] = pendingAsksForSession(store.v6Asks, '');
    if (nextPendingAsks.length !== this.v6Asks.length) {
      this.v6Asks = nextPendingAsks;
    }
    const artSig: string = this.v6ArtifactsSignature(store.v6Artifacts, store.v6ArtifactsLoaded);
    if (artSig !== this.v6ArtifactsSig) {
      this.v6ArtifactsSig = artSig;
      this.v6Artifacts = store.v6Artifacts.slice();
      setLiveArtifactsSnapshot(store.currentChatId, this.v6Artifacts, store.v6ArtifactsLoaded);
      this.v6ArtifactsRevSeq = this.v6ArtifactsRevSeq + 1;
      AppStorage.setOrCreate<number>(V6_ARTIFACTS_REV_KEY, this.v6ArtifactsRevSeq);
    }
    const cmtSig: string = this.v6CommentsSignature(store.v6Comments);
    if (cmtSig !== this.v6CommentsSig) {
      this.v6CommentsSig = cmtSig;
      this.v6Comments = store.v6Comments.slice();
      setLiveCommentsSnapshot(store.currentChatId, this.v6Comments);
      this.v6CommentsRevSeq = this.v6CommentsRevSeq + 1;
      AppStorage.setOrCreate<number>(V6_COMMENTS_REV_KEY, this.v6CommentsRevSeq);
    }
    if (store.v6Branches.length !== this.v6Branches.length) {
      this.v6Branches = store.v6Branches.slice();
    }
    if (store.v6SideSessions.length !== this.v6SideSessions.length) {
      this.v6SideSessions = store.v6SideSessions.slice();
    }
    if (store.sessionMode !== this.sessionMode) {
      this.sessionMode = store.sessionMode;
    }
    // ── ⛔ 真机严重事故（"所有会话都渲染了第一个打开的会话的迭代"）的顺序契约 ──
    // ① **会话身份必须最先落定**：下面行指纹 / 行键 / live 尾 全部以 `this.currentChat` 为准，
    //    它排在后面会让行键仍用**旧会话 id**（跨会话键仍碰撞 = 复用旧条目）。
    // ② **指纹缓存必须随身份作废**：行 id 是**每 store 独立计数**（`live-1`/`a-1`…），
    //    两个会话的行指纹可能**逐字相同** ⇒ 不重置就永远不刷新 `this.rows`
    //    （表现为"切到哪个会话都显示上一个会话的内容"，且 busy 与内容来自不同会话 = 状态混乱）。
    if (identityChanged(this.currentChat, store.currentChatId)) {
      // ⛔ 切会话诊断（用户点名要的）：页面侧看见的"身份切换"（含渲染入口的关键量）。
      console.debug(`[SWITCH] page identity ${this.currentChat} -> ${store.currentChatId} sid=${store.sid} storeRows=${store.rows.length} dsBefore=${this.rowDs.count()} limit=${this.rowLimit}`);
      this.currentChat = store.currentChatId;   // ← 身份先定
      this.followBottom = true;   // 切会话：用户预期"看到最新" ⇒ 意图重置为跟随
      this.jumpingOutline = false;
      this.jumpFetchInFlight = false;
      this.loadingNewerRows = false;
      this.loadNewerCooldownUntilMs = 0;
      this.suppressAutoPageUntilMs = Date.now() + 800;
      this.clearPendingJumpTimers();
      this.rowLimit = MAX_ROWS_VISIBLE;   // 切会话重置行窗口（否则行数会无限累积增长）
      this.rowsFp = '';
      this.rowsGenMirror = -1;   // 换 store ⇒ 代数不可比，下一次必重投
      this.sessionsFp = '';
      this.queueFp = '';
      this.todosFp = '';   // 逐一会话作废（见下）
      this.pendingTodos.discard();   // 乐观覆盖层随会话作废（否则会挡住新会话的快照）
      // ⛔ live 投递的**整数代际**也必须随身份复位：两个 store 的行计数器可以从相同值
      //   开始（`liveRevision` 都从 0/1 起）⇒ 不复位会把**上一个会话**的
      //   liveText/liveBlocks 当成"未变化"继续投给新会话的行（跨会话串内容）。
      this.liveRevision = -1;
      // lane 的所有权随 store 身份结束：旧 lane 的 timer/时间戳不可跨会话。
      this.disposeLiveLane();
      if (this.liveBlocks !== EMPTY_BLOCKS) {
        this.liveBlocks = EMPTY_BLOCKS;
      }
      if (this.liveSubAgents.length > 0) {
        this.liveSubAgents = [];
      }
      this.clearLiveTail();
    }
    const sessFp: string = this.fingerprintSessions(store.sessions, store.currentChatId);
    if (sessFp !== this.sessionsFp) {
      this.sessionsFp = sessFp;
      this.sessions = store.sessions.slice();
    }
    // ⛔ 2026-10-15 streaming 掉帧修复：busy 时跳过 O(n) fingerprintRows 计算——
    //   streaming 时内容总是在增长 ⇒ contentGrew 恒 true ⇒ 跳过指纹比较省 O(n)。
    //   非 busy 时仍走指纹比较（检测内容是否变化）。
    const structural: boolean = store.rowsGen !== this.rowsGenMirror;
    this.rowsGenMirror = store.rowsGen;
    // 内容代数（O(1)）：任何一行内容变化 / 结构变化都会 +1 ⇒ 用来驱动**自动跟随底部**
    const contentRev: number = store.rowsRev;
    const grew: boolean = structural || contentRev !== this.rowsRevMirror;
    this.rowsRevMirror = contentRev;
    // ⛔ 审计确证（audit-render 1.1）：这里用**页面缓存** `this.busy` 判定"是否流式"，而它的
    //   刷新是有条件的（抽屉打开/滚动期不同步）⇒ 与消费者（`busyNow` 用 store.busy）**两个口径**，
    //   同一函数内混用会造出"页面以为在流、store 已 idle"的窗口 ⇒ 指纹跳过/整表重算错位。
    //   ⇒ 统一用 `store.busy`（唯一真源）。
    const rowsFp: string = store.busy ? '' : this.fingerprintRows(store.rows, store.currentChatId);
    // ⛔ 流式期（busy）：**只有行集合结构变了**才重投 `@State rows`；内容变化走 @ObjectLink。
    //   旧实现 `busy || …` 在每个 SSE 事件都重投 ⇒ 整页 rebuild ⇒ 与手势/滚动抢主线程。
    //   ⚠️ 但"重投数组"与"要不要跟到底部"是**两件事**（见 rowsRevMirror 的注释）。
    const contentGrew: boolean = structural || (!store.busy && rowsFp !== this.rowsFp);
    // ⛔ 2026-10-15 streaming 掉帧修复：busy 时跳过 O(n) structRowsFpOf 计算——
    //   streaming 时结构不变（只有 live 行走非懒路径）⇒ structFp 不变 ⇒ 跳过省 O(n)。
    const structFp: string = store.busy ? '' : structRowsFpOf(store.rows, store.currentChatId);
    this.structFp = structFp;   // 供 `navAnchors()` 结构记忆化（见字段注释）
    let reloadedNow: boolean = false;
    if (contentGrew) {
      // ⛔ 审计确证（fe-render-1 #2）：本函数其余 3 处都用 `store.busy`，这里却用页面缓存
      //   `this.busy`（要到函数末尾才刷新 ⇒ 回合起止帧用的是**上一帧的值**）⇒ 统一真源。
      if (!store.busy) {
        this.rowsFp = rowsFp;
      }
      // 用户在阅读历史时保持视口不变——内容增长/回前台重同步不应把用户拽回底部。
      // 必须在改写 `this.rows` 之前捕获当前锚点（行 ID + 视口内精确 y 坐标）。
      const needPinViewport: boolean = !this.followBottom && !this.loadingMoreRows
        && !this.loadingNewerRows && !this.jumpingOutline;
      const savedAnchor: [string, number, boolean] | null = needPinViewport
        ? this.captureViewportAnchor() : null;
      const savedOffset: number = needPinViewport
        ? this.listScroller.currentOffset().yOffset : 0;
      // ⛔ 2026-10-15 streaming 掉帧修复：busy 时跳过 O(n) slice——
      //   syncRowDs 在 busy 时跳过 applyRows ⇒ 不需要 @State 变化触发 LazyForEach 重建。
      //   直接用 store.rows 引用（syncRowDs 只读 liveRowRef，不依赖 @State 变化）。
      this.rows = store.busy ? store.rows : store.rows.slice();
      // live 行整条（已完成迭代 + 末尾在飞块）在 syncRowDs 里抽出为非懒尾项
      const dsReloaded: boolean = this.syncRowDs();
      reloadedNow = dsReloaded;
      // ⛔ 2026-10-20 滚动人机对抗终极修复：
      //   只有 syncRowDs 真正调了 applyRows（可能触发 onDataReloaded → List 跳顶）
      //   才需要恢复用户视口。优先用行锚点闭环恢复（`restoreViewportAnchor`），
      //   即使行窗口/前后行数变化也能像素级钉死在用户正在读的那一行；锚点缺失时再回退 yOffset。
      if (dsReloaded && needPinViewport) {
        if (savedAnchor !== null) {
          this.restoreViewportAnchor(savedAnchor);
        } else {
          delay(() => {
            try { this.listScroller.scrollTo({ xOffset: 0, yOffset: savedOffset }); } catch (e) {
              // 保位滚动是**尽力而为**：视口未挂载/越界时静默失败，下一帧会重新对齐
            }
          }, 0);
        }
      }
    } else {
      // ── 内容变化但结构未变（流式期的主路径）──
      // ⛔ 不重投 `@State rows`、不跑 `applyRows` diff（那是 O(rows)）——内容由
      //   `@Observed ChatRow` + `@ObjectLink` 直接送达行组件。**但仍必须**跑一次
      //   `syncRowDs()` 的轻量段：它负责（a）`liveRowRef/hasLiveRow` 身份，
      //   （b）把在飞内容写进页面三项 `@State` —— 否则流式内容不再前进。
      //   该段在 busy 且行数未变时是 O(1) 早退（见 `syncRowDs` 顶部）。
      this.syncRowDs();
    }
    // ⛔ 底部跟随：
    //   · 处于历史碎片跳转窗口（`store.hasNewer` / `jumpingOutline`）时绝不自动拉回底部（对齐 web `MessageList.tsx`）；
    //   · 凡触发 `onDataReloaded`（如发新消息/回合提交），List 会瞬间重置到顶部 index 0，
    //     必须立即 `scrollEdge(Edge.Bottom)` 无动画归位，绝不能用匀速动画（否则会看到视角弹飞到历史顶部再慢慢爬回来）；
    //   · 仅在结构未变（流式原地增行）且本就在底部附近时，用原生缓动 `scrollBottomGentle()` 平滑下移。
    if (!store.hasNewer && !this.jumpingOutline
      && shouldAutoScroll(this.followBottom, grew, Date.now(), this.followSuppressUntilMs) && !this.userTouchActive) {
      if (reloadedNow) {
        this.clearStreamScrollTimer();
        this.listScroller.scrollEdge(Edge.Bottom);
      } else if (!this.hasLiveRow || !store.busy || this.liveRowHeightRaw === 0) {
        this.scrollBottomGentle();
      }
    }
    this.busy = store.busy;
    if ((store.busy || this.hasLiveRow) && this.currentChat.length > 0) {
      if (this.runwayChatId !== this.currentChat) {
        this.runwayChatId = this.currentChat;
      }
      if (this.hasLiveRow && this.liveRowHeightRaw > 0) {
        this.runwayPausedInBg = false;
      }
    } else if (!store.busy && !this.hasLiveRow) {
      // 回合已空闲且无在飞 live 行：清掉交接防坠垫片；若用户发完消息切走、切回时回合已落盘，
      // 立即清空过期跑道，避免底部永久残留 ~42vh 空白。
      if (AppStorage.get<number>(RUNWAY_DIP_KEY) !== 0) {
        AppStorage.setOrCreate<number>(RUNWAY_DIP_KEY, 0);
      }
      this.clearStaleRunwayIfIdle();
    }
    // 同 `computeIterStatsBadge` 的理由：`busy` 也必须投影到 AppStorage，`EntryAbility.onBackground`
    // 才能在"进后台那一刻"判断要不要补短时任务（否则进程被 Freeze ⇒ 实况窗停更）。
    if (AppStorage.get<boolean>('turnBusy') !== store.busy) {
      AppStorage.setOrCreate<boolean>('turnBusy', store.busy);
    }
    // ── 实况窗投影（每帧一次；内部按纯逻辑差分/节流，起止恒推）──────────────────────
    this.syncLiveView();
    // 插件 `xbot.iteration-stats` 的原生徽章文案 —— ⛔ **必须在这里投影成 `@State`**：
    // 头部若直读 `store.liveProgress()`（非响应式），徽章会在回合开始那一刻（stat 尚为 0）
    // 渲染成空，之后**永不重渲** ⇒ 徽章恒空（真机实锤，见 `computeIterStatsBadge` 注释）。
    const iterBadge: string = this.computeIterStatsBadge(store);
    if (this.iterStatsBadge !== iterBadge) {
      this.iterStatsBadge = iterBadge;
    }
    this.connState = store.connState;
    // 插件 widget 数据面：把 store 收到的最新 SSE widget 载荷投影到页面（载荷未变则不触发重渲染）。
    // 判据（事件名/载荷）全在 `core/`（`store` 的 onSse 早退 + `core/widgetsview` 解析）。
    if (store.lastWidgetContent !== this.widgetContent) {
      this.widgetEvent = store.lastWidgetEvent.length > 0 ? store.lastWidgetEvent : WIDGET_EVENT_WEB;
      this.widgetContent = store.lastWidgetContent;
    }
    this.syncPulse(store.busy);
    // 备1 短时任务（旁路，幂等）：回合结束（busy 落）⇒ 结束短时任务。
    // 只在本回合确实申请过时调一次（避免每帧 syncFrom 都触发无谓的 end 调用）。
    if (!store.busy && this.keepAliveTurn) {
      this.keepAliveTurn = false;
      endTurnKeepAlive();
    }
    if (this.currentChat !== store.currentChatId) {
      // 换会话：实况窗的计时与字数记忆必须清零（否则新会话显示旧会话的耗时/字数）。
      this.lvStartedAt = 0;
      this.lvTextMemo = '';
      this.lvReasonMemo = '';
      this.lvTextRunes = 0;
      this.lvReasonRunes = 0;
    }
    this.currentChat = store.currentChatId;
    // 把当前会话写入 AppStorage——MarkdownView 的 @StorageProp('currentChatId') @Watch
    // 在切会话时触发 themeTick++ → Block 全重建，避免 LazyForEach 已存在行残留旧 theme。
    if (store.currentChatId !== AppStorage.get<string>('currentChatId')) {
      AppStorage.setOrCreate<string>('currentChatId', store.currentChatId);
    }
    this.hasMore = store.hasMore;
    this.hasNewer = store.hasNewer;
    this.loadingMore = store.loadingMore;
    this.loadingNewer = store.loadingNewer;
    this.outlineTurns = store.outlineTurns;
    this.outlineHasMore = store.outlineHasMore;
    this.sessionsHasMore = store.sessionsHasMore;
    this.sessionsArchivedCount = store.sessionsArchivedCount;
    this.sessionsArchivedFilter = store.sessionsArchivedFilter;
    this.sessionsWorkDirFilter = store.sessionsWorkDirFilter;
    this.sessionsProjects = store.sessionsProjects.slice();
    this.loadingMoreSessions = store.loadingMoreSessions;
    const queueFp: string = this.fingerprintQueue(store.queue, store.currentChatId);
    if (queueFp !== this.queueFp) {
      this.queueFp = queueFp;
      this.queue = store.queue.slice();
    }
    // ⛔ busy 迁移日志（含原因）—— 用户 2026-10-21 要求，用来抓「busy/idle 抽搐」
    // ⛔ F10：必须与**上一次记录值**比较（`this.busy` 在 2638 行已被赋成新值）。
    const wasBusy: boolean = this.lastLoggedBusy;
    if (wasBusy !== store.busy) {
      this.lastLoggedBusy = store.busy;
      log('state', `busy ${wasBusy ? 1 : 0}→${store.busy ? 1 : 0} cause=${store.lastBusyCause}`
        + ` running=${store.busy ? 1 : 0} busyPhase=${store.liveProgress().phase}`);
    }
    this.usage = store.usage;
    this.cwd = store.cwd;
    // ⛔ 审计确证（state-gate-8-4）：页面 `@State historyLoading` 此前**零写入者**（真源只在
    //   `store.historyLoading`）⇒ 骨架屏永不出现、`busySignals().loading` 恒 false，
    //   重载期「开始对话」空态与正在拉历史可以同屏。⇒ 在这里镜像（单一真源，页面只读）。
    this.historyLoading = store.historyLoading;
    const todosFp: string = todosFpOf(store.todosNow());
    if (this.pendingTodos.isPending() && Date.now() - this.pendingTodosAtMs > TODO_PENDING_TTL_MS) {
      this.pendingTodos.discard();
      log('todos', `本地编辑闸超时放弃（>${TODO_PENDING_TTL_MS}ms 未收敛）⇒ 以服务端快照为权威`);
    }
    if (this.pendingTodos.accepts(todosFp)) {
      log('todos', `页面投影**被本地编辑闸拦住** n=${store.todosNow().length}（服务端快照被忽略）`);
      // 本地乐观编辑尚未收敛：忽略（可能更旧的）服务端快照，保持本地覆盖（web usePendingEdit）。
    } else if (todosFp !== this.todosFp) {
      this.todosFp = todosFp;
      this.todos = store.todosNow().slice();
      log('todos', `页面投影更新 n=${this.todos.length} src=store.todos`);
    }
    // ── Goal 横幅数据源（web `MessageInput.tsx:694` 的 `goal.objective`/`goal.status`）──
    // ⛔ 必须读**会话级** goal（`store.sessionGoal()`，由 `applySessionFields`/`get_goal` 维护）。
    //    旧实现读 `liveProgress().goal` —— 那是**当前 turn 的 live 快照**（短命）：
    //    发消息后新 turn 快照从空开始 ⇒ 横幅消失；下一帧 progress 带 goal ⇒ 又出现 ⇒ 抽搐
    //    （用户 2026-10-21 亲报「发一条消息 goal 立马消失，过一会又显示」）。
    const gObj: string = store.goalText();
    const gSt: string = store.goalStatusText();
    if (this.goalObjective !== gObj) {
      log('state', `goal ${this.goalObjective.length}→${gObj.length}字 status=${gSt}`
        + ` cause=sessionGoal state=${this.currentChat}`);
    }
    if (this.goalObjective !== gObj) {
      this.goalObjective = gObj;
    }
    if (this.goalStatus !== gSt) {
      this.goalStatus = gSt;
    }
    // 忙碌占位行的**阶段投影**（`core/indicators.ets:busyLabel` 的唯一判据输入）。
    // ⛔ 同 `iterStatsBadge`（2026-10-12 真机实锤）：占位行曾在 builder 内**直读**
    //    `store.liveProgress().phase`（非响应式）⇒ 只在建行那一刻采样 phase；压缩开始时
    //    页面级 `@State` 不一定变化 ⇒ **行不重渲** ⇒ 压缩期仍显示「思考中…」（与 web 分叉）。
    const ph: string = store.liveProgress().phase;
    if (this.busyPhase !== ph) {
      this.busyPhase = ph;
    }
    const rt = store.liveProgress().retry;
    if (rt !== undefined && rt !== null) {
      const nextRetryText: string = formatRetryBusyLabel(rt.attempt, rt.maxAttempts, rt.reason, rt.retryAtMs, Date.now());
      if (this.busyRetryText !== nextRetryText) {
        this.busyRetryText = nextRetryText;
      }
      if (this.retryTickTimer < 0) {
        this.retryTickTimer = setInterval(() => {
          const cur = store.liveProgress().retry;
          if (cur === undefined || cur === null) {
            if (this.retryTickTimer >= 0) {
              clearInterval(this.retryTickTimer);
              this.retryTickTimer = -1;
            }
            if (this.busyRetryText !== '') {
              this.busyRetryText = '';
            }
            return;
          }
          const txt: string = formatRetryBusyLabel(cur.attempt, cur.maxAttempts, cur.reason, cur.retryAtMs, Date.now());
          if (this.busyRetryText !== txt) {
            this.busyRetryText = txt;
          }
        }, 250);
      }
    } else {
      if (this.retryTickTimer >= 0) {
        clearInterval(this.retryTickTimer);
        this.retryTickTimer = -1;
      }
      if (this.busyRetryText !== '') {
        this.busyRetryText = '';
      }
    }
    if (this.llmCfg !== store.llmConfig) {
      this.llmCfg = store.llmConfig;
    }
    // 模型列表三态：镜像既有取数路径（`store.loadLlmConfig`）的**真结果**（`llmConfigState`/`llmConfigError`）。
    if (this.llmCfgState !== store.llmConfigState) {
      this.llmCfgState = store.llmConfigState;
    }
    if (this.llmCfgError !== store.llmConfigError) {
      this.llmCfgError = store.llmConfigError;
    }
    if (this.cronTasks !== store.cronTasks) {
      this.cronTasks = store.cronTasks;
    }
    if (this.bgTasks !== store.bgTasks) {
      this.bgTasks = store.bgTasks;
      // P0「开盖冻结」修复（2026-10-14 前后任务详情是打开那一刻的静态快照）：
      // 列表镜像更新 ⇒ 跟随重投开着的详情页（输出持续增长、状态自然翻转、
      // 终止钮自动消失——不再「任务跑完仍显示运行中，kill 已死进程才被动刷新」）。
      // 轮询（`panelPollMs` 2s/30s）/ kill / promote 后的就地重拉全部经过这里。
      this.refreshTaskDetailFrom(this.bgTasks);
    }
    if (this.runners !== store.runners) {
      this.runners = store.runners;
    }
    if (this.subagents !== store.subagents) {
      this.subagents = store.subagents;
    }
    if (this.subagentsAll !== store.subagentsAll) {
      this.subagentsAll = store.subagentsAll;
    }
    if (this.terminals !== store.terminals) {
      this.terminals = store.terminals;
    }
    // ⚡ A 线审计静默面 #6（2026-10-14）：同族对象写入（sessions :2035 / widgetContent :2072 /
    //   queue :2087 / todos :2096）全有守卫，唯 settings 裸写 ⇒ 流式期每帧对**同引用**反复赋值。
    //   若 ArkUI 对同引用赋值也标脏，settings 读取面（抽屉分组键/星标/主题等）会被每帧重评——
    //   给 A 线「页级 build 发动机」再加一码。加 !== 守卫=纯收益（引用变照写，语义不变）。
    // ⛔ 2026-10-17 P0（用户模拟器复现白底白字，截图实证）：切会话后 `this.settings`
    //    被目标 store 的**旧缓存**覆盖（深色时代的 settings，settingsFresh 曾为 true 的
    //    陈旧态）⇒ `mdThemeId()` 读到深 md 主题 ⇒ MarkdownView 用深 md 配色（浅色文字）
    //    渲染在浅底上 = **白底白字**；「重载会话正常/打开设置又变浅」皆因 loadSettings
    //    到达后 settings 才刷新 —— 与主题守卫同一纪律：**设置没到达（settingsFresh=false）
    //    就不动页面镜像**，沿用上一会话已确认的浅色值。
    if (store.settingsFresh) {
      if (store.settings !== this.settings) {
        this.settings = store.settings;
      }
      // ⛔ 2026-10-21（state-gate-11-5 确证）：发布**不能**放在上面那个引用相等守卫里 ——
      //   页面镜像与 store 是**同一个对象**、两侧都只就地改属性 ⇒ `store.settings !== this.settings`
      //   恒 false ⇒ 发布永不执行 ⇒ 改字号/换行对**已存在行**永不生效（只有之后新建的行才对），
      //   正是这段注释宣称已修的那条缺陷的残形。⇒ 与赋值解耦，只在**值变化**时写 AppStorage
      //   （值不变不写，避免流式期每帧噪声）。
      const fs: number = this.fontScale();
      if (AppStorage.get<number>('appFontScale') !== fs) {
        AppStorage.setOrCreate('appFontScale', fs);
      }
      const wc: boolean = this.wrapCode();
      if (AppStorage.get<boolean>('appWrapCode') !== wc) {
        AppStorage.setOrCreate('appWrapCode', wc);
      }
    }
    // ⛔ 主题**单一真源** = markdown 主题（服务端 `web:ui:md-theme`，与 web 同一项）。
    // web 权威 `providers/theme.tsx:101-113`：应用明暗 = `modeForTheme(mdTheme)` **派生**，
    // 没有第二套「应用主题」设置（用户 2026-10-13 拍板：「只有一种主题设置，就是你从后端接口拉的那种」）。
    // 判据与取色同源：色板只由 `core/mdtheme.appPaletteForMdTheme` 给出（纯函数、已单测）。
    // 主题标识 = **色板名 + 强调色**（`renderThemeKey`）：强调色是模块级覆盖、**不是** ArkUI 可
    // 观察的状态 ⇒ 若标识只含色板名，改强调色时全站**零重渲染** ⇒ 80 处 `paletteOf` 仍是旧色板
    //（用户 2026-10-13 亲报「配色根本没起作用 / theme 里各种配色必须真实起作用」的真根因）。
    // ⛔ **2026-10-13 用户报障真根因**：「重启=浅色 → 切会话=变深色 → 开设置=又变浅色」。
    //    机制：`switchSession()` 把 `this.store` 换成**池里另一个 ChatStore**，而它的 `settings`
    //    **还没拉回来**（空 `{}`）⇒ `appPaletteForMdTheme('')` 回落**深色** ⇒ 主题被错误翻成深色；
    //    等设置到达（开设置页 / 该 store 的 `loadSettings()` 返回）再翻回浅色 ⇒ 用户看到"抽奖"。
    //    ⇒ 与下方 `reasoningDefaultApplied` / `surfaceApplied` **同一纪律**：设置**没到达就不动它**
    //    （首帧已有缓存主题，见 `aboutToAppear` 的 `normalizeTheme(cachedTheme)`）。
    // ⛔ 主题**只在拿到权威键值时**重算（用户 2026-10-14 亲报「theme 会突变一下又变回来」）：
    //    旧写法判据是 `Object.keys(store.settings).length > 0` —— 太弱：切到**池里另一个 store**
    //    时它的 `settings` 可能**只到达了一部分**（或该后端没下发 `md-theme` 这一格），
    //    此时 `appPaletteForMdTheme(settingOf(..., KEY_MD_THEME))` 收到**空串** ⇒ 回落**默认色板
    //    （深色）** ⇒ 浅色用户看到"翻深一下"，等完整设置到达再翻回浅色 = 用户说的"突变一下又变回来"。
    //    ⇒ 判据收紧为**该键真的在**；缺键 ⇒ **继承当前全局值**（`themeName` 本身就是
    //    `@StorageLink('appTheme')` 的全局真源，⛔ 绝不"用默认值覆盖"）。
    //    ⛔ 全站主题只有**一个**真源（`appTheme`），⛔ 不新增第二套"应用主题"状态。
    const mdRaw: string = settingOf(store.settings, KEY_MD_THEME);
    // 单会话主题回退 p0（2026-10-17）：mdRaw 来自**会话 store 的 settings 副本**——池里
    // store 的旧缓存（深色时代的旧值）非空但过期 ⇒ 曾把 themeName 写成深色。只信
    // loadSettings 确认过的 fresh 副本（store.settingsFresh）。
    if (mdRaw.length > 0 && store.settingsFresh) {
      const nextTheme: string = renderThemeKey(appPaletteForMdTheme(mdRaw), this.accentHex());
      // ⛔ 同值不写：写 = 触发全站重渲（`@StorageLink` 订阅者），无变化时不产生噪声。
      if (nextTheme !== this.themeName) {
        this.themeName = nextTheme;
        // ⛔ 主题切换**当场**强制全表重建（用户 2026-10-17 怒报「修三四次修不好」的最终根治）：
        //    行键已含主题（themableRowKey），但 LazyForEach **只在数据源通知时重读键**——
        //    切主题不产生 SSE 事件 ⇒ sync/applyRows 不跑 ⇒ reload 通知永不到达 ⇒ 历史行
        //    冻结在旧色板（「iter1000 前白字、新 iter 正确」的分裂症状；重载会话 = chatId
        //    变化走 needsFullReload ⇒ 正常——同机制的反证）。此处带新主题当场投一次 ⇒
        //    键变 + reload 通知齐发 ⇒ 框架重读全部行键 ⇒ 全表重建（与重载会话等效，保滚动位）。
        this.feedRowDs(nextTheme);
      }
      // md 主题**同时推给全局订阅**（`@StorageProp('appMdTheme')`，消费点 `components/MarkdownView`）：
      // md 主题只影响代码块/行内码配色，而历史行由 `LazyForEach` 承载 ⇒ 只靠 `@Prop mdTheme` 投递
      // 会**冻结在创建那刻** ⇒ 换 md 主题后已存在行仍是旧配色（用户 2026-10-13 亲报
      // 「浅色模式字色有时对有时不对像抽奖」/「所有浅色 theme 看起来完全一样」的同一根因）。
      // 与 `appTheme` 走**同一纪律**：会变的值必须让行自己订阅，不靠列表重投递。
      // ⚠️ 直接由**权威原值**归一化（`normalizeMdTheme`），不绕 `this.settings` 的页面镜像
      //    （镜像可能属于**别的** store，同一条"多处缓存"病根）。
      const mdId: string = normalizeMdTheme(mdRaw);
      if (mdId !== AppStorage.get<string>('appMdTheme')) {
        AppStorage.setOrCreate<string>('appMdTheme', mdId);
      }
    }
    // 系统表面跟随主题（幂等：仅主题变化时打系统 API + 写本地缓存）。
    // 冷启动 settings 到达这条路由它覆盖 EntryAbility 的缓存判定（热启动亦生效）。
    this.syncSystemTheme();
    if (!this.reasoningDefaultApplied && Object.keys(store.settings).length > 0) {
      // 只在设置首次到达时套用默认展开状态（之后尊重用户的手动切换）
      this.showReasoning = parseBool(settingOf(store.settings, KEY_REASONING_DEFAULT), this.showReasoning);
      this.reasoningDefaultApplied = true;
    }
    // 承载方式（web / native）：只在设置**首次到达**时套用一次，之后尊重用户本次切换。
    // ⚠️ store/http 此处必然就绪：syncFrom 由 store 变更回调驱动，store 已在 attach() 时持有，
    //    且 settings 非空意味着 loadSettings()（登录成功后）已返回。
    if (!this.surfaceApplied && Object.keys(store.settings).length > 0) {
      if (settingOf(store.settings, KEY_SURFACE) === 'web' && !this.useWebUI) {
        // ⚠️ 必须先置位：prepareWebUI 首行即 `if (!this.useWebUI) return`
        this.useWebUI = true;
        this.prepareWebUI(store);
      }
      this.surfaceApplied = true;
    }
    // busy 结束 ⇒ 发送模式复位（插话只对"正在跑"的会话有意义）
    if (!store.busy && this.sendMode !== MODE_QUEUE) {
      this.sendMode = MODE_QUEUE;
    }
    const ask: AskUserPrompt | null = store.askUser;
    if (ask !== this.askUser) {
      this.askUser = ask;
      this.askSelections = selectionsFor(ask);
    }
    // 只有用户意图为"跟随"**且尾部内容真的变了**才跟随；用户往上滚后意图被翻掉就不再抢滚动位置
    // （否则"阅读中被打断"）；用户就地展开/折叠（抑制窗内）或身处历史碎片窗口也不抢。
    if (!store.hasNewer && !this.jumpingOutline && !this.userTouchActive
      && shouldAutoScroll(this.followBottom, grew, Date.now(), this.followSuppressUntilMs)) {
      delay(() => {
        // ⛔ **派发后复查意图**：这 30ms 内用户可能已经动手（`onWillScroll` 立即置
        //    `followBottom=false`）⇒ 若此处不复查，一个"用户动手前刚排上队"的程序滚动
        //    仍会把他拽回底部（用户 2026-10-12 亲报的"立马被拉回"的次要来源）。
        if (!this.followBottom) {
          return;
        }
        if (this.hasNewer || this.jumpingOutline || this.userTouchActive) {
          return;
        }
        try {
          if (reloadedNow) {
            this.listScroller.scrollEdge(Edge.Bottom);
          } else if (!this.hasLiveRow || !this.busy || this.liveRowHeightRaw === 0) {
            this.scrollBottomGentle();
          }
        } catch (e) {
          // 首帧尚未布局
        }
      }, 30);
    }
  }

  /** 规范化并校验服务端地址；不合法返回空串并把原因写进 testMsg。 */
  private takeServerUrl(): string {
    const url: string = normalizeServerUrl(this.serverUrl);
    if (!isValidServerUrl(url)) {
      this.testMsg = '地址不完整：需要 http://主机:端口（例如 http://192.168.1.10:16000）';
      return '';
    }
    this.serverUrl = url;
    return url;
  }

  /** 「测试连接」：打公开端点 /api/auth/config（不需要登录），立刻给出可达性结论。 */
  private async testConnection(): Promise<void> {
    const url: string = this.takeServerUrl();
    if (url.length === 0) {
      return;
    }
    this.testing = true;
    this.testMsg = '';
    try {
      // 探测服务端可用性：此时**还没登录**，不带凭据
      const store: ChatStore = this.makeStore(url, '');
      const cfg = await store.http.authConfig();
      const hint: string = cfg.need_bootstrap === true
        ? '服务端可用：还没有账号，先「注册」建第一个账号'
        : (cfg.invite_only === true ? '服务端可用：仅允许已存在的账号登录' : '服务端可用：可直接登录或注册');
      this.testMsg = `连接成功：${hint}`;
      // 顺手记进"最近使用"
      await this.config.save(url, this.username, '');
      this.recentServers = this.config.recentServers();
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      this.testMsg = `连接失败：${err.message}（检查 IP/端口、手机是否同网段、服务端是否在跑）`;
    } finally {
      this.testing = false;
    }
  }

  /**
   * 逐页采集版面几何并**显示在屏幕上**（不依赖网络）。
   *
   * 为什么需要：真机画面只能靠用户截图；但"哪个容器高度为 0 / 跑到屏幕外"这类根因，
   * **数值比图更直接**。把数值渲染成文本后，用户截一张图就等于把 7 页的实测几何带给我。
   */
  private async collectAllGeometry(): Promise<void> {
    if (this.geoRunning) {
      return;
    }
    this.geoRunning = true;
    const parts: string[] = [];
    try {
      parts.push(`# 聊天页\n${this.collectGeometry()}`);
      this.openDrawer();
      await this.wait(700);
      parts.push(`# 会话抽屉\n${this.collectGeometry()}`);
      this.closeDrawer();
      this.anim(() => {
            this.showSettingsPanel = true;
          });
      await this.wait(700);
      parts.push(`# 设置\n${this.collectGeometry()}`);
      this.showSettingsPanel = false;
      this.showQueue = true;
      await this.wait(700);
      parts.push(`# 队列\n${this.collectGeometry()}`);
      this.showQueue = false;
      this.showPlugins = true;
      await this.wait(700);
      parts.push(`# 能力面板\n${this.collectGeometry()}`);
      this.showPlugins = false;
      await this.wait(300);
      parts.push(`# 回到聊天\n${this.collectGeometry()}`);
      this.geoText = parts.join('\n\n');
    } catch (e) {
      this.geoText = `采集失败: ${errText(e as Object)}`;
    } finally {
      this.closeDrawer();
      this.showSettingsPanel = false;
      this.showQueue = false;
      this.showPlugins = false;
      this.geoRunning = false;
    }
  }

  /** 等待 ms（ArkTS 里没有 await sleep，自己包一层 Promise）。 */
  private wait(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      delay(() => {
        resolve();
      }, ms);
    });
  }

  /**
   * 采集关键组件的**版面几何数值**（可读文本，不依赖看图）。
   *
   * 为什么需要：若渲染乱到看不清，数值仍能指出根因（例如列表高度 0、元素跑到屏幕外、
   * 宽度为 0）。`componentUtils.getRectangleById(id)` 对不存在的组件会抛错 ⇒ 逐个兜底。
   */
  private collectGeometry(): string {
    const ids: string[] = [
      'xbot-root', 'xbot-header', 'xbot-list', 'xbot-composer', 'xbot-login',
      'xbot-drawer', 'xbot-settings', 'xbot-selfcheck',
    ];
    const out: string[] = [];
    try {
      const d: display.Display = display.getDefaultDisplaySync();
      out.push(`screen=${d.width}x${d.height} densityDPI=${d.densityDPI}`);
    } catch (e) {
      out.push('screen=unknown');
    }
    // 显式标注当前页：否则"聊天页组件全 0 尺寸"会被误读成渲染塌陷（实际是当时在登录页）
    out.push(`当前页面=${this.loggedIn ? '聊天页' : '登录页（聊天页组件不存在，几何全 0 属正常）'}`);
    for (let i = 0; i < ids.length; i++) {
      try {
        const r: componentUtils.ComponentInfo = componentUtils.getRectangleById(ids[i]);
        const gx: number = Math.round(r.screenOffset.x);
        const gy: number = Math.round(r.screenOffset.y);
        const gw: number = Math.round(r.size.width);
        const gh: number = Math.round(r.size.height);
        // ⚠️ ArkUI 对"不存在"的 id 往往返回 0 尺寸而不是抛错 ⇒ 必须显式标注，
        // 否则"组件真的 0 尺寸"与"组件不存在"分不开（曾导致一份几何文本无法判读）。
        const flag: string = (gw === 0 || gh === 0) ? ' 未布局(0尺寸,或被弹层遮挡/当前不在该页)' : '';
        out.push(`${ids[i]}: x=${gx} y=${gy} w=${gw} h=${gh}${flag}`);
      } catch (e) {
        out.push(`${ids[i]}: absent（getRectangleById 抛错=确实不存在）`);
      }
    }
    return out.join('\n');
  }

  /** 截取根容器当前画面并上传到服务端（返回服务端给的 key）。 */
  private async captureAndUpload(name: string): Promise<string> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return '';
    }
    const pm: image.PixelMap = await componentSnapshot.get('xbot-root');
    const packer: image.ImagePacker = image.createImagePacker();
    const buf: ArrayBuffer = await packer.packing(pm, { format: 'image/png', quality: 100 });
    await packer.release();
    const data: string = await store.http.uploadBytes('/api/files/upload', `${name}.png`, buf, 'image/png');
    await pm.release();
    return data;
  }

  /**
   * UI 走查：逐页截图并上传（登录页/聊天页/会话抽屉/设置/队列/能力面板/渲染自检）。
   *
   * 为什么要自动化：本机无法渲染鸿蒙 Stage 应用（预览器源码 `Linux is not supported`、
   * 无头容器 `AttachSurface not ready`），只能借助真机。与其让用户一页页手动截图，
   * 不如让应用**自己**把每一页截下来传到用户自己的服务端 —— 服务端目录我这边可读。
   */
  private async runUiAudit(): Promise<void> {
    if (this.auditing) {
      return;
    }
    // ⚠️ 未登录时走查毫无意义：只会上传 7 张**登录页**（真机已发生过一次，白跑一轮）。
    // 这里直接拦住并说明原因，避免产生无法判读的证据。
    if (!this.loggedIn) {
      this.auditLog = '未登录：走查只能拍到登录页，已跳过（请先登录再走查）';
      this.toast(i18nT('未登录：请先登录再走查（否则只能拍到登录页）'));
      return;
    }
    this.auditing = true;
    const done: string[] = [];
    const geo: string[] = [];
    try {
      const steps: string[] = ['01-chat'];
      for (let i = 0; i < steps.length; i++) {
        await this.wait(600);
        done.push(`${steps[i]}=${await this.captureAndUpload(steps[i])}`);
        geo.push(`--- ${steps[i]} ---\n${this.collectGeometry()}`);
      }
      // 会话抽屉
      this.openDrawer();
      await this.wait(900);
      try {
        done.push(`02-drawer=${await this.captureAndUpload('02-drawer')}`);
      } catch (e) {
        done.push(`02-drawer=FAILED:${errText(e as Object)}`);
      }
      geo.push(`--- 02-drawer ---\n${this.collectGeometry()}`);
      this.closeDrawer();
      // 设置
      this.anim(() => {
            this.showSettingsPanel = true;
          });
      await this.wait(900);
      try {
        done.push(`03-settings=${await this.captureAndUpload('03-settings')}`);
      } catch (e) {
        done.push(`03-settings=FAILED:${errText(e as Object)}`);
      }
      geo.push(`--- 03-settings ---\n${this.collectGeometry()}`);
      this.showSettingsPanel = false;
      // 渲染自检
      this.showSelfCheck = true;
      await this.wait(1200);
      try {
        done.push(`04-selfcheck=${await this.captureAndUpload('04-selfcheck')}`);
      } catch (e) {
        done.push(`04-selfcheck=FAILED:${errText(e as Object)}`);
      }
      geo.push(`--- 04-selfcheck ---\n${this.collectGeometry()}`);
      this.showSelfCheck = false;
      // 队列（有内容才有意义，无内容也截，便于对比）
      this.showQueue = true;
      await this.wait(900);
      try {
        done.push(`05-queue=${await this.captureAndUpload('05-queue')}`);
      } catch (e) {
        done.push(`05-queue=FAILED:${errText(e as Object)}`);
      }
      geo.push(`--- 05-queue ---\n${this.collectGeometry()}`);
      this.showQueue = false;
      // 能力面板
      await this.openPlugins();
      await this.wait(900);
      try {
        done.push(`06-plugins=${await this.captureAndUpload('06-plugins')}`);
      } catch (e) {
        done.push(`06-plugins=FAILED:${errText(e as Object)}`);
      }
      geo.push(`--- 06-plugins ---\n${this.collectGeometry()}`);
      this.showPlugins = false;
      await this.wait(400);
      try {
        done.push(`07-chat-back=${await this.captureAndUpload('07-chat-back')}`);
      } catch (e) {
        done.push(`07-chat-back=FAILED:${errText(e as Object)}`);
      }
      geo.push(`--- 07-chat-back ---\n${this.collectGeometry()}`);
      this.auditLog = done.join('  ');
      this.toast(i18nT('走查完成，已上传 7 张截图 + 1 份版面几何'));
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      this.auditLog = `失败: ${err.message}（已完成: ${done.join(' ') }）`;
      this.toast(`走查失败: ${err.message}`);
    } finally {
      // 几何数值必须送达（唯一不依赖图像的信息）：即使中途失败也要上传
      const st: ChatStore | null = this.store;
      if (st !== null && geo.length > 0) {
        try {
          const txt: string = geo.join('\n\n');
          const bytes: Uint8Array = new Uint8Array(new util.TextEncoder().encodeInto(txt));
          await st.http.uploadBytes('/api/files/upload', 'audit-layout.txt',
            bytes.buffer as ArrayBuffer, 'text/plain');
          this.auditLog = `${this.auditLog}\n几何已上传(${geo.length} 页)`;
        } catch (e) {
          this.auditLog = `${this.auditLog}\n几何上传失败: ${errText(e as Object)}`;
        }
      }
      this.auditing = false;
      this.showSelfCheck = false;
    }
  }

  /**
   * 自绘 in-app toast（C4：不吃系统 `promptAction` ⇒ 与设计系统同族：token 半径/柔影/发丝/字角色）。
   * 可见性 = **状态的函数**（`toastVisible`），动画只做装饰（`.transition`）⇒ fail-safe（门禁 ⑨ 正向形态）。
   * ⛔ 复用本文件**唯一** setTimeout 出口 `delay()`（性能预算 7/7 已满，⛔ 不新增调用点）。
   */
  private toast(msg: string, kind: string = TOAST_KIND_NOTICE): void {
    this.toastState = nextToast(this.toastState, kind, msg);
    const seq: number = this.toastState.seq;
    const ms: number = toastDurationMs(this.toastState.kind);
    delay((): void => {
      // 版本校验：陈旧计时器**不误杀**新 toast（单槽替换语义）
      if (toastExpired(this.toastState, seq)) {
        this.toastState = emptyToast();
      }
    }, ms);
  }

  // ── 登录 / 登出 ───────────────────────────────────────────────────────────

  private async doLogin(): Promise<void> {
    this.errMsg = '';
    // ⛔ 登录期间忽略**旧 store 的迟到 401**（in-flight 请求 / 重连回调）：
    //   否则用户刚输完密码、登录成功的一瞬间又被旧回调踢回登录页（死循环）。
    //   成功后（保存 cookie 处）清零；失败保持 true（人已在登录页，无需再弹）。
    this.authExpiredHandled = true;
    this.disposeAllStores();
    // AppGallery 审核账号：纯本地演示模式，不连接任何真实服务器，也不需要 URL。
    if (isDemoLogin(this.username, this.password)) {
      const demoStore: ChatStore = this.makeStore('https://demo.local', '');
      demoStore.enableDemo();
      await demoStore.loadSessions();
      this.attach(demoStore);
      this.loggedIn = true;
      this.cookie = 'demo';
      this.errMsg = '';
      const first: SessionItem | undefined = this.sessions.length > 0 ? this.sessions[0] : undefined;
      if (first !== undefined) {
        await demoStore.openSession(first.chat_id, first.channel !== undefined ? first.channel : 'web');
      }
      return;
    }
    const url: string = this.takeServerUrl();
    if (url.length === 0) {
      this.errMsg = this.testMsg;
      return;
    }
    // 登录：此时还没有凭据（login() 成功后 cookie 由 http 内部持有）
    const store: ChatStore = this.makeStore(url, '');
    try {
      await store.http.login(this.username, this.password);
    } catch (e) {
      const rawErr: string = errText(e);
      if (rawErr.indexOf('invalid credentials') >= 0 || rawErr.indexOf('HTTP 401') >= 0) {
        this.errMsg = i18nT('用户名或密码错误，请检查后重试');
      } else if (rawErr.indexOf('too many login attempts') >= 0 || rawErr.indexOf('HTTP 429') >= 0) {
        this.errMsg = i18nT('登录尝试过多，请稍后再试');
      } else {
        this.errMsg = `[登录请求] ${rawErr}`;
      }
      return;
    }
    try {
      await store.loadSessions();
      this.attach(store);
    } catch (e) {
      this.errMsg = `[加载会话] ${errText(e)}`;
      return;
    }
    try {
      this.cookie = store.http.exportSessionCookie();
      this.authExpiredHandled = false;
      await this.config.save(url, this.username, this.cookie);
      this.recentServers = this.config.recentServers();
    } catch (e) {
      this.errMsg = `[保存登录态] ${errText(e)}`;
      return;
    }
    this.loggedIn = true;
    // 本机 Push Token 登记（静默、幂等）：登录成功后立即上报一次
    this.syncPushReg();
    const first: SessionItem | undefined = this.sessions.length > 0 ? this.sessions[0] : undefined;
    if (first !== undefined && first.chat_id !== undefined) {
      try {
        await store.openSession(first.chat_id, first.channel !== undefined ? first.channel : '');
      } catch (e) {
        this.errMsg = `[打开会话] ${errText(e)}`;
      }
    }
  }

  private async doRegister(): Promise<void> {
    this.errMsg = '';
    const url: string = this.takeServerUrl();
    if (url.length === 0) {
      this.errMsg = this.testMsg;
      return;
    }
    try {
      const store: ChatStore = this.makeStore(url, '');
      await store.http.register(this.username, this.password);
      await this.doLogin();
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      this.errMsg = err.message;
    }
  }

  private async doLogout(): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store !== null) {
      try {
        await store.http.logout();
      } catch (e) {
        // 忽略
      }
      store.sse.close();
    }
    await this.config.clearSession();
    // 目标①(a)：显式登出**也要**取消后台对账延迟任务 —— 否则它带着旧会话继续被系统唤起空跑
    // （幂等 + 失败静默，见 `workreconcile/schedule.ets:cancelReconcileScheduled`）。
    // ⚠️ 不能靠 `core/notify.clearAll` 兜：它只清**通知**，而 `doLogout` 现行为**不调**它
    //    （401/换账号路径由 `clearAll → sessionClearedHook` 覆盖，显式登出这条没有）。
    // 不缓存 store：只 dispose 当前；标签顺序清空（旧会话连接随切走/登出关闭）。
    cancelReconcileScheduled();
    this.poolOrder = [];
    if (this.store !== null) {
      this.store.setResumeActive(false);
      this.store.dispose();
    }
    this.store = null;
    this.loggedIn = false;
    // 登出同样清掉延迟投影与取消驻留（否则登录页仍可能被旧 store 的 timer 驱动）。
    this.pendingSync = null;
    this.syncScheduled = false;
    this.cancelSpinHold = false;
    if (this.cancelHoldTimer !== -1) {
      clearTimeout(this.cancelHoldTimer);
      this.cancelHoldTimer = -1;
    }
    this.rows = [];
    this.syncRowDs();
    this.sessions = [];
    this.closeDrawer();
  }

  // ── 会话 ──────────────────────────────────────────────────────────────────

  /** 池上限（超过按 LRU 驱逐并关连接）。
   *  ⚠️ 不能太小：驱逐 = 下次切回来要 `openSession()` → **重新拉一次 `/api/history`**。
   *  用户实测"来回切会话看到大量没必要的历史请求"的根因就是这里只有 3 —— 只要会话数 > 3，
   *  切第 4 个就把第 1 个赶走。聊天应用常态会在 5~8 个会话间来回切，故放宽到 8
   *  （每个 store 只是一份内存状态机 + 一条 SSE，代价可控）。 */
  private poolMax(): number {
    return 8;
  }

  /** 取会话对应的 store：**每次新建**（前端不缓存任何会话历史/状态）。 */
  private storeFor(chatId: string): ChatStore {
    // ⛔ 用户令：session 历史缓存全部删除。旧实现 LRU 复用 ChatStore，切回会话直接
    //    复用旧 state/history/rowCache ⇒ 前端状态与权威历史分叉（iter/tool 消失、
    //    思考中残留）。这里每次构造新 store；切走时由 switchSession dispose 旧 store。
    const store: ChatStore = this.makeStore(this.serverUrl, this.cookie);
    this.touchPool(chatId);
    this.evictPools();
    return store;
  }

  /**
   * 把 store 在池里的注册**归位到它当前真正打开的会话**。
   *
   * 为什么需要：池按 chatId 建索引，但 store 的 `currentChatId` 会变（新建会话、分支、
   * 冷启动首个会话）。不归位就会出现两种隐患：① 同一个会话被两个 store 订阅（双连、双事件）；
   * ② 旧键指向一个已经打开别的会话的 store ⇒ 切回去时白白重拉。
   */
  private rekeyPool(store: ChatStore, chatId: string): void {
    // 不缓存 store：只维护打开标签顺序（旧 store 已在切换时 dispose）。
    this.touchPool(chatId);
  }

  /** 维护打开的会话标签顺序：已存在时原地保留位置（不重排、不跳位），仅新标签追加到末尾。 */
  private touchPool(chatId: string): void {
    if (chatId.length === 0) {
      return;
    }
    if (this.poolOrder.indexOf(chatId) >= 0) {
      return;
    }
    this.poolOrder.push(chatId);
  }

  /** 标签上限：只裁标签顺序，**不持有/不 dispose任何 ChatStore**。 */
  private evictPools(): void {
    while (this.poolOrder.length > this.poolMax()) {
      let victim: string = '';
      for (let i = 0; i < this.poolOrder.length; i++) {
        if (this.poolOrder[i] !== this.currentChat) {
          victim = this.poolOrder[i];
          break;
        }
      }
      if (victim.length === 0) {
        return;
      }
      const idx: number = this.poolOrder.indexOf(victim);
      if (idx >= 0) {
        this.poolOrder.splice(idx, 1);
      }
    }
  }

  /** 关掉一个标签（若是当前会话，先切到别的；没有别的就清空视图）。 */
  private closeTab(chatId: string): void {
    // 不缓存 store：只有当前会话实际持有 store；关当前标签时 dispose 它。
    if (chatId === this.currentChat && this.store !== null) {
      this.store.setResumeActive(false);
      this.store.dispose();
      this.store = null;
    }
    const i: number = this.poolOrder.indexOf(chatId);
    if (i >= 0) {
      this.poolOrder.splice(i, 1);
    }
    if (chatId === this.currentChat) {
      const next: string = this.poolOrder.length > 0 ? this.poolOrder[this.poolOrder.length - 1] : '';
      if (next.length > 0) {
        this.switchSession(next);
      } else {
        if (this.store !== null) {
          this.store.setResumeActive(false);
        }
        this.store = null;
        this.currentChat = '';
        this.rows = [];
        this.syncRowDs();
        this.busy = false;
      }
    }
  }

  /**
   * 切换会话：**池里已有 ⇒ 瞬时切换**（不重建、不断连、不重新拉历史）。
   *
   * 这与 Web 端的 MultiSSEManager 同思路：可见会话保持连接与状态，切回是 0 等待。
   */
  private async switchSession(chatId: string, channelHint: string = ''): Promise<void> {
    this.closeDrawer();
    // ⛔ 2026-10-21（state-gate-9-2 确证）：点**当前会话**必须是 no-op。
    //   旧实现里 `storeFor()` 每次都 new 一个 store（池中没有可复用），而 `alreadyOpen`
    //   是在**刚新建的空 store** 上算的 ⇒ 恒为 false ⇒ 走"切走 + dispose + beginSwitch
    //   重载"整条路径。于是回合进行中在抽屉点一下自己：splash 闪一下、busy 消失、
    //   按钮从「停止」翻回「发送」—— 用户看到的就是"像被取消了"（服务端其实还在跑）。
    //   结构性判据：会话身份没变 ⇒ 不做任何会话级动作（SSE/turn/busy 全保持）。
    if (this.store !== null && !this.store.demoMode && this.store.currentChatId === chatId) {
      return;
    }
    // ── 会话面切换动效（用户 2026-10-12 亲报「侧边栏点击切换会话后要有动画，现在没有」）──────
    // ① 本帧先把整面**下沉一格**（`switchSlide=1`；静息态是 0 ⇒ 不动时与原先逐字节一致）；
    // ② 内容就位后由 `settleSwitchSlide()` 在**下一帧**动画归零 ⇒ 新会话"从下方落位"。
    // ⛔ 只动位移、**绝不碰不透明度**：动画被打断最多是位置差一格，内容始终完全可读（门禁 ⑨）。
    // ⛔ 为什么必须跨帧：同帧里"置 1 再动画到 0"会被 ArkUI 合并成一次状态变更（起点=终点 ⇒ 看不见）。
    this.switchSlide = 1;
    // ⛔ 会话作用域的**前端状态**必须随切换清空（同「跨会话串内容」一类事故，2026-10-10）：
    //   attachments —— 在 A 会话挂的文件绝不能跟着带到 B 会话（切过去直接发 => 发错文件）
    //   cmd* / fs*  —— 上一个会话残留的 `/` `@` 补全菜单
    //   ctxOpen     —— 长按菜单指向的是上一个会话的行，切换后必须关掉
    this.attachments = [];
    this.cmdToken = '';
    this.cmdItems = [];
    this.fsEntries = [];
    this.ctxOpen = false;
    // 「添加目标」输入行也随会话清空（否则在 A 会话敲了一半的目标会带到 B 会话）
    this.addingGoal = false;
    this.goalDraft = '';
    // 切换会话清空发送后留白跑道，避免把上个会话的留白带入新会话
    this.runwayChatId = '';
    this.runwayPausedInBg = false;
    this.resetRunwayConsumed();
    // AppGallery demo：所有 demo 会话共用同一个本地 store，绝不 new 一个会走
    // HTTP/SSE 的真实 store（否则切会话会拉 /api/history → “连接断开”）。
    const demo: boolean = this.store !== null && this.store.demoMode;
    const target: ChatStore = demo && this.store !== null ? this.store : this.storeFor(chatId);
    // 页面持有会话树，渠道解析在这里做（子页/store 里 `sessions` 可能为空）；
    // 非 web 会话（尤其 CLI id 自带冒号）必须把真实 channel 带进 openSession。
    const parsedAgent: ParsedAgentChatID | undefined = parseAgentChatID(chatId);
    const chHint: string = channelHint.length > 0
      ? channelHint
      : (parsedAgent !== undefined
        // ⛔ 与 web 一致：子代理会话走 `agent` 渠道（`AgentPanel.tsx:140`）。
        //   传 parentChannel（web/cli）⇒ 历史与 SSE 都落到不存在的 `web:<agentKey>` 租户
        //   ⇒ 子代理窗口只剩 user 行。
        ? 'agent'
        : channelForChatIndexed(this.sessions, this.channelIdx(), chatId));
    const alreadyOpen: boolean = target.currentChatId === chatId;
    const prevStore: ChatStore | null = this.store;
    if (prevStore !== null && prevStore !== target) {
      target.seedSessionCatalogFrom(prevStore);
      prevStore.setResumeActive(false);
    }
    target.setResumeActive(true);
    this.store = target;
    // ⛔ 不缓存旧 store：切走即销毁（关 SSE/轮询，状态/history 不跨会话复用）。
    if (prevStore !== null && prevStore !== target) {
      prevStore.dispose();
    }
    // 目标 store 可能停在上一轮的滚动挂起态（切走时 onScrollStop 未必触发）⇒ 先恢复。
    target.suspendUiUpdates(false);
    // ⛔ 切 store 时**丢弃旧 store 的延迟投影**（`pendingSync` 的 16ms 定时器/抽屉 flush）：
    //   否则旧 timer 到点后可能把 `this.currentChat` 改回旧会话（跨会话污染 P0）。
    this.pendingSync = null;
    this.syncScheduled = false;
    // 取消 spinner/错误是页面级瞬态，绝不能跨会话残留（B 的输入框不该继承 A 的取消转圈）。
    this.cancelSpinHold = false;
    if (this.cancelHoldTimer !== -1) {
      clearTimeout(this.cancelHoldTimer);
      this.cancelHoldTimer = -1;
    }
    this.loadErr = '';
    this.rekeyPool(target, chatId);
    // ⛔ **点击即刻可见**（用户 2026-10-13 亲报「切换会话点击后立刻要 loading，不能看起来没变」）：
    //    `openSession()` 在能拉到历史之前有**两次网络往返**（会话列表 + `/api/history`）；期间界面若
    //    原封不动仍是**上一个会话**的内容 ⇒ 用户以为"点了没反应"。⇒ 当场（无 await）切身份 + 清空
    //    + 进 loading：头部立刻换成新会话标题、消息区立刻进历史骨架。
    //    ⛔ 会话列表的补齐**下沉**到 `openSession()`（它本来就会补一次），此处不再单独 await。
    if (!alreadyOpen) {
      // ⛔ 用户 2026-11-18：「切会话再切回来，这个渲染面板就看不到了」。
      //   根因：内联面板的并发名额计数只在 `aboutToDisappear` 归还，而切会话不保证触发
      //   ⇒ 计数单调上涨、撞上限后**所有** GenUI 面板永久退化成紧凑卡（只剩 header bar）。
      //   ⇒ 切会话时整体归还（旧面板实例随行数据离开）。
      resetGenuiInlineBudget();
      target.beginSwitch(chatId);
    }
    // #7-4（2026-10-17）：切会话自动对账终端列表（web `useTerminal.ts:315-317` restoreFromBackend
    // 同款——chatID 变化即拉；此前仅建/删后拉 ⇒ 别的端建的终端要等手动刷新才出现）。
    // fire-and-forget：不阻塞切换（结果经 store.onUpdate 泵回界面）。
    // demo 模式没有真实终端，不能打 HTTP（否则 UI 弹“连接断开”）。
    if (!demo) {
      void target.loadTerminals();
    }
    // ⛔ 8s 自愈（2026-10-17 P0-B：用户亲报「快速频繁切会话 ⇒ 整个应用全空且无法自动恢复，
    //   侧栏也空」）：beginSwitch 置 historyLoading=true 后若 **loadSessions/loadHistory 因
    //   竞态/网络挂死**，loading 永不复位 ⇒ 会话加载中… 永久卡死（截图实锤）。此守卫在
    //   8s 后检查：仍 loading 且仍是这个会话 ⇒ 自动重拉一次 history（fire-and-forget；
    //   重试仍失败由下次事件/手动兜底 —— 但**绝不永久卡死**）。
    delay((): void => {
      const st: ChatStore | null = this.store;
      if (st !== null && st.historyLoading && st.currentChatId === chatId) {
        st.loadHistory().catch((): void => {
          // 重试失败不影响主链路（下次切会话/事件再兜底）
        });
      }
    }, 8000);
    // ⛔ 切会话**不再**用"整张列表 opacity 0.001 → 1"来遮旧会话：
    //    那是"可读性成了动画的函数"（动画被打断/未跑 ⇒ 整列表近不可见，用户亲报的同类缺陷）。
    //    现在由 **行级 `entryRestOpacity()` + `.transition` 出现过渡**（`core/msgentry.ets`）负责观感：
    //    静息态恒为 1（fail-safe），过渡只是锦上添花。`rekeyPool(target, chatId)` 已负责换行。
    // 切会话即换草稿（每个会话各自一份；弱网下也能恢复）
    this.failedSend = '';
    // ⛔ 会话级瞬态/草稿必须随身份切换作废，不能是页面全局残留：
    //    附件、goal 编辑草稿、旧会话的防抖落盘 timer 都属于该会话。
    if (this.draftTimer >= 0) {
      clearTimeout(this.draftTimer);
      this.draftTimer = -1;
    }
    this.attachments = [];
    this.goalDraft = '';
    this.goalObjective = '';
    this.goalStatus = '';
    // ⛔ rewind 编辑态**必须随会话作废**：否则在 A 会话长按「编辑并重发」后切到 B，
    //    `rewindEditRowId` 仍是 A 的行 id ⇒ B 里发送会走 rewind 路径 → `rowById` 找不到
    //    该行 → `cancelRewindEdit` **静默返回**（用户症状「消息发不出去」）。
    this.rewindEditRowId = '';
    this.draft = this.config.draftFor(chatId);
    if (alreadyOpen) {
      // ⛔ P0 修复（用户反复报告"切换部分会话突然又变回深色"）：
      //   alreadyOpen 分支不调 beginSwitch ⇒ settingsFresh 不会被重置 ⇒ 如果池里 store 的
      //   settings 是旧值（深色时代的旧缓存），syncFrom 中的 theme 重算逻辑会把 themeName
      //   写成深色。修法：重置 settingsFresh=false（防止旧值回写）+ 异步刷新 settings
      //   （完成后 settingsFresh=true，syncFrom 会用正确的 settings 重算——若服务端 theme
      //   确实没变则 nextTheme===themeName，不产生噪声）。
      target.settingsFresh = false;
      if (!demo) {
        target.loadSettings().catch(() => {
          // settings 刷新失败：保持旧值（下一次 openSession/轮询会再试），不打断切会话
        });
      }
      // 池里这个会话一直开着：直接把已累积的状态映到界面（不发生任何网络等待）
      this.syncFrom(target);
      // ⛔ 这条路径**没有 await**（同帧同步返回）⇒ 必须照样收尾，否则入场位移永远停在起点
      //    （整面比正常位置低 16vp —— 本仓"位移起点必须被收回"的硬要求）。
      this.settleSwitchSlide();
      return;
    }
    // ③ 会话加载 splash：本条路径**确有网络等待**（会话列表补齐 + `/api/history`）⇒ 置位遮罩。
    this.switchSplash = true;
    // ⛔ 审计确证（state-gate-7-7）：页面定时器**直接写 store 字段**且只比对 chatId ——
    //   A→B→A 快速切回时代数已变（A 的加载仍在正常进行），这条 12s 兜底会把**正常加载**
    //   判成"加载超时"（骨架屏提前退场 + 红字），还打掉 store 的在飞闸门 ⇒ 并发重载。
    //   ⇒ 快照代数，不符则什么都不做。
    const splashGen: number = target.gen;
    delay((): void => {
      if (!this.switchSplash || this.currentChat !== chatId) { return; }
      const st: ChatStore | null = this.store;
      if (st !== null && (st !== target || st.gen !== splashGen)) { return; }
      this.switchSplash = false;
      if (st !== null && st.currentChatId === chatId && st.historyLoading) {
        st.historyLoading = false;
        st.historyError = '加载超时，请重试';
        st.onUpdate();
      }
      this.toast(i18nT('会话加载超时，请重试'));
    }, 12000);
    try {
      await target.openSession(chatId, chHint);
    } catch (e) {
      this.loadErr = errText(e as Object);
      this.toast(`切换失败: ${this.loadErr}`);
    } finally {
      // ⛔ 必复位（含失败路径）⇒ 遮罩绝不永久遮挡（失败方向安全；门禁⑨ 同族纪律）。
      this.switchSplash = false;
    }
    this.settleSwitchSlide();
  }

  /**
   * 会话面切换的**收尾**：在**下一帧**把入场位移用底座动效归零（静息态）。
   *
   * ⛔ 必须跨帧：`switchSession()` 的"池中已开"路径**没有 await**（同帧同步跑完）⇒ 若在这里直接
   *    `this.anim(…)`，ArkUI 会把"置 1 + 归 0"合并成一次状态变更（动画起点 = 终点 = 0）⇒ **看不见动画**。
   *    `delay(…, 0)` 是本文件唯一的 `setTimeout` 出口（性能预算 ⑦ 计调用点个数）。
   * ⛔ 只归零位移、不动不透明度：可读性不依赖动画（门禁 ⑨ / `anim-opacity-gate.sh`）。
   */
  private settleSwitchSlide(): void {
    delay(() => {
      this.anim(() => {
        this.switchSlide = 0;
      });
    }, 0);
  }

  /**
   * 会话行右侧的「相对时间」（web `SessionItem.tsx:332-347` 同源）。
   *
   * ⛔ 页面**只做时钟注入**，规则全在 `core/sessiongroup.ets:relativeTimeLabel`（判据与渲染同源）。
   *    `last_active` 缺失 ⇒ 传空串 ⇒ 解析失败 ⇒ `''`（缺时间**不撒谎**，⛔ 不回落 `'刚刚'`）。
   */
  private relTimeOf(lastActive: string | undefined): string {
    return relativeTimeLabel(lastActive !== undefined ? lastActive : '', Date.now());
  }

  /**
   * 行的 `chat_id` 是否就是**当前会话** —— ⛔ 必须用**规范化**比较。
   *
   * 为什么（2026-10-13，同 §21.111 幽灵行根因第三次咬人）：`currentChat` 是**全键**
   * （`web:chat_026B…`，历史 bug 写的），而会话树里**真身行**的 `chat_id` 是裸 id
   * （`chat_026B…`）⇒ 原值精确比对**命中幽灵行**（现已由 `dedupeSessionItems` 从列表剔除）
   * ⇒ 修完之后**没有任何行**会显示为当前会话（标题不高亮、无行底填充）＝新的静默退化。
   */
  private isCurrentSession(chatId: string): boolean {
    if (chatId === this.currentChat) {
      return true;
    }
    // ⚡ A2a（2026-10-14）：a 半边走**渠道索引**（O(1) 回查）；b 半边同一次 build 内恒定
    //    ⇒ 页级缓存 `currentCanonicalId`。原实现每行 ×2 线性扫 ⇒ 开抽屉全量构建 O(n²)
    //    （n≈684 ⇒ 4-5M 次比较，秒级阻塞成分）。语义逐字不变（首命中优先/缺省 web）。
    const a: string = canonicalChatId(channelForChatIndexed(this.sessions, this.channelIdx(), chatId), chatId);
    const b: string = this.currentCanonicalId();
    return a.length > 0 && a === b;
  }

  /** 渠道索引缓存（A2a）：失效键 = `sessions` 引用恒等（loadSessions 恒换新数组 ⇒ 引用变即失效）。 */
  private channelIdxRef: object | null = null;
  private channelIdxCache: Map<string, string> = new Map<string, string>();
  private channelIdx(): Map<string, string> {
    if (this.channelIdxRef !== this.sessions) {
      this.channelIdxCache = channelIndex(this.sessions);
      this.channelIdxRef = this.sessions;
    }
    return this.channelIdxCache;
  }

  /** 当前会话的规范 id（`isCurrentSession` 的 b 半边）：同 build 恒定 ⇒ 只算一次。 */
  private curCanRef: object | null = null;
  private curCanChat: string = '';
  private curCanCache: string = '';
  private currentCanonicalId(): string {
    if (this.curCanRef !== this.sessions || this.curCanChat !== this.currentChat) {
      this.curCanCache = canonicalChatId(
        channelForChatIndexed(this.sessions, this.channelIdx(), this.currentChat), this.currentChat);
      this.curCanRef = this.sessions;
      this.curCanChat = this.currentChat;
    }
    return this.curCanCache;
  }

  /** 标签显示名（来自会话列表的名字，取不到则用 id 末段）。 */
  private tabLabel(chatId: string): string {
    // ⛔ 用**规范化解析器**取标签（`resolveSessionNode` 挑"真身"）：按原值精确比对会命中
    //    幽灵行，而幽灵行的 label **就是原始会话键** ⇒ 顶栏标题显示 `web:chat_026B…`
    //    （真机截图实锤），真名 `harmony-ui-dev` 反而丢失。
    const node: SessionItem | null =
      resolveSessionNode(this.sessions, channelForChatIndexed(this.sessions, this.channelIdx(), chatId), chatId);
    if (node !== null) {
      return sessionTitle(node.label !== undefined ? node.label : '', chatId,
        node.preview !== undefined ? node.preview : '');
    }
    return sessionTitle('', chatId);
  }

  /** 该标签的会话是否在跑（用会话列表的 running，或该池 store 的 busy）。 */
  private tabRunning(chatId: string): boolean {
    // ⛔ 同 `tabLabel`：按原值比对会命中幽灵行（无 `running` 字段 ⇒ 恒 false）。
    const node: SessionItem | null =
      resolveSessionNode(this.sessions, channelForChatIndexed(this.sessions, this.channelIdx(), chatId), chatId);
    if (node !== null) {
      return node.running === true;
    }
    // 只有当前会话持有 store（不缓存其它会话）；历史标签用会话树 running。
    return chatId === this.currentChat && this.store !== null && this.store.busy;
  }

  private async newSession(): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    this.closeDrawer();
    try {
      // ⛔ 建会话只负责"建 + 刷列表"，**切身份走唯一出口 switchSession**（用户 2026-10-22：
      //   「新建应该自动移动到对应会话，并且侧边栏要刷新」）——池/SSE/splash/当前标记同一条路。
      const id: string = await store.createSession();
      if (id.length === 0) {
        this.toast(i18nT('新建失败: 服务端未返回会话 id'));
        return;
      }
      await this.switchSession(id, 'web');
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      this.toast(`新建失败: ${err.message}`);
    }
  }

  /**
   * 打开「新建会话」弹层 —— web `NewSessionDialog` 的等价落点（工作目录 + 最近目录候选）。
   *
   * 为什么需要它：web 的「新建会话」是**弹层**（`SessionSidebar.tsx:529` / `builtinPanels.tsx:228`），
   * 里面可选 cwd（`PathPicker`）+ 最近目录候选；原生此前 `newSession()` **直建**（无 cwd）
   * ⇒ 最近目录根本无从露面。本次只补"工作目录"这一段（label 要改 `core/store.ets` 的
   * `createSession` 签名，超出本次改动面 ⇒ 不碰）。
   */
  private openNewSession(): void {
    this.closeDrawer();
    // 打开那刻读一次（对齐 web `NewSessionDialog.tsx:42-50` 的 useEffect）。
    this.newSessionDirs = parseRecentWorkDirs(settingOf(this.settings, RECENT_WORKDIRS_SERVER_KEY));
    // 预填最近一条（web `:47` `recent[0] || '/'`）；原生**无候选则留空 = 不设 cwd**（不改既有默认行为的兜底）。
    this.newSessionPath = this.newSessionDirs.length > 0 ? this.newSessionDirs[0] : '';
    // 会话名称复位（web `:45` `setLabel('')`）。
    this.newSessionLabel = '';
    // 补全下拉复位（web `:48` `setBusy(false)` 同口径；下拉在打开时由输入重新拉取）。
    this.nsPathDirs = [];
    this.nsPathLoading = false;
    this.nsPathOpen = false;
    this.showNewSession = true;
  }

  private closeNewSession(): void {
    this.showNewSession = false;
    this.nsPathOpen = false;
  }

  /**
   * 拉一次路径补全候选（web `PathPicker.tsx:51-73` 的 effect：`listDir(dirPath,true)` → 只留目录 → 前缀过滤）。
   *
   * ⚠️ 无 debounce：web 用 `useDebounce(200ms)`；原生端**不引入计时器**（本仓禁在页面新造 `setTimeout`，
   *   见 `model_list_states` 的「块内零 setTimeout」）。改为**每次输入即拉**（服务端 `resolveSafePath` 已做
   *   开销兜底）；行为对用户可见差异仅在"打字中的请求数"，候选集**逐字一致**。
   */
  private async refreshPathDirs(): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    const parsed: PathInput = parsePathInput(this.newSessionPath);
    const dir: string = parsed.dirPath.length > 0 ? parsed.dirPath : '/';
    const prefix: string = parsed.prefix;
    this.nsPathOpen = true;
    this.nsPathLoading = true;
    try {
      const all: FsEntry[] = await store.listFs(dir);
      this.nsPathDirs = filterChildDirs(all, prefix);
    } catch (e) {
      this.nsPathDirs = [];
    } finally {
      this.nsPathLoading = false;
    }
  }

  /** 下钻进一个候选目录（web `PathPicker.tsx:88-97 navigateInto`）：值 = `childPath(dir,name)`，继续列下一层。 */
  private pickPathDir(name: string): void {
    const parsed: PathInput = parsePathInput(this.newSessionPath);
    this.newSessionPath = childPath(parsed.dirPath, name);
    void this.refreshPathDirs();
  }

  /** 移除一条最近目录（web `NewSessionDialog.tsx:107` 的 X）—— 立即落盘。 */
  private removeRecentDir(path: string): void {
    const next: string[] = removeWorkDir(this.newSessionDirs, path);
    this.newSessionDirs = next;
    this.persistRecentDirs(next);
  }

  /** 最近目录落盘（服务端设置键 = 与 web 同一格；失败只 toast，不影响本次使用）。 */
  private persistRecentDirs(list: string[]): void {
    void this.setSetting(RECENT_WORKDIRS_SERVER_KEY, serializeRecentWorkDirs(list));
  }

  /**
   * 确认新建：建会话 →（有路径则）`set_cwd` → 记入最近目录
   * —— 逐条对齐 web `useSessionStore.ts:1481-1485`（create → setCwd → rememberRecentWorkDir）。
   *
   * ⚠️ 顺序不可换：**只有 `set_cwd` 成功才 remember**（失败不往列表里塞噪声）。
   * ⚠️ `set_cwd` 失败**不回滚**会话（会话已建好）；只 toast —— 与 web 同款非致命处理。
   */
  private async confirmNewSession(): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    const path: string = this.newSessionPath.trim();
    // 会话名称：trim 后非空才发（web `NewSessionDialog.tsx:54` `label.trim() || undefined`）。
    const label: string = this.newSessionLabel.trim();
    this.showNewSession = false;
    this.closeDrawer();
    let createdId: string = '';
    try {
      createdId = await store.createSession(label.length > 0 ? label : undefined);
    } catch (e) {
      this.toast(`新建失败: ${errText(e as Object)}`);
      return;
    }
    // 自动切到新会话（用户 2026-10-22 亲报「新建后不自动过去」）：与点侧栏同一出口。
    if (createdId.length === 0) {
      this.toast(i18nT('新建失败: 服务端未返回会话 id'));
      return;
    }
    await this.switchSession(createdId, 'web');
    if (path.length === 0) {
      return;
    }
    try {
      await this.sendSetCwd(store, path);
      const next: string[] = rememberWorkDir(this.newSessionDirs, path);
      this.newSessionDirs = next;
      this.persistRecentDirs(next);
    } catch (e) {
      this.toast(`工作目录设置失败: ${errText(e as Object)}`);
    }
  }

  /**
   * 发 `set_cwd`（**唯一**工作路径写路径；web `components/agent/api.ts:168-177`）。
   *
   * ⛔ 不新造 RPC 名 / 不新造参数类型：只用既有 `RPC_SET_CWD` + `SetCwdParams`（见本文件顶部常量）。
   * ⛔ `force:true` 不可省：服务端据此原样采纳传入路径（不做推断/转换）。
   */
  private async sendSetCwd(store: ChatStore, dir: string): Promise<void> {
    await rpc<Object>(store.http, RPC_SET_CWD, new SetCwdParams(store.channel, store.wireChatId(), dir));
  }

  /**
   * 「会话状态」面板里改工作路径 → 提交（web `SessionInfo.tsx:100-120` 的 `applyCwd`）。
   *
   * 复用上面的唯一写路径 `sendSetCwd`；成功后拉一次会话状态 ⇒ **服务端权威** `cwd` 回流
   * （`store.loadStatus` → `store.cwd` → `syncFrom` → `this.cwd`）。⛔ 不本地估算 / 不假装成功。
   */
  private async submitCwd(dir: string): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    const path: string = dir.trim();
    // 空路径 / 未改动 ⇒ 不发请求（与 web `applyCwd` 的早退同口径）。
    if (path.length === 0 || path === store.cwd) {
      return;
    }
    try {
      await this.sendSetCwd(store, path);
      await store.loadStatus();
    } catch (e) {
      this.toast(`工作目录设置失败: ${errText(e as Object)}`);
    }
  }

  /**
   * 当前会话的「最后活跃」（`SessionItem.last_active`，`core/types.ets:37`；服务端 RFC3339）。
   * 取不到 ⇒ 空串 ⇒ 面板**不显示**该行（web `SessionInfo.tsx:174-176` 同口径：truthy 才显示）。
   */
  private currentLastActive(): string {
    const id: string = this.store !== null ? this.store.currentChatId : '';
    if (id.length === 0) {
      return '';
    }
    // ⛔ 同族（§21.112）：按原值精确比对命中的是**幽灵行**（`last_active` = 幽灵创建时刻，
    //    真身的活跃时间反而丢）⇒ 状态面板的「最后活跃」会显示一个无意义的旧值。
    const node: SessionItem | null =
      resolveSessionNode(this.sessions, channelForChatIndexed(this.sessions, this.channelIdx(), id), id);
    if (node !== null) {
      return node.last_active !== undefined ? node.last_active : '';
    }
    return '';
  }

  /**
   * 当前会话是否**子代理（SubAgent）会话** —— agent 形 tenant 键 `<ch>:<chat>/<role>[:inst]`。
   *
   * 判据**唯一来源** = `core/sessiongroup.parseAgentChatID`（web `parseAgentChatID` 的逐字移植）
   * ⇒ ⛔ 不在页面另写一套"含 `/` 就算"的字符串猜测（那会把普通会话名里的斜杠误判成子代理）。
   *
   * 为什么要它：**web 权威**（`web/src/workspace/panels/AgentPanel.tsx:561/930/1093/1114`）对子代理
   * 面板有一整组 `!isSubAgent` 门控 —— 不渲染 StagingTray / MessageInput（输入区）、不做 queue 水合、
   * 不给 rewind。原生的做法是把子代理会话**当普通聊天开**（`openSubAgentSession` → `switchSession`），
   * 于是给一个**没有任何持久化消息**的会话（服务端 `/api/history` 实测回 `messages:null`；
   * DB `session_messages` 对这些 `channel=agent` 租户 `msgs=0` —— 子代理内容只以 `sub_agents`
   * 进度挂在**父轮次**里）配上"可以在这打字"的输入框 ⇒ 用户看到「子代理会话进入后永远空白」。
   */
  private isSubAgentChat(): boolean {
    return parseAgentChatID(this.currentChat) !== undefined;
  }

  private labelOf(chatId: string): string {
    // ⛔ 规范化解析（同 §21.112）：按原值精确比对会命中幽灵行，而幽灵行的 label **就是原始
    //    会话键** ⇒ **顶栏标题**显示 `web:chat_026B…`（真机 22:09 装机实测：改完 `tabLabel`
    //    顶栏仍不见好，正是因为顶栏走的是本方法，不是 `tabLabel`）。同族漏网点必须一次扫尽。
    // ⚡ B-F1（2026-10-14，B 线审计「同一会话三套名字」）：旧版直吐 `node.label` ⇒ 无回声
    //    判定（机器串可上顶栏）、无未名占位、无 preview 兜底 ⇒ 与抽屉行/池标签不同名。
    //    收敛到**唯一出口** `sessionTitle`（判据与渲染同源 —— AGENTS.md）。
    const node: SessionItem | null =
      resolveSessionNode(this.sessions, channelForChatIndexed(this.sessions, this.channelIdx(), chatId), chatId);
    if (node !== null) {
      return sessionTitle(node.label !== undefined ? node.label : '', node.chat_id,
        node.preview !== undefined ? node.preview : '');
    }
    return sessionTitle('', chatId);
  }

  // ── 发送 / 取消 / 分页 ────────────────────────────────────────────────────

  /**
   * 选一个文件 → 读字节 → 上传 → 记下 `upload_key`（发送时随消息带上）。
   *
   * 与服务端契约一致：multipart 字段名 `file`，响应用 `upload_key`（见 core/attach.ets 与
   * store.uploadAttachment）。上传完成前不允许发送（避免发出没有 key 的空附件）。
   */
  private async pickFiles(): Promise<void> {
    try {
      const opt: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      opt.maxSelectNumber = MAX_ATTACH;
      const res: string[] = await new picker.DocumentViewPicker().select(opt);
      if (res === undefined || res.length === 0) {
        return;
      }
      await this.uploadUris(res);
    } catch (e) {
      this.toast(`选择文件失败: ${errText(e as Object)}`);
    }
  }

  /** 从相册选图（多选）。 */
  private async pickImages(): Promise<void> {
    try {
      const opt: picker.PhotoSelectOptions = new picker.PhotoSelectOptions();
      opt.MIMEType = picker.PhotoViewMIMETypes.IMAGE_TYPE;
      opt.maxSelectNumber = MAX_ATTACH;
      const res: picker.PhotoSelectResult = await new picker.PhotoViewPicker().select(opt);
      const uris: string[] = res !== undefined ? res.photoUris : [];
      if (uris.length === 0) {
        return;
      }
      await this.uploadUris(uris);
    } catch (e) {
      this.toast(`选择图片失败: ${errText(e as Object)}`);
    }
  }

  /** 是否还有附件在上传（>0 禁止发送）。 */
  private anyUploading(): boolean {
    return pendingCount(this.attachments) > 0;
  }

  /** 批量入列并逐个上传（每个文件独立状态，互不影响）。 */
  private async uploadUris(uris: string[]): Promise<void> {
    const items: AttachItem[] = [];
    for (let i = 0; i < uris.length; i++) {
      const it: AttachItem = new AttachItem();
      it.uid = util.generateRandomUUID();
      it.uri = uris[i];
      it.name = baseName(uris[i]);
      it.mime = mimeOf(it.name);
      it.status = ATTACH_UPLOADING;
      items.push(it);
    }
    this.attachments = this.attachments.concat(items);
    for (let i = 0; i < items.length; i++) {
      await this.uploadOne(items[i].uid, items[i].uri, items[i].name, items[i].mime);
    }
  }

  /** 上传一个本地文件（按 uid 回填状态）。 */
  private async uploadOne(uid: string, uri: string, name: string, mime: string): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    try {
      const st: fileIo.Stat = fileIo.statSync(uri);
      const f: fileIo.File = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const buf: ArrayBuffer = new ArrayBuffer(st.size);
      fileIo.readSync(f.fd, buf);
      fileIo.closeSync(f);
      const key: string = await store.uploadAttachment(name, buf, mime);
      this.attachments = patchByUid(this.attachments, uid, key, st.size, ATTACH_DONE, '');
    } catch (e) {
      this.attachments = patchByUid(this.attachments, uid, '', 0, ATTACH_FAILED, errText(e as Object));
    }
  }

  /** 粘贴板里的图片直接变成附件（文本粘贴不拦截，交给输入框自身）。 */
  private async pasteImage(): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    try {
      const board: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
      const data: pasteboard.PasteData = await board.getData();
      const mime: string = data.getPrimaryMimeType().toLowerCase();
      if (mime.indexOf('image/') !== 0) {
        return;
      }
      const pm: image.PixelMap | undefined = await data.getPrimaryPixelMap();
      if (pm === undefined) {
        return;
      }
      const packer: image.ImagePacker = image.createImagePacker();
      const buf: ArrayBuffer = await packer.packing(pm, { format: 'image/png', quality: 100 });
      const it: AttachItem = new AttachItem();
      it.uid = util.generateRandomUUID();
      it.uri = '';
      it.name = `粘贴图片-${Date.now()}.png`;
      it.mime = 'image/png';
      it.status = ATTACH_UPLOADING;
      this.attachments = this.attachments.concat([it]);
      this.toast(`正在上传${it.name}…`);
      try {
        const key: string = await store.uploadAttachment(it.name, buf, it.mime);
        this.attachments = patchByUid(this.attachments, it.uid, key, buf.byteLength, ATTACH_DONE, '');
      } catch (e) {
        this.attachments = patchByUid(this.attachments, it.uid, '', 0, ATTACH_FAILED, errText(e as Object));
      }
    } catch (e) {
      // 粘贴板无图片 / 无权限：静默（不打断用户输入）
    }
  }

  /** 失败重试（用记录的本地 URI 重传）。 */
  private async retryAttachment(uid: string): Promise<void> {
    let target: AttachItem | undefined = undefined;
    for (let i = 0; i < this.attachments.length; i++) {
      if (this.attachments[i].uid === uid) {
        target = this.attachments[i];
      }
    }
    if (target === undefined || target.uri.length === 0) {
      this.toast(i18nT('无法重试：本地文件已不可用'));
      return;
    }
    this.attachments = patchByUid(this.attachments, uid, '', 0, ATTACH_UPLOADING, '');
    const uri: string = target.uri;
    const name: string = target.name;
    const mime: string = target.mime;
    await this.uploadOne(uid, uri, name, mime);
  }

  private removeAttachment(uid: string): void {
    this.attachments = removeByUid(this.attachments, uid);
  }

  private clearAttachments(): void {
    this.attachments = [];
  }

  /** 状态栏一行（只用服务端真实值拼装；都没有则返回空串，不占位）。 */
  private statusBarText(): string {
    const parts: string[] = [];
    const m: string = modelText(this.usage);
    if (m.length > 0) {
      parts.push(m);
    }
    const u: string = compactUsageText(this.usage);
    if (u.length > 0) {
      parts.push(u);
    }
    const tp: string = todoProgress(this.todos);
    if (tp.length > 0) {
      parts.push(`todos ${tp}`);
    }
    const shortCwd: string = shortCwdText(this.cwd);
    if (shortCwd.length > 0) {
      parts.push(shortCwd);
    }
    return parts.join('  ·  ');
  }

  /** V5 顶栏紧凑副标题：状态 + 当前工作区末段（如「空闲 · xbot-harmony」）。 */
  private headerStatusText(): string {
    const state: string = this.busy ? i18nT('运行中…') : i18nT('空闲');
    const dir: string = shortCwdText(this.cwd);
    return dir.length > 0 ? `${state} · ${dir}` : state;
  }

  /** V6 悬浮指令坞内嵌遥测文案：精炼「模型 · 30%」（绝不出现长串截断 `295.2K/1000K ...`）。 */
  private dockMetaText(): string {
    const parts: string[] = [];
    const m: string = modelText(this.usage);
    if (m.length > 0) {
      parts.push(m);
    }
    if (ctxHasUsage(this.usage)) {
      parts.push(`${Math.round(ctxPercent(this.usage))}%`);
    } else {
      const tp: string = todoProgress(this.todos);
      if (tp.length > 0) {
        parts.push(`todo ${tp}`);
      }
    }
    return parts.join(' · ');
  }

  private todoCount(): number {
    return this.todos.length;
  }

  private goalLine(): string {
    if (this.goalObjective.length === 0) {
      return '';
    }
    return `${this.goalStatus === 'completed' ? '已完成：' : '目标：'}${this.goalObjective}`;
  }

  /** 当前进行中的 todo（面板顶部显示）。 */
  private currentTodoLine(): string {
    return currentTodo(this.todos);
  }

  // ── 目标 / 清单的**写操作**（web `AgentPanel.tsx` 的 handleSetGoal/handleClearGoal/
  //    handleUpdateTodos → `agent/api.ts` 的 set_goal/clear_goal/set_todos RPC）──
  // ⛔ 一律直发 RPC、不做本地乐观改写：服务端落库后推 progress 事件 ⇒ store.todos /
  //    快照 goal 刷新（状态以后端为准 —— 与存量 todos 的权威来源同一路径）。

  /** 设置/更新目标（web `setGoal`）。 */
  private async handleSetGoal(objective: string): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null || objective.length === 0) {
      return;
    }
    try {
      await rpc<Object>(store.http, 'set_goal',
        new SetGoalParams(store.channel, store.wireChatId(), objective));
      store.setGoalLocal(objective);
    } catch (e) {
      this.toast(`设置目标失败: ${errText(e as Object)}`);
    }
  }

  /** 清除目标（web `clearGoal`）。 */
  private async handleClearGoal(): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    try {
      await rpc<Object>(store.http, 'clear_goal',
        new ClearGoalParams(store.channel, store.wireChatId()));
      // ⛔ **乐观覆盖**（web `AgentPanel.tsx:864-874` 的 `goalEditRef.current.commit(null, seq)` 同款）：
      //    RPC 成功 ⇒ **立刻**本地清掉 goal（goal 条当场消失）；服务端的显式清除标记
      //    （`{objective:"",status:"cleared"}`）到达即同值收敛（幂等，判据在 `core/reduce.ts:88-97`）。
      //    ⛔ 只等服务端推送是不够的：RPC 已成功而推送延迟/丢失时，界面会一直显示一个
      //    **后端已删掉的目标**（用户 2026-10-13 亲报「点删除后前端还显示 goal」）。
      store.clearGoalLocal();
    } catch (e) {
      // 失败**不**做本地清除：banner 保留 + 明确报错（用户能分清"没删掉"，⛔ 不假装成功）
      this.toast(`清除目标失败: ${errText(e as Object)}`);
    }
  }

  /** 整表替换 todo 清单（web `updateTodos` —— 勾选/改名/删除都走这一条）。 */
  private async pushTodos(next: TodoItem[]): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    // 乐观覆盖（web `usePendingEdit`）：立即本地生效 + 记 pending，挡住在途的**更旧**快照。
    const seq: number = this.pendingSeq.begin(); // ① 提交序号（乱序防护）
    this.pendingTodos.commit(todosFpOf(next));
    this.pendingTodosAtMs = Date.now();
    this.todos = next;
    this.todosFp = todosFpOf(next);
    try {
      await rpc<Object>(store.http, 'set_todos',
        new SetTodosParams(store.channel, store.wireChatId(), todoPayloadRows(next)));
      this.pendingSeq.acceptSeq(seq); // ② RPC 成功 ⇒ 本次提交记账（更旧的提交不得回写）
    } catch (e) {
      // 失败：放弃本地覆盖，下一次同步回落到服务端权威值
      this.pendingSeq.discard(); // ③ 放弃覆盖（把 applied 推到 issued ⇒ 更旧提交作废）
      this.pendingTodos.discard();
      this.toast(`更新清单失败: ${errText(e as Object)}`);
    }
  }

  /** 点开 SubAgent 会话（web `SubAgentProgressTree.openSubAgent` → 打开该 agent 会话）。 */
  private openSubAgentSession(sessionKey: string): void {
    if (sessionKey.length === 0) {
      return;
    }
    this.switchSession(sessionKey);
  }

  /**
   * 计算发送后底部的 42vh 留白跑道目标高度（vp）：
   * 仅由 `runwayChatId` / `listViewportH` 决定；实际已吸收高度走叶子组件 `RunwaySpacerView`
   * 订阅 `RUNWAY_CONSUMED_KEY`，流式换行期间零页面 `@State` 写入、零整页 `build()`。
   */
  private runwayTargetH(): number {
    if (this.runwayChatId.length === 0 || this.runwayChatId !== this.currentChat
      || this.rows.length === 0 || this.splashUp()) {
      return 0;
    }
    const baseH: number = this.listViewportH > 0 ? this.listViewportH : 660;
    return Math.round(baseH * 0.42);
  }

  private resetRunwayConsumed(): void {
    this.liveRowHeightRaw = 0;
    this.liveRowHighWaterH = 0;
    this.clearStreamScrollTimer();
    AppStorage.setOrCreate<number>(RUNWAY_CONSUMED_KEY, 0);
    AppStorage.setOrCreate<number>(RUNWAY_DIP_KEY, 0);
  }

  /** 回前台或 syncFrom 发现切后台期间回合已落盘且当前空闲时，立即清掉过期 42vh 跑道。 */
  private clearStaleRunwayIfIdle(): void {
    const tailRole: string = this.rows.length > 0 ? this.rows[this.rows.length - 1].role : '';
    if (shouldClearStaleRunway(
      this.runwayChatId.length > 0 && this.runwayChatId === this.currentChat,
      this.busy,
      this.hasLiveRow,
      tailRole,
      this.runwayPausedInBg,
    )) {
      this.runwayChatId = '';
      this.runwayPausedInBg = false;
      this.resetRunwayConsumed();
    }
  }

  private clearStreamScrollTimer(): void {
    this.streamScrollPendingDy = 0;
    this.streamTargetY = -1;
    if (this.streamScrollTimer !== -1) {
      clearTimeout(this.streamScrollTimer);
      this.streamScrollTimer = -1;
    }
  }

  /**
   * 流式/新迭代出现时的**单向向上**平滑跟底：
   *   · `targetY` 严格单调递增（`nextMonotonicScrollTarget`），且 `dy` 已精确扣除跑道同步收缩量，
   *     绝不超出 `maxScrollOffset` 触发 `EdgeEffect.Spring` 向下回弹，也绝不倒退向下；
   *   · 采用无超调 `Curve.LinearOutSlowIn`（140ms）与 32ms 轻合并，消除"先向下撑出停顿再向上跳"的抖动感。
   */
  private flushStreamScroll(dy: number): void {
    if (dy <= 0 || !this.followBottom || this.userTouchActive || this.userScrolling
      || Date.now() < this.followSuppressUntilMs || this.hasNewer || this.jumpingOutline) {
      return;
    }
    try {
      const now: number = Date.now();
      const curY: number = this.listScroller.currentOffset().yOffset;
      const targetY: number = nextMonotonicScrollTarget(curY, this.streamTargetY, dy, now - this.lastGentleScrollMs);
      this.streamTargetY = targetY;
      this.lastGentleScrollMs = now;
      this.listScroller.scrollTo({
        xOffset: 0,
        yOffset: targetY,
        animation: { duration: 140, curve: Curve.LinearOutSlowIn },
      });
    } catch (_e) {
      try {
        this.streamTargetY = -1;
        this.listScroller.scrollEdge(Edge.Bottom);
      } catch (_e2) {
        // 忽略
      }
    }
  }

  private scrollStreamDelta(delta: number): void {
    if (delta <= 0) {
      return;
    }
    this.streamScrollPendingDy += delta;
    const now: number = Date.now();
    const elapsed: number = now - this.lastGentleScrollMs;
    if (elapsed >= 32) {
      if (this.streamScrollTimer !== -1) {
        clearTimeout(this.streamScrollTimer);
        this.streamScrollTimer = -1;
      }
      const dy: number = this.streamScrollPendingDy;
      this.streamScrollPendingDy = 0;
      this.flushStreamScroll(dy);
      return;
    }
    if (this.streamScrollTimer === -1) {
      const waitMs: number = Math.max(16, 32 - elapsed);
      this.streamScrollTimer = setTimeout(() => {
        this.streamScrollTimer = -1;
        const dy: number = this.streamScrollPendingDy;
        this.streamScrollPendingDy = 0;
        this.flushStreamScroll(dy);
      }, waitMs);
    }
  }

  /** 当前消息列表的最后一项下标（含可选头项 / live 行 / busy 占位 / 底部更新哨兵 / 留白跑道）。 */
  private lastListItemIndex(): number {
    const busyPlaceholder: boolean = showsBusyPlaceholder(this.busySignals());
    const liveRows: number = this.hasLiveRow ? 1 : 0;
    const newerRows: number = this.hasNewer ? 1 : 0;
    const runwayRows: number = this.runwayTargetH() > 0 ? 1 : 0;
    const total: number = listItemCount(this.hasHeadItem(), busyPlaceholder,
      this.rowDs.count(), liveRows) + newerRows + runwayRows;
    return total - 1;
  }

  /**
   * 点击「回到最新」：两段式极速缓动落底（ArkUI 官方建议 `scroll.d.ts:484`）。
   * 距底部超过 2 项时先无动画瞬移至末项附近，再以原生 ease-out 阻尼滑入最底，
   * 无论历史有多长都在 ~200ms 内利落落位，绝不从顶部龟速匀速爬下来。
   */
  private scrollToLatestSmooth(): void {
    try {
      const lastIdx: number = this.lastListItemIndex();
      if (lastIdx <= 0) {
        this.listScroller.scrollEdge(Edge.Bottom);
        return;
      }
      if (this.listEnd < lastIdx - 2) {
        this.listScroller.scrollToIndex(Math.max(0, lastIdx - 1), false, ScrollAlign.START);
      }
      this.listScroller.scrollToIndex(lastIdx, true, ScrollAlign.END);
    } catch (_e) {
      try {
        this.listScroller.scrollEdge(Edge.Bottom);
      } catch (_e2) {
        // 首帧尚未布局：忽略
      }
    }
  }

  /**
   * 非流式增量场景下的贴底对齐：
   * 绝不用带弹簧过冲的 `scrollToIndex(..., true, ScrollAlign.END)`（会触发先向下回弹再向上的抖动），
   * 直接无超调贴底并清零单调目标，让后续流式增长从精确底部单向向上推进。
   */
  private scrollBottomGentle(): void {
    try {
      this.streamTargetY = -1;
      this.lastGentleScrollMs = Date.now();
      this.listScroller.scrollEdge(Edge.Bottom);
    } catch (_e) {
      // 首帧尚未布局：忽略
    }
  }

  /**
   * 提交「添加目标」内联输入（web `MessageInput.tsx:695-726` 的 Enter / onBlur 分支：
   * **trim 非空才提交**；随后清空草稿并关闭输入行）。
   */
  private commitAddingGoal(): void {
    const text: string = this.goalDraft.trim();
    this.addingGoal = false;
    this.goalDraft = '';
    if (text.length > 0) {
      this.handleSetGoal(text);
    }
  }

  /**
   * 收起软键盘（用户**显式发送后**调用）。
   *
   * 走 `UIContext` 的焦点控制器 `FocusController.clearFocus()`（API 12；SDK 声明
   * `@ohos.arkui.UIContext.d.ts:3239-3250`）：清焦点 ⇒ 输入法会话结束 ⇒ 键盘收起。
   * ⛔ 不用 `focusControl.requestFocus(别的 id)` 那种"把焦点挪走"的绕法（会改变焦点语义、
   *   给别的控件戴上高亮）；也⛔不引 `inputMethod.stopInputSession()`（更重、是全局 IME 操作）。
   */
  private dismissKeyboard(): void {
    try {
      this.getUIContext().getFocusController().clearFocus();
    } catch (e) {
      // 无焦点/无 UI 上下文：无事可做（⛔ 绝不因"收键盘失败"影响发送本身）
    }
  }

  private async sendDraft(): Promise<void> {
    const store: ChatStore | null = this.store;
    const text: string = this.draft.trim();
    if (store === null || this.anyUploading()) {
      return;
    }
    // ⛔ **未连接禁止发送**（用户 2026-10-16 明确指示）：SSE 未 `open` 时发出去也收不到
    //   `turn_started`（不进 busy、回复永不来，用户看到「显示已发、实际没发」）⇒ 明确拦下并
    //   提示，顺手踢一次探活（覆盖"看着连着、其实早死"的半开连接）。
    if (this.connState !== 'open') {
      this.toast(this.connState === SSE_STATE_FAILED
        ? '连接已断开，请稍后重试'
        : '未连接，正在重连…请稍候再发');
      store.sse.probeNow(Date.now());
      return;
    }
    // rewind 编辑态：发送 = 回退并重发（不走普通发送路径 —— rewind → reset → reload → send
    // 的铁律顺序封装在 store.rewindTo 内）。
    if (this.rewindEditRowId.length > 0) {
      console.info(`[SENDDRAFT] REWIND path: rewindEditRowId=${this.rewindEditRowId}`);
      if (text.length === 0) {
        this.toast(i18nT('内容不能为空'));
        return;
      }
      await this.submitRewind(text);
      return;
    }
    console.info(`[SENDDRAFT] NORMAL send path: textLen=${text.length}`);
    const keys: string[] = doneKeys(this.attachments);
    const names: string[] = doneNames(this.attachments);
    const sizes: number[] = doneSizes(this.attachments);
    if (text.length === 0 && keys.length === 0) {
      return;
    }
    // 正文里带上引用（看得见发了什么）。服务端 `appendUploadRef` 自带去重：
    // 正文已有同一引用时不会再追加 —— 这正是 Web 上「图片变两张」的根治点。
    let content: string = text;
    const refs: string[] = doneRefs(this.attachments);
    for (let i = 0; i < refs.length && i < keys.length; i++) {
      if (!hasRef(content, keys[i])) {
        content = appendRef(content, refs[i]);
      }
    }
    const keep: AttachItem[] = this.attachments;
    this.draft = '';
    this.attachments = [];
    const busyBefore: boolean = this.busy;
    const interrupt: boolean = isInterruptSend(this.busy, this.sendMode);
    // 触觉：本入口同管"发送"与"打断"两种动作 ⇒ 事件名由 `interrupt` 判别，
    // 两者档位相同（中档），但登记名分开 ⇒ 判据可钉住"这里是发送/打断"。
    this.buzz(interrupt ? HAPTIC_EVENT_STOP : HAPTIC_EVENT_SEND);
    // ★ 发送后：**收起键盘 + 视角回到最新**（用户 2026-10-12 真机亲报「发完不收键盘、
    //   视角不自动滚到最下方」）。语义 = 用户**主动发消息** ⇒ 意图必然是"看最新的"
    //   （与切会话同一语义：意图重置为跟随，见 `switchSession`）。⛔ 不新增定时器 ——
    //   后续 `syncFrom` 的 `shouldAutoScroll`（意图已为 true）会继续跟随后续新增行到底。
    this.followBottom = true;
    // ⛔ 顺带清掉「就地操作」抑制窗：它存在只为保护"展开/收起工具后别被程序拽走视口"，
    //    而**主动发送**是更新的意图（用户 2026-10-13 亲报「有时候发消息了不会自动 follow bottom」）
    //    —— 抑制窗还没过期时发送就会命中"不跟随"。发送 ⇒ 意图重置 ⇒ 抑制作废。
    this.followSuppressUntilMs = 0;
    // 开启发送后 42vh 留白跑道：让新发消息自然抬升至视口中上部，下方留出舒展空区承接回复
    if (this.currentChat.length > 0) {
      this.runwayChatId = this.currentChat;
      this.runwayPausedInBg = false;
      this.resetRunwayConsumed();
    }
    this.dismissKeyboard();
    try {
      this.listScroller.scrollEdge(Edge.Bottom);
    } catch (_e) {
      // 首帧尚未布局：忽略（下一步 store 变更后的 syncFrom 仍会跟随到底）
    }
    // ⛔ 2026-10-21（state-gate-12-7 P3）：发送是跨 await 的操作，失败回填必须带身份 ——
    //   旧实现无条件把 `text`/`keep` 写回输入框 ⇒ A 的正文与附件在切到 B 之后落进 **B 的输入框**
    //   （用户接着按发送就把 A 的文件发到 B：跨会话串内容，已超出"显示错"）。
    const sendGen: number = store.gen;
    const sendChat: string = store.currentChatId;
    try {
      let interrupted: boolean = false;
      console.info('xbot send: 进入发送路径（await 前）');
      if (keys.length > 0) {
        interrupted = await store.send(content, keys, names, sizes, interrupt);
      } else {
        interrupted = await store.send(content, undefined, undefined, undefined, interrupt);
      }
      console.info('xbot send: await 已 resolve');
      this.failedSend = '';
      this.failedSendReason = '';
      const note: string = sendToast(interrupted, busyBefore);
      if (note.length > 0) {
        this.toast(note);
      }
      // 备1 短时任务（旁路，幂等）：发送成功 ⇒ 申请一段"不被冻结"的窗口，
      // 兜住"用户发完立刻切后台"。绝不参与发送/会话语义（失败只记日志）。
      this.keepAliveTurn = true;
      beginTurnKeepAlive();
    } catch (e) {
      console.info(i18nT('xbot send: 发送失败/异常（') + errText(e as Object) + '）');
      // 身份不符（期间已切会话/同一 store 重开）⇒ 只提示，**不回填**（绝不把 A 的内容写进 B）。
      if (this.store !== store || store.gen !== sendGen || store.currentChatId !== sendChat) {
        this.toast(`发送失败: ${errText(e as Object)}`);
        return;
      }
      // 失败：草稿与附件都还给用户（store 已回滚那条乐观行，界面不会留幽灵消息）
      this.draft = text;
      this.attachments = keep;
      this.failedSend = text;
      this.failedSendReason = errText(e as Object);
      this.toast(`发送失败: ${errText(e as Object)}`);
    }
  }

  // ── 技能管理（目标④「真的支持 web 的所有插件和功能」）─────────────────────────
  //
  // web 把技能管理做成内置前端插件 `xbot.skill-manager`（面板 `SkillManagerPanel.tsx`），
  // 原生此前**零覆盖** ⇒ 补齐。数据/所有权全留页面（组件只收 @Prop + 回调）。
  /** 开技能面板（并拉一次列表）。 */
  private openSkills(): void {
    this.dismissKeyboard();
    this.showSkills = true;
    this.closeSkillView();
    this.loadSkills();
  }

  /** 拉技能列表。失败 ⇒ 面板红字 + 重试（⛔ 不吞异常、不假装成空列表 —— 与插件目录的吞法故意相反）。 */
  private async loadSkills(): Promise<void> {
    const st: ChatStore | null = this.store;
    if (st === null) {
      return;
    }
    this.skillsLoading = true;
    this.skillsError = '';
    try {
      // `project_dir` = 会话工作区根（与 web 传 `cwd` 同源）⇒ 项目技能也能列出来。
      const list: SkillItem[] = await st.listSkills(st.cwd);
      this.skills = list;
    } catch (e) {
      this.skillsError = errText(e as Object);
      this.skills = [];
    } finally {
      this.skillsLoading = false;
    }
  }

  /**
   * 开/关一条技能（**乐观更新**：先翻本地态，失败回滚 + 报错，最后静默重拉对齐服务端
   * —— 逐条对齐 web `SkillManagerPanel.tsx:77-107` 的语义；防抖在原生**不需要**
   * （`Toggle` 的 onChange 是离散事件，不是拖动流））。
   */
  private async toggleSkill(name: string, enabled: boolean): Promise<void> {
    const st: ChatStore | null = this.store;
    if (st === null) {
      return;
    }
    const before: SkillItem[] = this.skills;
    const next: SkillItem[] = [];
    for (let i = 0; i < before.length; i++) {
      const it: SkillItem = before[i];
      next.push(it.name === name
        ? {
          name: it.name, description: it.description, path: it.path, source: it.source,
          enabled: enabled, canUninstall: it.canUninstall,
        }
        : it);
    }
    this.skills = next;
    try {
      await st.setSkillEnabled(name, enabled);
    } catch (e) {
      this.skills = before;
      this.skillsError = errText(e as Object);
      return;
    }
    // 静默重拉：以服务端为准（与 web 的 `load(true)` 一致）
    try {
      this.skills = await st.listSkills(st.cwd);
    } catch (e) {
      // 重拉失败**不回滚**已成功的写入（写入已生效；列表保持乐观态即可）
    }
  }

  /** 打开一条技能的 `SKILL.md`（`skill_get_content`；`path` 是**目录**，服务端自己拼文件）。 */
  private async openSkillView(item: SkillItem): Promise<void> {
    const st: ChatStore | null = this.store;
    if (st === null) {
      return;
    }
    this.skillViewName = item.name;
    this.skillViewText = '';
    this.skillViewLoading = true;
    try {
      this.skillViewText = await st.getSkillContent(item.path);
    } catch (e) {
      this.skillViewText = `读取失败：${errText(e as Object)}`;
    } finally {
      this.skillViewLoading = false;
    }
  }

  private closeSkillView(): void {
    this.skillViewName = '';
    this.skillViewText = '';
    this.skillViewLoading = false;
  }

  /** 取图片字节（带会话鉴权）—— AuthImage 与查看器共用同一实现。 */
  // ── 文件管理（目标④「文件管理也没有」）───────────────────────────────────────
  /**
   * 「Web 版」文件面板（§21.122bg）：原生入口接管默认后，web 版仍须**显式可达**
   * （要求④：能力可换实现，⛔ 不能凭空消失）。拿不到基地址 ⇒ 明说不可用，
   * ⛔ 不静默什么都不做（用户会以为按钮坏了）。
   */
  /**
   * **唯一的面板出口**（§21.122bu，用户定向「一个页面必须只有一个形态，别入口不同展示的不同」）。
   *
   * 形态判定**只**来自 `core/surfaces.surfaceOf`（唯一真源）；本函数是唯一的动作落点 ⇒
   * 任何入口（抽屉键 / 顶栏 / 面板内跳转 / web 宿主导航）调它都拿到**同一形态**。
   * ⛔ 页面里不得再出现"这里走原生、那里走 web"的分叉判断。
   */
  private openSurface(id: string): void {
    if (isNativeSurface(id)) {
      // 原生态：收掉可能开着的 web 面板（否则两层面板叠着、退回时看到旧 web 页）。
      this.panelUrl = '';
      if (id === SURF_FILES) {
        this.showFiles = false;
        this.openFiles();
        return;
      }
      if (id === SURF_TASKS) {
        // ⛔ **必须重置页签**（2026-10-16 装机实测）：与 `SURF_TERMINAL` 同理，此前只 `openPanels()`
        //    而 `panelTab` 是页面 @State ⇒ **保留上一次的页签**。用户上一轮用过「终端」再点底栏
        //    「任务」，面板直接落在**终端**页（实测复现：点任务后文本仍是「暂无终端 / 新建终端即可…」）
        //    ⇒ 「任务」入口名实不符。任务面 = 定时(cron) + 后台(tasks)，权威落地页 = `cron`。
        this.switchPanelTab('cron');
        this.openPanels();
        return;
      }
      if (id === SURF_TERMINAL) {
        this.switchPanelTab('term');
        this.openPanels();
        return;
      }
      return; // 未知原生态：不动（⛔ 不猜）
    }
    // web 态（插件目录/宿主页/GenUI/完整 Web UI + 未知 id 的 fail-safe 兜底）。
    if (id === SURF_PLUGINS) {
      this.openPluginManager();
      return;
    }
    if (!this.openWebPanel(id)) {
      this.toast(i18nT('Web 面板不可用：未连接服务端'));
    }
  }

  /** 开文件面板。初始目录 = 当前会话 cwd（`/api/session/status` 的权威值），缺则根目录。 */
  private openFiles(): void {
    this.dismissKeyboard();
    this.showFiles = true;
    this.closeFsPreview();
    const start: string = this.store !== null && this.store.cwd.length > 0 ? this.store.cwd : '/';
    this.loadFsDir(start);
  }

  /** 列目录。失败 ⇒ 面板红字 + 重试（⛔ 不吞异常、不假装成空目录）。 */
  private async loadFsDir(dir: string): Promise<void> {
    const store: ChatStore | null = this.store;
    this.fmDir = dir;
    // 切目录 / 刷新 / 切隐藏开关都走这里 ⇒ 一律**退出搜索态**（搜索结果属于上一个目录，留着是陈旧数据）。
    this.exitFsSearch();
    this.fsError = '';
    if (store === null) {
      this.fsError = '未连接服务端';
      this.fmEntries = [];
      return;
    }
    this.fsLoading = true;
    try {
      const es: FsEntry[] = await store.listFs(dir, this.fsShowHidden);
      const mapped: FsFileEntry[] = [];
      for (let i = 0; i < es.length; i++) {
        mapped.push({ name: es[i].name, isDir: es[i].isDir, size: es[i].size });
      }
      // 排序**唯一判据** = `core/files.ets:sortFsEntries`（与判据同一份纯函数）。
      this.fmEntries = sortFsEntries(mapped);
    } catch (err) {
      this.fsError = '目录读取失败，请重试';
      this.fmEntries = [];
    }
    this.fsLoading = false;
  }

  /**
   * 递归搜索（`/api/fs/search`）—— web 侧**有端点、无 UI**（`useFileSystem.searchFiles` 全仓 0 消费方，
   * 权威取证见 `core/files.ets` 的 `FsSearchBody` 注释）⇒ 本仓接上是**超越 web**，不是 parity 缺口。
   *
   * ⛔ 手动触发（过滤框**回车**）：性能预算 `setTimeout` 仅剩 1 处余量，且服务端是同步递归 walk。
   * ⛔ 空查询 ⇒ 直接退出搜索态（不拿空串去打服务端，那会 400）。
   * 失败 ⇒ 面板走**通知态**（红字 + 重试），⛔ 不假装成"没有匹配"（那是两条完全不同的用户结论）。
   */
  private async runFsSearch(query: string): Promise<void> {
    const q: string = query !== undefined && query !== null ? query.trim() : '';
    if (q.length === 0) {
      this.exitFsSearch();
      return;
    }
    const store: ChatStore | null = this.store;
    this.fsSearchActive = true;
    this.fsSearchQuery = q;
    this.fsSearchError = '';
    if (store === null) {
      this.fsSearchError = '未连接服务端';
      this.fsSearchItems = [];
      return;
    }
    this.fsSearchLoading = true;
    try {
      const items: FsSearchEntry[] = await store.searchFs(q, this.fmDir, this.fsShowHidden);
      // 排序**唯一判据** = `core/files.ets:sortFsSearch`（目录在前，再按名称；与目录列表同口径）。
      this.fsSearchItems = sortFsSearch(items);
    } catch (err) {
      this.fsSearchError = '搜索失败，请重试';
      this.fsSearchItems = [];
    }
    this.fsSearchLoading = false;
  }

  /** 退出搜索态（清空查询 / 切目录 / 刷新 / 关面板都落到这里）。 */
  private exitFsSearch(): void {
    this.fsSearchActive = false;
    this.fsSearchQuery = '';
    this.fsSearchItems = [];
    this.fsSearchLoading = false;
    this.fsSearchError = '';
  }
  private async openFsFile(filePath: string, kind: string): Promise<void> {
    const store: ChatStore | null = this.store;
    this.fsPreviewPath = filePath;
    this.fsPreviewText = '';
    this.fsPreviewNotice = '';
    this.fsPreviewLanguage = '';
    this.fsPreviewIsImage = kind === FK_IMAGE;
    this.fsPreviewImageUrl = kind === FK_IMAGE
      ? `/api/fs/raw?path=${encodeURIComponent(filePath)}` : '';
    if (kind === FK_IMAGE) {
      return;    // 图片：字节走 AuthImage（`/api/fs/raw` 是字节流，读文本无意义）
    }
    if (store === null) {
      this.fsPreviewNotice = '未连接服务端';
      return;
    }
    this.fsPreviewLoading = true;
    try {
      const r: FsReadResult = await store.readFs(filePath);
      if (r.isBinary) {
        // ⛔ 二进制：**通知态**（不是文件内容）—— 旧实现写进 `previewText` ⇒ 代码视图里像源代码
        this.fsPreviewNotice = '二进制文件，无法以文本预览';
      } else {
        this.fsPreviewText = r.content;
        this.fsPreviewLanguage = r.language !== undefined && r.language !== null ? r.language : '';
      }
    } catch (err) {
      this.fsPreviewNotice = '文件读取失败，请重试';
    }
    this.fsPreviewLoading = false;
  }

  private closeFsPreview(): void {
    this.fsPreviewPath = '';
    this.fsPreviewText = '';
    this.fsPreviewNotice = '';
    this.fsPreviewLanguage = '';
    this.fsPreviewIsImage = false;
    this.fsPreviewImageUrl = '';
  }

  private async loadImageBytes(src: string): Promise<ArrayBuffer> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return new ArrayBuffer(0);
    }
    const buf: ArrayBuffer | null = await store.http.getBinary(src);
    return buf !== null ? buf : new ArrayBuffer(0);
  }

  /** 文件行菜单「复制路径」——走全站唯一剪贴板出口 `copyText`（⛔ 不另开 pasteboard 调用）。 */
  private copyFsPath(filePath: string): void {
    void this.copyText(filePath, i18nT('路径'));
  }

  /**
   * 文件行菜单「加入聊天」——把 `@path` 提及时**追加**进输入框（web `insertIntoChat` 的
   * "appended to current content" 语义，`src/lib/chatInputBridge.ts`）。
   *
   * 追加而非覆盖：用户可能已在打字，覆盖会**吃掉**他写的内容。
   * 收面板：文件面板是**全屏侧栏**，不收起来则输入框被盖住 ⇒ 用户看不到刚插进去的提及。
   */
  private addFsToChat(filePath: string): void {
    const mention: string = fsMention(filePath);
    if (mention.length === 0) {
      return;
    }
    const base: string = this.draft;
    this.draft = base.length === 0 ? mention : `${base} ${mention}`;
    this.showFiles = false;
    this.toast(i18nT('已加入聊天输入框'));
  }

  /**
   * 会话在服务端已不存在（404）：刷新列表并切到第一个可用会话。
   * 这类错误**重试没有意义**（会话真的没了），必须换一个会话。
   */
  private async recoverMissingSession(): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    this.loadErr = '';
    this.toast(i18nT('该会话已不存在，正在刷新会话列表…'));
    try {
      await store.loadSessions();
      const first: SessionItem | undefined = this.sessions.length > 0 ? this.sessions[0] : undefined;
      if (first !== undefined && first.chat_id !== undefined && first.chat_id.length > 0) {
        await this.switchSession(first.chat_id, first.channel !== undefined ? first.channel : '');
      } else {
        this.currentChat = '';
        this.rows = [];
        this.syncRowDs();
      }
    } catch (e) {
      this.loadErr = errText(e as Object);
    }
  }

  /** 重试加载当前会话（网络恢复后一键回到正常）。 */
  private async retryLoad(): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    this.loadErr = '';
    try {
      if (this.currentChat.length === 0) {
        await store.loadSessions();
        const first: SessionItem | undefined = this.sessions.length > 0 ? this.sessions[0] : undefined;
        if (first !== undefined && first.chat_id !== undefined) {
          await store.openSession(first.chat_id, first.channel !== undefined ? first.channel : '');
        }
      } else {
        await store.openSession(this.currentChat, store.channel);
      }
    } catch (e) {
      this.loadErr = errText(e as Object);
      this.toast(`仍然失败: ${this.loadErr}`);
    }
  }

  /**
   * 上拉加载更早历史 —— **失败/游标失效都不静默**（P0 2026-10-15 用户亲报「加载不出更早」）。
   *
   * 旧实现只有一句 `await store.loadMore()`：`store` 侧三道闸门静默 `return`、请求失败无 catch
   * ⇒ 头部提示（按 `hasMore` 渲染「更早的历史消息」）**永远在承诺**而列表不动、
   * 零反馈。这里把真结果处理成两种出口：
   *   · 游标失效（`LOADMORE_ERR_NOCURSOR`）⇒ **自愈**：重拉首页（`openSession` 走完整取数）
   *     重建 `oldest_id`（用户口径"清除状态重新拉 api"），而不是永远卡在静默 return 上；
   *   · 真实失败 ⇒ toast 可读原因（同一入口可再试：头部项仍是那个点击出口）。
   */
  private loadMoreCooldownUntilMs: number = 0;

  /**
   * 取消全部在飞的跳转/锚点保位补偿定时器（新跳转或用户手指触碰时立即调用，绝不与用户抢滚动）。
   */
  private clearPendingJumpTimers(): void {
    this.activeJumpSeq++;
    for (let i = 0; i < this.pendingJumpTimers.length; i++) {
      clearTimeout(this.pendingJumpTimers[i]);
    }
    this.pendingJumpTimers = [];
  }

  /** 是否允许由滚动事件自动触发分页（阻断 `onDataReloaded`/跳转首帧导致的无意图二次加载）。 */
  private canAutoPaginate(): boolean {
    const now: number = Date.now();
    if (now < this.suppressAutoPageUntilMs || this.jumpingOutline || this.jumpFetchInFlight) {
      return false;
    }
    return this.userScrolling || (now - this.lastUserScrollAtMs < 2500);
  }

  /**
   * 拍摄当前视口首个可见**内容行**的精确锚点（对齐 web `MessageList.tsx:beginPrependAnchor`）：
   *   - 绝不锚头项哨兵（index 0），也不锚屏外的 `rows[0]`；
   *   - 同时记录行 ID 与 `getItemRect(listIdx).y`（vp 级精确视口顶偏移），供加载后闭环归位。
   */
  private captureViewportAnchor(): [string, number, boolean] | null {
    const len: number = this.rows.length;
    if (len === 0) {
      return null;
    }
    const head: number = this.hasHeadItem() ? 1 : 0;
    const liveRows: number = this.hasLiveRow ? 1 : 0;
    const restLen: number = Math.max(0, len - liveRows);
    const windowStart: number = Math.max(0, restLen - this.rowLimit);
    const dsCount: number = this.rowDs.count();
    const maxContentListIdx: number = head + dsCount + liveRows - 1;
    if (maxContentListIdx < head) {
      return null;
    }
    let anchorListIdx: number = Math.min(maxContentListIdx, Math.max(head, this.listStart));
    let beforeY: number = 0;
    let hasRect: boolean = false;
    try {
      let rect: RectResult = this.listScroller.getItemRect(anchorListIdx);
      // 若顶部第一项仅露出 ≤1vp 边角（已几乎滚出视口上方），取下一项作为真正可见锚点（对齐 web）
      if (rect.height > 0 && rect.y + rect.height <= 1 && anchorListIdx < maxContentListIdx) {
        const nextRect: RectResult = this.listScroller.getItemRect(anchorListIdx + 1);
        if (nextRect.height > 0) {
          anchorListIdx = anchorListIdx + 1;
          rect = nextRect;
        }
      }
      if (rect.height > 0) {
        beforeY = rect.y;
        hasRect = true;
      }
    } catch (_e) {
      hasRect = false;
    }
    const isLiveAnchor: boolean = liveRows === 1 && anchorListIdx === head + dsCount;
    const rowIdx: number = isLiveAnchor
      ? len - 1
      : windowStart + (anchorListIdx - head);
    if (rowIdx < 0 || rowIdx >= len) {
      return null;
    }
    return [this.rows[rowIdx].id, beforeY, hasRect];
  }

  /**
   * 将列表项 `targetListIdx` 精准钉回加载前的视口纵坐标 `desiredY`（vp）：
   *   1. 首次使用 `scrollToIndex(..., ScrollAlign.START, { extraOffset })` 一次到位；
   *   2. 跨 vsync（0/24/64/140ms）用 `getItemRect(targetListIdx).y - desiredY` 做闭环 `scrollBy` 校准
   *      （对齐 web `settlePrependAnchor`：自动吸收新前插行实测高度变化，误差收敛到 <1vp）。
   */
  private restoreViewportAnchor(snap: [string, number, boolean] | null): void {
    if (snap === null) {
      return;
    }
    const anchorRowId: string = snap[0];
    const desiredY: number = snap[1];
    const hasRect: boolean = snap[2];
    const newRowIdx: number = this.rows.findIndex((r: ChatRow) => r.id === anchorRowId);
    if (newRowIdx < 0) {
      return;
    }
    const len: number = this.rows.length;
    const liveRows: number = this.hasLiveRow ? 1 : 0;
    const restLen: number = Math.max(0, len - liveRows);
    const head: number = this.hasHeadItem() ? 1 : 0;
    const windowStart: number = Math.max(0, restLen - this.rowLimit);
    const isLive: boolean = liveRows === 1 && newRowIdx === len - 1;
    const targetListIdx: number = isLive
      ? head + this.rowDs.count()
      : head + Math.max(0, newRowIdx - windowStart);

    this.clearPendingJumpTimers();
    const mySeq: number = this.activeJumpSeq;
    const pinOnce = (): void => {
      try {
        if (hasRect && Math.abs(desiredY) > 0.5) {
          this.listScroller.scrollToIndex(targetListIdx, false, ScrollAlign.START, {
            extraOffset: LengthMetrics.vp(-desiredY),
          });
        } else {
          this.listScroller.scrollToIndex(targetListIdx, false, ScrollAlign.START);
        }
      } catch (_e) {
        // 首帧尚未布局：交给闭环重试
      }
    };
    pinOnce();
    const retries: number[] = [0, 24, 64, 140];
    for (let i = 0; i < retries.length; i++) {
      const wait: number = retries[i];
      const tid: number = setTimeout(() => {
        // 仅在用户手指真正按下屏幕或新跳转覆盖时中止；允许惯性滑行尾段完成闭环保位
        if (mySeq !== this.activeJumpSeq || this.userTouchActive) {
          return;
        }
        try {
          const cur: RectResult = this.listScroller.getItemRect(targetListIdx);
          if (cur.height <= 0) {
            pinOnce();
            return;
          }
          if (hasRect) {
            const err: number = cur.y - desiredY;
            if (Math.abs(err) > 1.0) {
              this.listScroller.scrollBy(0, err);
            }
          }
        } catch (_e2) {
          pinOnce();
        }
      }, wait);
      this.pendingJumpTimers.push(tid);
    }
  }

  private async loadMore(): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    const now: number = Date.now();
    if (this.loadingMoreRows || now < this.loadMoreCooldownUntilMs) {
      return;
    }
    this.loadMoreCooldownUntilMs = now + 450;
    const gen: number = store.gen;
    const atChat: string = store.currentChatId;
    const prevRowsLen: number = this.rows.length;
    this.loadingMoreRows = true;
    this.loadingMore = true;
    // 请求期间锁住中间 syncFrom，避免在 await 结束前提前重排 rowDs 导致保位锚点失效
    this.jumpFetchInFlight = true;
    this.suppressAutoPageUntilMs = Math.max(this.suppressAutoPageUntilMs, now + 900);
    try {
      await store.loadMore();
      if (this.store !== store || store.gen !== gen || store.currentChatId !== atChat) {
        return; // 身份已变：这一批属于上一个会话，丢弃（store 侧已按自身代数落地）
      }
      // 在真正改写 rowDs 的前 0ms 拍摄视口锚点（包含用户在 await 期间继续滑动后的真实视口位置）
      const snap: [string, number, boolean] | null = this.captureViewportAnchor();
      this.jumpFetchInFlight = false;
      this.jumpingOutline = true;
      const added: number = Math.max(0, store.rows.length - prevRowsLen);
      if (added > 0 || hiddenRowCount(store.rows.length, this.rowLimit) > 0) {
        this.rowLimit += Math.max(MAX_ROWS_VISIBLE, added);
      }
      this.syncFrom(store);
      this.jumpingOutline = false;
      this.suppressAutoPageUntilMs = Date.now() + 650;
      this.restoreViewportAnchor(snap);
      const err: string = store.loadMoreErr;
      if (err.length === 0) {
        return;
      }
      store.loadMoreErr = '';
      if (err === LOADMORE_ERR_NOCURSOR) {
        this.toast(i18nT('分页游标失效，正在重新载入会话历史…'));
        await store.openSession(this.currentChat, store.channel);
        return;
      }
      this.toast(`加载更早失败：${err}`);
    } catch (e) {
      this.toast(`加载更早失败：${errText(e as Object)}`);
    } finally {
      this.jumpFetchInFlight = false;
      this.jumpingOutline = false;
      this.loadingMoreRows = false;
      if (this.store === store) {
        this.loadingMore = store.loadingMore;
      }
      this.loadMoreCooldownUntilMs = Date.now() + 450;
    }
  }

  /**
   * 放开一批行窗口 + **零位移保位**（新放开的行落在屏幕上方之外，视口内像素与放开前完全一致）。
   */
  private widenRowWindow(): void {
    const snap: [string, number, boolean] | null = this.captureViewportAnchor();
    const before: number = this.rowDs.count();
    const prevTop: number = this.listStart > 0 ? this.listStart : 1;
    this.suppressAutoPageUntilMs = Date.now() + 650;
    this.rowLimit += MAX_ROWS_VISIBLE;
    this.syncRowDs();
    const prepended: number = this.rowDs.count() - before;
    if (prepended > 0) {
      if (snap !== null) {
        this.restoreViewportAnchor(snap);
      } else {
        const target: number = anchoredIndexAfterPrepend(prevTop, prepended);
        this.scrollListToAnchor(target, [0, 32, 96]);
      }
    }
  }

  // ── 用户消息导航（components/MessageNav + core/msgindex）──────────────────────

  /** 导航锚点（用户消息 + 同 turn 首个 assistant 预览）—— 与组件读**同一**纯函数。 */
  private navAnchors(): NavAnchor[] {
    // ⛔ 记忆化（按 `this.structFp` **结构签名**，不是按 `rows` 数组恒等）：页面每次 build 都会取它，
    //    而 build 由流式内容增长/滚动/其它状态变化频繁触发 —— `buildAnchors` 是 O(总行数) 且
    //    **复制每条消息的完整正文** ⇒ 不记忆化（或按含 `rev` 的指纹记忆化）就是"每帧工作量随
    //    历史长度增长"（用户亲报的"固定历史掉帧" + "stream 时滚历史整个窗口抖动"）。
    return this.navMemo.ofSig(this.rows, this.structFp);
  }

  /**
   * 列表里**是否存在**「加载更早消息」头项 —— **唯一**判据（渲染它的 `if`、项数 `listItemCount`、
   * 列表项下标 ⇄ 行下标换算全部读这里，杜绝三处各写一份而漂移）。
   *
   * 三个条件缺一不可：还有更早历史要拉（`hasMore`）/ 正在拉（`loadingMore`）/ 行窗口被截断
   * （`hiddenRowCount > 0`，此时头项显示「更早的历史消息」/「已到最早」）。
   */
  private hasHeadItem(): boolean {
    return this.hasMore || this.loadingMore || hiddenRowCount(this.rows.length, this.rowLimit) > 0;
  }

  /**
   * 当前可视锚点序号（1-based；0 = 无）。
   *
   * 把 `onScrollIndex` 给的**列表项**下标换算回**行**下标，再交给 `core/msgindex.nearestSeq`
   * （与 web `MessageUserNav` 的 `visibleStart + ACTIVE_ANCHOR_ROWS` 判定同源）：
   *   rowStart = 列表项下标 − 「加载更早」头项 − 行窗口起点
   * （行窗口 `rowLimit` 会把更早的行挡在数据源之外）。越界一律夹到 0。
   */
  private navActiveSeq(): number {
    const len: number = this.rows.length;
    const liveRows: number = this.hasLiveRow ? 1 : 0;
    const restLen: number = len - liveRows > 0 ? len - liveRows : 0;
    const head: number = this.hasHeadItem() ? 1 : 0;
    const windowStart: number = restLen - this.rowLimit > 0 ? restLen - this.rowLimit : 0;
    let rowStart: number = this.listStart - head + windowStart;
    if (rowStart < 0) {
      rowStart = 0;
    }
    return nearestSeq(userAnchorRows(this.rows), rowStart);
  }

  /** 立即把当前视口对应的 `navActiveSeq` 写入 AppStorage（打开跳转面板/完成跳转后立即生效）。 */
  private syncNavActiveSeqNow(explicitRowIdx: number = -1): void {
    const anchorsIdx: number[] = userAnchorRows(this.rows);
    let seq: number = explicitRowIdx >= 0
      ? nearestSeq(anchorsIdx, explicitRowIdx)
      : this.navActiveSeq();
    if (seq === 0 && anchorsIdx.length > 0) {
      seq = 1;
    }
    this.navSeq = seq;
    AppStorage.setOrCreate<number>(NAV_ACTIVE_SEQ_KEY, seq);
  }

  /**
   * 跳转到某行（`MessageNav` 的 `onNavigate`）—— **纯滚动**，绝不触发任何"加载更多"。
   *
   * 目标行若落在渲染窗口（`rowLimit`）之外 ⇒ 先把窗口**本地**放开到包含它（这些行**已在内存**，
   * `rowLimit` 只是渲染上限，放开它不产生任何网络请求）；再解除"贴底跟随"并把列表滚到该项
   * （跨 vsync 幂等重试，确保 `onDataReloaded` 布局完成后必中目标）。
   */
  private navToRow(rowIndex: number): void {
    const len: number = this.rows.length;
    if (rowIndex < 0 || rowIndex >= len) {
      return;
    }
    this.clearPendingJumpTimers();
    this.suppressAutoPageUntilMs = Date.now() + 900;
    this.followBottom = false;
    this.runwayChatId = '';
    this.runwayPausedInBg = false;
    this.resetRunwayConsumed();
    const needWindow: number = len - rowIndex + MAX_ROWS_VISIBLE;
    let widened: boolean = false;
    if (needWindow > this.rowLimit) {
      this.rowLimit = needWindow;
      this.syncRowDs();
      widened = true;
    }
    const liveRows: number = this.hasLiveRow ? 1 : 0;
    const restLen: number = len - liveRows > 0 ? len - liveRows : 0;
    const head: number = this.hasHeadItem() ? 1 : 0;
    const windowStart: number = restLen - this.rowLimit > 0 ? restLen - this.rowLimit : 0;
    const isLiveTarget: boolean = liveRows === 1 && rowIndex === len - 1;
    const listIndex: number = isLiveTarget
      ? head + this.rowDs.count()
      : head + Math.max(0, rowIndex - windowStart);
    this.listStart = listIndex;
    this.syncNavActiveSeqNow(rowIndex);
    this.scrollListToAnchor(listIndex, widened ? [0, 32, 96, 180] : [32, 96]);
  }

  /** 将列表稳定滚动到指定 `listIndex` 顶部（跨 vsync 幂等重试；用户触摸/新跳转即中止）。 */
  private scrollListToAnchor(listIndex: number, retries: number[]): void {
    this.clearPendingJumpTimers();
    const mySeq: number = this.activeJumpSeq;
    try {
      this.listScroller.scrollToIndex(listIndex, false, ScrollAlign.START);
    } catch (_e) {
      // 首帧尚未布局：交给重试帧
    }
    for (let i = 0; i < retries.length; i++) {
      const wait: number = retries[i];
      const tid: number = setTimeout(() => {
        if (mySeq !== this.activeJumpSeq || this.userTouchActive || this.userScrolling) {
          return;
        }
        try {
          this.listScroller.scrollToIndex(listIndex, false, ScrollAlign.START);
        } catch (_e2) {
          // 忽略未挂载
        }
      }, wait);
      this.pendingJumpTimers.push(tid);
    }
  }

  /**
   * 大纲随机跳转（对齐 web `MessageList` pendingJumpTarget + `useChatMessages.jumpToHistory`）：
   *   1. 若目标已在当前内存窗口内，直接 `navToRow`（零网络延迟）；
   *   2. 否则通过后端碎片化窗口接口 `POST /api/history`（`around_id` / `around_turn_id`）拉取
   *      目标附近 60 条消息，期间阻止中间帧 `syncFrom` 与自动分页误触二次加载，
   *      一次性放开窗口并精确定位到目标 user 行顶部。
   */
  private async jumpToOutlineTarget(dbId: number, turnId: number): Promise<void> {
    const st: ChatStore | null = this.store;
    if (st === null) {
      return;
    }
    // 1. 精确命中当前已加载行 ⇒ 直接本地跳转
    let localHit: number = -1;
    if (turnId > 0) {
      for (let i = 0; i < this.rows.length; i++) {
        if (this.rows[i].role === 'user' && this.rows[i].turnID === turnId) {
          localHit = i;
          break;
        }
      }
    }
    if (localHit < 0 && dbId > 0) {
      const mKey: string = `m-${dbId}`;
      const rawKey: string = `${dbId}`;
      for (let i = 0; i < this.rows.length; i++) {
        if (this.rows[i].id === mKey || this.rows[i].id === rawKey) {
          localHit = i;
          break;
        }
      }
    }
    if (localHit >= 0) {
      this.navToRow(localHit);
      return;
    }
    // 2. 碎片化历史窗口跳转（1 次 HTTP 请求；严格压制自动分页，绝不触发二次加载）
    const chatBefore: string = this.currentChat;
    this.clearPendingJumpTimers();
    const myJumpSeq: number = this.activeJumpSeq;
    const now: number = Date.now();
    this.suppressAutoPageUntilMs = now + 2000;
    this.loadMoreCooldownUntilMs = Math.max(this.loadMoreCooldownUntilMs, now + 1500);
    this.loadNewerCooldownUntilMs = Math.max(this.loadNewerCooldownUntilMs, now + 1500);
    this.followBottom = false;
    this.atEndUi = false;
    this.runwayChatId = '';
    this.runwayPausedInBg = false;
    this.resetRunwayConsumed();
    this.jumpingOutline = true;
    this.jumpFetchInFlight = true;
    try {
      const ok: boolean = await st.jumpToHistory(dbId, turnId);
      if (!ok || this.store !== st || this.currentChat !== chatBefore || myJumpSeq !== this.activeJumpSeq) {
        return;
      }
      // 解除 fetch 锁后一次性放开窗口并执行唯一一次 syncFrom + onDataReloaded
      this.jumpFetchInFlight = false;
      this.rowLimit = Math.max(MAX_ROWS_VISIBLE, st.rows.length + MAX_ROWS_VISIBLE);
      this.syncFrom(st);
      // 响应落地后重装自动分页静默窗，防止 onDataReloaded 首帧报 start=0 触发 loadMore
      const settledBase: number = Date.now();
      this.suppressAutoPageUntilMs = settledBase + 1100;
      this.loadMoreCooldownUntilMs = Math.max(this.loadMoreCooldownUntilMs, settledBase + 1100);
      this.loadNewerCooldownUntilMs = Math.max(this.loadNewerCooldownUntilMs, settledBase + 1100);
      const targetRowIdx: number = findRowIndexForJump(this.rows, dbId, turnId);
      const resolvedRowIdx: number = targetRowIdx >= 0 ? targetRowIdx : 0;
      const liveRows: number = this.hasLiveRow ? 1 : 0;
      const restLen: number = Math.max(0, this.rows.length - liveRows);
      const head: number = this.hasHeadItem() ? 1 : 0;
      const windowStart: number = Math.max(0, restLen - this.rowLimit);
      const isLiveTarget: boolean = liveRows === 1 && resolvedRowIdx === this.rows.length - 1;
      const listIndex: number = isLiveTarget
        ? head + this.rowDs.count()
        : head + Math.max(0, resolvedRowIdx - windowStart);
      this.listStart = listIndex;
      this.syncNavActiveSeqNow(resolvedRowIdx);
      this.scrollListToAnchor(listIndex, [0, 32, 96, 200, 360]);
    } catch (e) {
      this.toast(`跳转历史失败：${errText(e as Object)}`);
    } finally {
      this.jumpFetchInFlight = false;
      this.jumpingOutline = false;
    }
  }

  /**
   * 历史碎片窗口内向下滚动自动加载更新历史（`after_id` 游标，对齐 web `MessageList.tsx:1590-1627`）。
   * 450ms 冷却防连锁触发；加载前拍摄视口锚点，加载后同步扩展 `rowLimit` 并闭环归位至加载前精确像素位置。
   */
  private async triggerLoadNewer(): Promise<void> {
    if (!this.hasNewer || this.loadingNewer || this.loadingNewerRows) {
      return;
    }
    const now: number = Date.now();
    if (now < this.loadNewerCooldownUntilMs) {
      return;
    }
    const st: ChatStore | null = this.store;
    if (st === null) {
      return;
    }
    const chatBefore: string = this.currentChat;
    const prevRowsLen: number = this.rows.length;
    this.loadingNewerRows = true;
    this.loadingNewer = true;
    this.jumpFetchInFlight = true;
    this.suppressAutoPageUntilMs = Math.max(this.suppressAutoPageUntilMs, now + 900);
    try {
      const loaded: boolean = await st.loadNewer();
      if (this.store !== st || this.currentChat !== chatBefore) {
        return;
      }
      const snap: [string, number, boolean] | null = this.captureViewportAnchor();
      this.jumpFetchInFlight = false;
      const added: number = Math.max(0, st.rows.length - prevRowsLen);
      if (added > 0) {
        // 同步增加行窗口，保证 windowStart 恒定（上方行不被裁剪，新行纯粹接在底部）
        this.rowLimit += added;
      }
      this.jumpingOutline = true;
      this.syncFrom(st);
      this.jumpingOutline = false;
      this.suppressAutoPageUntilMs = Date.now() + 650;
      if (loaded && added > 0) {
        this.restoreViewportAnchor(snap);
      }
    } finally {
      this.jumpFetchInFlight = false;
      this.jumpingOutline = false;
      this.loadingNewerRows = false;
      if (this.store === st) {
        this.loadingNewer = st.loadingNewer;
      }
      this.loadNewerCooldownUntilMs = Date.now() + 450;
    }
  }

  // ── 工具详情 / 迭代展开 ───────────────────────────────────────────────────


  /** 行组件回调入口：按 (迭代号, 工具名) 找到工具后沿用 toggleTool 的语义。 */
  /**
   * **按需取工具详情**（web `ToolCardGated`/`useIterationDetailGate` 同义）：
   * `+N` 里的每枚工具可能属于**不同迭代**（合并块只保留 head 号），folded 载荷又把 detail 抹掉
   * ⇒ 打开列表时按"工具自己的号"逐迭代拉取；键用 `detailIterationOf` 保证与 web 逐字一致。
   * in-flight 去重（web `AgentPanel.tsx:472-495`）：并发点开同一迭代只发一次。
   */
  private async needToolDetails(row: ChatRow, iter: number, tools: ToolProgress[]): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    for (let i = 0; i < tools.length; i++) {
      const t: ToolProgress = tools[i];
      if (t.detail !== undefined && t.detail.length > 0) {
        continue;
      }
      const itNum: number = detailIterationOf(t.iteration, iter);
      const key: string = `${row.turnID}:${itNum}`;
      await this.detailInFlight.run(key, async (): Promise<void> => {
        await store.fetchIterationDetail(row.turnID, itNum);
      });
    }
  }

  /**
   * 补拉失败的详情（**边沿触发**：由 `syncFrom` 调用；⛔ 无定时器/无轮询）。
   *
   * 只补一次：成功即出账；仍失败 ⇒ 留在账上，等下一次状态更新再试（例如下一轮结束后服务端
   * 才真正落库）。有界：每轮最多 8 条、且有 `detailRetrying` 防重入。
   */
  private async retryMissedDetails(store: ChatStore): Promise<void> {
    if (this.detailRetrying || this.detailMissed.size === 0) {
      return;
    }
    // 回合进行中：服务端很可能还没落库（404 也拿不到）⇒ 等 idle 边沿（busy=false）再补。
    if (store.busy) {
      return;
    }
    this.detailRetrying = true;
    const keys: string[] = [];
    this.detailMissed.forEach((k: string) => {
      keys.push(k);
    });
    try {
      for (let i = 0; i < keys.length && i < 8; i++) {
        const parts: string[] = keys[i].split(':');
        if (parts.length !== 2) {
          this.detailMissed.delete(keys[i]);
          continue;
        }
        const turn: number = Number.parseInt(parts[0], 10);
        const iter: number = Number.parseInt(parts[1], 10);
        if (turn <= 0 || iter <= 0) {
          this.detailMissed.delete(keys[i]);
          continue;
        }
        const got: HistoryIteration | null = await store.fetchIterationDetail(turn, iter);
        if (got !== null) {
          this.detailMissed.delete(keys[i]);
        }
      }
    } finally {
      this.detailRetrying = false;
    }
  }

  /**
   * **只取数、不动展开态**的详情请求（折叠面板 `+N` 里的每一枚工具都用它）。
   *
   * ⛔ 用户 2026-10-28：「被折叠的工具，展开后无法看到详情」。根因：`+N` 打开时只对
   *   **第一枚**被折叠的工具调 `toggleTool`，其余从不发 `/api/iteration_detail`；
   *   而且 `toggleTool` 同时改 `openToolKey`（展开态），拿它当"取数入口"本来就不对。
   *   ⇒ 这里只做"缺就拉"，与展开态解耦；in-flight 去重沿用 `detailInFlight`。
   */
  private async ensureToolDetails(row: ChatRow, iter: number, name: string, toolIter?: number): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null || row.turnID <= 0) {
      return;
    }
    // ⛔ 用户 2026-10-28：「折叠的 tool 点开不会自动加载」。根因：合并块里的成员工具常常
    //   `iteration === undefined` ⇒ 旧实现拿**块头号**去拉 ⇒ 拉的是已经完整的那个迭代
    //   ⇒ 面板里那几枚仍「暂无详情」（看起来"点了不加载"）。
    //   ⇒ 目标解析交给 `core/toolfetch.detailTargets`（按**工具名反查**缺详情的那一迭代）。
    const targets: number[] = detailTargets(row.iterations, name, toolIter, iter);
    for (let t = 0; t < targets.length; t++) {
      const want: number = targets[t];
      if (want <= 0) {
        continue;
      }
      const flight: string = `${row.turnID}:${want}`;
      await this.detailInFlight.run(flight, async (): Promise<void> => {
        const got: HistoryIteration | null = await store.fetchIterationDetail(row.turnID, want);
        if (got === null) {
          this.detailMissed.add(flight);
        } else {
          this.detailMissed.delete(flight);
        }
      });
    }
  }

  private async toggleToolByKey(row: ChatRow, iter: number, name: string, toolIter?: number): Promise<void> {
    // ⛔ 断点 A 修复（web `FoldedToolGroup.tsx:564`）：**工具自带号优先**。合并块（mergeToolRuns）
    //   的 `it.iteration` 只是 head 号，被吸收的工具属另一个迭代 ⇒ 旧实现 `it.iteration === iter`
    //   找不到它 ⇒ 一次请求都不发 ⇒ 用户看到"只有第一个工具有详情"。
    const want: number = detailIterationOf(toolIter, iter);
    for (let i = 0; i < row.iterations.length; i++) {
      const it: HistoryIteration = row.iterations[i];
      if (it.iteration !== want || it.tools === undefined) {
        continue;
      }
      for (let k = 0; k < it.tools.length; k++) {
        if (it.tools[k].name === name) {
          await this.toggleTool(row, it, it.tools[k]);
          return;
        }
      }
    }
    // 兜底：极老的载荷没有 tool.iteration（或号被归一成 0）⇒ 全表按名字找第一枚可展开的。
    for (let i = 0; i < row.iterations.length; i++) {
      const it: HistoryIteration = row.iterations[i];
      if (it.tools === undefined) {
        continue;
      }
      for (let k = 0; k < it.tools.length; k++) {
        if (it.tools[k].name === name) {
          await this.toggleTool(row, it, it.tools[k]);
          return;
        }
      }
    }
  }

  /** 工具详情的开合键（页面与行组件各自持有一份同实现）。 */
  private toolKey(turnID: number, iter: number, name: string): string {
    return `${turnID}:${iter}:${name}`;
  }

  /** 该工具是否**缺详情**（判据唯一真源 = `core/toolmerge.toolNeedsDetail`，可脱机单测）。 */
  private toolNeedsDetail(t: ToolProgress): boolean {
    return toolNeedsDetail(t);
  }

  private async toggleTool(row: ChatRow, it: HistoryIteration, t: ToolProgress): Promise<void> {
    const key: string = this.toolKey(row.turnID, it.iteration, t.name);
    // ⛔ 用户**就地**展开/折叠工具详情：此后这次内容变化是**用户自己**造成的 ⇒ 开抑制窗，
    //    窗内不许程序滚到底（否则展开后更高的卡片会把他刚点的那颗 pill 顶出视口）。
    //    进/出都置位：收起时内容变矮同样不该移动视口。判据见 `core/listfollow.shouldAutoScroll`。
    this.followSuppressUntilMs = followSuppressUntil(Date.now(), FOLLOW_SUPPRESS_MS);
    if (this.openToolKey === key) {
      this.openToolKey = '';
      return;
    }
    this.openToolKey = key;
    const store: ChatStore | null = this.store;
    // ── 按需拉详情（web `useIterationDetailGate` 同义）────────────────────────────
    // ⛔ 判据必须是「**详情确实缺**」，不是 `it.tools_folded === true`（用户 2026-10-27 P0：
    //    「和历史工具交互看不到详情（包括参数都看不到）」）。根因：模型侧 `Block` 没携带折叠
    //    标记，`model_bridge.toHistoryIteration` 把它**硬编码成 false** ⇒ 历史折叠载荷（后端
    //    已把 args/detail/summary/hints 全部省略）永远不触发拉取 ⇒ 浮层里一片空白。
    //    与 web 等价：web 的 gate 也是"详情字段不在手上就 hydrate"，不信任任何单一标记。
    if (store === null || row.turnID <= 0 || it.iteration <= 0 || !this.toolNeedsDetail(t)) {
      return;
    }
    const itNum: number = detailIterationOf(t.iteration, it.iteration);
    const flight: string = `${row.turnID}:${itNum}`;
    await this.detailInFlight.run(flight, async (): Promise<void> => {
      const got: HistoryIteration | null = await store.fetchIterationDetail(row.turnID, itNum);
      if (got === null) {
        // 未落库/网络失败 ⇒ 记账，等 idle 后补拉（见 `detailMissed` 的注释）
        this.detailMissed.add(flight);
      } else {
        this.detailMissed.delete(flight);
      }
    });
  }

  // ── AskUser ───────────────────────────────────────────────────────────────

  private toggleAskOption(qid: string, label: string, multi: boolean): void {
    const next: AskSelection[] = [];
    for (let i = 0; i < this.askSelections.length; i++) {
      const s: AskSelection = this.askSelections[i];
      if (s.qid !== qid) {
        next.push(s);
        continue;
      }
      const copy: AskSelection = new AskSelection();
      copy.qid = s.qid;
      copy.other = s.other;
      copy.free = s.free;
      if (!multi) {
        copy.labels = s.labels.indexOf(label) >= 0 ? [] : [label];
      } else if (s.labels.indexOf(label) >= 0) {
        copy.labels = s.labels.filter((x: string) => x !== label);
      } else {
        copy.labels = s.labels.concat([label]);
      }
      next.push(copy);
    }
    this.askSelections = next;
  }

  private isAskSelected(qid: string, label: string): boolean {
    for (let i = 0; i < this.askSelections.length; i++) {
      const s: AskSelection = this.askSelections[i];
      if (s.qid === qid) {
        return s.labels.indexOf(label) >= 0;
      }
    }
    return false;
  }

  /**
   * 设置「其他（自己填）」的文本（P2-3：AskUserSheet 的 `setOther` 回调）。
   *
   * ⛔ **逐字搬**自原 `@Builder AskUserSheet()` 里 `TextInput.onChange` 的内联体（搬而不改）：
   * 整体重建 `askSelections`（每个元素新建 `AskSelection`，`labels` 沿用原引用）——
   * 这是「选中态切换靠整体替换触发重渲染」的既有约定，不能改写成就地改。
   */
  private setAskOther(qid: string, v: string): void {
    const next: AskSelection[] = [];
    for (let i = 0; i < this.askSelections.length; i++) {
      const s: AskSelection = this.askSelections[i];
      const copy: AskSelection = new AskSelection();
      copy.qid = s.qid;
      copy.labels = s.labels;
      copy.other = s.qid === qid ? v : s.other;
      copy.free = s.free;
      next.push(copy);
    }
    this.askSelections = next;
  }

  /**
   * 设置某题的**自由文本**（web `AskUserPanel.tsx:301-315` 的 `freeInputs`）。
   *
   * 形态与 `setAskOther` 逐字同款（整体重建 `askSelections` ⇒ 触发重渲染；`labels`/`other` 沿用）。
   * ⛔ 不回写 `other`：两者是**并列**输入通道，合并优先级由 `mergeAskAnswers` 决定
   *    （free > other > labels，web `:71-85`）。
   */
  private setAskFree(qid: string, v: string): void {
    const next: AskSelection[] = [];
    for (let i = 0; i < this.askSelections.length; i++) {
      const s: AskSelection = this.askSelections[i];
      const copy: AskSelection = new AskSelection();
      copy.qid = s.qid;
      copy.labels = s.labels;
      copy.other = s.other;
      copy.free = s.qid === qid ? v : s.free;
      next.push(copy);
    }
    this.askSelections = next;
  }

  /** 读某题的「其他」文本（组件 `readOther` 回调；找不到 ⇒ 空串）。 */
  private askOtherOf(qid: string): string {
    for (let i = 0; i < this.askSelections.length; i++) {
      const s: AskSelection = this.askSelections[i];
      if (s.qid === qid) {
        return s.other;
      }
    }
    return '';
  }

  /** 读某题的自由文本（组件 `readFree` 回调；找不到 ⇒ 空串）。 */
  private askFreeOf(qid: string): string {
    for (let i = 0; i < this.askSelections.length; i++) {
      const s: AskSelection = this.askSelections[i];
      if (s.qid === qid) {
        return s.free;
      }
    }
    return '';
  }

  /** 当前答案（`mergeAskAnswers` 唯一真源；组件只消费，⛔ 不自己拼）。 */
  private askAnswers(): Record<string, string> {
    const inputs: AskAnswerInput[] = [];
    for (let i = 0; i < this.askSelections.length; i++) {
      const s: AskSelection = this.askSelections[i];
      inputs.push(new AskAnswerInput(s.labels, s.other, s.free));
    }
    return mergeAskAnswers(inputs);
  }

  /** 逐题「已答」标记（向导圆点 + 提交可用态；判据同源 `core/msgops`）。 */
  private askAnswered(): boolean[] {
    return askAnsweredFlags(this.askAnswers(), this.askSelections.length);
  }

  private async submitAsk(cancelled: boolean): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null || this.askBusy) {
      return;
    }
    this.askBusy = true;
    try {
      const inputs: AskAnswerInput[] = [];
      for (let i = 0; i < this.askSelections.length; i++) {
        const s: AskSelection = this.askSelections[i];
        inputs.push(new AskAnswerInput(s.labels, s.other, s.free));
      }
      const answers: Record<string, string> = mergeAskAnswers(inputs);
      await store.respondAsk(answers, cancelled);
      this.askUser = null;
      this.askSelections = [];
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      this.toast(`提交失败: ${err.message}`);
    } finally {
      this.askBusy = false;
    }
  }

  // ── 插件面板 ──────────────────────────────────────────────────────────────

  /**
   * 打开能力面板（`components/PluginsSheet` 的注入点）。
   *
   * ⭐ **三态（本波）**：先**立刻**显示面板 + 加载态，再拉目录 —— 旧实现是
   *   "关抽屉 → `await` 拉 RPC → 才显示"，慢网下用户**看不到任何反馈**（以为没反应）。
   *   失败**不吞**（旧 `store.listPlugins()` 把错误吞成空目录 ⇒ 面板分不清空/失败）。
   */
  private async openPlugins(): Promise<void> {
    // 浮层互斥：能力面板由抽屉进入 ⇒ 先收抽屉（同一时刻只允许一个半屏/全屏浮层；同 `openPanels`）
    this.closeDrawer();
    this.pluginPanelError = '';
    this.pluginPanelLoading = true;
    const store0: ChatStore | null = this.store;
    // ⛔ 面板内任一「打开」都会载入同源 web 页面（`WebSurface`）⇒ 先把会话 cookie 注入 ArkWeb
    if (store0 !== null) {
      this.syncSessionCookieToWeb(store0);
    }
    this.anim(() => {
      this.showPlugins = true;
    });
    await this.loadPluginCatalog();
  }

  /**
   * 拉插件目录 → 投给能力面板（**不吞错**：失败 ⇒ 可读化后交面板显示 + 可重试）。
   *
   * 为什么在页面直接发 RPC 而不用 `store.listPlugins()`：后者 `catch` 后返回**空目录**
   * （`core/store.ets:loadPluginCatalog`）⇒ 面板无法区分"没有插件"与"加载失败"。
   * 页面直接调的写法与同文件既有能力（`set_goal`/`set_todos` 等）一致。
   */
  private async loadPluginCatalog(): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      this.pluginPanelLoading = false;
      this.pluginPanelError = '尚未连接服务端';
      return;
    }
    this.pluginPanelLoading = true;
    try {
      const data: WebPluginListWire = await rpc<WebPluginListWire>(store.http, RPC_WEB_PLUGIN_LIST);
      const catalog: PluginCatalog = buildPluginCatalog(data, this.localeId(), store.http.baseUrl);
      this.plugins = catalog.items;
      this.pluginItems = catalog.items;
      this.pluginGroups = catalog.groups;
      this.pluginPanelError = '';
    } catch (e) {
      this.plugins = [];
      this.pluginItems = [];
      this.pluginGroups = [];
      this.pluginPanelError = readableRpcError((e as Error).message);
    } finally {
      this.pluginPanelLoading = false;
    }
  }

  /**
   * 插件桥 page→native 的业务消息（事件名 `xbot:bridge`，信封为 JSON 字符串）。
   *
   * ⛔ 只**记录**：`close`/`log`/`ready` 已在 `components/WebSurface` 内闭环（判据
   *    `core/webbridge.hostActionFor`）；未实现的 host 能力（call/notify 的 capability、
   *    `openExternal`、`resize`）**只记录、绝不回假 result**（回执是页面对
   *    `window.xbotNative.postMessage(信封串)` 的**同步返回值**，编造 = 对插件撒谎）。
   */
  private handleBridgeMessage(m: BridgeMessage): void {
    console.log(`[bridge] ${m.type} ${m.id} len=${m.payload.length}`);
  }

  /**
   * 顶栏**原生**「迭代指标」徽章文案（插件 `xbot.iteration-stats` 的 `status_bar_right` 视图）。
   *
   * ⭐ **原生渲染（不是把 web UI 塞进 WebView）** —— 数据**全部来自宿主自己**
   * （`ProgressSnapshot.streamStats` 的 `tokensPerSec`/`ttftMs`），与 web 侧该插件消费的
   * "实时指标桥"**同源**；判据逐字对齐插件产物（`tps<=0 ⇒ 不显示`），落在
   * `core/pluginviews.ets:iterStatsText`（纯逻辑，可脱机单测）。
   *
   * 启用判据 = **插件已安装且声明了该视图**（`hasIterStatsBadge(this.nativeCatalog)`）——
   * 没装就恒不渲染（不臆造一个 web 没有的东西）。
   *
   * ⛔ **本函数只做"算"，调用点必须在更新通路 `sync()` 里**（不得在 builder 内直调）——
   *    2026-10-12 真机实锤：它此前**直接在头部 builder 内被调用** ⇒ 头部只在
   *    `busy`/`currentChat`/`nativeCatalog` 变化时重渲，而 `busy` 在回合**开始**那一刻就
   *    置 true（此时 `stream_stats` 尚为 0）⇒ 之后指标有了**却没有重渲触发** ⇒ 徽章
   *    **恒为空**（真机实测：流式中全页 0 处 `t/s`，而 web 同期显示 `190t/s · 930ms`）。
   *    ⇒ 正解 = 投影成 `@State iterStatsBadge`（头部只读它）。
   */
  private computeIterStatsBadge(st: ChatStore | null): string {
    if (st === null || !st.busy || !hasIterStatsBadge(this.nativeCatalog)) {
      return '';
    }
    const ss = st.liveProgress().streamStats;
    if (ss === undefined || ss === null) {
      return '';
    }
    // `showTTFT` 默认 true（插件 `plugin.json` 的 configuration 默认值）。
    return iterStatsText(ss.tokensPerSec, ss.ttftMs, true);
  }

  /**
   * 打开**原生插件目录 + 宿主页**（`components/PluginHost` 的唯一注入点）。
   * 目录数据 = `store.loadPluginCatalog()`（服务端 `web_plugin_list` 元数据，零猜测）。
   * 宿主页 URL 用**独立的** `pluginPageUrl`（与页面级 `panelUrl` 分离）。
   */
  private async openPluginHost(): Promise<void> {
    // 浮层互斥：从抽屉/能力面板进入 ⇒ 先收它们
    this.closeDrawer();
    this.showPlugins = false;
    this.panelUrl = '';
    this.pluginPageUrl = '';
    const store: ChatStore | null = this.store;
    // ⛔ 插件宿主页（`WebSurface` 载入的同源页面）**必须**先带上会话 cookie，否则 401（见 `syncSessionCookieToWeb`）
    if (store !== null) {
      this.syncSessionCookieToWeb(store);
    }
    this.showPluginHost = true;
    if (store === null) {
      return;
    }
    try {
      const catalog: PluginCatalog = await store.loadPluginCatalog(this.localeId());
      this.pluginItems = catalog.items;
      this.pluginGroups = catalog.groups;
    } catch (e) {
      // 目录非关键路径：失败留空目录（PluginHost 会显示"没有声明前端产物的插件"）
      this.toast(`插件目录加载失败: ${errText(e as Object)}`);
    }
  }

  /**
   * 打开 **web 插件管理面板**（抽屉「插件」的**权威入口**；用户 2026-10-14 定向）。
   *
   * ── 为什么以 web 的插件管理为中心 ──────────────────────────────────────────────
   * 用户原话：「我看你插件现在都是原生的？那岂不是全是定制逻辑？…我要求我们原生要支持所有 web
   *   插件…你应该支持渲染小 webview，然后代理一部分 web 原生的事件」。
   * 实测反证原生目录**必然漏**（本轮装机审计）：`xbot.genui` 在原生目录里显示「**0 个视图**」
   *   ⇒ 连「打开」按钮都没有；`迭代指标` 有 1 视图同样无入口 ⇒ 用户报的「统计插件面板看不到」。
   *   web 的插件管理（`web/src/plugins/manager/PluginManagerPanel.tsx`）按**插件自己声明的
   *   contributes** 渲染列表 + 启停/重载 ⇒ 原生零猜测、**未来插件自动可用**。
   * ⛔ 带 `xbot_embed=1`：语义统一为「插件入口一律 WebView 直渲」（将来若有人给这个 view 加原生
   *   落地，也不会把它从 webview 里偷走）。
   * ⛔ 内嵌 webview 载入同源页面**必须**先注入会话 cookie，否则 401 落登录页。
   */
  private openPluginManager(): void {
    this.showPlugins = false;
    this.closeDrawer();
    this.panelUrl = '';
    const store: ChatStore | null = this.store;
    if (store !== null) {
      this.syncSessionCookieToWeb(store);
    }
    const url: string = pluginViewDeepLink(this.serverUrl, PLUGIN_MANAGER_VIEW_ID, '插件');
    if (url.length === 0) {
      this.toast(i18nT('服务器地址未配置，无法打开插件管理'));
      return;
    }
    this.panelTitle = '插件';
    this.panelUrl = embedPluginViewLink(url);
  }

  /**
   * 打开 **web 内置面板**（`?xbot_panel=<id>`；真源 `web/src/workspace/panelRequest.ts`）。
   *
   * §21.122c（用户定向）：「必须真的支持 web 的所有插件和功能…**终端和任务管理做的很差**」
   * ⇒ 原生的正确做法是把 **web 自己的面板**（`builtinPanels.tsx` 的 `core.*`）渲在 WebView 里
   * （与 web 逐字同源、能力自动跟随 web 演进）；而不是每个能力再写一套原生实现
   * （那套永远追不上 web、且必然与 web 分叉 —— `FilesSheet` 801 行就是前车之鉴）。
   * ⛔ 与插件视图同一条纪律：内嵌 webview 载入同源页面**必须先注入会话 cookie**，否则 401 落登录页。
   * ⛔ 白名单外/基地址空 ⇒ `webPanelDeepLink` 返回空串 ⇒ **什么都不开**（fail-closed，
   *    ⛔ 不渲染一个 web 端会忽略参数、看着像"点了没反应"的空白页）。
   */
  private openWebPanel(panelId: string): boolean {
    this.closeDrawer();
    this.panelUrl = '';
    const store: ChatStore | null = this.store;
    if (store !== null) {
      this.syncSessionCookieToWeb(store);
    }
    const base: string = this.serverUrl.length > 0
      ? this.serverUrl
      : (store !== null ? store.http.baseUrl : '');
    const url: string = webPanelDeepLink(base, panelId);
    if (url.length === 0) {
      // ⛔ fail-closed：白名单外/基地址空 ⇒ **不开任何 WebView**，返回 `false` 让调用方**回落**
      //    到原生面板（§21.122e）。⛔ 不再在这里弹"服务器地址未配置" —— 每个调用点都有原生
      //    回落时，一条错误提示反而是噪音（原生面板已经把能力端上来了）。
      return false;
    }
    const title: string = webPanelTitle(panelId);
    this.panelTitle = title.length > 0 ? title : '面板';
    this.panelUrl = url;
    return true;
  }

  /**
   * 代理 **web 面板的导航意图**（§21.122f；真源 `web/src/workspace/hostBridge.ts:postHostNav`，
   * 判定在 `core/webbridge.ets:parseHostNavPayload` 这个纯函数里，这里只做副作用）。
   *
   * 用户原话：「这种嵌套 web view 应该**代理原 web 的导航事件**，并且去掉多余的 ui。然后
   *   **文件面板应该代理后触发原生 ui**」。
   *
   * 嵌入模式（`?xbot_embed=1`）下 web 只渲面板本体 ⇒ 面板里"用户想往外走"的动作没有 web 侧
   * 落点，必须由宿主接住。三类：
   *   · `title`    —— 面板自述标题 ⇒ 原生 chrome 标题跟随（用户不必看 web 自己再画一条标题）；
   *   · `ready`    —— 嵌入握手 ⇒ 记日志（**这是"嵌入真的生效"的唯一正向信号**：线上产物陈旧/
   *                   参数被丢时它不会到达 ⇒ 用 hilog 一眼分辨"面板没开"还是"开了但没嵌对"）；
   *   · `openFile` —— 在 web 文件面板里点了文件 ⇒ **触发原生 UI**：关掉 web 面板、开原生文件面板
   *                   并直接落到该文件的预览（复用 `openFsFile` 这唯一预览出口，⛔ 不再在
   *                   WebView 里再开一个 web 编辑器 —— 那等于把"嵌套 webview"再套一层）。
   */
  private handleHostNav(ev: HostNavEvent): void {
    if (ev.kind === HOST_NAV_TITLE) {
      if (ev.text.length > 0) {
        this.panelTitle = ev.text;
      }
      return;
    }
    if (ev.kind === HOST_NAV_READY) {
      hilog.info(0x0000, 'XBOT-PANEL', 'embed ready: %{public}s', ev.text);
      return;
    }
    if (ev.kind === HOST_NAV_OPEN_FILE) {
      if (ev.text.length === 0) {
        return;
      }
      // 原生 UI 占全屏 ⇒ 先收掉 web 面板（否则两层面板叠着，退回时用户会看到旧 web 页）。
      this.panelUrl = '';
      this.openFileInViewer(ev.text);
      return;
    }
  }

  /** 打开原生文件预览器（Prism4j 语法高亮 / Markdown 预览 / 图片预览；对齐 Web Monaco FilePanel）。 */
  private openFileInViewer(path: string): void {
    const clean: string = path.trim();
    if (clean.length === 0) {
      return;
    }
    this.openFiles();
    this.openFsFile(clean, fileKindOf(baseNameOf(clean), false));
  }

  /**
   * 打开 **GenUI（`display_html`）面板** —— 按需建分享 + 落 `WebSurface` URL。
   *
   * ── 为什么这样（完整依据见 `core/genui.ets` 头注释）────────────────────────────
   * 面板是 LLM 生成的 **TSX**，ArkTS 禁动态求值 ⇒ 原生**不执行**它。与 web 一致的唯一落地：
   * 把源码交给 web **自己的** shareRenderer（`xbot.genui` 插件注册的 `xbot.genui/tsx`）
   * 在 ArkWeb 里渲染 —— 且**只渲染这个面板**（SPA `/s/<token>` 路由，不是整个聊天应用；
   * 用户明确否掉过「整屏变成 web 版的完整聊天应用」）。
   * ⛔ 分享**按需创建**（点开才建）：不在渲染路径里发请求（分层铁律），也不给用户留垃圾分享。
   */
  private async openGenuiPanel(code: string, title: string): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null || code.length === 0) {
      return;
    }
    if (genuiPayloadTooLarge(code)) {
      this.toast(i18nT('面板过大，无法打开'));
      return;
    }
    // 内嵌 webview 打开**服务端页面**前必须注入会话 cookie，否则 401 落登录页
    // （与插件面板同因，见 `syncSessionCookieToWeb`）。
    this.syncSessionCookieToWeb(store);
    try {
      const url: string = await store.shareGenuiPanel(code, title);
      if (url.length === 0) {
        this.toast(i18nT('面板链接生成失败'));
        return;
      }
      // 浮层互斥：收掉其它浮层，再落 `panelUrl`（WebSurface 由既有分支渲染）。
      this.showPlugins = false;
      this.showPluginHost = false;
      this.closeDrawer();
      this.panelTitle = title.length > 0 ? title : '交互式面板';
      this.panelUrl = url;
    } catch (e) {
      this.toast(`打开面板失败: ${errText(e as Object)}`);
    }
  }

  /**
   * GenUI 面板「分享」chip 的实现（web `genui/index.tsx:129-151` ShareablePanel.onShare 对等物）——
   * 复用既有建分享链（`shareGenuiPanel`：`POST /api/share/create` → `<host>/s/<token>`）。
   * 失败**吞成空串**（卡片自落 error 态『分享失败，重试』可重选；页面不另弹 toast——卡片文案即反馈）。
   * 复制进系统剪贴板归卡片（`GenuiPanelCard.shareClicked` 内 pasteboard 直写，
   * 与 `MarkdownView` 复制同 idiom）。**只建 URL 不落 WebSurface**（分享 = 拿链接转发朋友，
   * 与 onOpen 的"本机打开面板"是两个动作）。
   */
  private async shareGenuiLink(code: string, title: string): Promise<string> {
    const store: ChatStore | null = this.store;
    if (store === null || code.length === 0) {
      return '';
    }
    if (genuiPayloadTooLarge(code)) {
      return '';
    }
    // ① 命中缓存（同一面板只建一次分享；卡片免点击自动展示会反复挂载）
    const key: string = genuiPanelKey(code);
    const cached: string | undefined = this.genuiUrlCache.get(key);
    if (cached !== undefined && cached.length > 0) {
      this.syncSessionCookieToWeb(store);
      return cached;
    }
    // ② 同面板并发请求去重（多行/重建同时挂载 ⇒ 只发一次）
    const pending: Promise<string> | undefined = this.genuiUrlPending.get(key);
    if (pending !== undefined) {
      return pending;
    }
    const job: Promise<string> = (async (): Promise<string> => {
      // 内嵌 webview 载入**服务端页面**前必须先注入会话 cookie，否则 401 落登录页
      // （与插件面板同因，见 `syncSessionCookieToWeb`）。cookie 是进程级（`configCookieSync`）
      // ⇒ 之后自动内联挂载的 `WebSurface` 也带着它，不必逐实例传。
      this.syncSessionCookieToWeb(store);
      try {
        const url: string = await store.shareGenuiPanel(code, title);
        if (url.length > 0) {
          this.genuiUrlCache.set(key, url);
        }
        return url;
      } catch (e) {
        return '';
      } finally {
        this.genuiUrlPending.delete(key);
      }
    })();
    this.genuiUrlPending.set(key, job);
    return job;
  }

  /**
   * 插件视图深链导航 → 原生面板路由（「插件视图导航拦截协议」的路由端）。
   * WebSurface 的 `onLoadIntercept` 拦截到 `?xbot_view=<viewId>[&xbot_view_params=<json>]`
   * 深链后回调这里。`params` = 深链参数（如 git commit 的 `{ hash }`）。
   * ⛔ 只做一件事：按 `nativeViewKind(viewId)` 打开对应原生面板（无原生落地 ⇒ 不会进来）。
   * ⚠️ 协议本身通用（任何插件视图都能走深链），这里只是"原生落地注册表"的分发。
   */
  private routePluginView(viewId: string, title: string, url: string, params: Record<string, string>): void {
    const kind: string = nativeViewKind(viewId);
    if (kind === 'git.panel' || kind === 'git.commit') {
      // 先关插件宿主浮层（若拦截发生在宿主页里），再开原生 Git 面板
      // （openGitPanel 内部再收抽屉/能力面板/panelUrl）。
      this.showPluginHost = false;
      // commit 视图（dynamic，带 hash 参数）⇒ 精确打开那一个 commit 详情；
      // 其余（panel）/ 无 hash ⇒ 默认列表。
      const hash: string = params['hash'] || '';
      if (kind === 'git.commit' && hash.length > 0) {
        this.openGitCommit(hash);
      } else {
        this.openGitPanel();
      }
    } else if (kind === 'ssh.panel') {
      // 远程机器（web 内置插件 `xbot.ssh-runner`）：先关插件宿主浮层，再开原生面板。
      this.showPluginHost = false;
      this.openSshPanel();
    }
    // 未来新插件的原生落地：往 nativeViewKind 注册 + 这里加一条分支。
  }

  // ── 原生「远程机器」面板（web 内置插件 `xbot.ssh-runner` 的落地，§21.117）─────────
  // 与 Git 面板同因：web 侧插件 view **没有静态 URL 入口** ⇒ 未原生化就只会落到
  // **整个 web 宿主页**（用户明确否掉的形态）。数据面 = 宿主 RPC（`web_plugin_rpc` +
  // 核心 `runner_*`），解析/判据全在 `core/sshrunner.ets`；组件**自持**交互状态
  // （同 `TerminalSheet` 先例）⇒ 页面只提供 RPC 通道与会话身份。

  /** 打开原生「远程机器」面板（浮层互斥：从抽屉/能力面板进来先收它们）。 */
  private openSshPanel(): void {
    this.closeDrawer();
    this.showPlugins = false;
    this.panelUrl = '';
    this.showSsh = true;
  }

  private closeSshPanel(): void {
    this.showSsh = false;
  }

  /** 面板用的宿主 RPC 通道（`rpc<Object>` 的薄封装 —— 组件不 import store）。 */
  private sshRpc(): (method: string, params: Object) => Promise<Object> {
    const st: ChatStore | null = this.store;
    return (method: string, params: Object): Promise<Object> => {
      if (st === null) {
        return Promise.reject(new Error('尚未连接服务端'));
      }
      return rpc<Object>(st.http, method, params);
    };
  }

  // ── 原生 Git 面板（web 内置插件 `xbot.git-fancy` 的落地）────────────────────────
  // 为什么原生化：web 侧插件 view **没有静态 URL 入口**（只能经 `ctx.ui.openViewTab`），
  // 原生壳没有 React 宿主 ⇒ 点插件行只能落到 web 根页（聊天页）——用户「插件都打不开」。
  // 数据面 = 宿主 RPC（`web_plugin_rpc` → `xbot.git-fancy.*`），解析/判据在 `core/gitpanel.ets`。

  /** 打开原生 Git 面板（浮层互斥：从抽屉/能力面板进来先收它们）+ 首次取数。 */
  private openGitPanel(): void {
    this.closeDrawer();
    this.showPlugins = false;
    this.panelUrl = '';
    this.showGit = true;
    this.gitMode = 'list';
    this.loadGitPanel();
  }

  /** 关闭（并复位形态：否则下次进来还停在某个 diff 上，用户会以为面板坏了）。 */
  private closeGitPanel(): void {
    this.showGit = false;
    this.gitMode = 'list';
    this.gitFromWeb = false;
  }

  /**
   * **web 插件请求原生 diff**（桥消息 `{type:'diff', payload:{path,commit}}`，通用协议）。
   *
   * 为什么不能直接只调 `openGitDiff`（真机实测踩过）：它只设 `gitMode='diff'` 等状态，
   * 而**呈现**判据是 `showGit`（只有 `openGitPanel()` 会置 true，且它会清 `panelUrl` 把
   * web view 关掉）。⇒ 只调 `openGitDiff` 的后果是：桥消息到了、状态也设了，**界面没反应**
   * （模拟器实测 `[bridge] diff …` 有日志、画面无变化）。
   * ⇒ 这里置 `showGit` 但**保留 `panelUrl`**：原生 diff 以覆盖层盖在 web view 上，
   *   返回即回到 web view；再返回才退出整个面板（用户要求的返回栈）。
   */
  private openDiffFromWeb(path: string, commit: string): void {
    this.closeDrawer();
    this.showPlugins = false;
    this.gitFromWeb = true;
    this.showGit = true;
    void this.openGitDiff(path, commit);
  }

  /** 详情形态 → 列表。 */
  private gitBackToList(): void {
    this.gitMode = 'list';
    // 离开 commit 详情 ⇒ 清掉 commit 作用域（否则从列表点工作区文件会**错带**上一个 commit）。
    this.gitCommitHash = '';
  }

  /**
   * 取数：工作区状态 + 首页提交（**顺序两路**，失败即可读化 ⇒ 面板显示原因 + 可重试）。
   * ⛔ 不吞错（同统计面板的教训）：错误落在 `gitError`，面板里画出来。
   */
  private async loadGitPanel(): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      this.gitStatus = new GitStatus();
      this.gitLog = new GitLog();
      this.gitError = '尚未连接服务端';
      return;
    }
    this.gitLoading = true;
    this.gitError = '';
    try {
      const st: GitStatusWire = await rpc<GitStatusWire>(store.http, RPC_WEB_PLUGIN,
        new WebPluginRpcParams(gitMethod('status'),
          new GitChatParams(store.channel, store.wireChatId())));
      this.gitStatus = parseGitStatus(st);
      const lg: GitLogWire = await rpc<GitLogWire>(store.http, RPC_WEB_PLUGIN,
        new WebPluginRpcParams(gitMethod('log'),
          new GitLogParams(store.channel, store.wireChatId(), GIT_LOG_PAGE, 0)));
      this.gitLog = parseGitLog(lg);
    } catch (e) {
      this.gitError = readableRpcError((e as Error).message);
    } finally {
      this.gitLoading = false;
    }
  }

  /** 「加载更多」：`skip` = 已取条数，取下一页并**按 hash 去重合并**（⛔ 不去重 ⇒ 重复行 + 键冲突）。 */
  private async loadMoreGitLog(): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null || this.gitLogLoading || !hasMoreGitLog(this.gitLog)) {
      return;
    }
    this.gitLogLoading = true;
    try {
      const page: GitLogWire = await rpc<GitLogWire>(store.http, RPC_WEB_PLUGIN,
        new WebPluginRpcParams(gitMethod('log'),
          new GitLogParams(store.channel, store.wireChatId(), GIT_LOG_PAGE, this.gitLog.commits.length)));
      this.gitLog = mergeGitLog(this.gitLog, parseGitLog(page));
    } catch (e) {
      this.gitError = readableRpcError((e as Error).message);
    } finally {
      this.gitLogLoading = false;
    }
  }

  /** 打开某文件的 diff（`commit` 非空 ⇒ 该提交作用域；空 ⇒ 工作区 vs HEAD）。 */
  private async openGitDiff(path: string, commit: string): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    this.gitMode = 'diff';
    this.gitDiffPath = path;
    this.gitDiffFromCommit = commit;
    this.gitDiffText = '';
    this.gitDiffAdds = 0;
    this.gitDiffDels = 0;
    this.gitDiffLoading = true;
    try {
      const d: GitDiffWire = await rpc<GitDiffWire>(store.http, RPC_WEB_PLUGIN,
        new WebPluginRpcParams(gitMethod('diff'),
          new GitDiffParams(store.channel, store.wireChatId(), path, commit)));
      const parsed: GitDiffData = parseGitDiff(d);
      this.gitDiffText = parsed.diffText;
      this.gitDiffAdds = parsed.adds;
      this.gitDiffDels = parsed.dels;
    } catch (e) {
      this.gitError = readableRpcError((e as Error).message);
    } finally {
      this.gitDiffLoading = false;
    }
  }

  /** 打开某提交的详情（作者/时间/信息全文 + 该提交内文件；点文件再进 diff）。 */
  private async openGitCommit(hash: string): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    this.gitMode = 'commit';
    // ⛔ **必须记住本次 commit**（用户 2026-10-16 真机亲报「随便点一个 commit 的文件进去
    //   diff 都是 0，只显示权限变更或二进制」）：
    //   点 commit 内文件走 `openGitDiff(path, this.gitMode === 'commit' ? this.gitCommitHash : '')`
    //   （`:5774`），而 `gitCommitHash` 此前**全仓从未赋值**（恒 `''`）⇒ 服务端按**工作区**
    //   作用域算 diff（`git diff -- path`）⇒ 已提交文件在工作区无改动 ⇒ 内容恒空 ⇒ 前端
    //   落到「没有可显示的文本改动（二进制文件或仅权限变更）」空态。这里是它**唯一**的产生点。
    this.gitCommitHash = hash;
    this.gitCommitMeta = '';
    this.gitCommitMessage = '';
    this.gitCommitFiles = [];
    this.gitLoading = true;
    try {
      const c: GitCommitDetailWire = await rpc<GitCommitDetailWire>(store.http, RPC_WEB_PLUGIN,
        new WebPluginRpcParams(gitMethod('commit'),
          new GitCommitParams(store.channel, store.wireChatId(), hash)));
      const parsed: GitCommitDetail = parseGitCommit(c);
      this.gitCommitMeta = gitCommitMetaText(parsed);
      this.gitCommitMessage = parsed.message;
      this.gitCommitFiles = parsed.files;
    } catch (e) {
      this.gitError = readableRpcError((e as Error).message);
    } finally {
      this.gitLoading = false;
    }
  }

  /**
   * 打开**会话统计面板**（内置插件 `xbot.session-stats` 的原生落地）。
   *
   * 为什么是"内置入口"而不是从 `web_plugin_list` 取：该插件在 web 是随**主包**打包的
   * `builtinViews`（`web/src/plugin-runtime/usePluginRuntimeHost.ts:112`），不在磁盘插件目录
   * ⇒ 服务端从不下发它（实测只回 4 条磁盘插件）⇒ 原生必须自己给它一个入口，否则用户
   * 「统计插件的面板我们看不到」（用户原话）。
   *
   * 浮层互斥：从能力面板/抽屉进入 ⇒ 先收它们（同一时刻只允许一个半屏/全屏浮层）。
   */
  private v6ArtifactsSig: string = '';
  private v6ArtifactsRevSeq: number = 0;
  private v6CommentsSig: string = '';
  private v6CommentsRevSeq: number = 0;

  private v6ArtifactsSignature(list: V6Artifact[], loaded: boolean): string {
    const parts: string[] = [loaded ? '1' : '0'];
    for (let i = 0; i < list.length; i++) {
      const a: V6Artifact = list[i];
      parts.push(`${a.id}#v${a.version}#${a.reviewStatus}#c${a.draftCommentCount}#${a.title.length}`);
    }
    return parts.join('|');
  }

  private v6CommentsSignature(list: V6ReviewComment[]): string {
    const parts: string[] = [];
    for (let i = 0; i < list.length; i++) {
      const c: V6ReviewComment = list[i];
      parts.push(`${c.id}#${c.targetId}#${c.status}#${c.body.length}`);
    }
    return parts.join('|');
  }

  private pushLiveCommentsNow(): void {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    this.v6Comments = store.v6Comments.slice();
    this.v6CommentsSig = this.v6CommentsSignature(this.v6Comments);
    setLiveCommentsSnapshot(store.currentChatId, this.v6Comments);
    this.v6CommentsRevSeq = this.v6CommentsRevSeq + 1;
    AppStorage.setOrCreate<number>(V6_COMMENTS_REV_KEY, this.v6CommentsRevSeq);
  }

  private openArtifactReader(artifactId: string): void {
    if (artifactId.length === 0) {
      return;
    }
    this.closeDrawer();
    this.dismissKeyboard();
    this.showPlugins = false;
    this.activeArtifactId = artifactId;
    this.showArtifactReader = true;
    const store: ChatStore | null = this.store;
    if (store !== null) {
      void store.fetchV6Artifacts();
      void store.fetchV6ReviewComments();
    }
  }

  private openV6Hub(tab: number = 0): void {
    this.closeDrawer();
    this.showPlugins = false;
    this.v6HubTab = tab;
    this.v6HubHint = '';
    this.showV6Hub = true;
    this.refreshV6Hub();
  }

  private openMemorySheet(): void {
    this.closeDrawer();
    this.showPlugins = false;
    this.showMemory = true;
    this.refreshMemories();
  }

  private refreshMemories(): void {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    this.memoryLoading = true;
    store.fetchMemories('all')
      .then((items: V6MemoryItem[]) => {
        this.v6Memories = items;
        this.memoryLoading = false;
      })
      .catch(() => {
        this.memoryLoading = false;
      });
  }

  private refreshV6Hub(): void {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    this.v6HubLoading = true;
    Promise.all([
      store.fetchV6Asks(true),
      store.fetchV6Artifacts(),
      store.fetchV6ReviewComments(),
      store.fetchSessionLineage(),
      store.fetchSessionMode(),
    ])
      .then(() => {
        if (this.store !== null) {
          this.v6Asks = pendingAsksForSession(this.store.v6Asks, '');
          this.v6Artifacts = this.store.v6Artifacts.slice();
          this.v6Comments = this.store.v6Comments.slice();
          this.v6Branches = this.store.v6Branches.slice();
          this.v6SideSessions = this.store.v6SideSessions.slice();
          this.sessionMode = this.store.sessionMode;
        }
        this.v6HubLoading = false;
      })
      .catch(() => {
        this.v6HubLoading = false;
      });
  }

  private openSessionStats(): void {
    this.closeDrawer();
    this.showPlugins = false;
    this.dismissKeyboard();
    this.anim(() => {
      this.showSessionStats = true;
    });
    this.loadSessionStats();
  }

  /**
   * 拉会话用量统计 → 投给统计面板（**不吞错**：失败可读化后交面板显示 + 可重试）。
   *
   * 四路数据（**逐字对齐 web 面板** `SessionStatsPanel.tsx` + `TokenTrendSection.tsx`）：
   *   ① `get_session_usage_stats`（会话聚合；失败 ⇒ 面板显示错误 + 可重试）
   *   ② `get_user_token_usage`（用户累计）    ┐
   *   ③ `get_daily_token_usage`（按日明细）   ├ **尽力而为**：单路失败只清该块，
   *   ④ `get_session_usage_buckets`（趋势桶） ┘ 不拖垮整页（旧后端可能没有某一路 RPC）。
   * 判据/格式化全在 `core/sessionstats.ets`（纯逻辑）；页面只负责取数与所有权。
   *
   * ⛔ 在飞守卫：忙时**排队**（`statsRefreshQueued`）而不是丢弃 —— §21.49 的"请求被静默吞掉"同族缺陷。
   */
  private async loadSessionStats(): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      this.sessUsage = new SessionUsage();
      this.statsUser = new UserUsage();
      this.statsDaily = [];
      this.statsBuckets = [];
      this.sessionStatsError = '尚未连接服务端';
      this.sessionStatsLoading = false;
      return;
    }
    if (this.statsBusy) {
      this.statsRefreshQueued = true;
      return;
    }
    this.statsBusy = true;
    this.sessionStatsLoading = true;
    try {
      const wire: SessionUsageWire = await rpc<SessionUsageWire>(
        store.http, RPC_GET_SESSION_USAGE_STATS,
        new SessionUsageStatsParams(store.channel, store.wireChatId(), 500));
      this.sessUsage = parseSessionUsage(wire);
      this.sessionStatsError = '';
    } catch (e) {
      this.sessUsage = new SessionUsage();
      this.sessionStatsError = readableRpcError((e as Error).message);
    } finally {
      // ①②③④ 各自 try/catch ⇒ 这里只收尾（清 busy + 消费排队）。
      this.statsBusy = false;
      this.sessionStatsLoading = false;
      const again: boolean = this.statsRefreshQueued;
      this.statsRefreshQueued = false;
      if (again) {
        this.loadSessionStats();
        return;
      }
    }
    await this.loadStatsAux();
  }

  /** 用户累计 / 按日 / 趋势桶（三路**尽力而为**；任一路失败只清该块）。 */
  private async loadStatsAux(): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    try {
      const u: UserUsageWire = await rpc<UserUsageWire>(
        store.http, RPC_GET_USER_TOKEN_USAGE, new EmptyParams());
      this.statsUser = parseUserUsage(u);
    } catch (e) {
      this.statsUser = new UserUsage();
    }
    try {
      const d: DailyUsageWire[] = await rpc<DailyUsageWire[]>(
        store.http, RPC_GET_DAILY_TOKEN_USAGE, new DailyUsageParams(DAILY_DAYS_WINDOW));
      this.statsDaily = parseDailyUsage(d);
    } catch (e) {
      this.statsDaily = [];
    }
    await this.reloadStatsBuckets();
  }

  /** 只重拉趋势桶（切换粒度时不惊动其余三路）。 */
  private async reloadStatsBuckets(): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    const g: string = this.statsGranularity;
    try {
      const b: UsageBucketWire[] = await rpc<UsageBucketWire[]>(
        store.http, RPC_GET_SESSION_USAGE_BUCKETS,
        new SessionUsageBucketsParams(store.channel, store.wireChatId(), g,
          bucketRequestCount(g), tzOffsetMinutesFor(new Date().getTimezoneOffset())));
      this.statsBuckets = parseBuckets(b);
    } catch (e) {
      this.statsBuckets = [];
    }
  }

  /** 切换趋势粒度（分段控件回调）—— 只换 `statsGranularity` 并重拉桶。 */
  private async setStatsGranularity(g: string): Promise<void> {
    if (g === this.statsGranularity) {
      return;
    }
    this.statsGranularity = g;
    await this.reloadStatsBuckets();
  }

  // ── 图片（cookie 鉴权端点 → 自行取字节解码） ──────────────────────────────

  /** 关闭查看器（复位缩放/位移，下次打开是干净的）。 */
  private closeViewer(): void {
    this.imagePixel = null;
    this.imageBusy = false;
    this.imgScale = 1;
    this.imgTransX = 0;
    this.imgTransY = 0;
  }

  /** 把当前图片存进相册（SaveButton 授权成功后调用；失败原样报错，不静默）。 */
  private async saveToAlbum(): Promise<void> {
    const pm: image.PixelMap | null = this.imagePixel;
    if (pm === null) {
      return;
    }
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const helper: photoAccessHelper.PhotoAccessHelper = photoAccessHelper.getPhotoAccessHelper(ctx);
      const opts: photoAccessHelper.CreateOptions = { title: saveImageName(Date.now()) };
      const uri: string = await helper.createAsset(photoAccessHelper.PhotoType.IMAGE, 'png', opts);
      const f: fileIo.File = await fileIo.open(uri, fileIo.OpenMode.READ_WRITE);
      const packer: image.ImagePacker = image.createImagePacker();
      const buf: ArrayBuffer = await packer.packing(pm, { format: 'image/png', quality: 100 });
      await fileIo.write(f.fd, buf);
      await fileIo.close(f);
      this.toast(i18nT('已保存到相册'));
    } catch (e) {
      this.toast(`保存失败: ${errText(e as Object)}`);
    }
  }

  private async openImage(src: string): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    this.imageBusy = true;
    this.imagePixel = null;
    try {
      const buf: ArrayBuffer | null = await store.http.getBinary(src);
      if (buf === null) {
        this.toast(i18nT('图片加载失败（可能已过期或未登录）'));
        return;
      }
      const source: image.ImageSource = image.createImageSource(buf);
      const pm: image.PixelMap = await source.createPixelMap();
      // 记录原始尺寸（平移边界要用）并复位缩放/位移
      const info: image.ImageInfo = await pm.getImageInfo();
      this.imgW = info.size.width;
      this.imgH = info.size.height;
      this.imgScale = 1;
      this.imgTransX = 0;
      this.imgTransY = 0;
      this.imagePixel = pm;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      this.toast(`图片解码失败: ${err.message}`);
    } finally {
      this.imageBusy = false;
    }
  }

  // ── UI ────────────────────────────────────────────────────────────────────

  build() {
    Stack() {
      if (!this.booted) {
        this.LoadingView()
      } else if (!this.loggedIn) {
        this.LoginView()
      } else if (this.useWebUI && this.webUiUrl.length > 0) {
        // ArkWeb 承载完整 web UI（设置里可切换；右下角按钮一键切回原生）
        Stack() {
          WebSurface({ url: this.webUiUrl, theme: this.themeName, chrome: false, sessionCookie: this.cookie, chatId: this.currentChat, channel: 'web', onOpenDiff: (path: string, commit: string) => {
            // 通用：web 插件请求原生 diff（`{type:'diff', payload:{path,commit}}`）⇒
            // 复用既有原生 diff 面板（覆盖层 ⇒ 返回关掉它回 web view，再返回才退出面板）。
            this.openDiffFromWeb(path, commit);
          }, onBridgeMessage: (m: BridgeMessage) => {
            this.handleBridgeMessage(m);
          }, onOpenView: (viewId: string, title: string, url: string, params: Record<string, string>) => {
            this.routePluginView(viewId, title, url, params);
          }, onOpenExternal: (url: string) => {
            // §21.122b：`target="_blank"`/`window.open` 的外链 ⇒ 交系统浏览器（与原生消息里的
            // 链接**同一出口** `openUrl` ⇒ 协议白名单/失败提示只有一份）。
            this.openUrl(url);
          }, onClipboardWrite: (text: string) => {
            // §21.122d：页面「复制」⇒ 宿主代写系统剪贴板（非 secure context 下浏览器不给
            // `navigator.clipboard`；web 侧 9+ 处复制此前**全部静默失效**）。
            // ⛔ 复用既有唯一出口 `copyText`（含 fail 提示 + toast），不另写一套。
            this.copyText(text, '');
          }, onDownloadDone: (name: string, path: string) => {
            // §21.122d 余项：页面下载完成 ⇒ 给用户可见反馈（⛔ 不假装成功：路径一并记日志，
            // 应用沙箱内的落盘位置可 `hdc file recv` 核对）。沙箱导出/分享出口见 TODO。
            hilog.info(0x0000, 'XBOT-DL', 'downloaded %{public}s -> %{public}s', name, path);
            this.toast(`已下载 ${name}`);
          }, onClose: () => {
          } })
          Text(i18nT('切回原生'))
            .fontSize(typeOf('type.caption').size).fontColor(this.pal().textSecondary)
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .backgroundColor(this.pal().surfaceAlt)
            .borderRadius(RADIUS_PILL)
            .margin({ left: SPACE_XS, top: SPACE_XS })
            .onClick(() => {
              this.setSurface(false);
            })
        }
        .width('100%').height('100%')
        .alignContent(Alignment.TopStart)
      } else {
        Column() {
          this.ChatView()
        }
        .width('100%').height('100%')
        // 纯 GPU 景深缩放 + 轻位移（不加 borderRadius/clip，避免 RenderService 分配/销毁全屏离屏 FBO）
        .scale({ x: this.showDrawer ? 0.975 : 1, y: this.showDrawer ? 0.975 : 1 })
        .translate({ x: this.showDrawer ? 10 : 0 })
      }

      // ── 模态遮罩（**单一真源**：`core/overlays.hasOverlay`）───────────────────────────────
      // 为什么必须**只此一层**（2026-10-13 真机取证）：
      //   此前**每个浮层各自的点击捕获层都是完全透明**的（`Row(){Blank()}.width('100%')
      //   .height('100%').onClick(close)`，**没有 backgroundColor**），只有抽屉那一处恰好带了
      //   scrim ⇒ 两个后果（用户可见）：
      //     ① **观感故障**：页面内容在 sheet 卡片边缘露出半截字形。实测铁证 —— 终端 sheet 打开时
      //        卡片左缘 x=53，而**页面**底部状态行 `deepseek-flash · /Users/bobli` 从 x=33 起
      //        ⇒ 首字母 `d` 的左半截从卡片左侧露出来（BMP 逐像素：y≈2468、x≈52、`#9e9fa9`）。
      //        我一开始误判成"终端溢出"（终端井底 y=1914，差着 550px），`dumpLayout` 才定住真凶。
      //     ② **模态感缺失**：背后页面看起来还能点（实际被捕获层拦住 ⇒ 承诺与事实不符）。
      //   ⇒ 收敛成一层：任何浮层打开就压暗（`core/overlays.hasOverlay` 已是既有的单一真源，
      //      抽屉也算在内 ⇒ 顺手删掉抽屉自己那层 scrim，避免叠成双倍黑）。
      // ⛔ 位置敏感：必须在**所有浮层声明之前**（ArkUI Stack 后声明者在上）⇒ 它盖住页面与内嵌
      //    WebSurface，又被每个浮层自己的捕获层盖住（捕获层保持透明、继续负责点击收起）。
      // ⛔ 只加**一处** `eff()` 调用（`eff()` 预算 80，现值 27）—— 若改成逐浮层加色则要 +12 处。
      if (this.anyModalOpen()) {
        Row()
          .width('100%').height('100%')
          .backgroundColor(this.eff().elev2)
          // 纯淡入淡出（与抽屉横向滑入 / sheet 上浮同起同止）—— 走底座 `fadeTransition()`。
          .transition(fadeTransition())
      }

      // 会话抽屉（左侧滑出）：点击遮罩收起（对齐 web backdrop 语义）。
      // scrim 颜色 = 上面那层统一遮罩（取调色板派生 token `eff().elev2`：深色系 = 中性黑@32%、
      // 浅色系 = 正文色@10%，与 Apple 侧栏 scrim 同量级；浅色主题自动更淡）——**不引入任何 hex
      // 字面量**，也不按主题名硬判（`effectsOf` 内部用 `isLightPalette` 亮度口径，新增主题自动成立）。
      if (this.showDrawer) {
        Stack() {
          Row() {
            Blank()
          }
          .width('100%').height('100%')
          .onClick(() => {
            this.closeDrawer();
          })
          this.DrawerSheet()
        }
        .width('100%').height('100%')
      }
      // 新建会话弹层（工作目录 + 最近目录候选）—— web `NewSessionDialog` 的等价落点。
      // 底部 sheet，容器同既有 QueueSheet/PluginsSheet（scrim 点击收起 + 内容上浮过渡）。
      if (this.showNewSession) {
        Column() {
          Blank().layoutWeight(1).width('100%').onClick(() => {
            this.closeNewSession();
          })
          this.NewSessionSheet()
        }.width('100%').height('100%')
        // 键盘让位（⛔ 见 `kbHeightPx` 注释）：新建会话有 **2 个输入框**（名称 / 工作目录）且是
        // **底部 sheet** ⇒ 键盘弹起时整张 sheet 在最底、被完全盖住（浮层内输入框 ⇒ 系统避让不生效）
        // ⇒ 按键盘高度收缩可用区，sheet 整体**浮到键盘上方**。
        .padding({ bottom: px2vp(this.kbHeightPx) })
      }
      // 队列
      if (this.showQueue) {
        Stack() {
          Row() {
            Blank()
          }.width('100%').height('100%').onClick(() => {
            this.showQueue = false;
          })
          // 待发队列（P2 抽出：components/QueueSheet.ets）——store 动作走回调，flag 留页面。
          QueueSheet({
            theme: this.themeName,
            queue: this.queue,
            onClear: () => {
              this.store?.clearQueue();
            },
            onMove: (id: string, delta: number) => {
              this.store?.moveQueued(id, delta);
            },
            onInterject: (id: string, full: string) => {
              this.store?.interjectQueued(id, full);
            },
            onCancel: (id: string) => {
              this.store?.cancelQueued(id);
            },
            onClose: () => {
              this.showQueue = false;
            },
          })
        }.width('100%').height('100%')
      }
      // 插件面板选择
      if (this.showPlugins) {
        Stack() {
          Row() {
            Blank()
          }.width('100%').height('100%').onClick(() => {
            this.showPlugins = false;
          })
          // 能力面板（P2 抽出：components/PluginsSheet.ets）——panelUrl/showPlugins 留页面。
          PluginsSheet({
            theme: this.themeName,
            plugins: this.plugins,
            groupCount: this.pluginGroups.length,
            loading: this.pluginPanelLoading,
            error: this.pluginPanelError,
            onOpenPluginHost: () => {
              this.openPluginHost();
            },
            onOpenWebUi: () => {
              this.showPlugins = false;
              this.panelTitle = '完整 Web UI';
              this.panelUrl = this.serverUrl;
            },
            onOpenSessionStats: () => {
              this.openSessionStats();
            },
            onOpenSkills: () => {
              this.showPlugins = false;
              this.openSkills();
            },
            onOpenGit: () => {
              this.openGitPanel();
            },
            onOpenV6Hub: () => {
              this.openV6Hub(0);
            },
            onOpenMemory: () => {
              this.openMemorySheet();
            },
            onOpenPlugin: (p: PluginCatalogItem) => {
              this.showPlugins = false;
              // ⛔ 内嵌 webview 打开**服务端页面**前必须注入会话 cookie，否则 401 落登录页
              //    （2026-10-12 真机实测过：那正是「插件都打不开」的客户端侧根因之一）。
              const st: ChatStore | null = this.store;
              if (st !== null) {
                this.syncSessionCookieToWeb(st);
              }
              // ── **通用**打开（零插件特判，判据在 `core/pluginhost.ets:pluginOpenTarget`）────
              // 数据来自插件自己声明的 view 贡献点（`contributes.views`）⇒ 以后 web 新加的任何
              // 插件（内置/第三方）都自动可打开，宿主零改动。深链由 web 侧唯一入口
              // `pluginViewRequest.ts` 消费（`?xbot_view=<viewId>`）。
              // ⛔ 与本页"插件目录"那条路径**同一个纯函数** ⇒ 两处不可能再分叉（真机实证过的分叉：
              //    目录那条曾直接载入 `openUrl` = host 根页 = 聊天页 ⇒「跑回主界面」）。
              const target: PluginOpenTarget = pluginOpenTarget(p, this.serverUrl);
              if (target.url.length > 0) {
                // ── §21.122（用户 2026-10-14 定向）：插件视图**一律 WebView 直渲** ───────────────
                // 原实现：有原生落地的视图**直开原生面板**（省一次 WebSurface 装载）。用户明确否掉
                //   这条路线 ——「插件都做成原生 ⇒ 全是定制逻辑，追不上『支持所有 web 插件』」。
                // 现实现：插件内容（插件自带 UI，与 web 逐字同源）在 WebView 里渲染；原生只做
                //   **外壳 chrome + 事件代理**（见 `docs/WEB-PARITY.md`）。`xbot_embed=1` 让
                //   `onLoadIntercept` **让路**（否则同一 viewId 又会被拦回原生面板）。
                // ⛔ 原生落地（Git/SSH 面板）保留为**可选增强**，由能力面板里的固定入口直开
                //   （`onOpenGit` 等）—— 与插件目录这条路分离，两条路不再互相偷走对方的打开动作。
                this.panelTitle = target.title;
                this.panelUrl = embedPluginViewLink(target.url);
                return;
              }
              // 没有任何 view 贡献点（如 `xbot.genui` 由宿主内联渲染）⇒ 回落既有行为（web 根页）。
              this.panelTitle = p.name.length > 0 ? p.name : '插件';
              this.panelUrl = p.url;
            },
            onOpenPluginManager: () => {
              this.openPluginManager();
            },
            onRetry: () => {
              // 重试拉目录（失败态里那颗「重试」按钮）——判据/三态由 `loadPluginCatalog` 统一驱动
              this.loadPluginCatalog();
            },
            onClose: () => {
              this.showPlugins = false;
            },
          })
        }.width('100%').height('100%')
      }
      // 文件管理（P2 抽出：components/FilesSheet.ets）——showFiles/目录/预览全留页面。
      if (this.showFiles) {
        Stack() {
          Row() {
            Blank()
          }.width('100%').height('100%').onClick(() => {
            this.showFiles = false;
          })
          FilesSheet({
            theme: this.themeName,
            path: this.fmDir,
            entries: this.fmEntries,
            loading: this.fsLoading,
            error: this.fsError,
            previewPath: this.fsPreviewPath,
            previewText: this.fsPreviewText,
            previewLanguage: this.fsPreviewLanguage,
            previewNotice: this.fsPreviewNotice,
            previewLoading: this.fsPreviewLoading,
            previewIsImage: this.fsPreviewIsImage,
            previewImageUrl: this.fsPreviewImageUrl,
            mdTheme: this.mdThemeId(),
            loadImageBytes: (src: string) => {
              return this.loadImageBytes(src);
            },
            onNavigate: (dir: string) => {
              this.loadFsDir(dir);
            },
            onOpenFile: (f: string, k: string) => {
              this.openFsFile(f, k);
            },
            onCopyPath: (f: string) => {
              this.copyFsPath(f);
            },
            onCopyContent: (txt: string) => {
              this.copyText(txt, i18nT('代码'));
            },
            onAddToChat: (f: string) => {
              this.addFsToChat(f);
            },
            onClosePreview: () => {
              this.closeFsPreview();
            },
            // P1-1（2026-10-14）：文件面板预览大图点按 ⇒ 全屏查看器（`Lightbox`）——
            // 与聊天图片同一条 `openImage` 通道（:4737 装载 `imagePixel` + 开壳）。
            onOpenImage: (url: string) => {
              void this.openImage(url);
            },
            onRefresh: () => {
              this.loadFsDir(this.fmDir);
            },
            // §21.122bu：**移除**面板内「用 web 文件面板打开」次级入口 —— 用户定向
            // 「一个页面必须只有一个形态，别入口不同展示的不同」⇒ 文件面只保留原生一套
            // （原生是超集：浏览/搜索/预览/加入聊天；web 版此前只是"能力不减"的双开）。
            searching: this.fsSearchActive,
            searchQuery: this.fsSearchQuery,
            searchItems: this.fsSearchItems,
            searchLoading: this.fsSearchLoading,
            searchError: this.fsSearchError,
            onSearch: (q: string) => {
              this.runFsSearch(q);
            },
            onExitSearch: () => {
              this.exitFsSearch();
            },
            showHidden: this.fsShowHidden,
            onToggleHidden: () => {
              this.fsShowHidden = !this.fsShowHidden;
              this.loadFsDir(this.fmDir);
            },
            onClose: () => {
              this.showFiles = false;
            },
          })
        }.width('100%').height('100%')
      }
      // 技能管理（目标④：web 的 `xbot.skill-manager` 插件面板 ⇒ 原生落地）——showSkills/列表全留页面。
      if (this.showSkills) {
        Stack() {
          Row() {
            Blank()
          }.width('100%').height('100%').onClick(() => {
            this.showSkills = false;
          })
          SkillsSheet({
            theme: this.themeName,
            loading: this.skillsLoading,
            error: this.skillsError,
            items: this.skills,
            viewName: this.skillViewName,
            viewText: this.skillViewText,
            viewLoading: this.skillViewLoading,
            mdTheme: this.mdThemeId(),
            fontScale: this.fontScale(),
            wrapCode: this.wrapCode(),
            onToggle: (name: string, on: boolean) => {
              void this.toggleSkill(name, on);
            },
            onOpen: (it: SkillItem) => {
              void this.openSkillView(it);
            },
            onClosePreview: () => {
              this.closeSkillView();
            },
            onRefresh: () => {
              void this.loadSkills();
            },
            onClose: () => {
              this.showSkills = false;
              this.closeSkillView();
            },
          })
        }.width('100%').height('100%')
      }
      // 会话统计面板（内置插件 `xbot.session-stats` 的原生落地）——数据/所有权留页面。
      if (this.showSessionStats) {
        Stack() {
          Row() {
            Blank()
          }.width('100%').height('100%').onClick(() => {
            this.showSessionStats = false;
          })
          SessionStatsSheet({
            theme: this.themeName,
            stats: this.sessUsage,
            user: this.statsUser,
            daily: this.statsDaily,
            buckets: this.statsBuckets,
            granularity: this.statsGranularity,
            loading: this.sessionStatsLoading,
            error: this.sessionStatsError,
            onGranularity: (g: string) => {
              this.setStatsGranularity(g);
            },
            onRetry: () => {
              this.loadSessionStats();
            },
            onClose: () => {
              this.showSessionStats = false;
            },
          })
        }.width('100%').height('100%')
      }
      // AskUser（服务端权威：有 pending 就弹；P2-3 抽出：components/AskUserSheet.ets）
      if (this.askUser !== null) {
        // 键盘让位（⛔ 见 `kbHeightPx` 注释）：AskUser 卡是**居中**的（`SHEET_WIDTH` + 内容高），
        // 键盘弹起时其底部（「其它」输入框 / 提交按钮）会被系统避让**漏掉**（浮层内输入框）⇒ 被盖住。
        // 这里收缩可用区 ⇒ 卡片整体上移。⛔ 包一层全屏 `Stack` **不改变层级语义**：原实现就是根
        // `Stack` 的直系子节点、同为核心居中。
        Stack() {
          AskUserSheet({
            theme: this.themeName,
            questions: this.askUser !== null && this.askUser.questions !== undefined ? this.askUser.questions : [],
            busy: this.askBusy,
            // 派生入参（⛔ 判据同源 `core/msgops`，组件不自造第二套）
            answered: this.askAnswered(),
            allAnswered: askAllAnswered(this.askAnswered()),
            isSelected: (qid: string, label: string) => this.isAskSelected(qid, label),
            onToggleOption: (qid: string, label: string, multi: boolean) => {
              this.toggleAskOption(qid, label, multi);
            },
            setOther: (qid: string, v: string) => {
              this.setAskOther(qid, v);
            },
            readFree: (qid: string) => this.askFreeOf(qid),
            readOther: (qid: string) => this.askOtherOf(qid),
            setFree: (qid: string, v: string) => {
              this.setAskFree(qid, v);
            },
            onSubmit: (cancelled: boolean) => {
              this.submitAsk(cancelled);
            },
          })
        }
        .width('100%').height('100%')
        .padding({ bottom: px2vp(this.kbHeightPx) })
      }
      // 渲染自检（逐构件隔离排查用）
      if (this.showSelfCheck) {
        Stack() {
          Row() {
            Blank()
          }.width('100%').height('100%').onClick(() => {
            this.showSelfCheck = false;
          })
          // 渲染自检（P2 抽出：components/SelfCheckSheet.ets）——取证文本在页面合成。
          SelfCheckSheet({
            theme: this.themeName,
            geoRunning: this.geoRunning,
            auditText: this.auditText(),
            onCollect: () => {
              this.collectAllGeometry();
            },
            onClose: () => {
              this.showSelfCheck = false;
            },
          })
        }.width('100%').height('100%')
      }
      // ⚠️ 三个「从运行面板里开出来的」详情层（后台任务 / 定时任务 / 终端）**刻意**渲染在
      //   `showPanels` 之后 —— ArkUI 的绘制顺序 = build 里的**先后**（后者盖前者）。
      //   ⛔ 2026-10-13 真机实证（本波）：这三层原先排在 `showPanels` **之前** ⇒ 点开「定时」详情后，
      //   运行面板（60% 底部 sheet）**盖住了详情卡的下半屏**（截图：详情只剩标题 + 消息块一半，
      //   「调度/下次运行/目标/ID」全被面板压住）。判据：`cron_detail.test.ts` ⑥q 钉**顺序**。
      // 会话状态（todos / goal / 用量 / cwd）
      if (this.showReview) {
        ReviewSheet({
          turnLabel: this.reviewTurnLabel,
          turnID: this.reviewTurnID,
          files: this.reviewFiles,
          totalAdded: this.reviewTotalAdded,
          totalRemoved: this.reviewTotalRemoved,
          focusPath: this.reviewFocusPath,
          theme: this.themeName,
          draftCommentCount: draftCommentsForTarget(
            this.v6Comments,
            this.reviewTurnID > 0 ? `turn:${this.reviewTurnID}` : '',
          ).length,
          onFetchContext: (turnID: number, path: string): Promise<TurnFileContext> => {
            if (this.store === null) {
              return Promise.resolve({ available: false } as TurnFileContext);
            }
            return this.store.fetchTurnFileContext(turnID, path);
          },
          onRevertFile: (turnID: number, path: string): Promise<boolean> => {
            if (this.store === null) {
              return Promise.resolve(false);
            }
            return this.store.revertTurnFile(turnID, path).then((ok: boolean) => {
              this.toast(ok ? `已回滚 ${path}` : `回滚失败：${path}`);
              return ok;
            });
          },
          onAddCodeComment: async (turnID: number, filePath: string, body: string): Promise<void> => {
            if (this.store === null) {
              return;
            }
            const tid: string = turnID > 0 ? `turn:${turnID}` : 'turn:0';
            const prefix: string = filePath.length > 0 ? `[${filePath}] ` : '';
            await this.store.createV6ReviewComment('code_diff', tid, filePath, 0, 0, `${prefix}${body}`);
            this.v6Comments = this.store.v6Comments.slice();
            this.toast('已暂存代码批注');
          },
          onSubmitCodeComments: async (turnID: number): Promise<void> => {
            if (this.store === null) {
              return;
            }
            const tid: string = turnID > 0 ? `turn:${turnID}` : 'turn:0';
            await this.store.submitV6ReviewComments('code_diff', tid);
            this.v6Comments = this.store.v6Comments.slice();
            this.toast('代码批注已发给 Agent');
          },
          onThresholdBuzz: () => {
            this.buzz(HAPTIC_EVENT_CONFIRM);
          },
          onClose: () => {
            this.showReview = false;
          },
        })
      }
      if (this.showV6Hub) {
        V6HubSheet({
          theme: this.themeName,
          initialTab: this.v6HubTab,
          sessionMode: this.sessionMode,
          loading: this.v6HubLoading,
          statusHint: this.v6HubHint,
          asks: this.v6Asks,
          artifacts: this.v6Artifacts,
          comments: this.v6Comments,
          branches: this.v6Branches,
          sideSessions: this.v6SideSessions,
          currentChatId: this.currentChat,
          onRespondAsk: async (askId: string, action: string, selectedIds: string[], freeText: string): Promise<void> => {
            if (this.store === null) {
              return;
            }
            const res = await this.store.respondV6Ask(askId, action, selectedIds, freeText);
            if (res.dispatchError.length > 0) {
              this.v6HubHint = `回流提示：${res.dispatchError}`;
            }
            this.refreshV6Hub();
          },
          onJumpToSession: (channel: string, chatId: string): void => {
            this.showV6Hub = false;
            void this.switchSession(chatId, channel.length > 0 ? channel : 'web');
          },
          onLoadArtifactDetail: async (artifactId: string): Promise<V6Artifact | null> => {
            if (this.store === null) {
              return null;
            }
            return this.store.fetchV6ArtifactDetail(artifactId);
          },
          onOpenArtifactReader: (artifactId: string): void => {
            this.showV6Hub = false;
            this.openArtifactReader(artifactId);
          },
          onProceedArtifact: async (artifactId: string): Promise<void> => {
            if (this.store === null) {
              return;
            }
            await this.store.proceedV6Artifact(artifactId);
            this.refreshV6Hub();
          },
          onAddArtifactComment: async (artifactId: string, body: string): Promise<void> => {
            if (this.store === null) {
              return;
            }
            await this.store.createV6ReviewComment('artifact', artifactId, '', 0, 0, body);
            this.refreshV6Hub();
          },
          onSubmitArtifactComments: async (artifactId: string): Promise<void> => {
            if (this.store === null) {
              return;
            }
            await this.store.submitV6ReviewComments('artifact', artifactId);
            this.refreshV6Hub();
          },
          onSwitchBranch: async (tenantId: number): Promise<void> => {
            if (this.store === null) {
              return;
            }
            await this.store.switchRewindBranch(tenantId);
            this.showV6Hub = false;
            this.retryLoad();
          },
          onCreateSideQuestion: async (question: string): Promise<void> => {
            if (this.store === null) {
              return;
            }
            const label: string = question.length > 24 ? question.substring(0, 24) : question;
            const createdChatId: string = await this.store.createSideQuestion(label);
            if (createdChatId.length > 0) {
              this.showV6Hub = false;
              const ch: string = this.store.channel.length > 0 ? this.store.channel : 'web';
              await this.switchSession(createdChatId, ch);
              if (this.store !== null && question.trim().length > 0) {
                await this.store.send(question.trim());
              }
            } else {
              this.v6HubHint = '旁白会话创建失败';
            }
          },
          onPromoteSideQuestion: async (chatId: string, label: string): Promise<void> => {
            if (this.store === null) {
              return;
            }
            try {
              await this.store.promoteSideQuestion(chatId, label);
              this.toast('已提升为侧边栏会话');
            } catch {
              this.toast('提升失败');
            }
            this.refreshV6Hub();
          },
          onTogglePlanMode: async (): Promise<void> => {
            if (this.store === null) {
              return;
            }
            const next: string = this.sessionMode === 'plan' ? 'normal' : 'plan';
            this.sessionMode = await this.store.setSessionMode(next);
            this.toast(this.sessionMode === 'plan' ? '已开启 Plan Mode（只读规划）' : '已退出 Plan Mode');
          },
          onRefresh: () => {
            this.refreshV6Hub();
          },
          onClose: () => {
            this.showV6Hub = false;
          },
        })
      }
      if (this.showArtifactReader) {
        ArtifactReaderSheet({
          artifactId: this.activeArtifactId,
          theme: this.themeName,
          mdTheme: this.mdThemeId(),
          fontScaleV: this.fontScale(),
          wrapCodeV: this.wrapCode(),
          artifacts: this.v6Artifacts,
          comments: this.v6Comments,
          onLoadDetail: async (artifactId: string): Promise<V6Artifact | null> => {
            if (this.store === null) {
              return null;
            }
            return this.store.fetchV6ArtifactDetail(artifactId);
          },
          onLoadVersionText: async (artifactId: string, version: number): Promise<string> => {
            if (this.store === null) {
              return '';
            }
            return this.store.fetchV6ArtifactVersionText(artifactId, version);
          },
          onProceed: async (artifactId: string): Promise<void> => {
            if (this.store === null) {
              return;
            }
            await this.store.proceedV6Artifact(artifactId);
            this.refreshV6Hub();
          },
          onAddComment: async (artifactId: string, body: string, fileName: string, version: number): Promise<void> => {
            if (this.store === null) {
              return;
            }
            await this.store.createV6ReviewComment('artifact', artifactId, fileName, 0, 0, body, version);
            this.pushLiveCommentsNow();
          },
          onDeleteComment: async (commentId: string): Promise<void> => {
            if (this.store === null) {
              return;
            }
            await this.store.deleteV6ReviewComment(commentId, 'artifact');
            this.pushLiveCommentsNow();
          },
          onSubmitComments: async (artifactId: string): Promise<void> => {
            if (this.store === null) {
              return;
            }
            await this.store.submitV6ReviewComments('artifact', artifactId);
            this.pushLiveCommentsNow();
          },
          onImage: (src: string): void => {
            this.openImage(src);
          },
          loadImage: (src: string): Promise<ArrayBuffer> => {
            return this.loadImageBytes(src);
          },
          onToast: (msg: string): void => {
            this.toast(msg);
          },
          onClose: (): void => {
            this.showArtifactReader = false;
          },
        })
      }
      if (this.showHandoffSheet) {
        HandoffSheet({
          body: this.handoffSheetBody,
          afterIteration: this.handoffSheetIter,
          timestamp: this.handoffSheetTs,
          theme: this.themeName,
          mdTheme: this.mdThemeId(),
          fontScaleV: this.fontScale(),
          wrapCodeV: this.wrapCode(),
          onToast: (msg: string): void => {
            this.toast(msg);
          },
          onClose: (): void => {
            this.showHandoffSheet = false;
          },
        })
      }
      if (this.showMemory) {
        MemorySheet({
          theme: this.themeName,
          loading: this.memoryLoading,
          items: this.v6Memories,
          onRefresh: () => {
            this.refreshMemories();
          },
          onUpdate: async (id: number, content: string, keywords: string, tags: string, importance: number): Promise<void> => {
            if (this.store === null) {
              return;
            }
            try {
              await this.store.updateMemory(id, content, keywords, tags, importance);
              this.v6Memories = this.store.v6Memories.slice();
            } catch {
              this.toast('更新记忆失败');
            }
          },
          onDelete: async (id: number): Promise<void> => {
            if (this.store === null) {
              return;
            }
            try {
              await this.store.deleteMemory(id);
              this.v6Memories = this.store.v6Memories.slice();
            } catch {
              this.toast('删除记忆失败');
            }
          },
          onClose: () => {
            this.showMemory = false;
          },
        })
      }
      if (this.showStatus) {
        Stack() {
          Row() {
            Blank()
          }.width('100%').height('100%').onClick(() => {
            this.showStatus = false;
    this.showReview = false;
    this.showV6Hub = false;
          })
          // 会话状态面板（P1 抽出为组件：`components/StatusSheet.ets`）——判据仍在页面算，
          // 组件只吃算好的字符串 + 两个回调（弹层开关所有权留在页面，见 core/overlays.topOverlay）。
          StatusSheet({
            theme: this.themeName,
            goalLine: this.goalLine(),
            usageText: usageText(this.usage),
            modelName: this.currentModelName(),
            ctxText: this.ctxText(),
            cwd: this.cwd,
            // 会话信息补全（web `SessionInfo.tsx:48-49/174-176`）：身份字段直接读 store 权威值；
            // 缺失 ⇒ 空串 ⇒ 组件不显示该行（判据仍留本页，组件不算任何东西）。
            sessionId: this.store !== null ? this.store.currentChatId : '',
            channel: this.store !== null ? this.store.channel : '',
            lastActive: formatLastActive(this.currentLastActive()),
            // 订阅（web `SessionInfo.tsx:191-193` 的「订阅」行）：直接读 store 权威值（`get_session_subscription`
            // 的产物，`store.loadSessionSubscription` 落库）；空串 ⇒ 组件不显示该行（判据仍留 store/组件）。
            subscription: this.store !== null ? this.store.sessionSubscription : '',
            onClose: () => {
              this.showStatus = false;
    this.showReview = false;
    this.showV6Hub = false;
            },
            onOpenModel: () => {
              this.anim(() => {
                this.showModel = true;
              });
              // 打开面板即走**既有取数入口**（与失败态「重试」同一个：`reloadModelList`）。
              this.reloadModelList();
              // 思考模式也在此刻读一次（web `ModelSelector` 打开时 `llmSettings.data.thinkingMode` 已在手）。
              void this.loadThinkingMode();
            },
            // 改工作路径：复用页面唯一的 `set_cwd` 写路径（`submitCwd` → `sendSetCwd`）。
            onSubmitCwd: (dir: string) => {
              this.submitCwd(dir);
            },
          })
        }.width('100%').height('100%')
        // 键盘让位（⛔ 见 `kbHeightPx` 注释）：状态面板内的「工作路径」输入框是**浮层内**输入框
        // ⇒ 系统避让不生效 ⇒ 按键盘高度收缩可用区（面板随之整体上移）。
        .padding({ bottom: px2vp(this.kbHeightPx) })
      }
      // 模型 / 上下文上限选择栏
      if (this.showModel) {
        Stack() {
          Row() {
            Blank()
          }.width('100%').height('100%').onClick(() => {
            this.showModel = false;
          })
          this.ModelSheet()
        }.width('100%').height('100%')
        // 键盘让位（⛔ 见 `kbHeightPx` 注释）：模型栏底部有「上下文上限」手输框（浮层内输入框
        // ⇒ 系统避让不生效）⇒ 按键盘高度收缩可用区（栏随之整体上移，输入行不被盖）。
        .padding({ bottom: px2vp(this.kbHeightPx) })
      }
      // 面板（定时任务 / 后台任务 / 子代理 / Runner）
      if (this.showPanels) {
        Column() {
          Blank().layoutWeight(1).width('100%').onClick(() => {
            this.closePanels();
          })
          this.PanelsSheet()
        }.width('100%').height('100%')
        // ⛔ 这里**不加**键盘让位（与本仓"不许死消费"纪律一致）：`PanelsSheet` 切片内
        //    `TextInput|TextArea` 命中 **0** 处（终端 tab 只有列表 + 「＋ 新建」按钮，
        //    真正的输入行在 `TerminalSheet`）⇒ 面板**不可能**与软键盘共存（开面板时
        //    `openPanels()` 已先收键盘）⇒ 加了就是**不可达的死代码**。终端那层已单独处理。
      }
      // ── 运行面板**之上**的三层详情（顺序敏感：后渲染者盖前者，⛔ 别往上挪）──────────
      // 后台任务详情（任务列表点行打开）——用户点名「任务管理做的很差」
      if (this.showTaskDetail) {
        Stack() {
          Row() {
            Blank()
          }.width('100%').height('100%').onClick(() => {
            this.showTaskDetail = false;
          })
          TaskDetailSheet({
            theme: this.themeName,
            title: this.taskDetailTitle,
            statusText: this.taskDetailStatus,
            metaText: this.taskDetailMeta,
            output: this.taskDetailOutput,
            running: this.taskDetailRunning,
            onKill: () => {
              this.killTaskDetail();
            },
            onClose: () => {
              this.showTaskDetail = false;
            },
          })
        }.width('100%').height('100%')
      }
      // 定时任务详情（定时 tab 点行打开）——web `TasksPanel.tsx:120-172` 的展开区对齐：
      // 「调度 / 下次运行 / 目标 / ID(+创建时间)」+ 消息全文（主行 `maxLines(1)` 看不到的那部分）。
      if (this.showCronDetail) {
        Stack() {
          Row() {
            Blank()
          }.width('100%').height('100%').onClick(() => {
            this.showCronDetail = false;
          })
          CronDetailSheet({
            theme: this.themeName,
            message: this.cronDetailMessage,
            schedule: this.cronDetailSchedule,
            nextText: this.cronDetailNext,
            targetText: this.cronDetailTarget,
            createdText: this.cronDetailCreated,
            idText: this.cronDetailId,
            onClose: () => {
              this.showCronDetail = false;
            },
          })
        }.width('100%').height('100%')
      }
      // 终端面板（运行面板 → 「终端」tab 点行/新建 打开）——用户点名「终端做的很差」
      if (this.showTerminal) {
        Stack() {
          Row() {
            Blank()
          }.width('100%').height('100%').onClick(() => {
            this.showTerminal = false;
          })
          TerminalSheet({
            theme: this.themeName,
            tid: this.termTid,
            cwd: this.termCwd,
            baseUrl: this.termBaseUrl(),
            cookie: this.termCookie(),
            onClose: () => {
              this.showTerminal = false;
              // ⛔ 关闭面板 = 销毁 PTY（TerminalSheet.closeSelf 已发 `{"type":"close"}` ⇒ 服务端
              //    `web_pty.go:689` `backend.Close(streamID)`）⇒ 终端条目必须**同步移除**，否则列表残留
              //    "死终端"（PTY 已死，再点开 WS 连不上）。对齐 web `useTerminal.closeTerminal`：
              //    关 tab = 销毁后端 PTY + 从 store 移除 session（不留死条目）。
              void this.closeTerminal(this.termTid);
            },
            // 快赢 1：status 翻转上抛 ⇒ 列表行 tone/文案跟上（此前状态困 sheet 本地 ⇒ 恒灰点）。
            onStatus: (tid: string, st: string, code: number) => {
              this.terminalLive.set(tid, `${st}|${code}`);
            },
          })
        }.width('100%').height('100%')
        // 键盘让位（⛔ 见 `kbHeightPx` 注释）：终端 sheet 是 `.height('82%')` **居中**的，其底部
        // （命令行输入行）会在键盘弹起时被盖住 ⇒ 按键盘高度收缩可用区，sheet 随之整体上移。
        .padding({ bottom: px2vp(this.kbHeightPx) })
      }
      // 原生 Git 面板（抽屉「插件」→ 点 `Git 面板` 行）—— web 内置插件 `xbot.git-fancy` 的落地。
      // ⚠️ **渲染顺序敏感**：必须在 `PanelsSheet()` 与三层详情**之后**（ArkUI 层级 = build 先后；
      //    见 15z13 的「详情被面板盖住」真缺陷）——⛔ 别往上挪。
      if (this.showGit) {
        Stack() {
          Row() {
            Blank()
          }.width('100%').height('100%').onClick(() => {
            this.closeGitPanel();
          })
          GitPanelSheet({
            theme: this.themeName,
            loading: this.gitLoading,
            error: this.gitError,
            headline: gitHeadline(this.gitStatus),
            // 非仓库 ⇒ 组件**不渲染**「工作区变更 / 提交历史」分区骨架（对齐 web
            // `plugins/git-fancy/index.tsx:256`：非仓库时只渲染一句 notice）。
            isRepo: this.gitStatus.repo,
            branch: gitBranchText(this.gitStatus),
            aheadBehind: gitAheadBehindText(this.gitStatus),
            changes: this.gitStatus.changes,
            log: this.gitLog,
            logLoading: this.gitLogLoading,
            hasMore: hasMoreGitLog(this.gitLog),
            mode: this.gitMode,
            diffPath: this.gitDiffPath,
            diffText: this.gitDiffText,
            diffAdds: this.gitDiffAdds,
            diffDels: this.gitDiffDels,
            diffFromCommit: this.gitDiffFromCommit,
            diffLoading: this.gitDiffLoading,
            commitMeta: this.gitCommitMeta,
            commitMessage: this.gitCommitMessage,
            commitFiles: this.gitCommitFiles,
            onClose: () => {
              this.closeGitPanel();
            },
            onRefresh: () => {
              this.loadGitPanel();
            },
            onReadFullFile: async (filePath: string): Promise<string> => {
              const st: ChatStore | null = this.store;
              if (st === null || filePath.length === 0) {
                return '';
              }
              let candidate: string = filePath;
              if (!candidate.startsWith('/') && st.cwd.length > 0) {
                const base: string = st.cwd.endsWith('/') ? st.cwd.slice(0, st.cwd.length - 1) : st.cwd;
                candidate = `${base}/${candidate}`;
              }
              const res = await st.readFs(candidate);
              if (res.isBinary || res.content === undefined) {
                return '';
              }
              return res.content;
            },
            onLoadMore: () => {
              this.loadMoreGitLog();
            },
            // 形态在**切换之前**读：commit 形态里点文件 ⇒ 该提交作用域的 diff。
            onOpenDiff: (path: string) => {
              this.openGitDiff(path, this.gitMode === 'commit' ? this.gitCommitHash : '');
            },
            onOpenCommit: (hash: string) => {
              this.openGitCommit(hash);
            },
            onBack: () => {
              // 来自 web 插件的 diff ⇒ 返回**回 web view**（覆盖层关闭）；否则回原生列表。
              if (this.gitFromWeb) {
                this.closeGitPanel();
              } else {
                this.gitBackToList();
              }
            },
          })
        }
        .width('100%').height('100%')
        // ⛔ **层级**（真机/模拟器实测）：`panelUrl` 的全屏 WebView 在 build 顺序上排在本块**之后**
        // ⇒ 同级 Stack 里它盖住本面板 ⇒ 桥消息到了、状态也设了，**界面毫无反应**。
        // 来自 web 插件的 diff 是**覆盖层**语义（必须盖在 web view 上）⇒ 只在该形态抬高 zIndex，
        // 其它形态保持 0（逐字节维持既有层级，避免影响既有详情/面板）。
        .zIndex(this.gitFromWeb ? 20 : 0)
      }
      // 原生「远程机器」面板（web 内置插件 `xbot.ssh-runner`）——⛔ 渲染顺序同 Git 面板：
      // 必须在各详情 sheet 之后（ArkUI 层级 = build 先后），别往上挪。
      if (this.showSsh) {
        Stack() {
          Row() {
            Blank()
          }.width('100%').height('100%').onClick(() => {
            this.closeSshPanel();
          })
          SshRunnerSheet({
            theme: this.themeName,
            sessionChannel: this.store !== null ? this.store.channel : '',
            sessionChatID: this.store !== null ? this.store.wireChatId() : '',
            sessionReady: this.store !== null && this.store.wireChatId().length > 0,
            callRpc: this.sshRpc(),
            onClose: () => {
              this.closeSshPanel();
            },
          })
        }.width('100%').height('100%')
      }
      // 会话操作菜单（置顶/上移/下移/改名/分支/删除）
      if (this.sessMenuId.length > 0) {
        Column() {
          Blank().layoutWeight(1).width('100%').onClick(() => {
            this.sessMenuId = '';
            this.sessConfirmDelete = '';
          })
          // 会话操作菜单（P2-2 抽出：components/MenuSheets.ets）——判据/flag 留页面，派发走 onItem。
          SessSheet({
            theme: this.themeName,
            title: this.menuLabel(),
            canTop: this.menuCanMove(MOVE_TOP),
            canUp: this.menuCanMove(MOVE_UP),
            canDown: this.menuCanMove(MOVE_DOWN),
            confirmDelete: this.sessConfirmDelete === this.sessMenuId,
            starred: this.isStarredChat(this.sessMenuId),
            archived: this.isArchivedChat(this.sessMenuId),
            onItem: (code: string) => {
              this.onSheetItem(code);
            },
            onClose: () => {
              this.sessMenuId = '';
              this.sessConfirmDelete = '';
            },
          })
        }.width('100%').height('100%')
      }
      // 会话内搜索结果
      if (this.showSearchHits) {
        Column() {
          Blank().layoutWeight(1).width('100%').onClick(() => {
            this.showSearchHits = false;
          })
          // 会话内搜索结果（P2-2 抽出：components/MenuSheets.ets）
          SearchHitsSheet({
            theme: this.themeName,
            hits: this.searchHits,
            onPickHit: (snippet: string) => {
              this.copyText(snippet, i18nT('片段'));
              this.showSearchHits = false;
            },
            onItem: (code: string) => {
              this.onSheetItem(code);
            },
          })
        }.width('100%').height('100%')
      }
      // 长按操作菜单（消息 / 迭代 / 工具 / 链接）——贴底弹出，点空白关闭
      if (this.ctxOpen) {
        Column() {
          Blank().layoutWeight(1).width('100%').onClick(() => {
            this.ctxOpen = false;
          })
          // 长按操作菜单（P2-2 抽出：components/MenuSheets.ets）——ctxKind/links 判据留页面
          ContextSheet({
            theme: this.themeName,
            ctxKind: this.ctxKind,
            links: this.ctxLinks(),
            // 迭代菜单的**空项过滤**（判据 = `core/ctxmenu.iterMenuItems`，对齐 web）
            canIterReply: this.ctxIterCanReply(),
            canIterThinking: this.ctxIterCanThinking(),
            canIterTools: this.ctxIterCanTools(),
            // 用户菜单：**并发编辑互斥**（判据 = `core/ctxmenu.canRewindWhile`；web `UserMessage.tsx:38-39`
            // `editDisabled` = "another message is being edited"）—— 有任一其它消息在编辑 ⇒ 「编辑并重发」置灰。
            canRewind: canRewindWhile(this.rewindEditRowId, this.ctxRowId),
            // **消息（行）**菜单的空项过滤（判据与动作**同源** = `composeCopy(partsForRow(row), …)`
            // 是否非空；项集真源 = `core/ctxmenu.rowMenuItems`）。用户 2026-10-13 亲报
            // 「长按复制会提示没有可复制的内容」—— 长按"最后无正文的助手消息"点「复制回复」即命中。
            canRowReply: this.ctxRowVariantText(COPY_REPLY).length > 0,
            canRowThinking: this.ctxRowVariantText(COPY_THINKING).length > 0,
            canRowTools: this.ctxRowVariantText(COPY_TOOLS).length > 0,
            canRowRaw: this.ctxRowVariantText(COPY_RAW).length > 0,
            // 工具组菜单（`ctxKind === 'tools'`）：逐枚名 + 逐枚"有内容" + 组级拼接是否非空
            toolNames: this.ctxToolNames,
            toolHasText: this.ctxToolHasText,
            toolsAllHasText: this.ctxToolsAllHasText,
            onItem: (code: string) => {
              this.onSheetItem(code);
            },
          })
        }.width('100%').height('100%')
      }
      // 图片查看（E5）：真 @Component `Lightbox`（旧 `@Builder ImageViewer()` 已删 —— 它缺「下滑关闭」
      //   与「按角色分别处置的 press」；容器也从「94%×80% 卡片」改为**全屏浮层**，对齐 web `Lightbox.tsx`）
      // ⛔ 2026-10-17 P0（点图卡死整 App）：`Lightbox.pixel` **不能是 `@Prop`** —— `@Prop` 对对象做
      //   深拷贝（ARKTS-GOTCHAS §3），而 PixelMap 是原生位图；流式期父级每次重渲都会再深拷贝整张
      //   位图 ⇒ UI 线程钉死。改成普通成员后，必须用**互斥分支**在“就绪”那一刻重建组件（普通成员
      //   只在构造时赋值），否则 busy=true 的实例被复用、永远看不到图。
      if (this.imagePixel !== null) {
        Lightbox({
          theme: this.themeName,
          pixel: this.imagePixel,
          busy: false,
          label: '',
          onClose: () => {
            this.closeViewer();
          },
          onSave: () => {
            void this.saveToAlbum();
          },
          onToast: (m: string) => {
            this.toast(m);
          },
        })
      } else if (this.imageBusy) {
        Lightbox({
          theme: this.themeName,
          pixel: null,
          busy: true,
          label: '',
          onClose: () => {
            this.closeViewer();
          },
          onSave: () => {
            void this.saveToAlbum();
          },
          onToast: (m: string) => {
            this.toast(m);
          },
        })
      }
      // ArkWeb 逃生舱（插件 UI / GenUI / 终端 / 编辑器 / 完整 Web UI）
      if (this.panelUrl.length > 0) {
        WebSurface({ url: this.panelUrl, theme: this.themeName, sessionCookie: this.cookie, chatId: this.currentChat, channel: 'web', onOpenDiff: (path: string, commit: string) => {
            // 通用：web 插件请求原生 diff（`{type:'diff', payload:{path,commit}}`）⇒
            // 复用既有原生 diff 面板（覆盖层 ⇒ 返回关掉它回 web view，再返回才退出面板）。
            this.openDiffFromWeb(path, commit);
          }, chromeLabel: this.panelTitle, onBridgeMessage: (m: BridgeMessage) => {
          this.handleBridgeMessage(m);
        }, onOpenView: (viewId: string, title: string, url: string, params: Record<string, string>) => {
          this.routePluginView(viewId, title, url, params);
        }, onOpenExternal: (url: string) => {
          // §21.122b：插件面板/完整 Web UI 里的 `target="_blank"` 外链 ⇒ 系统浏览器。
          this.openUrl(url);
        }, onClipboardWrite: (text: string) => {
          // §21.122d：面板里的「复制」⇒ 宿主代写系统剪贴板（同 §21.122b 的出口收敛思路）。
          this.copyText(text, '');
        }, onDownloadDone: (name: string, path: string) => {
          // §21.122d 余项：全屏 WebView 面板里的页面下载完成 ⇒ 可见反馈（同第一处出口）。
          hilog.info(0x0000, 'XBOT-DL', 'downloaded %{public}s -> %{public}s', name, path);
          this.toast(`已下载 ${name}`);
        }, onHostNav: (ev: HostNavEvent) => {
          // §21.122f：嵌入模式下面板的导航意图（标题 / 就绪握手 / 要求打开文件 ⇒ 原生 UI）。
          this.handleHostNav(ev);
        }, onClose: () => {
          this.panelUrl = '';
        } })
      }
      // 全屏：设置面（`components/SettingsPanel` 的**唯一注入点**；自带 Header/onClose，
      // 页面**不再**自绘头部 —— 否则两个头部、内层是死的）。字段/回调名以组件 `@Prop` 为准。
      if (this.showSettingsPanel) {
        Column() {
          if (this.store !== null) {
            Column() {
              SettingsPanel({
                http: this.store.http,
                theme: this.themeName,
                settings: this.settings,
                // 深链 `settings.open?section=<x>` 指定的初始分区（缺省 = 外观档）
                initialTab: this.settingsInitialTab,
                surfaceWeb: this.useWebUI,
                notifyOn: this.notifyOn,
                // 账号面板的用户名（审计 G1：此前**未透传** ⇒ 账号页永远看不到真实用户名）
                username: this.username,
                // 「开发者 → 导出会话」要会话选择器（`{channel, chat_id}`）；空 ⇒ 按钮禁用
                channel: this.store.channel,
                chatID: this.store.wireChatId(),
                // 「设置 → 开发者 → 应用日志」入口（用户 2026-10-16：日志是纯 debug，收进二级菜单）
                // 先关设置面板再开日志浮层（两个全屏浮层不同时叠加）
                onOpenLog: (): void => {
                  this.showSettingsPanel = false;
                  this.showLog = true;
                  this.logTick++;
                },
                onClose: () => {
                  this.showSettingsPanel = false;
                },
                // 「设置分区加载失败 ⇒ 重试」—— ⛔ 按分区粒度：插件分区重拉**插件目录**，
                //    接 `loadSettings()` 会变成假重试（这正是判据 `settings_error_retry` 钉住的红线）。
                onRetrySettings: (): void => {
                  if (this.store !== null) {
                    void this.store.loadSettings();
                  }
                },
                onRetryPluginCatalog: (): void => {
                  void this.loadPluginCatalog();
                },
                onSetSetting: (key: string, value: string) => {
                  void this.setSetting(key, value);
                },
                onSetSurface: (web: boolean) => {
                  this.setSurface(web);
                },
                onSetNotify: (on: boolean) => {
                  void this.applyNotifyToggle(on);
                },
                onRefresh: () => {
                  const st: ChatStore | null = this.store;
                  if (st !== null) {
                    st.loadSettings().catch(() => {
                      // 有意吞：下拉刷新拉设置失败时保留旧值（下次进设置会再拉），⛔ 不打断下拉手势。
                    });
                  }
                },
              })
            }.width('100%').layoutWeight(1)
          } else {
            Text(i18nT('未连接服务端')).fontSize(FS_CAPTION).fontColor(this.pal().textMuted).padding(SP_4)
          }
        }
        .width('100%').height('100%')
        .backgroundColor(this.pal().appBg)
        // 键盘让位（⛔ 见 `kbHeightPx` 注释）：设置面有 **6 个分区含输入框**（LLM 的 key/URL、
        // 外观、渠道、插件、用户、审计行）——全是**浮层内**输入框 ⇒ 系统避让不生效 ⇒ 底部输入行
        // 会被键盘盖死。按键盘高度收缩可用区（面板内滚动列表随之缩短 ⇒ 输入行可滚进可见区）。
        .padding({ bottom: px2vp(this.kbHeightPx) })
      }
      // 全屏：原生插件目录 + 宿主页（components/PluginHost 的**唯一注入点**，消孤儿）。
      if (this.showPluginHost) {
        Column() {
          Row() {
            Text(i18nT('插件')).fontSize(typeOf('type.headline').size).fontWeight(typeOf('type.headline').weight).fontColor(this.pal().textPrimary).layoutWeight(1)
            // 关闭（页头 X）—— 统一 token + 弱色 role；⚠️ 原实现 `.fontSize(17).padding(SPACE_XS)`
            //   命中盒仅 17+2×8 = 33vp **< 44**（真机可点性不足）⇒ 改真实 44×44 布局盒承载 onClick。
            Row() {
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize(SHEET_ACTION_GLYPH)
                .fontColor([colorOf(this.pal(), 'iconMuted')])
            }
            .width(HIT_TARGET_MIN).height(HIT_TARGET_MIN)
            .justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .accessibilityText(i18nT('关闭'))
            .onClick(() => {
              this.showPluginHost = false;
              this.pluginPageUrl = '';
            })
          }.width('100%').padding({ left: SP_5, right: SP_2, top: SP_3, bottom: SP_1 })

          Column() {
            PluginHost({
              items: this.pluginItems,
              groups: this.pluginGroups,
              theme: this.themeName,
              panelUrl: this.pluginPageUrl,
              panelTitle: this.pluginPageTitle,
              widgetContent: this.widgetContent,
              widgetEvent: this.widgetEvent,
              onOpenPlugin: (p: PluginCatalogItem) => {
                // ⛔ 目录里点卡片/视图行**必须**走同一套通用深链（`pluginOpenTarget`）——
                //    直接载入 `openUrl` 会落到 host 根页（聊天页）=「跑回主界面」（真机实证）。
                // §21.122：插件视图一律 **WebView 直渲**（`xbot_embed=1` ⇒ 原生拦截让路）。
                const t: PluginOpenTarget = pluginOpenTarget(p, this.serverUrl);
                this.pluginPageTitle = t.title;
                this.pluginPageUrl = embedPluginViewLink(t.url);
              },
              onOpenView: (v: PluginViewItem) => {
                // 用户点名了目录里的**具体一行** ⇒ 开那一个 view（`pluginViewTarget`）。
                const t: PluginOpenTarget = pluginViewTarget(v, this.serverUrl);
                this.pluginPageTitle = t.title;
                this.pluginPageUrl = embedPluginViewLink(t.url);
              },
              onNativeView: (viewId: string, title: string, url: string, params: Record<string, string>) => {
                // WebSurface 拦截到插件视图深链导航（`?xbot_view=<viewId>`）⇒ 路由到原生面板。
                this.routePluginView(viewId, title, url, params);
              },
              onOpenExternal: (url: string) => {
                // §21.122b：插件 WebView 里的外链（`target="_blank"`）⇒ 系统浏览器。
                this.openUrl(url);
              },
              onClipboardWrite: (text: string) => {
                // §21.122d：插件 WebView 里的「复制」⇒ 宿主代写系统剪贴板（与面板同一出口）。
                this.copyText(text, '');
              },
              onDownloadDone: (name: string, path: string) => {
                // §21.122d 余项：插件 WebView 里的页面下载完成 ⇒ 可见反馈（同一出口，不另写一套）。
                hilog.info(0x0000, 'XBOT-DL', 'downloaded %{public}s -> %{public}s', name, path);
                this.toast(`已下载 ${name}`);
              },
              onClose: () => {
                this.pluginPageUrl = '';
                this.pluginPageTitle = '';
              },
            })
          }.width('100%').layoutWeight(1)
        }
        .width('100%').height('100%')
        .backgroundColor(this.pal().appBg)
      }

      // ── 应用内开屏（冷启动）—— ⛔ **末子节点**（ArkUI `Stack` **后入子的在上层**：本项目里
      //    `WebSurface` + '切回原生' 悬浮按钮、抽屉 scrim + sheet 都据此"后者在上"）。它要**叠在
      //    内容之上**，故必须放**最后**；放到"LoadingView 之前"（首子节点）会盖在内容**下面**看不到。
      //    只有 `startSplash()` 在**迟滞**（`SPLASH_HYSTERESIS_MS`）到点判定"仍未就绪"才置
      //    `showSplash=true`（快启动 ⇒ 开屏压根不出现，T0 系统开屏直接过渡到主界面）。
      if (this.showSplash) {
        // ⛔ **不传 `theme`**（2026-10-11 真机缺陷修复，方案 (a)「品牌开屏恒深」）：
        //    旧实现把画布绑在可变的 `themeName` 上 ⇒ 浅色用户在同一段展示期间看到画布由深翻白，
        //    且 T0 系统开屏恒深 ⇒ 无论如何都跳变。现 T1 画布/标记**恒定**（`core/splash.splashBrandCanvas`），
        //    与 T0 同色 ⇒ T0→T1 零跳色；T1→T3 由 T2 淡出过渡（渐隐，非硬切）。
        SplashOverlay({
          phase: this.splashPhase,
          theme: this.themeName,
          onDone: () => {
            this.onSplashDone();
          },
          onSkip: () => {
            this.skipSplash();
          },
        })
      }

      // ── 自绘 in-app toast（C4）—— **末子**（`Stack` 后入子的在上层；`hitTestBehavior(None)` 不吃点击）──
      //    可见性 = 状态的函数（`toastVisible`）⇒ 动画被打断也不会"永久不可读"（门禁 ⑨ 的正向形态）。
      if (toastVisible(this.toastState)) {
        Toast({ theme: this.themeName, msg: this.toastState.msg, bottomOffset: this.composerBottomH })
      }

      // ── 应用日志浮层（用户 2026-10-16 要求「给一个看应用日志的窗口」）──────────────
      if (this.showLog) {
        this.LogSheet()
      }
    }
    .width('100%')
    .height('100%')
    .padding({ top: this.safeTop, bottom: this.safeBottom })
    .backgroundColor(this.pal().appBg)
    .id('xbot-root')
  }

  @Builder
  LoadingView() {
    Column() {
      LoadingProgress().width(48).height(48).color(this.pal().accent)
      Text('xbot').fontSize(FS_BOOT_WORDMARK).fontColor(this.pal().textPrimary).margin({ top: SPACE_SM })
    }.width('100%').height('100%').backgroundColor(this.pal().appBg).justifyContent(FlexAlign.Center)
  }

  @Builder
  LoginView() {
    Stack({ alignContent: Alignment.Center }) {
      // ── 深空底：垂直渐变（appBg → surfaceAlt → appBg）—— **仅深色系**（那是深色的设计）──
      // ⛔ 浅色面**不画**：porcelain 下三端 = `#FFFFFF → #F6F6F7 → #FFFFFF`（对比度 ≈1.0，肉眼零差）
      //    ⇒ 纯空转一次全屏渐变，且违 `docs/REDESIGN.md §3.4`"白底不靠渐变立层次"。
      //    白主题的层次由**发丝 + 柔影**给（登录卡的 `surface.card` + `hairlineOf`）。
      //    深浅只经 `isLightPalette(paletteOf(theme))` 判（⛔ 不按主题名硬判）；深色**逐字节不变**。
      if (!isLightPalette(this.pal())) {
        Column()
          .width('100%').height('100%')
          .linearGradient({
            angle: 180,
            colors: [[this.pal().appBg, 0.0], [this.pal().surfaceAlt, 0.52], [this.pal().appBg, 1.0]],
          })
      }
      // ── 顶部光晕：径向 accent 辉光（未来感的来源，纯装饰）──
      Column()
        .width(620).height(620).borderRadius(310)
        .radialGradient({
          center: ['50%', '50%'],
          radius: 310,
          colors: [[this.eff().glowSoft, 0.0], [this.pal().transparent, 1.0]],
        })
        .offset({ y: -300 })

      // ── 玻璃表单卡 ──
      Column({ space: SP_2 }) {
        // 应用徽标：ArkUI 的 `linearGradient` 是 **CommonAttribute 的背景渐变**（≈ backgroundImage），
        // 与 `fontColor` 无关（ArkUI 没有 gradient-text）⇒ 渐变必须放在**容器**上，文字用纯色前景。
        // 原写法把 Text 的背景刷成紫渐变、且无 borderRadius ⇒ 真机上是"直角紫方块"
        // （见 docs/ARKTS-GOTCHAS.md 批次 14）。此处改为有意的应用徽标（squircle 观感）。
        //
        // ⛔ 浅色面**不是**彩色渐变牌（`docs/REDESIGN.md §3.4`：白底靠"发丝 + 柔影"立层次，
        //    禁彩色渐变当"牌"）—— porcelain 下 `gradientFrom/To` = `#0071E3→#0066CC`，刷在纯白上
        //    就是"一块蓝渐变牌"，与极简白的气质冲突。⇒ 浅色面改 **中性面（`surface.card` = 白）
        //    + 结构性发丝（`hairlineOf`）+ 柔影**，glyph 用**本主题品牌色**（`brandAccentFor(p)`，
        //    porcelain = Apple Blue `#0071E3`，即浅色面"标记色"口径，见 `docs/BRAND.md §12.1`/①）。
        // 深色面**逐字节不变**（品牌渐变 + `onAccent` glyph + `glassBorder`）。
        // 深浅只经 `isLightPalette(paletteOf(theme))` 判（⛔ 不按主题名硬判）。
        if (isLightPalette(this.pal())) {
          // V5 雕塑感品牌徽章（浅色面：中性圆角方卡 + 几何星标 + 品牌字标；满足 porcelain_login 全部契约）
          Column({ space: 10 }) {
            Stack() {
              Column() {
                SymbolGlyph($r('sys.symbol.star_fill'))
                  .fontSize(34)
                  .fontColor([brandAccentFor(this.pal())])
              }
              .width(76).height(76)
              .borderRadius(22)
              .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
              .border({ width: STROKE_HAIRLINE, color: hairlineOf(this.pal()) })
              .shadow({ radius: shadowRadiusOf(this.pal(), 'hero'), color: shadowColorOf(this.pal(), 'raised'), offsetX: 0, offsetY: 10 })
              .justifyContent(FlexAlign.Center)
            }
            .width(76).height(76)
            .borderRadius(22)
            .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
            .shadow({ radius: this.contactLayer('hero').radius, color: this.contactLayer('hero').color, offsetX: 0, offsetY: this.contactLayer('hero').offsetY })
            Text('xbot').fontSize(FS_BRAND_WORDMARK).fontWeight(typeOf('type.headline').weight)
              .fontColor(brandAccentFor(this.pal()))
              .letterSpacing(1.2)
          }
          .alignItems(HorizontalAlign.Center)
        } else {
          // V5 雕塑感品牌徽章（深色面：品牌渐变方卡 + 几何星标 + 字标；满足 porcelain_login 全部契约）
          Column({ space: 10 }) {
            Column() {
              SymbolGlyph($r('sys.symbol.star_fill'))
                .fontSize(34)
                .fontColor([this.pal().onAccent])
            }
            .width(76).height(76)
            .borderRadius(22)
            .linearGradient({
              angle: 135,
              colors: [[this.eff().gradientFrom, 0.0], [this.eff().gradientTo, 1.0]],
            })
            .border({ width: 1, color: this.eff().glassBorder })
            .shadow({ radius: shadowRadiusOf(this.pal(), 'hero'), color: shadowColorOf(this.pal(), 'raised'), offsetX: 0, offsetY: 10 })
            .justifyContent(FlexAlign.Center)
            Text('xbot').fontSize(FS_BRAND_WORDMARK).fontWeight(typeOf('type.headline').weight)
              .fontColor(this.pal().onAccent)
              .letterSpacing(1.2)
          }
          .alignItems(HorizontalAlign.Center)
        }
        Text(i18nT('连接你的 xbot 服务端 · 原生鸿蒙客户端'))
          .fontSize(FS_CAPTION).fontColor(this.pal().textMuted)
          .margin({ bottom: SP_4 })

        Row({ space: SPACE_XS }) {
          TextInput({ placeholder: i18nT('服务端地址，如 192.168.1.10:16000'), text: this.serverUrl })
            .onChange((v: string) => {
              this.serverUrl = v;
              this.testMsg = '';
            })
            .placeholderColor(this.pal().textMuted)
            .backgroundColor(this.eff().glassBg).fontColor(this.pal().textPrimary)
            .constraintSize({ minHeight: 48 }).borderRadius(R_XL)
            .border({ width: 1, color: this.eff().glassBorder })
            .padding({ left: SP_3, right: SP_3 })
            .layoutWeight(1)

          Button(this.testing ? '测试中…' : '测试连接')
            .constraintSize({ minHeight: 48 })
            .padding({ left: SPACE_SM, right: SPACE_SM })
            .fontSize(FS_CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.pal().textSecondary)
            .backgroundColor(this.eff().glassBg)
            .borderRadius(R_XL)
            .border({ width: 1, color: this.eff().glassBorder })
            .stateStyles({ pressed: { .opacity(0.6) }, normal: { .opacity(1) } })
            .onClick(() => {
              this.testConnection();
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // 最近用过的地址（一点即填，省得重打 IP）
        if (this.recentServers.length > 0) {
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.recentServers, (u: string) => {
              Text(u)
                .fontSize(FS_CAPTION).fontColor(this.pal().accentSoft)
                .padding({ left: SP_2, right: SP_2, top: SP_1, bottom: SP_1 })
                .margin(SP_1)
                .backgroundColor(this.eff().glassBg).borderRadius(R_MD)
                .border({ width: 1, color: this.eff().glassBorder })
                .stateStyles({ pressed: { .opacity(0.6) }, normal: { .opacity(1) } })
                .onClick(() => {
                  this.serverUrl = u;
                  this.testMsg = '';
                })
            }, (u: string) => u)
          }
          .width('100%')
        }

        if (this.testMsg.length > 0) {
          Text(this.testMsg).fontSize(FS_CAPTION)
            .wordBreak(WordBreak.BREAK_ALL)
            .fontColor(this.testMsg.startsWith('连接成功') ? this.pal().successText : this.pal().warn)
            .width('100%')
        }

        TextInput({ placeholder: i18nT('用户名'), text: this.username })
          .onChange((v: string) => {
            this.username = v;
          })
          .placeholderColor(this.pal().textMuted)
          .backgroundColor(this.eff().glassBg).fontColor(this.pal().textPrimary)
          .constraintSize({ minHeight: 48 }).borderRadius(R_XL)
          .border({ width: 1, color: this.eff().glassBorder })
          .padding({ left: SP_3, right: SP_3 })
        TextInput({ placeholder: i18nT('密码') })
          .type(InputType.Password)
          .onChange((v: string) => {
            this.password = v;
          })
          .placeholderColor(this.pal().textMuted)
          .backgroundColor(this.eff().glassBg).fontColor(this.pal().textPrimary)
          .constraintSize({ minHeight: 48 }).borderRadius(R_XL)
          .border({ width: 1, color: this.eff().glassBorder })
          .padding({ left: SP_3, right: SP_3 })
        Text(`演示账号：${DEMO_USERNAME} / ${DEMO_PASSWORD}`)
          .fontSize(FS_CAPTION).fontColor(this.pal().textMuted).width('100%')

        if (this.errMsg.length > 0) {
          Text(this.errMsg).fontSize(FS_CAPTION).fontColor(this.pal().dangerText).width('100%')
            .wordBreak(WordBreak.BREAK_ALL)
        }

        // 主 CTA：渐变 + 光晕
        // G1（加性多层柔影）：外层 `Stack` 承载贴合层 near；按钮保留原 far（offsetY 6 逐字节不变）。
        Stack() {
          Button(i18nT('登录')).width('100%').constraintSize({ minHeight: 50 })
            .fontSize(FS_TITLE).fontWeight(typeOf('type.subhead').weight)
            .borderRadius(R_XL)
            .fontColor(this.pal().onAccent)
            .backgroundColor(this.pal().accent)
            .linearGradient({
              angle: 135,
              colors: [[this.eff().gradientFrom, 0.0], [this.eff().gradientTo, 1.0]],
            })
            .shadow({ radius: shadowRadiusOf(this.pal(), 'raised'), color: shadowColorOf(this.pal(), 'raised'), offsetX: 0, offsetY: 6 })
            .stateStyles({ pressed: { .opacity(0.78).scale({ x: 0.985, y: 0.985 }) }, normal: { .opacity(1).scale({ x: 1, y: 1 }) } })
            .onClick(() => {
              this.doLogin();
            })
        }
        .width('100%')
        .borderRadius(R_XL)
        .backgroundColor(this.pal().accent)
        .shadow({ radius: this.contactLayer('raised').radius, color: this.contactLayer('raised').color, offsetX: 0, offsetY: this.contactLayer('raised').offsetY })
        .margin({ top: SP_2 })
        // 次 CTA：幽灵按钮
        Button(i18nT('注册（仅服务端允许时）')).width('100%').constraintSize({ minHeight: 44 })
          .fontSize(FS_BODY)
          .fontColor(this.pal().textSecondary)
          .backgroundColor(Color.Transparent)
          .borderRadius(R_XL)
          .border({ width: 1, color: this.eff().glassBorder })
          .stateStyles({ pressed: { .opacity(0.6) }, normal: { .opacity(1) } })
          .onClick(() => {
            this.doRegister();
          })
        // 无需登录/无需网络：直接打开渲染自检页（截图发我即可定位构件级问题）
        Text(i18nT('渲染自检（排查渲染问题用）'))
          .fontSize(FS_CAPTION).fontColor(this.pal().accentSoft)
          .margin({ top: SP_3 })
          .stateStyles({ pressed: { .opacity(0.6) }, normal: { .opacity(1) } })
          .onClick(() => {
            this.showSelfCheck = true;
          })
      }
      .constraintSize({ maxWidth: 460 })
      .padding(SP_6)
      .borderRadius(R_2XL)
      .backgroundColor(this.eff().glassBg)
      .backgroundBlurStyle(BlurStyle.Thin, { colorMode: this.glassMode() })
      .border({ width: 1, color: this.eff().glassBorder })
      .shadow({ radius: shadowRadiusOf(this.pal(), 'panel'), color: this.eff().elev3, offsetX: 0, offsetY: 12 })
      .margin({ left: SP_4, right: SP_4 })
      .id('xbot-login')
    }
    .width('100%').height('100%')
  }

  /**
   * rewind 编辑态提示条。
   *
   * 无参 `@Builder`（读 `this` 状态）—— 满足"带参全局 @Builder 的子树不随参数重建"纪律：
   * 提示条的显隐由外层 `if (this.rewindEditRowId.length > 0)` 控制，@Builder 内不含会变参数。
   */
  @Builder
  RewindEditBar() {
    Row({ space: SP_2 }) {
      SymbolGlyph($r('sys.symbol.square_and_pencil')).fontSize(ICON_MD).fontColor([this.pal().warn])
      Text(i18nT('编辑并重发：将回退此消息及其后的回复'))
        .fontSize(FS_CAPTION).fontColor(this.pal().warn).layoutWeight(1)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(i18nT('取消')).fontSize(FS_CAPTION).fontColor(this.pal().textSecondary)
        .padding({ left: SP_2, right: SP_2, top: SPACE_XXS, bottom: SPACE_XXS })
        .stateStyles({ pressed: { .opacity(0.6) }, normal: { .opacity(1) } })
        .onClick(() => {
          this.cancelRewindEdit();
        })
    }
    .width('100%')
    .padding({ left: SP_2, right: SP_1, top: 6, bottom: 6 })
    .backgroundColor(withAlpha(this.pal().warn, 0.08))
    .borderRadius(R_MD)
    .border({ width: 1, color: withAlpha(this.pal().warn, 0.35) })
    .margin({ left: SP_3, right: SP_3, top: SP_2 })
  }

  /**
   * 骨架屏的**一行**（静态：两段占位条宽比）。
   *
   * ⛔ 这里刻意**不用 `ForEach`**（性能预算 ⑦：`ForEach(` 是全仓硬上限，只有 4 行的**静态**
   *    装饰性骨架不值得占一个"动态列表站点"）。参数是**编译期字面量**（`'72%'/'46%'`…），
   *    不会变 ⇒ 用带参 `@Builder` 完全安全（"带参子树不随参数重建"的坑只在参数会变时成立）。
   */
  @Builder
  SkeletonRow(w1: string, w2: string) {
    Row({ space: 8 }) {
      Row().width(26).height(26).borderRadius(26 / 2).backgroundColor(this.pal().surfaceHi)
      Column({ space: 6 }) {
        Row().width(w1).height(10)
          .backgroundColor(this.pal().surfaceHi).borderRadius(5)
        Row().width(w2).height(10)
          .backgroundColor(this.pal().surfaceHi).borderRadius(5)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.width('100%')
  }

  /** 首次挂载 List 时的起始索引：默认跟底且不在历史碎片窗口时直接落在末项，避免冷启动首帧停在顶部 index 0。 */
  private initialListIndex(): number {
    if (!this.followBottom || this.hasNewer || this.jumpingOutline) {
      return 0;
    }
    const busyPlaceholder: boolean = showsBusyPlaceholder(this.busySignals());
    const liveRows: number = this.hasLiveRow ? 1 : 0;
    const runwayRows: number = this.runwayTargetH() > 0 ? 1 : 0;
    const total: number = listItemCount(this.hasHeadItem(), busyPlaceholder,
      this.rowDs.count(), liveRows) + runwayRows;
    return Math.max(0, total - 1);
  }

  /**
   * List 首次挂载（冷启动 / 登录后 / 切回原生）时的底部落位：
   *   `bootstrap()` 里 `openSession()` 先于 `this.booted = true` 跑完，当时 List 尚未挂载，
   *   `syncFrom` 的 `scrollEdge(Edge.Bottom)` 会静默落空。因此在 List `.onAppear()` 与
   *   `booted = true` 后补打一次落底 + 两次布局稳定校准（仅在用户仍在 followBottom 时执行，
   *   绝不影响回前台时用户手动停留在历史中部的视角）。
   */
  private snapToBottomOnMount(): void {
    if (!this.followBottom || this.hasNewer || this.jumpingOutline || this.rows.length === 0) {
      return;
    }
    this.suppressAutoPageUntilMs = Math.max(this.suppressAutoPageUntilMs, Date.now() + 800);
    const pinBottom = (): void => {
      if (!this.followBottom || this.hasNewer || this.jumpingOutline
        || this.userTouchActive || this.userScrolling) {
        return;
      }
      try {
        this.listScroller.scrollEdge(Edge.Bottom);
      } catch (_e) {
        // 首帧尚未完成挂载
      }
    };
    pinBottom();
    delay(() => { pinBottom(); }, 40);
    delay(() => { pinBottom(); }, 160);
  }

  @Builder
  ChatView() {
    Column() {
      // V6 极简通透顶栏：去掉全部方框底托，字形悬浮于纯净画布（对标 Apple / Claude iOS）
      Row({ space: SPACE_HAIR }) {
        Row() {
          SymbolGlyph($r('sys.symbol.line_3_horizontal'))
            .fontSize(21)
            .fontColor([this.barTint('primary')])
        }
        .width(HIT_TARGET_MIN).height(HIT_TARGET_MIN)
        .justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
        .borderRadius(RADIUS_CHIP)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText(i18nT('打开侧栏'))
        .onClick(() => {
          this.openDrawer();
        })
        Column({ space: 2 }) {
          Text(this.currentChat.length > 0 ? this.labelOf(this.currentChat) : 'xbot')
            .fontSize(FS_TITLE).fontWeight(FontWeight.Medium)
            .fontColor(this.barTint('primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: '100%' })
          Row({ space: 5 }) {
            Row().width(5).height(5).borderRadius(RADIUS_FULL)
              .animation(animBase())
              .backgroundColor(this.busy ? this.barTint('accent') : this.barTint('success'))
            Text(this.headerStatusText())
              .fontSize(typeOf('type.micro').size)
              .animation(animBase())
              .fontColor(this.busy ? this.barTint('accentSoft') : this.barTint('textMuted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: '94%' })
          }
          .padding({ top: 1, bottom: 2 })
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .onClick(() => {
            this.anim(() => {
              this.showStatus = true;
            });
          })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        .padding({ left: SPACE_XXS })

        if (this.iterStatsBadge.length > 0) {
          Text(this.iterStatsBadge)
            .fontSize(typeOf('type.micro').size)
            .fontWeight(typeOf('type.micro').weight)
            .fontFamily('monospace')
            .fontColor(colorOf(this.pal(), 'successText'))
            .padding({ left: SPACE_XS, right: SPACE_XS, top: 2, bottom: 2 })
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ right: SPACE_HAIR })
        }

        // 右侧常驻三键：无方框极简悬浮图标（44×44 真实热区），仅在后台任务活跃时点亮小圆点
        Row() {
          Stack({ alignContent: Alignment.TopEnd }) {
            SymbolGlyph($r('sys.symbol.list_bullet'))
              .fontSize(20)
              .fontColor([this.dynamicIslandText().length > 0 ? this.barTint('accentSoft') : this.barTint('secondary')])
            if (this.dynamicIslandText().length > 0) {
              Row()
                .width(6).height(6).borderRadius(RADIUS_FULL)
                .backgroundColor(this.barTint('running'))
                .offset({ x: 3, y: -3 })
            }
          }
        }
        .width(HIT_TARGET_MIN).height(HIT_TARGET_MIN)
        .justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
        .borderRadius(RADIUS_CHIP)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText(i18nT('运行面板：定时任务、后台任务、子代理、Runner、终端'))
        .onClick(() => {
          this.openPanels();
        })

        Row() {
          SymbolGlyph($r('sys.symbol.puzzle'))
            .fontSize(20)
            .fontColor([this.barTint('secondary')])
        }
        .width(HIT_TARGET_MIN).height(HIT_TARGET_MIN)
        .justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
        .borderRadius(RADIUS_CHIP)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText(i18nT('插件与 Web UI：插件目录、宿主页、完整 Web UI'))
        .onClick(() => {
          this.openPlugins();
        })

        Row() {
          SymbolGlyph($r('sys.symbol.folder'))
            .fontSize(20)
            .fontColor([this.barTint('secondary')])
        }
        .width(HIT_TARGET_MIN).height(HIT_TARGET_MIN)
        .justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
        .borderRadius(RADIUS_CHIP)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText(i18nT('文件管理：原生文件面板（浏览/搜索/预览/加入聊天）'))
        .onClick(() => {
          this.openFiles();
        })
      }
      .width('100%').constraintSize({ minHeight: 54 }).padding({ left: SPACE_XXS, right: SPACE_XXS })
      .backgroundColor(this.pal().appBg)
      .borderWidth({ bottom: STROKE_HAIRLINE }).borderColor(this.barTint('rule'))
      .id('xbot-header')

      // v6 极简状态条：子代理返回父会话 / 待决策 Ask / 产物 / Plan Mode 一键直达
      if (this.isSubAgentChat() || this.v6Asks.length > 0 || this.v6Artifacts.length > 0 || this.sessionMode === 'plan') {
        Row({ space: SPACE_XS }) {
          if (this.isSubAgentChat()) {
            Row({ space: 2 }) {
              SymbolGlyph($r('sys.symbol.chevron_left'))
                .fontSize(11)
                .fontColor([this.barTint('accent')])
              Text('返回父会话')
                .fontSize(typeOf('type.micro').size)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.barTint('accent'))
            }
            .height(26)
            .padding({ left: SPACE_XS, right: SPACE_XS })
            .borderRadius(RADIUS_PILL)
            .border({ width: STROKE_HAIRLINE, color: this.barTint('rule') })
            .alignItems(VerticalAlign.Center)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .onClick(() => {
              const parsed: ParsedAgentChatID | undefined = parseAgentChatID(this.currentChat);
              if (parsed !== undefined && parsed.parentChatID.length > 0) {
                this.switchSession(parsed.parentChatID, parsed.parentChannel.length > 0 ? parsed.parentChannel : 'web');
              }
            })
          }
          if (this.sessionMode === 'plan') {
            Row() {
              Text('Plan Mode')
                .fontSize(typeOf('type.micro').size)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.barTint('accent'))
            }
            .height(26)
            .padding({ left: SPACE_XS, right: SPACE_XS })
            .borderRadius(RADIUS_PILL)
            .border({ width: STROKE_HAIRLINE, color: this.barTint('accent') })
            .alignItems(VerticalAlign.Center)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .onClick(() => {
              this.openV6Hub(0);
            })
          }
          if (this.v6Asks.length > 0) {
            Row() {
              Text(`${this.v6Asks.length} 待决策`)
                .fontSize(typeOf('type.micro').size)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.barTint('accent'))
            }
            .height(26)
            .padding({ left: SPACE_XS, right: SPACE_XS })
            .borderRadius(RADIUS_PILL)
            .border({ width: STROKE_HAIRLINE, color: this.barTint('accent') })
            .alignItems(VerticalAlign.Center)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .onClick(() => {
              this.openV6Hub(0);
            })
          }
          if (this.v6Artifacts.length > 0) {
            Row() {
              Text(`${this.v6Artifacts.length} 产物`)
                .fontSize(typeOf('type.micro').size)
                .fontColor(this.barTint('secondary'))
            }
            .height(26)
            .padding({ left: SPACE_XS, right: SPACE_XS })
            .borderRadius(RADIUS_PILL)
            .border({ width: STROKE_HAIRLINE, color: this.barTint('rule') })
            .alignItems(VerticalAlign.Center)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .onClick(() => {
              this.openV6Hub(1);
            })
          }
          Blank().layoutWeight(1)
          Row() {
            Text('工作台')
              .fontSize(typeOf('type.micro').size)
              .fontColor(this.barTint('secondary'))
          }
          .height(26)
          .padding({ left: SPACE_XS, right: SPACE_XS })
          .borderRadius(RADIUS_PILL)
          .border({ width: STROKE_HAIRLINE, color: this.barTint('rule') })
          .alignItems(VerticalAlign.Center)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .onClick(() => {
            this.openV6Hub(0);
          })
        }
        .width('100%')
        .padding({ left: SPACE_SM, right: SPACE_SM, top: 4, bottom: 4 })
        .border({ width: { bottom: STROKE_HAIRLINE }, color: this.barTint('rule') })
        .alignItems(VerticalAlign.Center)
      }

      // 加载失败且列表为空 ⇒ 明确提示 + 重试（网络/代理故障时界面必须自解释）
      if (this.rows.length === 0 && this.loadErr.length > 0) {
        Column({ space: 8 }) {
          Text(loadErrTitle(this.loadErr)).fontSize(typeOf('type.callout').size).fontColor(this.pal().dangerText)
          Text(this.loadErr).fontSize(typeOf('type.caption').size).fontColor(this.pal().textSecondary)
            .maxLines(4).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(loadErrHint(this.loadErr))
            .fontSize(typeOf('type.caption').size).fontColor(this.pal().textMuted).maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          // 判据与标题同一处：401 给「重新登录」，其余给「重试」
          Button(needsRelogin(this.loadErr) ? '重新登录' : (needsSessionRefresh(this.loadErr) ? '刷新会话列表' : '重试'))
            .constraintSize({ minHeight: HIT_TARGET_MIN }).backgroundColor(this.pal().accent).onClick(() => {
              if (needsRelogin(this.loadErr)) {
                this.handleAuthExpired();
              } else if (needsSessionRefresh(this.loadErr)) {
                this.recoverMissingSession();
              } else {
                this.retryLoad();
              }
            })
        }
        .width('100%').padding(SPACE_MD).alignItems(HorizontalAlign.Start)
        .backgroundColor(this.pal().surfaceAlt).borderRadius(10).margin({ left: SPACE_SM, right: SPACE_SM, top: SPACE_SM })
      }

      // 空态：没有消息、没有错误、也不在跑 —— 给友好的起步引导（而不是一片黑洞）。
      // 末项 `!showsHistorySkeleton(...)` 保证与骨架屏**互斥**（二者都是 rows===0 布局，
      // 判据重叠时会同时渲染 ⇒ 真机走查见过「星形 + 开始对话 + 4 行灰条」并存）。
      // ⚠️「在跑」判据必须与 busy 占位符**同源**（`busyNow(busySignals())`）—— 此前用原始
      //    `!this.busy`（仅本地事件驱动）⇒ 服务端已 running 但本地事件未到时，空态与占位符
      //    **都可能不显示**（不变量被破坏，见 `docs/REDESIGN-INPUT-STATES.md §F2`）。
      if (this.rows.length === 0 && this.loadErr.length === 0 && !busyNow(this.busySignals())
        && !this.loadingMore && this.currentChat.length > 0
        && !this.isSubAgentChat()          // ⛔ 子代理会话**不**走通用「开始对话」空态（走下方专属空态）
        && !this.splashUp()                // ⛔ splash 期间不渲染空态（用户 2026-10-16：同屏「开始对话」+「加载中」矛盾）
        && !showsHistorySkeleton(this.historyLoading, this.rows.length)) {
        Column({ space: SP_2 }) {
          Stack({ alignContent: Alignment.Center }) {
            if (!isLightPalette(this.pal())) {
              Column()
                .width(84).height(84).borderRadius(42)
                .radialGradient({
                  center: ['50%', '50%'],
                  radius: 42,
                  colors: [[this.eff().glow, 0.0], [this.pal().transparent, 1.0]],
                })
                .opacity(1)
            } else {
              Column()
                .width(64).height(64).borderRadius(32)
                .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
                .border({ width: STROKE_HAIRLINE, color: this.barTint('rule') })
                .shadow({
                  radius: shadowRadiusOf(this.pal(), 'card'),
                  color: elevationColorOf(this.pal(), ELEV_RAISED),
                  offsetX: 0, offsetY: 2,
                })
            }
            SymbolGlyph($r('sys.symbol.star_fill')).fontSize(34).fontColor([this.pal().accent])
          }
          .width(84).height(84)
          Text(i18nT('开始对话')).fontSize(FS_HERO).fontWeight(typeOf('type.subhead').weight)
            .fontColor(this.pal().textPrimary)
          Text(i18nT('直接说需求；也可以用 / 选命令、@ 提文件、加附件'))
            .fontSize(FS_CAPTION).fontColor(this.pal().textMuted).textAlign(TextAlign.Center)
            .padding({ left: SP_8, right: SP_8, bottom: SP_2 })
          WelcomePromptDeck({
            theme: this.themeName,
            onPickPrompt: (prompt: string) => {
              this.draft = prompt;
              focusControl.requestFocus(COMPOSER_INPUT_ID);
            },
          })
        }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        .id('xbot-empty-state')
      }

      // ── 子代理会话的**专属空态**（与上面通用空态互斥）──
      // ⚡ 2026-10-20：子代理会话现在通过 RPC `get_agent_session_dump` / `get_session_messages`
      //   加载历史内容（对齐 web `useChatMessages.ts:489-522`）。空态只在**历史加载完成且确实无内容**
      //   时显示（不再无条件显示"没有历史"）。
      if (this.rows.length === 0 && this.loadErr.length === 0 && this.currentChat.length > 0
        && !this.loadingMore && this.isSubAgentChat()
        && !this.historyLoading && !showsHistorySkeleton(this.historyLoading, this.rows.length)) {
        this.PanelEmpty($r('sys.symbol.person_2'), '子代理会话',
          '此子代理暂无历史记录')
      }

      // ── ③ 切会话加载 splash（用户 2026-10-14 要求）──────────────────────────────────
      // 只在 `switchSession()` 的**真网络等待**路径上出现（`!alreadyOpen` ⇒ 拉会话列表 + history），
      // 拉完（或失败）立刻撤 ⇒ 静息态恒不可见（失败方向安全）。
      // ⛔ 用户 2026-10-16 亲报「只有个光球+加载中、还没竖直居中、丑的要死」+「加载完毕后光球
      //   消失比黑色遮罩慢」⇒ 三处修：
      //   ① **不与冷启动遮罩叠**（`!this.showSplash`）：冷启动时 `openSession` 也会置 switchSplash，
      //      两层叠 ⇒ 冷遮罩先撤、本层后撤 = 「光球比遮罩慢」。冷启动由 `SplashOverlay` 全权承担。
      //   ② **真·竖直居中**：`layoutWeight(1)` 占满剩余区 + 内容居中（原先 `padding top` 顶在顶部）。
      //   ③ **加元素**：品牌标记 + 主文案 + 副文案（不再只有一个 spinner + 一行字）。
      //   同帧互斥：骨架屏/空态在 switchSplash 期间一律让位（只留本层，见下方骨架屏闸门）。
      if (this.switchSplash && !this.showSplash) {
        SessionLoadingSplash({ theme: this.themeName })
      }

      // 骨架屏：**只在"正在拉历史且还没有任何行"时**出现（判据在 `core/indicators.ets`，
      // 可脱机单测）。⛔ 曾经写成 `!historyLoading`（与 `BusySignals.loading` 契约相反）
      // ⇒ 空会话上骨架屏永久残留，且与下方空态同时渲染（真机走查抓到）。
      // ⚡ 2026-10-20：移除 `!this.switchSplash` 互斥——splash 不再全屏遮挡，
      //   骨架屏与 splash 可共存（splash 在顶部转圈，骨架屏在下方占位）。
      if (showsHistorySkeleton(this.historyLoading, this.rows.length) && this.currentChat.length > 0
        && !this.switchSplash) {
        Column({ space: 10 }) {
          this.SkeletonRow('72%', '46%')
          this.SkeletonRow('54%', '64%')
          this.SkeletonRow('72%', '46%')
          this.SkeletonRow('54%', '64%')
        }
        .width('100%').layoutWeight(1).padding({ left: SPACE_XXS, right: SPACE_XXS, top: SPACE_SM })
        .id('xbot-skeleton')
      }

      // 消息列表 —— 顶部**只有**「更早」这一类指示器（自动触发，不可点），保证其上方没有任何消息行。
      // ⚠️ 与两个**行内**「更早」哨兵（`components/MessageRow` 的「更早的 N 个区域」/「更早的 N 个
      //    迭代块」）**同一视觉语言**（用户 2026-10-14 亲报「怎么搞这么多不同的加载提示」）：
      //    同为 `chevron_up`(12) + `iconMuted` + `FS_META` + `textMuted` + 居中恒定行高。
      //    ⇒ 三处读起来是**同一套控件在不同层级**（历史行 / 区域 / 迭代块），而不是三种不同的加载器。
      //    加载中态也收敛为同一形态：**同一行**换成 spinner + 「正在加载更早…」（与行内的
      //    「正在加载更多…」同款），而不是另起一种排版。
      Stack({ alignContent: Alignment.TopEnd }) {
      List({ scroller: this.listScroller, initialIndex: this.initialListIndex() }) {
        if (this.hasHeadItem()) {
          ListItem() {
            Row({ space: 6 }) {
              if (this.loadingMore) {
                LoadingProgress().width(13).height(13).color(this.pal().textMuted)
                Text(i18nT('正在加载更早…')).fontSize(FS_META).fontColor(this.pal().textMuted)
              } else {
                SymbolGlyph($r('sys.symbol.chevron_up')).fontSize(12)
                  .fontColor([colorOf(this.pal(), 'iconMuted')])
                Text(this.hasMore ? i18nT('更早的历史消息') : i18nT('已到最早'))
                  .fontSize(FS_META).fontColor(this.pal().textMuted)
              }
            }
            .width('100%').height(MSG_BLOCK_SENTINEL_H).justifyContent(FlexAlign.Center)
            .onClick(() => {
              // 兜底：万一自动触发没打到（例如列表未滚动），点一下也能放开窗口
              if (hiddenRowCount(this.rows.length, this.rowLimit) > 0) {
                this.widenRowWindow();
              } else if (!this.loadingMore && this.hasMore) {
                this.loadMore();
              }
            })
          }
        }

        // 行窗口：`List` + `ForEach` 会**一次性构建全部行**（每行 ≤16 个迭代块 × Markdown）
        // ⇒ 几十行就是几千个节点（真机"很卡、交互差"的主因之一）。只渲染末尾 rowLimit 行，
        // 更早的按批放开（滚到顶时自动放开，见上面的 onScrollIndex/onReachStart）。
        LazyForEach(this.rowDs, (row: ChatRow) => {
          ListItem() {
            this.ChatRowBody(row)
          }
          .onAreaChange((_oldArea: Area, newArea: Area) => {
            // 对齐 Web `minHeight: 42vh` 语义：当已空闲且存在未清跑道时，用末尾已落盘助手行的
            // 真实渲染高度对齐跑道已消费量，杜绝「后台/极速落盘未经过 LiveRowBody 测量 ⇒ 底部残留 42vh 空白」。
            if (!this.hasLiveRow && !this.busy
              && this.runwayChatId.length > 0 && this.runwayChatId === this.currentChat
              && row.role === 'assistant'
              && this.rows.length > 0 && this.rows[this.rows.length - 1].id === row.id) {
              const h: number = typeof newArea.height === 'number' ? newArea.height : 0;
              const targetRunway: number = this.runwayTargetH();
              if (h > 0 && targetRunway > 0) {
                const nextConsumed: number = reconcileCommittedTailConsumed(h, targetRunway);
                if (AppStorage.get<number>(RUNWAY_CONSUMED_KEY) !== nextConsumed) {
                  AppStorage.setOrCreate<number>(RUNWAY_CONSUMED_KEY, nextConsumed);
                }
                if (AppStorage.get<number>(RUNWAY_DIP_KEY) !== 0) {
                  AppStorage.setOrCreate<number>(RUNWAY_DIP_KEY, 0);
                }
              }
            }
          })
        }, (row: ChatRow) => sessionScopedRowKey(this.currentChat, row))

        // ── live turn 的整条 assistant 消息（LazyForEach 之外，@State 直驱）──
        // 真机 bug ② 根治点：live 迭代不再是"单独的气泡/单独的 ListItem"，而是这条
        // assistant 消息气泡内的**最后一块**（MessageRowView 内部渲染：
        // 已完成迭代 ⊕ 末尾在飞块，共用同一套块渲染）。整条非懒渲染是可靠性要求
        // （虚拟列表条目在真机不可靠重建 = 流式期间什么都看不到）。
        if (this.hasLiveRow && !this.splashUp()) {
          ListItem() {
            // ⚠️ 打字机（20Hz）状态在 **LiveTailView 子组件内部**（MessageRowView 里）
            // —— 否则每拍会重跑整页 build，把系统 spinner 都拖到 2Hz。
            // ⛔ 走**无参** @Builder（`LiveRowBody`）：其内部直接读页面 @State
            //   （`liveRowRef`/`liveText`/`liveReasoning`/`liveTools`）—— 带参 @Builder
            //   按参数传值 =「调用那一刻的快照」（官方语义，见 docs/ARKTS-GOTCHAS.md §4）。
            this.LiveRowBody()
          }
          // ── §21.122bx：live 行**可见性**（用户定向「看不见就不做高频更新，快进入视野时再更新」）──
          // 阈值 `0.01`：哪怕只露出 1% 就算"看得见" ⇒ 一进入视野**立刻**恢复全速投递（无感知）。
          // 只在**真变化**时写字段（⛔ 不每帧写：字段变化会触发页级同步）。
          .onAreaChange((_oldArea: Area, newArea: Area) => {
            const h: number = typeof newArea.height === 'number' ? newArea.height : 0;
            if (h > 0 && Math.abs(h - this.liveRowHeightRaw) > 2) {
              const targetRunway: number = this.runwayTargetH();
              const step: LiveHeightStep = stepLiveHeight(this.liveRowHighWaterH, h, targetRunway, this.busy);
              this.liveRowHighWaterH = step.nextHighWaterH;
              this.liveRowHeightRaw = h;
              if (targetRunway > 0) {
                if (AppStorage.get<number>(RUNWAY_CONSUMED_KEY) !== step.consumedVp) {
                  // 只更新 5 行叶子组件 `RunwaySpacerView`，零页级 `@State` 写入、零整页 build
                  AppStorage.setOrCreate<number>(RUNWAY_CONSUMED_KEY, step.consumedVp);
                }
                if (AppStorage.get<number>(RUNWAY_DIP_KEY) !== step.dipCushionVp) {
                  AppStorage.setOrCreate<number>(RUNWAY_DIP_KEY, step.dipCushionVp);
                }
              }
              const canFollow: boolean = this.followBottom && !this.userTouchActive
                && !this.userScrolling && Date.now() >= this.followSuppressUntilMs
                && !this.hasNewer && !this.jumpingOutline;
              if (canFollow) {
                if (step.isInitialMeasure) {
                  const absorbLimit: number = Math.max(0, targetRunway - RUNWAY_MIN_FLOOR_VP);
                  if (targetRunway <= 0 || h > absorbLimit) {
                    this.streamTargetY = -1;
                    try { this.listScroller.scrollEdge(Edge.Bottom); } catch (_e) { /* 忽略 */ }
                  }
                } else if (step.netScrollDy > 0) {
                  this.scrollStreamDelta(step.netScrollDy);
                }
              }
            }
          })
          .onVisibleAreaChange([0.0, 0.01], (isVisible: boolean) => {
            if (isVisible === this.liveRowVisible) {
              return;
            }
            this.liveRowVisible = isVisible;
            // ⛔ 这里**不**触发同步：可见性回调在滚动/布局期高频，回调里 `scheduleSync` 会形成
            //    "同步→重建→可见性变化→再同步"的回环（滚动时表现为抖动）。恢复可见后，下一帧
            //    SSE（流式期 ≤50ms）自然投递；投递降频窗口上限也只有 400ms ⇒ 用户无感。
          })
        }

        if (showsBusyPlaceholder(this.busySignals())) {
          ListItem() {
            Row({ space: 8 }) {
              LoadingProgress().width(16).height(16).color(this.pal().accent)
              // ⛔ 文案**唯一真源** = `core/indicators.ets:busyLabel(phase)`（§12-E 修复）：
              //    压缩期（`phase === 'compressing'`）⇒「正在压缩上下文…」，否则「思考中…」。
              //    此前写死资源串 ⇒ **`busyLabel` 零生产消费者**（门禁 ⑧ 警告）且压缩期文案与 web 分叉
              //    （web `MessageList.tsx:1679-1686` 按 phase 二选一）。
              // ⛔ 只读 `@State busyPhase`（在 `sync()` 投影）——不得在此直调 `store.liveProgress()`，
              //    否则压缩开始时**不会重渲**（真机同类缺陷，见该 `@State` 的注释）。
              Text(this.busyRetryText.length > 0 ? this.busyRetryText : busyLabel(this.busyPhase))
                .fontSize(typeOf('type.subhead').size)
                .fontColor(this.busyRetryText.length > 0 ? colorOf(this.pal(), 'warn') : this.pal().textSecondary)
            }
            // ⛔ 与思考行**同高**（`THINK_ROW_H`）⇒ 「思考中…」↔「思考 N 字」交接时列表不位移
            //    （用户 2026-10-17：「本质是历史高度抖动，不能有任何抖动」）。
            .height(THINK_ROW_H)
            .alignItems(VerticalAlign.Center)
            .padding({ left: 14 })
          }
        }
        if (this.hasNewer) {
          ListItem() {
            Row({ space: SPACE_XS }) {
              if (this.loadingNewer) {
                LoadingProgress()
                  .width(ICON_SM)
                  .height(ICON_SM)
                  .color(this.pal().accent)
                Text(i18nT('正在加载更新历史…'))
                  .fontSize(typeOf('type.caption').size)
                  .fontColor(this.pal().textMuted)
              } else {
                Text(i18nT('向下滚动加载更新历史…'))
                  .fontSize(typeOf('type.caption').size)
                  .fontColor(this.pal().textMuted)
              }
            }
            .width('100%')
            .padding({ top: SPACE_SM, bottom: SPACE_SM })
            .justifyContent(FlexAlign.Center)
            .alignItems(VerticalAlign.Center)
            .onClick(() => {
              void this.triggerLoadNewer();
            })
          }
        }
        if (this.runwayTargetH() > 0) {
          ListItem() {
            RunwaySpacerView({ targetH: this.runwayTargetH() })
          }
        }
      }
      .width('100%').height('100%').edgeEffect(EdgeEffect.Spring).padding({ left: SPACE_XS, right: SPACE_XS })
      .onAppear(() => {
        this.snapToBottomOnMount();
      })
      .onAreaChange((_oldArea: Area, newArea: Area) => {
        const h: number = typeof newArea.height === 'number' ? newArea.height : 0;
        if (h > 100 && Math.abs(h - this.listViewportH) > 4) {
          this.listViewportH = h;
        }
      })
      // 预构建 4 行：滚动时不必等构建（越小内存越省，越大滚动越顺）
      .cachedCount(4)
      // ⛔ **上方插入内容时必须保持可见位置**（用户 2026-10-13 亲报）：
      //   「加载更多触发后，新内容应该接在**当前屏幕上方**（屏外），用户继续往上滚才能看到；
      //     现在是一加载视角就跑到**被加载内容的最上方**」。
      //   机制：行窗口放开（`rowLimit += MAX_ROWS_VISIBLE`）⇒ 数据源**在头部插入**行
      //   （`applyRows` 判骨架变化 ⇒ `onDataReloaded()`）⇒ 列表按**下标**保位 ⇒ 同一个下标
      //   现在指向的是**新插入的内容** ⇒ 视口"跳"到新内容顶部。
      //   修法 = ArkUI **内置**语义（SDK `list.d.ts:1439`，`@since 12`）：数据在**可视区之外**
      //   插入/删除时保持可见内容位置不变 ⇒ 新行落在屏外上方，用户不动。
      //   ⛔ 不手写"记录首行键 + 事后 scrollToIndex"的补偿：那要跨一次布局回调（`scrollToIndex`
      //      在 DS 通知生效前会打到旧布局，`navToRow` 的 `try/catch` 注释已记该竞态），
      //      而本属性由框架在**布局阶段**完成，无竞态。
      .maintainVisibleContentPosition(true)
      // ⚡ 2026-10-20 P0：用户报告「streaming 时滚动会卡一下再变流畅」。
      //   根因：onWillScroll 在首帧滚动才设 userScrolling=true，但在此之前可能有一个
      //   syncFrom（SSE 帧）调了 scrollEdge(Bottom) → 与用户手势争主线程 → 首帧卡顿。
      //   修法：onTouch Down 时立刻置 userTouchActive=true → syncFrom 的 scrollEdge
      //   在手指在屏上时跳过 → 首帧不再与手势争 → 不卡。
      .onTouch((event: TouchEvent) => {
        const st: ChatStore | null = this.store;
        if (event.type === TouchType.Down) {
          this.userTouchActive = true;
          // 用户主动触摸列表：立即停止在飞的跳转/分页保位重试，绝不与手指对抗
          this.clearPendingJumpTimers();
          this.clearStreamScrollTimer();
          setUiScrolling(true);
          // ⛔ 审计确证（fe-render-1 #3）：`setTailPaused` 此前**零调用点**（声明了三路暂停真源，
          //   实际只接了两路）⇒ "按住列表停读"时打字机仍推进（行高在手指下继续变化）。
          //   这里补齐第三路：手指在屏上就不推进，抬手恢复。
          setTailPaused(true);
          // 手指一落地就挂起行重建：否则 16ms 内的 SSE 帧仍会就地改 ChatRow（@ObjectLink）
          // ⇒ 行高变化 ⇒ 用户拖动时高度抖动。
          if (st !== null) {
            st.suspendUiUpdates(true);
          }
        } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
          this.userTouchActive = false;
          setTailPaused(false);
          // 没进入滚动（只是点按）⇒ 抬手即恢复；滚动中则等 onScrollStop（惯性结束）再恢复。
          if (!this.userScrolling) {
            setUiScrolling(false);
            if (st !== null) {
              st.suspendUiUpdates(false);
            }
          }
        }
      })
      // ⛔ 记录的**只有**"这一帧的滚动是不是用户干的"（ScrollSource 由 Scroll 框架给出，
      //    `SCROLLER`/`SCROLLER_ANIMATION` = 程序滚动与内容钳位 ⇒ 绝不算用户输入）。
      .onWillScroll((offset: number, state: ScrollState, source: ScrollSource) => {
        const user: boolean = isUserScrollSource(source);
        // 记录**本帧**来源：`onScrollIndex` 只在**本帧确属用户滚动**时才判定恢复跟随
        // （见字段 `lastScrollWasUser` 的论证 —— 单布尔 flag 会被程序滚动的索引回调抢先消费）。
        this.lastScrollWasUser = user;
        // **只置位、不清位**（`markUserScrollFrame`）：程序帧不得清掉用户在飞意图。
        this.userScrollFrame = markUserScrollFrame(this.userScrollFrame, user);
        // ★ 用户一动手 ⇒ **立即暂停跟随**（逐字移植 web `MessageList.tsx:1330-1333`
        //   `onWheel → pauseFollowing()`：**与方向/位置无关**，用户一碰就交还控制权）。
        //   为什么必须**立即**、不能等 `onScrollIndex` 按位置判定（用户 2026-10-12 真机亲报）：
        //   流式期间程序滚动与用户拖动**交错**，等索引回调时程序滚动可能已把视图钉回底部
        //   （`end === itemCount-1`）⇒ 被判"仍在跟随" ⇒ 用户**滚不动**。
        if (user) {
          // 用户一动手 ⇒ **立即**暂停跟随（逐字移植 web `MessageList.tsx:1330-1333` 的
          //   `onWheel → pauseFollowing()`：与方向/位置无关）。⛔ 这里**不**加位置判据：
          //   弹性过滚动期间 `isAtEnd()` 不可靠（实测判假）⇒ 用"位置闸门"当暂停条件会漏；
          //   药丸的**闪现**由**渲染侧**的贴底闸门 `atEndUi` 压制（见 `showsJumpToLatest` 注释），
          //   与"暂停"职责分离。
          // ⛔ 只在**真的变化**时写（`followBottom` 是 `@State`）：用户拖动的每一帧都会进这一支，
          //   无论框架对同值写入是否短路，都不该在"已经暂停"后继续反复标脏（零写入最稳）。
          if (this.followBottom) {
            this.followBottom = false;
          }
          // ⚡ 2026-10-20 P0：暂停打字机定时器（20Hz @State 更新与滚动手势争抢主线程 → 粘滞）
          if (!this.userScrolling) {
            this.userScrolling = true;
          }
          this.lastUserScrollAtMs = Date.now();
          this.clearPendingJumpTimers();
          this.clearStreamScrollTimer();
          // 同时置模块级滚动标志：`LazyForEach` 已有条目拿不到新的 `paused` @Prop，
          // `LiveTailView.tick` 直接读它来停止打字机推进（否则行高继续变）。
          setUiScrolling(true);
          // ⛔ 同时挂起 store 的行重建：仅靠页面 syncFrom 早退挡不住 `@ObjectLink` ——
          //   `rebuildRows` 就地改的是 LazyForEach 里同一个 ChatRow，每帧 SSE 都会改行高
          //   （用户 2026-10-17「滚动时高度不断抖动」的真根因）。
          const st: ChatStore | null = this.store;
          if (st !== null) {
            st.suspendUiUpdates(true);
          }
        }
      })
      // 跟踪"是否跟随到底部"：end 是最后一个可见项的下标，等于末项下标即在底部。
      // 项数 = [可选"加载更早"头项] + rows + [可选 live 行项] + [可选 busy 指示器]，
      // 故用 listItemCount() 显式算（头项判据与渲染它的 `if` 同源：`hasHeadItem()`）。
      .onScrollIndex((start: number, end: number) => {
        this.listStart = start;   // 用户消息导航据此算当前锚点（**普通字段**：写它不触发整页 build）
        this.listEnd = end;       // 供平滑落底判断是否距底部过远（普通字段，零重建成本）
        // ⛔ **只在序号真的变化时**才写渲染状态（`navSeq` 是 `@State`）——
        //    这样"滚动但没跨过锚点边界"的帧 = 零页级状态写入 = 零整页 build。
        //    旧写法（每次滚都写 `listStart` 这个 @State）会让整页 build 每帧重跑：
        //    锚点表重建 + 每条消息正文重拷 + 全部 `pal()` 重新分配 ⇒ 掉帧、
        //    且随历史长度线性变重（用户亲报「固定历史还会掉帧」的根因）。
        const seq: number = this.navActiveSeq();
        if (seq !== this.navSeq) {
          this.navSeq = seq;
          // ⛔ 真源落 **AppStorage**（`MessageNav` 用 `@StorageProp(NAV_ACTIVE_SEQ_KEY)` 自己订阅），
          //    **绝不写页级 `@State`**：写页级状态 ⇒ 每跨一个锚点整页 `build()` 重跑，而页面 build
          //    里 `LazyForEach` 的重复数据源 diff 与**数据源行数（= 行窗口 `rowLimit`）**成正比；
          //    行窗口随"加载更早"逐次变大 ⇒ **历史越长、滚动越掉帧**（用户 2026-10-15 实录
          //    「加载完毕后滚动就掉帧」「感觉是列表太长」）。见 AGENTS.md 同源纪律。
          AppStorage.setOrCreate<number>(NAV_ACTIVE_SEQ_KEY, seq);
        }
        // ⛔ 跟随开关是**用户意图**，只由**用户输入**翻转：只有**本帧确属用户滚动**
        //    （`lastScrollWasUser`）且 flag 在飞时才判定 —— 程序滚动 / 内容增删引起的
        //    索引回调一律**不碰意图**（否则"点工具 pill ⇒ store 变更 ⇒ 拽到最下方"的 P0 复发，
        //    以及用户滚到一半被程序滚动的索引回调误判回跟随）。
        const userDriven: boolean = this.userScrollFrame && this.lastScrollWasUser;
        // 一次性消费（避免泄漏到后续程序滚动帧）。
        this.userScrollFrame = false;
        const busyPlaceholder: boolean = showsBusyPlaceholder(this.busySignals());
        const liveRows: number = this.hasLiveRow ? 1 : 0;
        const newerRows: number = this.hasNewer ? 1 : 0;
        const runwayRows: number = this.runwayTargetH() > 0 ? 1 : 0;
        const itemCount: number = listItemCount(this.hasHeadItem(), busyPlaceholder,
          this.rowDs.count(), liveRows) + newerRows + runwayRows;
        if (userDriven) {
          // 历史碎片窗口（hasNewer=true）底端不是会话最新尾部，不自动恢复 followBottom
          this.followBottom = this.hasNewer
            ? false
            : nextFollowBottom(this.followBottom, true, end, itemCount, this.listScroller.isAtEnd());
        }
        // 对齐 web（MessageList.tsx:1590-1627）：历史碎片窗口滚近底部自动加载更新历史（仅用户滚动触发）
        if (this.hasNewer && !this.loadingNewer && !this.loadingNewerRows
          && this.canAutoPaginate() && itemCount > 0 && end >= itemCount - 2) {
          void this.triggerLoadNewer();
        }
        if (start <= 1) {
          console.debug(`[LMP] ${start === 0 ? 'top' : 'near'} start=${start} hasMore=${this.hasMore ? 1 : 0}`
            + ` loading=${this.loadingMore ? 1 : 0} head=${this.hasHeadItem() ? 1 : 0}`
            + ` hidden=${hiddenRowCount(this.rows.length, this.rowLimit)} rows=${this.rows.length}`
            + ` limit=${this.rowLimit}`);
        }
        if (start === 0 && this.canAutoPaginate()) {
          if (hiddenRowCount(this.rows.length, this.rowLimit) > 0) {
            this.widenRowWindow();
          } else if (!this.loadingMore && this.hasMore) {
            this.loadMore();
          }
        }
      })
      .onScrollStop(() => {
        const atEnd: boolean = this.listScroller.isAtEnd();
        this.followBottom = this.hasNewer ? false : followAfterScrollStop(this.followBottom, atEnd);
        this.atEndUi = this.hasNewer ? false : atEnd;
        if (this.hasNewer && atEnd && !this.loadingNewer && !this.loadingNewerRows && this.canAutoPaginate()) {
          void this.triggerLoadNewer();
        }
        if (this.userScrolling) {
          this.userScrolling = false;
        }
        if (this.userTouchActive) {
          this.userTouchActive = false;
        }
        const st: ChatStore | null = this.store;
        if (st !== null) {
          setUiScrolling(false);
          st.suspendUiUpdates(false);
          this.syncFrom(st);
        }
      })
      .onReachStart(() => {
        if (!this.canAutoPaginate()) {
          return;
        }
        if (hiddenRowCount(this.rows.length, this.rowLimit) > 0) {
          this.widenRowWindow();
        } else if (!this.loadingMore && this.hasMore) {
          this.loadMore();
        }
      })
      .onReachEnd(() => {
        if (this.hasNewer && !this.loadingNewer && !this.loadingNewerRows && this.canAutoPaginate()) {
          void this.triggerLoadNewer();
        }
      })
      .id('xbot-list')

        // 用户消息导航（右上角 32×32 悬浮按钮 + 浮层列表）。`anchors`/`activeSeq` 由本页
        // 用核心纯函数派生；点击条目 ⇒ `navToRow` 纯滚动（绝不触发"加载更多"）。
        MessageNav({
          anchors: this.navAnchors(),
          // ⛔ 不再传 `activeSeq`：真源是 AppStorage（`MessageNav` 用 `@StorageProp` 自己订阅）⇒
          //    滚动跨锚点时**页级 build 零参与**（传参就必须把它存成页级 `@State` ⇒ 整页重跑）。
          theme: this.themeName,
          onNavigate: (rowIndex: number) => {
            this.navToRow(rowIndex);
          },
          // ── 输出搜索（web 没有——原生超越）：页面持有全行 ⇒ 在这里算 hits 回填。──
          // searchHits 只在**打字时**写（非滚动路径）⇒ 无 LazyForEach 掉帧风险（对比 activeSeq 教训）。
          hits: this.rowHits,
          onSearch: (q: string) => {
            this.rowHits = rowSearchHits(this.rows, q);
          },
          onPickHit: (rowIndex: number) => {
            this.navToRow(rowIndex);
          },
          outlineTurns: this.outlineTurns,
          outlineHasMore: this.outlineHasMore,
          onOpenOutline: () => {
            this.syncNavActiveSeqNow();
            const st: ChatStore | null = this.store;
            if (st !== null) {
              void st.fetchOutline(0, 60);
            }
          },
          onLoadOlderOutline: () => {
            const st: ChatStore | null = this.store;
            if (st !== null && this.outlineTurns.length > 0) {
              const firstId: number = this.outlineTurns[0].db_id ?? this.outlineTurns[0].id ?? 0;
              if (firstId > 0) {
                void st.fetchOutline(firstId, 60);
              }
            }
          },
          onJumpOutline: (id: number, turnId: number) => {
            void this.jumpToOutlineTarget(id, turnId);
          },
        })
        .margin({ top: SP_2, right: SP_2 })

        // 「回到最新」—— **唯一底部悬浮药丸**（对齐 web `MessageList.tsx:2320-2355`：
        // 历史碎片窗口下通过列表底部内联哨兵自动向下加载更新，悬浮层只保留一个「回到最新」入口）。
        if (this.hasNewer || showsJumpToLatest(this.followBottom, this.rows.length, this.atEndUi)) {
          Column() {
            Row() {
              Row({ space: SPACE_XXS }) {
                SymbolGlyph($r('sys.symbol.chevron_down'))
                  .fontSize(ICON_SM)
                  .fontColor([this.barTint('secondary')])
                Text(i18nT('回到最新'))
                  .fontSize(typeOf('type.caption').size)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.barTint('primary'))
              }
              .padding({ left: SPACE_SM, right: SPACE_SM, top: 7, bottom: 7 })
              .backgroundColor(this.barTint('card'))
              .border({ width: STROKE_HAIRLINE, color: this.barTint('rule') })
              .borderRadius(RADIUS_FULL)
              .shadow({
                radius: shadowRadiusOf(this.pal(), 'raised'),
                color: elevationColorOf(this.pal(), ELEV_RAISED),
                offsetX: 0,
                offsetY: 2,
              })
              .alignItems(VerticalAlign.Center)
            }
            .constraintSize({ minHeight: HIT_TARGET_MIN })
            .stateStyles({ pressed: { .opacity(0.75) }, normal: { .opacity(1) } })
            .onClick(() => {
              const st: ChatStore | null = this.store;
              if (this.hasNewer && st !== null) {
                void st.jumpToLatest().then(() => {
                  this.jumpingOutline = false;
                  this.followBottom = true;
                  this.atEndUi = true;
                  this.rowLimit = MAX_ROWS_VISIBLE;
                  this.syncFrom(st);
                  try {
                    this.listScroller.scrollEdge(Edge.Bottom);
                  } catch (_e) {
                    // 首帧尚未布局
                  }
                  setTimeout(() => {
                    try {
                      this.listScroller.scrollEdge(Edge.Bottom);
                    } catch (_e2) {
                      // 幂等兜底
                    }
                  }, 48);
                });
              } else {
                this.scrollToLatestSmooth();
                this.followBottom = true;
              }
            })
          }
          .width('100%').height('100%')
          .justifyContent(FlexAlign.End)
          .alignItems(HorizontalAlign.Center)
          .padding({ bottom: SPACE_MD })
          // ⛔ 不吃任何命中：容器透明（子药丸可点；下方列表照常滚动/点击）—— 与 `components/Toast`
          //    **同一口径**（`Toast.ets:95` 也是 `None`）。
          //    ⚠️ 此前这里写的是 `HitTestMode.Transparent`：它**让容器自身也参与命中测试**
          //    （Transparent = "自身 + 子 + 兄弟都响应"），而本容器是 **100%×100% 全屏**覆盖层 ⇒
          //    它会把消息区上方整片区域纳入自己的响应面。模拟器隔离对照实测：同样的上滑手势
          //    （`swipe x=660`，路径**掠过**药丸）把视角带向**更新**内容（= 药丸的
          //    `scrollEdge(Bottom)` 生效了），而 `x=200`（避开药丸）正常上行 ⇒ 滑动手势会误触药丸。
          //    改 `None`（"自身不响应，子组件响应"）后覆盖层对命中测试完全透明，只有药丸 44 盒响应。
          .hitTestBehavior(HitTestMode.None)
          // 「回到最新」的**浮现/隐去** = 纯淡入淡出（无空间含义 ⇒ 不滑入）—— 走底座具名工厂
          // `fadeTransition()`，与 `components/Toast`（**同为**「全屏透明容器 + 底对齐」的悬浮提示）
          // 同一族；此前是"啪"地出现/消失（`Toast` 早已有过渡，本处却漏了 ⇒ 观感不一致）。
          // 静息态 = 组件自身属性 = **可见** ⇒ fail-safe（门禁 ⑨；⛔ 不用 `.opacity(cond ? 1 : 0)`）。
          .transition(fadeTransition())
        }
        // ── V4 顶部灵动状态岛（仅后台 Shell / 子代理运行中悬浮于列表顶，不挤占高度）──
        if (this.dynamicIslandText().length > 0) {
          Row() {
            Row({ space: SPACE_XS }) {
              Row()
                .width(SPACE_XXS + SPACE_HAIR)
                .height(SPACE_XXS + SPACE_HAIR)
                .borderRadius(RADIUS_FULL)
                .backgroundColor(paletteOf(this.themeName).statusRunning)
              Text(this.dynamicIslandText())
                .fontSize(typeOf('type.caption').size)
                .fontWeight(FontWeight.Medium)
                .fontColor(paletteOf(this.themeName).textPrimary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: '76%' })
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(ICON_SM)
                .fontColor([paletteOf(this.themeName).textMuted])
            }
            .padding({ left: SPACE_SM, right: SPACE_SM, top: SPACE_XS, bottom: SPACE_XS })
            .constraintSize({ minHeight: HIT_TARGET_MIN })
            .backgroundColor(surfaceFillOf(paletteOf(this.themeName), 'surface.card'))
            .borderRadius(RADIUS_FULL)
            .border({
              width: STROKE_HAIRLINE,
              color: {
                top: specularRimOf(paletteOf(this.themeName)),
                left: hairlineOf(paletteOf(this.themeName)),
                right: hairlineOf(paletteOf(this.themeName)),
                bottom: hairlineOf(paletteOf(this.themeName)),
              },
            })
            .shadow({
              radius: shadowRadiusOf(paletteOf(this.themeName), 'pill'),
              color: elevationColorOf(paletteOf(this.themeName), ELEV_RAISED),
              offsetX: 0,
              offsetY: SPACE_HAIR,
            })
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .accessibilityText(i18nT('后台任务运行中'))
            .onClick(() => {
              this.openPanels();
            })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding({ left: SPACE_SM, right: SPACE_SM, top: SPACE_XS })
          .align(Alignment.Top)
          .hitTestBehavior(HitTestMode.Transparent)
        }
      }
      .layoutWeight(1).width('100%')
      // 会话面切换的入场位移（用户亲报「切换会话后要有动画，现在没有」）：静息态 = `switchSlide` 恒 0
      // ⇒ 与原先逐字节一致；切换瞬间由 `switchSession()` 置 1、下一帧经 `this.anim()` 归零。
      // ⛔ 只动 `translate`：**不碰不透明度** ⇒ 动画即使被打断，内容也只是偏移若干 vp、完全可读
      //    （本仓血债「可读性不能是动画的函数」；门禁 ⑨ / `tools/lint/anim-opacity-gate.sh`）。
      // ⛔ 切会话加载期间**让位**（用户 2026-10-16 真机亲报「加载完的一瞬间有重叠渲染」）：
      //   本 Stack 与 `SessionLoadingSplash` 都是 `layoutWeight(1)` 的**兄弟** ⇒ 二者**平分**
      //   竖向空间 ⇒ 旧会话的行/横幅在下半屏露出并与加载态文字叠印。
      //   `Visibility.None`（**退出布局**；不是 `Hidden` 仍占位、也不是改不透明度 ⇒ 不受门禁⑨约束）
      //   ⇒ 加载态独占整块区域，切换期间屏幕上只有它一件事。
      .visibility(this.switchSplash ? Visibility.None : Visibility.Visible)
      .translate({ y: this.switchSlide * MOTION_SESSION_SWITCH_SLIDE_VP })
      // V5：原独立 bottom statusBar 已整合进「双区悬浮指令坞」底栏（ContextRing + 模型胶囊）与顶栏状态胶囊，
      // 彻底消除底部 4 层堆叠噪音，多释放 ~44vp 对话阅读视口。

      // 弱网：连接断开时明确告知（并说明恢复后会自动补齐，避免用户重复发）
      if (this.connState === 'reconnecting' || this.connState === 'connecting') {
        Row({ space: 6 }) {
          LoadingProgress().width(14).height(14).color(this.pal().warn)
          Text(i18nT('连接断开，正在重连…（恢复后自动补齐消息）'))
            .fontSize(typeOf('type.caption').size).fontColor(this.pal().warn).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(i18nT('重试')).fontSize(typeOf('type.caption').size).fontColor(this.pal().accentSoft).padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .stateStyles({ pressed: { .opacity(0.7) }, normal: { .opacity(1) } })
            .onClick(() => {
              const st: ChatStore | null = this.store;
              if (st !== null) {
                st.sse.retryNow();
              }
            })
        }
        .width('100%').padding({ left: SPACE_SM, right: SPACE_SM, top: 6, bottom: 6 })
        .backgroundColor(this.pal().warnBg)
      } else if (this.connState === SSE_STATE_FAILED) {
        // 终态（服务端明确拒绝：404 会话不存在 / 403 无权 / 400 参数…）——
        // ⛔ 不再显示"正在重连"（它永不成功，是**误导性静默**，见
        //    `docs/REDESIGN-INPUT-STATES.md §F4`）。给可解释原因 + 明确出口。
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
            .fontSize(typeOf('type.callout').size).fontColor([this.pal().dangerText])
          Text(`连接被服务端拒绝：${this.sseTerminalReason()}`)
            .fontSize(typeOf('type.caption').size).fontColor(this.pal().dangerText).layoutWeight(1)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(i18nT('重试')).fontSize(typeOf('type.caption').size).fontColor(this.pal().accentSoft).padding(6)
            .stateStyles({ pressed: { .opacity(0.7) }, normal: { .opacity(1) } })
            .onClick(() => {
              const st: ChatStore | null = this.store;
              if (st !== null) {
                st.sse.retryNow();
              }
            })
        }
        .width('100%').padding({ left: SPACE_SM, right: SPACE_SM, top: 6, bottom: 6 })
        .backgroundColor(this.pal().warnBg)
      }

      // 上次发送失败 ⇒ 一键重试（不必重新打字）
      if (this.failedSend.length > 0) {
        Row({ space: 8 }) {
          Text(i18nT('上次发送失败')).fontSize(typeOf('type.caption').size).fontColor(this.pal().dangerText).layoutWeight(1)
          if (this.failedSendReason.length > 0) {
            Text(this.failedSendReason).fontSize(typeOf('type.caption').size)
              .fontColor(this.pal().textMuted).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          Text(i18nT('重试')).fontSize(typeOf('type.caption').size).fontColor(this.pal().warn).padding(6)
            .stateStyles({ pressed: { .opacity(0.7) }, normal: { .opacity(1) } })
            .onClick(() => {
              const t: string = this.failedSend;
              this.failedSend = '';
              this.draft = t;
              this.sendDraft();
            })
          Text(i18nT('丢弃')).fontSize(typeOf('type.caption').size).fontColor(this.pal().textSecondary).padding(6)
            .onClick(() => {
              this.failedSend = '';
              this.failedSendReason = '';
            })
        }
        .width('100%').padding({ left: 10, right: 6, top: 6, bottom: SPACE_HAIR })
      }

      // 输入补全（/ 命令 或 @ 文件）—— 候选浮层（选中态 + 键盘导航，对齐 web CompletionPopup.tsx）
      if (this.completionOpen()) {
        Column({ space: 2 }) {
          if (this.cmdItems.length > 0) {
            ForEach(this.cmdItems.slice(0, CMD_ROWS), (c: CommandItem, i: number) => {
              Row({ space: 8 }) {
                Text(c.name).fontSize(typeOf('type.subhead').size).fontColor(this.pal().accentText).constraintSize({ maxWidth: 150 })
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(c.desc).fontSize(typeOf('type.caption').size).fontColor(this.pal().textMuted).layoutWeight(1)
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%').padding({ left: 10, right: 10, top: 7, bottom: 7 })
              .backgroundColor(i === this.cmdSel ? colorOf(this.pal(), 'accentDeep') : this.pal().surface)
              .borderRadius(RADIUS_CHIP)
              .onClick(() => {
                this.cmdSel = i;
                this.pickCommand(c.name);
              })
            }, (c: CommandItem) => `cc-${c.name}`)
          }
          if (this.fsMatches().length > 0) {
            ForEach(this.fsMatches().slice(0, FS_ROWS), (e: FsEntry, i: number) => {
              Row({ space: 8 }) {
                Text(e.isDir ? i18nT('目录') : i18nT('文件')).fontSize(typeOf('type.caption').size)
                Text(e.name).fontSize(typeOf('type.subhead').size).fontColor(this.pal().textPrimary).layoutWeight(1)
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(this.fsDir).fontSize(typeOf('type.micro').size).fontColor(this.pal().textMuted)
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: 120 })
              }
              .width('100%').padding({ left: 10, right: 10, top: 7, bottom: 7 })
              .backgroundColor(i === this.cmdSel ? colorOf(this.pal(), 'accentDeep') : this.pal().surface)
              .borderRadius(RADIUS_CHIP)
              .onClick(() => {
                this.cmdSel = i;
                this.pickFile(e);
              })
            }, (e: FsEntry) => `fe-${e.name}#${e.isDir}`)
          }
        }
        .width('100%').padding({ left: SPACE_XS, right: SPACE_XS, bottom: SPACE_XXS })
        .backgroundColor(this.pal().appBg).borderRadius(RADIUS_PILL)
        .border({ width: 1, color: this.pal().border })
      }

      // V6 克制会话标签条：去掉高饱和紫色胶囊噪音，采用极轻中性幽灵标签
      if (this.poolOrder.length > 1) {
        Scroll() {
          Row({ space: 4 }) {
            ForEach(this.poolOrder, (cid: string) => {
              Row({ space: 5 }) {
                if (this.tabRunning(cid)) {
                  Row().width(5).height(5).borderRadius(RADIUS_FULL).backgroundColor(this.barTint('success'))
                }
                Text(this.tabLabel(cid)).fontSize(typeOf('type.micro').size)
                  .animation(animFast())
                  .fontColor(cid === this.currentChat ? this.barTint('primary') : this.barTint('textMuted'))
                  .fontWeight(cid === this.currentChat ? FontWeight.Medium : FontWeight.Normal)
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: 112 })
                SymbolGlyph($r('sys.symbol.xmark')).fontSize(9).fontColor([this.barTint('muted')])
                  .accessibilityText(i18nT('关闭标签页'))
                  .onClick(() => {
                    this.buzz(HAPTIC_EVENT_SELECT);
                    this.closeTab(cid);
                  })
              }
              .padding({ left: 9, right: 7, top: 4, bottom: 4 })
              .animation(animFast())
              .backgroundColor(cid === this.currentChat ? this.barTint('surfaceAlt') : Color.Transparent)
              .border({
                width: STROKE_HAIRLINE,
                color: cid === this.currentChat ? this.barTint('rule') : Color.Transparent,
              })
              .borderRadius(RADIUS_FULL)
              .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
              .onClick(() => {
                if (cid !== this.currentChat) {
                  this.buzz(HAPTIC_EVENT_SELECT);
                  this.getUIContext().animateTo(animFast(), () => {
                    this.currentChat = cid;
                  });
                  this.switchSession(cid);
                }
              })
            }, (cid: string) => `tab-${cid}`)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%').padding({ left: SPACE_SM, right: SPACE_SM, top: 2, bottom: 2 })
        .clip(true)
      }

      // 附件 chips：每条独立状态（⏳ 上传中 / 📎 已就绪 / ⚠ 失败可重试），✕ 移除
      if (this.attachments.length > 0) {
        Column({ space: 4 }) {
          ForEach(this.attachments, (it: AttachItem, i: number) => {
            Row({ space: 6 }) {
              Text(attachChipText(it))
                .fontSize(typeOf('type.caption').size)
                // ⚡ 2026-10-20 丝滑动画：附件状态切换时文字颜色缓动
                .animation(animBase())
                .fontColor(it.status === ATTACH_FAILED ? this.pal().dangerText : this.pal().accentSoft)
                .layoutWeight(1).maxLines(1).wordBreak(WordBreak.BREAK_ALL)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(it.status === ATTACH_FAILED ? i18nT('重试') : i18nT('移除'))
                .fontSize(typeOf('type.caption').size)
                // ⚡ 2026-10-20 丝滑动画：附件状态切换时按钮文字颜色缓动
                .animation(animBase())
                .fontColor(it.status === ATTACH_FAILED ? this.pal().warn : this.pal().dangerText)
                .padding(6)
                .onClick(() => {
                  if (it.status === ATTACH_FAILED) {
                    this.retryAttachment(it.uid);
                  } else {
                    this.removeAttachment(it.uid);
                  }
                })
            }.width('100%')
          }, (it: AttachItem, i: number) => `${it.uid}#${it.status}`)
        }
        .width('100%').padding({ left: 10, right: SPACE_XXS, top: 6 })
      }

      // ── v6 Inline AskDock 横幅（紧贴输入区上方，待决策 Ask 一键直达）───────────
      if (this.v6Asks.length > 0 && !this.switchSplash) {
        Row({ space: SPACE_XS }) {
          SymbolGlyph($r('sys.symbol.info_circle'))
            .fontSize(15)
            .fontColor([this.barTint('accent')])
          Text(`${this.v6Asks.length} 条待拍板：${this.v6Asks[0].title}`)
            .fontSize(typeOf('type.caption').size)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.pal().textPrimary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text('去处理')
            .fontSize(typeOf('type.micro').size)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.barTint('accent'))
        }
        .width('100%')
        .constraintSize({ minHeight: 38 })
        .padding({ left: SPACE_MD, right: SPACE_MD, top: 6, bottom: 6 })
        .margin({ bottom: SPACE_XXS })
        .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
        .borderRadius(RADIUS_CARD)
        .border({ width: STROKE_HAIRLINE, color: this.barTint('accent') })
        .alignItems(VerticalAlign.Center)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => {
          this.openV6Hub(0);
        })
      }

      // ── 待发队列托盘（web `workspace/panels/AgentPanel.tsx:1094` 的 `<StagingTray>` 排在
      //    `MessageList` 与 `MessageInput` **之间**）—— 本仓落在输入区**正上方**、Goal 横幅
      //    **之前**，即 web 的同一相对位置（列表 → 托盘 → 输入区）。组件自身以
      //    `queue.length > 0` 短路（空 ⇒ 零节点）⇒ 无条件挂载 == web 的条件挂载（同一判据）。
      //    它把「后面还排着几条 / 下一条是什么」提到一眼可见（顶栏 `队列 N` chip 只管"有没有"）。
      StagingTray({
        theme: this.themeName,
        queue: this.queue,
        onOpenManager: () => {
          this.showQueue = true;
        },
        onInterject: (id: string, full: string) => {
          this.store?.interjectQueued(id, full);
        },
        onCancel: (id: string) => {
          this.store?.cancelQueued(id);
        },
      })

      // ── Goal 横幅（web `MessageInput.tsx:694`：`{goal ? <GoalBanner goal={goal} onEdit
      //    onClear/> : null}` —— 挂在输入胶囊**正上方**）。组件自身以 `goalDisplay().visible`
      //    短路（无目标 ⇒ 零节点）⇒ 无条件挂载 == web 的条件挂载（同一显示判据）。
      // ⛔ 切会话加载期间不挂载（用户 2026-10-16：旧会话横幅在下半屏与加载态叠印）。
      if (!this.switchSplash) {
        GoalBanner({
          objective: this.goalObjective,
          status: this.goalStatus,
          theme: this.themeName,
          onEditGoal: (v: string) => {
            this.handleSetGoal(v);
          },
          onClearGoal: () => {
            this.handleClearGoal();
          },
        })
      }

      // ── 「添加目标」内联输入（web `MessageInput.tsx:695-726` 的 `addingGoal` 分支 ——
      //    位置在 GoalBanner 与 TodoPullOut **之间**，同一列）。由 TodoPanel 的 🎯 打开。
      if (this.addingGoal) {
        Row({ space: SP_2 }) {
          SymbolGlyph($r('sys.symbol.dart_target')).fontSize(ICON_MD).fontColor([this.pal().accent])
          TextInput({ text: this.goalDraft, placeholder: i18nT('输入目标…') })
            .fontSize(FS_CAPTION)
            .fontColor(this.pal().textPrimary)
            .placeholderColor(this.pal().textMuted)
            .backgroundColor(this.pal().transparent)
            .borderRadius(R_MD)
            .border({ width: 1, color: withAlpha(this.pal().accent, 0.4) })
            .layoutWeight(1)
            .onChange((v: string) => {
              this.goalDraft = v;
            })
            .onSubmit(() => {
              this.commitAddingGoal();
            })
          Text(i18nT('回车保存'))
            .fontSize(typeOf('type.micro').size).fontColor(this.pal().textMuted)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        // web：`mx-2 mb-1.5 … rounded-md border border-accent/30 bg-accent/5 px-2.5 py-1.5`
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .backgroundColor(withAlpha(this.pal().accent, 0.05))
        .borderRadius(R_MD)
        .border({ width: 1, color: withAlpha(this.pal().accent, 0.3) })
        .margin({ left: SP_2, right: SP_2, bottom: SP_1 + 2 })
      }

      // ── Todo 拉出面板（web `MessageInput.tsx:728-742`：`{todoState ? <TodoPullOut .../> : null}`
      //    —— 紧随 GoalBanner 之后、同在输入胶囊上方）。组件自身以 `hasTodos` 短路（空 ⇒ 零节点）。
      //    `goalText` 用于行尾 goal 徽标；`hasGoal` 决定右侧 🎯「设为目标」（web `:730-741`）。
      TodoPanel({
        todos: this.todos,
        goalText: this.goalObjective,
        hasGoal: this.goalObjective.length > 0 || this.addingGoal,
        theme: this.themeName,
        onSetGoal: () => {
          this.addingGoal = true;
        },
        // ⛔ 能力开关走显式布尔（回调默认值是 no-op 非 undefined ⇒ "靠 undefined 判能力"恒真）
        canSetGoalTodo: true,
        onSetGoalTodo: (t: string) => {
          // web `:305` 同义：用该行文本直接设为目标（服务端 `set_goal`，与 🎯 同一出口）
          this.handleSetGoal(t);
        },
        onToggleTodo: (i: number) => {
          this.pushTodos(toggleTodoAt(this.todos, i));
        },
        onRenameTodo: (i: number, t: string) => {
          this.pushTodos(renameTodoAt(this.todos, i, t));
        },
        onRemoveTodo: (i: number) => {
          this.pushTodos(removeTodoAt(this.todos, i));
        },
      })

      // rewind 编辑态提示条（在输入胶囊上方；仅编辑态渲染）
      if (this.rewindEditRowId.length > 0) {
        this.RewindEditBar()
      }

      // ── 输入区：**子代理会话不渲染**（web 权威 `AgentPanel.tsx:1114` 的 `!isSubAgent && <MessageInput/>`）──
      // 为什么：子代理会话**没有独立持久化历史**（服务端 `/api/history` 实测 `messages:null`），
      // 它在服务端的角色是"父轮次里的进度"，不是可对话的会话 ⇒ 给它挂输入框会明确误导用户
      // （"可以在这聊"），也正是「子代理会话进入后永远空白」观感的一半来源（空白 + 一个能打字的框）。
      // ⛔ 判据见 `isSubAgentChat()`（唯一来源 `core/sessiongroup.parseAgentChatID`）。
      if (!this.isSubAgentChat()) {
      // V5 双区悬浮指令坞（Dual-Zone Floating Command Dock）：
      //   上区 = 100% 全宽多行输入画布（比旧单行宽 +35%）；
      //   下区 = 集成工具栏（左：附件 + 图片 + 内嵌 ContextRing/模型胶囊；右：插话/排队切换 + 圆形主 CTA）。
      Column() {
      Column({ space: 2 }) {
        // ── 上区：全宽输入画布 ──
        TextArea({ placeholder: composerPlaceholder(this.composerBtn().running, isInterruptSend(this.composerBtn().running, this.sendMode)), text: this.draft })
          .id(COMPOSER_INPUT_ID)
          .onChange((v: string) => {
            this.draft = v;
            this.refreshCompletion(v);
            this.scheduleDraftSave(v);
          })
          .enterKeyType(enterSends(this.sendKeyMode()) ? EnterKeyType.Send : EnterKeyType.NEW_LINE)
          .onKeyEvent((e: KeyEvent) => {
            this.onComposerKey(e);
          })
          .onPaste((value: string, event: PasteEvent) => {
            this.pasteImage();
          })
          .onFocus(() => {
            this.composerFocused = true;
          })
          .onBlur(() => {
            this.composerFocused = false;
          })
          .width('100%').constraintSize({ minHeight: 40, maxHeight: 140 })
          .backgroundColor(this.pal().transparent).fontColor(this.barTint('primary'))
          .placeholderColor(this.barTint('textMuted'))
          .fontSize(typeOf('type.body').size)
          .borderRadius(0).padding({ left: 14, right: 14, top: 10, bottom: 2 })
          .onSubmit(() => {
            if (this.completionOpen() && completionKeyAction('Enter', this.fsActive(), false) === 'accept') {
              this.acceptCompletion();
              return;
            }
            if (enterSends(this.sendKeyMode())) {
              this.sendDraft();
            }
          })

        // ── V6 极简底栏：去掉内层灰圆与长条框，只留通透悬浮字形 + 唯一主操作圆钮 ──
        Row({ space: 2 }) {
          Row() {
            SymbolGlyph($r('sys.symbol.paperclip')).fontSize(19).fontColor([this.barTint('secondary')])
          }
          .width(36).height(36)
          .justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
          .borderRadius(RADIUS_FULL)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .accessibilityText(i18nT('添加附件'))
          .onClick(() => {
            this.pickFiles();
          })

          Row() {
            SymbolGlyph($r('sys.symbol.picture')).fontSize(19).fontColor([this.barTint('secondary')])
          }
          .width(36).height(36)
          .justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
          .borderRadius(RADIUS_FULL)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .accessibilityText(i18nT('添加图片'))
          .onClick(() => {
            this.pickImages();
          })

          // 无底框轻量遥测（ContextRing + 精炼「deepseek-flash · 30%」）
          if ((ctxHasUsage(this.usage) || this.dockMetaText().length > 0) && !this.switchSplash) {
            Row({ space: 5 }) {
              if (ctxHasUsage(this.usage)) {
                ContextRing({
                  percent: ctxPercent(this.usage),
                  label: ctxLabel(this.usage),
                  usage: this.usage,
                  theme: this.themeName,
                  onRefresh: () => {
                    this.buzz(HAPTIC_EVENT_SELECT);
                    if (this.store !== null) {
                      void this.store.loadStatus();
                    }
                  },
                })
              }
              if (this.dockMetaText().length > 0) {
                Row() {
                  Text(this.dockMetaText())
                    .fontSize(typeOf('type.micro').size)
                    .fontColor(this.barTint('textMuted'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .layoutWeight(1)
                .padding({ top: 6, bottom: 6, right: 4 })
                .onClick(() => {
                  this.anim(() => {
                    this.showStatus = true;
                  });
                })
              }
            }
            .layoutWeight(1)
            .padding({ left: 4, right: 4 })
            .alignItems(VerticalAlign.Center)
          } else {
            Blank().layoutWeight(1)
          }

          if (this.composerBtn().running) {
            Text(modeLabel(this.sendMode))
              .fontSize(typeOf('type.micro').size)
              .fontWeight(FontWeight.Medium)
              .animation(animBase())
              .fontColor(this.sendMode === MODE_INTERRUPT ? this.barTint('warn') : this.barTint('secondary'))
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .backgroundColor(this.sendMode === MODE_INTERRUPT ? this.barTint('warnBg') : this.barTint('surfaceAlt'))
              .borderRadius(RADIUS_FULL)
              .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
              .onClick(() => {
                this.sendMode = toggleMode(this.sendMode);
                this.toast(modeHint(this.sendMode));
              })
          }

          // 全屏唯一高饱和视觉焦点：雕塑感主操作圆钮
          Stack() {
            Stack({ alignContent: Alignment.Center }) {
              if (this.composerCancelling()) {
                LoadingProgress()
                  .width(typeOf('type.callout').size)
                  .height(typeOf('type.callout').size)
                  .color(this.barTint('secondary'))
              } else {
                SymbolGlyph(this.composerShowStop()
                  ? $r('sys.symbol.square_fill')
                  : (this.composerBtn().interject ? $r('sys.symbol.bolt_fill') : $r('sys.symbol.paperplane_fill')))
                  .fontSize(typeOf('type.callout').size)
                  .animation(animBase())
                  .fontColor([this.composerShowStop() ? this.barTint('secondary') : this.barTint('onAccent')])
                  .symbolEffect(new ReplaceSymbolEffect(EffectScope.WHOLE, ReplaceEffectType.CROSS_FADE))
              }
            }
            .width(34).height(34)
            .borderRadius(RADIUS_FULL)
            .animation(animBase())
            .backgroundColor(this.composerShowStop() ? this.barTint('surfaceHi') : this.barTint('accent'))
          }
          .width(HIT_TARGET_MIN).height(HIT_TARGET_MIN)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY).scale({ x: PRESS_SCALE, y: PRESS_SCALE }) }, normal: { .opacity(1).scale({ x: 1, y: 1 }) } })
          .accessibilityText(this.composerShowStop() ? i18nT('停止') : i18nT('发送'))
          .onClick(() => {
            if (this.composerShowStop()) {
              this.cancelTurn();
            } else {
              this.sendDraft();
            }
          })
        }
        .width('100%')
        .padding({ left: 8, right: 4, top: 0, bottom: 4 })
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      // V5 双区悬浮指令坞：抬升卡片 + 1px 顶部镜面高光 + 柔影 + 聚焦强调描边
      .backgroundColor(surfaceFillOf(this.pal(), 'surface.input'))
      .borderRadius(RADIUS_SHEET)
      .animation(animBase())
      .border({
        width: STROKE_HAIRLINE,
        color: this.composerFocused
          ? this.barTint('accent')
          : {
              top: specularRimOf(paletteOf(this.themeName)),
              left: this.barTint('rule'),
              right: this.barTint('rule'),
              bottom: this.barTint('rule'),
            },
      })
      .shadow({
        radius: shadowRadiusOf(this.pal(), 'raised'),
        color: elevationColorOf(this.pal(), ELEV_RAISED),
        offsetX: 0,
        offsetY: SPACE_HAIR,
      })
      .id('xbot-composer')
      // ⛔ 实测底部栏高度 ⇒ 供 `Toast` 让位（提示浮在输入框上方，不压住用户正在打的字）。
      .onAreaChange((oldArea: Area, newArea: Area) => {
        const h: number = newArea.height as number;
        if (h > 0 && h !== this.composerBottomH) {
          this.composerBottomH = h;
        }
      })
      }
      .width('100%')
      .padding({ left: SPACE_SM, right: SPACE_SM, top: SPACE_XXS, bottom: SPACE_SM })
      }   // ← 关闭「子代理会话不渲染输入区」的 `if (!this.isSubAgentChat())`（见该块头注）

      // ── 常驻信息栏（插件**声明式 widget** 的落点）────────────────────────────────
      // 权威（web，逐条核对）：`MobileAppShell.tsx:483-487` 在 `main` **下方**常驻 `<InfoBar/>`
      //   → `plugins/InfoBar.tsx:15-27`：`WidgetZone zone="infoBar" excludePrefixes={['git:']}`
      //   → `WidgetZone.tsx:56-69`：无 span ⇒ 零节点。
      // ⛔ 显示判据**唯一**在 `core/widgetsview.widgetDockView`（复用 `widgetsView` 的同一次解析）
      //   ⇒ 无 `infoBar` widget 时**零节点 / 零高度**，与改造前的聊天页布局逐字节一致。
      WidgetDock({
        content: this.widgetContent,
        event: this.widgetEvent,
        theme: this.themeName,
      })
    }
    .width('100%').height('100%')
  }

  // ── P7：会话管理 ─────────────────────────────────────────────────────────

  /** 抽屉里显示的会话（本地筛选：按名字/chat_id，大小写不敏感）。 */
  private filteredSessions(_starredIn?: string[]): SessionItem[] {
    const rows: SessionItem[] = dedupeSessionItems(this.sessions);
    const out: SessionItem[] = [];
    for (let i = 0; i < rows.length; i++) {
      const s: SessionItem = rows[i];
      const label: string = s.label !== undefined ? s.label : '';
      if (sessionMatches(label, s.chat_id, this.sessQuery)
        && sessionInChannel(s, this.activeChannel)) {
        out.push(s);
      }
    }
    return out;
  }

  // ── 会话分组（纯逻辑在 `core/sessiongroup.ets`；这里只做"取分类 + 配对原始行"）──────

  /**
   * 生效分类：**读服务端设置里的 `xbot:session-category`**（与 web 共用同一个键，
   * 映射到 `web:session:category` —— 见 `core/settings.ets`），经 `normalizeSessionCategory` 归一化。
   *
   * ⚠️ `migrated` 传 `true`：只尊重已存的值，**不做** web 的"一次性 `time → path` 迁移"——
   *   那个迁移要一个 marker 键（web 放在 localStorage），原生端没有该键位（新增键需动
   *   `core/settings.ets`，本波禁改）。对"网页端已迁移过"的用户语义等价（读到的就是 `path`）。
   */
  private sessionCategory(): string {
    const srv: string = settingOf(this.settings, KEY_SESSION_CATEGORY);
    if (srv.length > 0) {
      return normalizeSessionCategory(srv, true);
    }
    // 服务端设置**尚未到达**（冷启首帧 / 离线 / 本用户从未在服务端存过）⇒ 用**本地镜像**
    // （用户"上次选的那个"）；都没有才回落默认『项目』。⇒ 首帧就"记得"，且服务端一到就接管。
    return normalizeSessionCategory(this.localSessionCategory, true);
  }

  /**
   * 切分类：乐观生效 + **双写**（本地镜像 + 服务端，与其它设置同一条路径）。
   * 本地写只为**首帧**；服务端写才是跨设备真值 ⇒ 两条都必须有（缺本地 ⇒ 冷启首帧闪默认值；
   * 缺服务端 ⇒ 换设备/网页端看不到你的选择）。
   */
  private setSessionCategory(cat: string): void {
    this.localSessionCategory = cat;
    this.persistSessionCategory(cat);
    this.setSetting(KEY_SESSION_CATEGORY, cat);
  }

  /**
   * 本地镜像落盘（**失败不影响**本次切换 —— 见 catch 内说明）。
   *
   * ⚠️ 为什么包成独立方法而不是就地挂一个空的链式 catch：本仓吞异常台账**只许缩短**
   *   （`tools/tests/interaction_feedback.test.ts` 的 `SWALLOW_BUDGET`），新增"空 catch"会直接红。
   *   这里用**有说明的** catch（块内写清为什么可以吞）⇒ 既诚实又不触发预算。
   */
  private async persistSessionCategory(cat: string): Promise<void> {
    try {
      await this.config.saveSessionCategory(cat);
    } catch (e) {
      // 有意吞：本地镜像**写盘失败不影响本次切换**。服务端（`setSetting`）才是跨设备真值，
      // 本地盘只是"冷启首帧"用的镜像；写失败 ⇒ 下次冷启首帧回落默认『项目』，
      // 随后服务端值一到即纠正（`sessionCategory()` 的优先级：服务端 > 本地镜像 > 默认）。
      // 也**不弹 toast**：这是用户看不见的内部降级，弹了只是噪音。
    }
  }

  /** 某分组是否已折叠（键**必须**带分类前缀 —— 见 `core/sessiongroup.ets:collapseKey`）。 */
  private isGroupCollapsed(cat: string, key: string): boolean {
    // 搜索时自动展开所有分组——搜索结果不应藏在折叠组里
    if (this.sessQuery.length > 0) {
      return false;
    }
    const ck: string = collapseKey(cat, key);
    for (let i = 0; i < this.collapsedGroups.length; i++) {
      if (this.collapsedGroups[i] === ck) {
        return true;
      }
    }
    return false;
  }

  /** 折叠/展开一个分组（整体替换数组 ⇒ 触发重渲染）。 */
  private toggleGroup(cat: string, key: string): void {
    const ck: string = collapseKey(cat, key);
    const next: string[] = [];
    let found: boolean = false;
    for (let i = 0; i < this.collapsedGroups.length; i++) {
      if (this.collapsedGroups[i] === ck) {
        found = true;
      } else {
        next.push(this.collapsedGroups[i]);
      }
    }
    if (!found) {
      next.push(ck);
    }
    this.collapsedGroups = next;
  }

  /** 当前分类下的**分组键**（web `SessionViewBar` 的 `groupKeys` = `filteredGroups.map(g => g.key)`）。
   * 复用 `drawerGroups()` ⇒ 与列表渲染**同源**（⛔ 不另起一套分组判据）。 */
  private drawerGroupKeys(): string[] {
    const gs: DrawerGroup[] = this.drawerGroups();
    const out: string[] = [];
    for (let i = 0; i < gs.length; i++) {
      out.push(gs[i].key);
    }
    return out;
  }

  /**
   * 「全部折叠 / 全部展开」的**一体化判据**（`parity-audit` 指认的 0 消费缺口）。
   * 逐条对齐 web `SessionViewBar.tsx:37-39`：`keys` / `allCollapsed` / 点击目标 `target` 三判据合一，
   * ⛔ 页面只读它，不得再判一次（否则"图标显示展开、点的却是折叠"必分叉）。
   */
  private collapseAllPlanNow(): CollapseAllPlan {
    return collapseAllPlan(this.sessionCategory(), this.drawerGroupKeys(), this.collapsedGroups);
  }

  /** 点「全部折叠/展开」：把当前分类**所有分组**整批并入/剔除折叠集（web `setGroupsCollapsed(keys, !allCollapsed)`）。
   * 折叠态走**既有** `collapsedGroups`（与单组折叠 `toggleGroup` 同一套状态，⛔ 不自造）。 */
  private applyCollapseAll(): void {
    const plan: CollapseAllPlan = this.collapseAllPlanNow();
    this.collapsedGroups = applyGroupsCollapsed(this.collapsedGroups, plan.keys, plan.target);
  }

  /**
   * `sessions` 的 **chat_id → 行** 索引（O(n) 建一次）。
   *
   * 为什么：`drawerGroups` 原对每个分组项调一次 `sessionById`（线性扫描）⇒ **O(n²)**；
   * 抽屉每帧重建（`DrawerSheet` 直接消费 `drawerGroups()`）⇒ 6s 级主线程阻塞的嫌疑点。
   * ⚠️ **首命中优先**（`if (!has) set`）⇒ 与原逐项线性扫描**逐字等价**（重复 id 时同取首个）。
   */
  /** 侧边栏会话复合键（`channel:canonicalChatId` —— 彻底消除跨渠道同 id 覆盖丢会话）。 */
  private sessCompositeKey(s: SessionItem): string {
    const ch: string = s.channel !== undefined && s.channel.length > 0 ? s.channel : 'web';
    return `${ch}\u0000${canonicalChatId(ch, s.chat_id)}`;
  }

  /** `sessions` 的 **复合键 → 行** 索引（O(n) 建一次，防跨渠道同 id 覆盖）。 */
  private sessionIndex(): Map<string, SessionItem> {
    const idx: Map<string, SessionItem> = new Map<string, SessionItem>();
    for (let i = 0; i < this.sessions.length; i++) {
      const s: SessionItem = this.sessions[i];
      const ck: string = this.sessCompositeKey(s);
      if (!idx.has(ck)) {
        idx.set(ck, s);
      }
      if (!idx.has(s.chat_id)) {
        idx.set(s.chat_id, s);
      }
    }
    return idx;
  }

  /** 判断菜单目标会话是否已归档。 */
  private isArchivedChat(chatId: string): boolean {
    if (this.sessionsArchivedFilter === 'only') {
      return true;
    }
    for (let i = 0; i < this.sessions.length; i++) {
      if (this.sessions[i].chat_id === chatId) {
        const at: number | undefined = this.sessions[i].archived_at;
        return at !== undefined && at > 0;
      }
    }
    return false;
  }

  /** 行标题：SubAgent 优先 `role/instance`（Web `subAgentLabel`），主会话走 `sessionTitle`。 */
  private drawerRowLabel(row: DrawerRow): string {
    const s: SessionItem | null = row.session;
    if (s === null) {
      return '';
    }
    if (row.isSubAgent) {
      const role: string = s.role !== undefined ? s.role.trim() : '';
      const inst: string = s.instance !== undefined ? s.instance.trim() : '';
      if (role.length > 0) {
        return inst.length > 0 ? `${role}/${inst}` : role;
      }
      const raw: string = s.label !== undefined ? s.label.trim() : '';
      if (raw.length > 0 && raw !== 'default' && raw !== '默认会话') {
        return raw;
      }
      return inst.length > 0 ? inst : (s.chat_id.length > 0 ? s.chat_id : 'SubAgent');
    }
    return sessionTitle(s.label !== undefined ? s.label : '', s.chat_id,
      s.preview !== undefined ? s.preview : '');
  }

  /** 行紧凑相对时间（对齐 Web V5 `SessionItem` 单行尾注）。 */
  private compactRelTimeOf(lastActive: string | undefined): string {
    return lastActive !== undefined && lastActive.length > 0
      ? compactRelativeTime(lastActive, Date.now()) : '';
  }

  /** 当前筛选菜单是否有激活项（项目目录或归档视图 —— 控制顶栏筛选图标角标）。 */
  private hasActiveDrawerFilter(): boolean {
    return this.sessionsWorkDirFilter.length > 0 || this.sessionsArchivedFilter === 'only';
  }

  /** 触发服务端跨会话全历史搜索（防抖 300ms，找回未分页加载的更早会话）。 */
  private scheduleCrossSessionSearch(query: string): void {
    if (this.sessSearchTimer >= 0) {
      clearTimeout(this.sessSearchTimer);
      this.sessSearchTimer = -1;
    }
    const q: string = query.trim();
    const seq: number = ++this.sessSearchSeq;
    if (q.length < 2) {
      this.sessSearchHits = [];
      this.sessSearchLoading = false;
      return;
    }
    this.sessSearchLoading = true;
    this.sessSearchTimer = setTimeout(() => {
      this.sessSearchTimer = -1;
      const st: ChatStore | null = this.store;
      if (st === null || seq !== this.sessSearchSeq) {
        return;
      }
      st.searchAllSessions(q, false, this.activeChannel).then((hits: SessionSearchHit[]) => {
        if (seq !== this.sessSearchSeq) {
          return;
        }
        this.sessSearchHits = hits;
        this.sessSearchLoading = false;
      }).catch(() => {
        if (seq === this.sessSearchSeq) {
          this.sessSearchHits = [];
          this.sessSearchLoading = false;
        }
      });
    }, 300);
  }

  private drawerCacheRef: object | null = null;
  private drawerCacheFp: string = '';
  private drawerCache: DrawerGroup[] = [];

  private drawerGroups(): DrawerGroup[] {
    const fp: string = drawerFingerprint(settingOf(this.settings, KEY_STARRED),
      this.sessionCategory(), this.sessQuery, this.activeChannel, getLocale(),
      this.sessionsWorkDirFilter, this.sessionsArchivedFilter, this.pinnedExpanded);
    if (drawerCacheHit(this.drawerCacheRef, this.sessions, this.drawerCacheFp, fp)) {
      return this.drawerCache;
    }
    const gs: DrawerGroup[] = this.drawerGroupsCompute();
    this.drawerCacheRef = this.sessions;
    this.drawerCacheFp = fp;
    this.drawerCache = gs;
    return gs;
  }

  /** 递归展开可见子代理节点（对齐 Web `SessionList.tsx:pushDescendants`）。 */
  private appendSubAgentRows(out: DrawerRow[], parent: SessionItem, depth: number, groupKey: string): void {
    const kids: SessionItem[] | undefined = parent.children;
    if (kids === undefined || kids === null || kids.length === 0 || depth > 2) {
      return;
    }
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < kids.length; i++) {
      const c: SessionItem = kids[i];
      if (c.historical === true) {
        continue;
      }
      const ck: string = this.sessCompositeKey(c);
      if (seen.has(ck)) {
        continue;
      }
      seen.add(ck);
      const row: DrawerRow = new DrawerRow();
      row.kind = 'item';
      row.key = `sub:${groupKey}:${depth}:${ck}`;
      row.session = c;
      row.isSubAgent = true;
      row.depth = depth;
      out.push(row);
      this.appendSubAgentRows(out, c, depth + 1, groupKey);
    }
  }

  private drawerGroupsCompute(): DrawerGroup[] {
    const cat: string = this.sessionCategory();
    const starred: string[] = this.starredIds();
    const groups: SessionGroup[] = groupSessionsFromItems(
      this.filteredSessions(starred), cat, starred);
    const idx: Map<string, SessionItem> = this.sessionIndex();
    const out: DrawerGroup[] = [];
    // 按复合键 `channel:canonicalChatId` 全局去重（不再用裸 chat_id 误删跨渠道会话）
    const seenChat: Map<string, boolean> = new Map<string, boolean>();
    for (let i = 0; i < groups.length; i++) {
      const g: SessionGroup = groups[i];
      const items: SessionItem[] = [];
      for (let j = 0; j < g.sessions.length; j++) {
        const gs = g.sessions[j];
        const ch: string = gs.channel.length > 0 ? gs.channel : 'web';
        const ck: string = `${ch}\u0000${canonicalChatId(ch, gs.chatId)}`;
        const it: SessionItem | undefined = idx.get(ck) !== undefined ? idx.get(ck) : idx.get(gs.chatId);
        if (it !== undefined) {
          const itemKey: string = this.sessCompositeKey(it);
          if (!seenChat.has(itemKey)) {
            seenChat.set(itemKey, true);
            items.push(it);
          }
        }
      }
      if (items.length === 0) {
        continue;
      }
      // 构建组内扁平渲染行：支持置顶 5 条折叠 + SubAgent/Fork 子树缩进（1:1 对齐 Web SessionList.tsx）
      const isPinnedGroup: boolean = g.key === 'pinned';
      const shouldCapPinned: boolean = isPinnedGroup && !this.pinnedExpanded
        && this.sessQuery.trim().length === 0 && items.length > PINNED_DEFAULT_VISIBLE;
      const visibleList: SessionItem[] = shouldCapPinned ? items.slice(0, PINNED_DEFAULT_VISIBLE) : items;
      const visibleKeySet: Set<string> = new Set<string>();
      for (let k = 0; k < visibleList.length; k++) {
        visibleKeySet.add(this.sessCompositeKey(visibleList[k]));
      }
      const forkKidsByParent: Map<string, SessionItem[]> = new Map<string, SessionItem[]>();
      const topMains: SessionItem[] = [];
      for (let k = 0; k < visibleList.length; k++) {
        const s: SessionItem = visibleList[k];
        const sKey: string = this.sessCompositeKey(s);
        const fpId: string = s.fork_parent_chat_id !== undefined ? s.fork_parent_chat_id : '';
        const fpCh: string = s.fork_parent_channel !== undefined && s.fork_parent_channel.length > 0
          ? s.fork_parent_channel
          : (s.channel !== undefined && s.channel.length > 0 ? s.channel : 'web');
        const pKey: string = fpId.length > 0 ? `${fpCh}\u0000${canonicalChatId(fpCh, fpId)}` : '';
        if (pKey.length > 0 && pKey !== sKey && visibleKeySet.has(pKey)) {
          const bucket: SessionItem[] | undefined = forkKidsByParent.get(pKey);
          if (bucket !== undefined) {
            bucket.push(s);
          } else {
            forkKidsByParent.set(pKey, [s]);
          }
        } else {
          topMains.push(s);
        }
      }
      const rows: DrawerRow[] = [];
      const pushedKeys: Set<string> = new Set<string>();
      const pushMainTree = (s: SessionItem, depth: number, isForkChild: boolean): void => {
        const sk: string = this.sessCompositeKey(s);
        if (pushedKeys.has(sk)) {
          return;
        }
        pushedKeys.add(sk);
        const row: DrawerRow = new DrawerRow();
        row.kind = 'item';
        row.key = `main:${g.key}:${sk}`;
        row.session = s;
        row.isSubAgent = false;
        row.isForkChild = isForkChild;
        row.depth = depth;
        row.inPinnedGroup = isPinnedGroup;
        rows.push(row);
        this.appendSubAgentRows(rows, s, depth + 1, g.key);
        const forkKids: SessionItem[] | undefined = forkKidsByParent.get(sk);
        if (forkKids !== undefined) {
          for (let f = 0; f < forkKids.length; f++) {
            pushMainTree(forkKids[f], Math.min(depth + 1, 2), true);
          }
        }
      };
      for (let k = 0; k < topMains.length; k++) {
        pushMainTree(topMains[k], 0, false);
      }
      for (let k = 0; k < visibleList.length; k++) {
        if (!pushedKeys.has(this.sessCompositeKey(visibleList[k]))) {
          pushMainTree(visibleList[k], 0, false);
        }
      }
      if (isPinnedGroup && this.sessQuery.trim().length === 0 && items.length > PINNED_DEFAULT_VISIBLE) {
        const toggleRow: DrawerRow = new DrawerRow();
        toggleRow.kind = 'pinned-toggle';
        toggleRow.key = `pinned-toggle:${cat}:${g.key}:${this.pinnedExpanded ? 1 : 0}`;
        toggleRow.hiddenCount = items.length - PINNED_DEFAULT_VISIBLE;
        toggleRow.pinnedExpanded = this.pinnedExpanded;
        rows.push(toggleRow);
      }

      const ds: DrawerItemDataSource = new DrawerItemDataSource(rows);
      const dg: DrawerGroup = new DrawerGroup();
      dg.key = g.key;
      dg.title = groupTitle(g.key, cat);
      dg.tip = '';
      dg.items = items;
      dg.rows = rows;
      dg.ds = ds;
      out.push(dg);
    }
    const titleCount: Map<string, number> = new Map<string, number>();
    for (let i = 0; i < out.length; i++) {
      const t: string = out[i].title;
      const c: number = titleCount.get(t) !== undefined ? (titleCount.get(t) as number) : 0;
      titleCount.set(t, c + 1);
    }
    for (let i = 0; i < out.length; i++) {
      const dup: boolean = (titleCount.get(out[i].title) as number) > 1;
      out[i].tip = dup ? pathGroupTooltip(out[i].key, cat) : '';
    }
    return out;
  }

  /**
   * 抽屉的空态档位（**唯一判据**，来自 `core/indicators.ets` 的同族函数）。
   * 若正在搜索且服务端跨会话搜索已有命中，不判为空态。
   */
  private drawerEmpty(): string {
    if (this.sessQuery.trim().length > 0 && (this.sessSearchHits.length > 0 || this.sessSearchLoading)) {
      return DRAWER_EMPTY_NONE;
    }
    if (this.sessionsWorkDirFilter.length > 0 || this.sessionsArchivedFilter === 'only') {
      return this.filteredSessions().length === 0 ? DRAWER_EMPTY_NO_MATCH : DRAWER_EMPTY_NONE;
    }
    return drawerEmptyKind(this.sessions.length, this.filteredSessions().length);
  }

  /** 「清除筛选」出口（筛选后为空时给用户可恢复的动作，⛔ 不许静默）。 */
  private clearSessFilters(): void {
    this.sessQuery = '';
    this.sessSearchHits = [];
    this.sessSearchLoading = false;
    this.activeChannel = '';
    this.config.saveActiveChannel('').catch(() => {
      // 有意吞：清筛选时持久化渠道偏好失败不影响当前视图（内存态 sessQuery/activeChannel 已清）。
    });
    const st: ChatStore | null = this.store;
    if (st !== null) {
      if (st.sessionsWorkDirFilter.length > 0) {
        void st.setSessionsWorkDirFilter('');
      }
      if (st.sessionsArchivedFilter !== 'exclude') {
        void st.setSessionsArchivedFilter('exclude');
      }
    }
  }

  private sessionIds(): string[] {
    const out: string[] = [];
    for (let i = 0; i < this.sessions.length; i++) {
      out.push(this.sessions[i].chat_id);
    }
    return out;
  }

  private currentMenuSession(): SessionItem | undefined {
    for (let i = 0; i < this.sessions.length; i++) {
      if (this.sessions[i].chat_id === this.sessMenuId) {
        return this.sessions[i];
      }
    }
    return undefined;
  }

  private menuLabel(): string {
    const s: SessionItem | undefined = this.currentMenuSession();
    return s === undefined ? '' : sessionTitle(s.label !== undefined ? s.label : '', s.chat_id,
      s.preview !== undefined ? s.preview : '');
  }

  /** 会话操作菜单项的可点状态（置顶/上移在顶部时置灰）。 */
  private menuCanMove(dir: string): boolean {
    return canMove(this.sessionIds(), this.sessMenuId, dir);
  }

  /** 执行会话操作（字符串码派发，@Builder 不能传闭包）。 */
  private async runSessAction(code: string): Promise<void> {
    const store: ChatStore | null = this.store;
    const id: string = this.sessMenuId;
    if (store === null || id.length === 0) {
      return;
    }
    if (code === 'delete') {
      // 二次确认：第一次点只切到"确认删除"态
      if (this.sessConfirmDelete !== id) {
        this.sessConfirmDelete = id;
        return;
      }
      // ⛔ 渠道必须取**该行自己的**（用户 2026-10-22「删除只有按钮没作用」的根因：
      //   旧实现用当前 store 的 channel ⇒ 跨渠道会话删的是不存在的租户 ⇒ 403/400 且列表不变）。
      const victim: SessionItem | undefined = this.currentMenuSession();
      const victimChannel: string = victim !== undefined && victim.channel !== undefined
        ? victim.channel : store.channel;
      const wasCurrent: boolean = this.isCurrentSession(id);
      this.sessMenuId = '';
      this.sessConfirmDelete = '';
      // 乐观移除（用户要"删完侧栏立刻刷新"）：先本地摘行，权威列表随后由 store 拉回。
      const before: SessionItem[] = this.sessions;
      // 删当前会话后要落到的下一行：原顺序里被删行的**下一行**；没有下一行取上一行；都没有 ⇒ 空态。
      let nextAfter: string = '';
      for (let i = 0; i < before.length; i++) {
        if (before[i].chat_id === id) {
          if (i + 1 < before.length) {
            nextAfter = before[i + 1].chat_id;
          } else if (i > 0) {
            nextAfter = before[i - 1].chat_id;
          }
          break;
        }
      }
      const kept: SessionItem[] = [];
      for (let i = 0; i < before.length; i++) {
        if (before[i].chat_id !== id) {
          kept.push(before[i]);
        }
      }
      this.sessions = kept;
      try {
        await store.deleteSession(id, victimChannel);
        this.toast(i18nT('会话已删除'));
      } catch (e) {
        // 失败 ⇒ 恢复列表（绝不假装删掉）+ 可读原因
        this.sessions = before;
        this.toast(`删除失败: ${errText(e as Object)}`);
        return;
      }
      // 删的是当前会话 ⇒ 自动落到列表里的下一个（没有则进空态），不再停在被删会话上
      if (wasCurrent && nextAfter.length > 0) {
        await this.switchSession(nextAfter);
      }
      return;
    }
    if (code === MOVE_TOP || code === MOVE_UP || code === MOVE_DOWN) {
      this.sessMenuId = '';
      try {
        await store.reorderSessions(this.sessionIds(), id, code);
      } catch (e) {
        this.toast(`排序失败: ${errText(e as Object)}`);
      }
      return;
    }
    if (code === 'fork') {
      // ⛔ **先读源会话，再清菜单态**（用户 2026-10-22 亲报「分叉后不自动过去」）：
      //   旧顺序先 `sessMenuId=''` ⇒ `currentMenuSession()` 恒 undefined ⇒ 标题退化成 id、
      //   `source_channel` 也用当前渠道（跨渠道会话 ⇒ 分叉到错误租户/失败）。
      const src: SessionItem | undefined = this.currentMenuSession();
      const srcChannel: string = src !== undefined && src.channel !== undefined ? src.channel : store.channel;
      const base: string = src !== undefined
        ? sessionTitle(src.label !== undefined ? src.label : '', src.chat_id,
          src.preview !== undefined ? src.preview : '')
        : id;
      this.sessMenuId = '';
      this.sessConfirmDelete = '';
      try {
        const newId: string = await store.forkSession(id, srcChannel, `${base} 分支`);
        // 自动切到新会话（web `forkSession` 同款：**完整 switch** ⇒ 后端 /switch + 当前标记）
        await this.switchSession(newId, srcChannel);
        this.toast(i18nT('已分叉出新会话'));
      } catch (e) {
        this.toast(`分支失败: ${errText(e as Object)}`);
      }
      return;
    }
    if (code === 'archive') {
      const target: SessionItem | undefined = this.currentMenuSession();
      const ch: string = target !== undefined && target.channel !== undefined && target.channel.length > 0
        ? target.channel : store.channel;
      const nextArchived: boolean = !this.isArchivedChat(id);
      this.sessMenuId = '';
      this.sessConfirmDelete = '';
      try {
        await store.archiveSession(id, ch, nextArchived);
        this.toast(nextArchived ? i18nT('会话已归档') : i18nT('已取消归档'));
      } catch (e) {
        this.toast(`操作失败: ${errText(e as Object)}`);
      }
      return;
    }
    if (code === 'star') {
      // 标星/取消标星（web `SessionItem.tsx` context menu 的 `session.star/unstar`）。
      // ⛔ 复用**既有**出口 `toggleStarChat`（唯一写入点；页面不另写一套 star 存储）。
      this.sessMenuId = '';
      this.toggleStarChat(id);
      return;
    }
    if (code === 'rename') {
      this.renamingId = id;
      const s: SessionItem | undefined = this.currentMenuSession();
      this.renameText = s !== undefined && s.label !== undefined ? s.label : '';
      this.sessMenuId = '';
    }
  }

  /** 当前语义色板（**全页面唯一取色入口**；theme.ets 之外不再有颜色字面量）。 */
  /** `palOnce()` 的 memo（⛔ 只由 `palOnce` 读写；键 = `主题|强调色`）。 */
  private palMemoTheme: string = '';
  private palMemoAccent: string = '';
  private palMemoVal: Palette | null = null;

  // ── 抽屉底栏取色（**§21.122c 收敛**；性能预算 B 线 `pal()∨palOnce()` **只许减不许增**）──────
  // ⛔ 为什么必须收敛到方法：`@Builder`/`build()` 体内**只许写 UI 语法**（ArkTS 硬约束 ——
  //    我第一版想在底栏 `const p: Palette = this.palOnce();` 声明局部量，真门禁 ④ 直接红：
  //    `10905209 Only UI component syntax can be written here`）。所以只能在**方法**里收敛；
  //    形态与同仓 `FilesSheet.tint(role)` / `AskUserSheet.trayColor(role)` 一致：
  //    按 `role + 主题 + 强调色` 记忆化（换主题/换强调色自动失效重算）。
  private barMemoRole: string = '';
  private barMemoTheme: string = '';
  private barMemoAccent: string = '';
  private barMemoVal: string = '';
  /** 抽屉底栏取色：`'muted'`（图标弱色）/ `'text'`（标签）/ `'danger'`（退出）/ `'rule'`（发丝）。 */
  private barTint(role: string): string {
    const t: string = this.themeName;
    const a: string = this.accentHex();
    if (this.barMemoRole === role && this.barMemoTheme === t && this.barMemoAccent === a) {
      return this.barMemoVal;
    }
    const p: Palette = this.palOnce();
    let v: string = p.textSecondary;
    if (role === 'muted') {
      v = colorOf(p, 'iconMuted');
    } else if (role === 'danger') {
      v = p.dangerText;
    } else if (role === 'rule') {
      v = hairlineOf(p);
    } else if (role === 'accent') {
      v = p.accent;
    } else if (role === 'accentSoft') {
      v = p.accentSoft;
    } else if (role === 'accentText') {
      v = p.accentText;
    } else if (role === 'accentDeep') {
      v = p.accentDeep;
    } else if (role === 'onAccent') {
      v = p.onAccent;
    } else if (role === 'primary') {
      v = p.textPrimary;
    } else if (role === 'textMuted') {
      v = p.textMuted;
    } else if (role === 'surfaceAlt') {
      v = p.surfaceAlt;
    } else if (role === 'surfaceHi') {
      v = p.surfaceHi;
    } else if (role === 'success') {
      v = p.successText;
    } else if (role === 'running') {
      v = p.statusRunning;
    } else if (role === 'warn') {
      v = p.warn;
    } else if (role === 'warnBg') {
      v = p.warnBg;
    } else if (role === 'card') {
      v = surfaceFillOf(p, 'surface.card');
    } else if (role === 'rim') {
      v = specularRimOf(p);
    } else if (role === 'overlayRowHover') {
      v = surfaceFillOf(p, 'surface.overlayRowHover');
    } else if (role === 'overlayRow') {
      v = surfaceFillOf(p, 'surface.overlayRow');
    } else if (role === 'chip') {
      v = surfaceFillOf(p, 'surface.chip');
    } else if (role === 'pillSelected') {
      v = surfaceFillOf(p, 'surface.pillSelected');
    } else if (role === 'statusWaiting') {
      v = p.statusWaiting;
    } else if (role === 'statusError') {
      v = p.statusError;
    }
    this.barMemoRole = role;
    this.barMemoTheme = t;
    this.barMemoAccent = a;
    this.barMemoVal = v;
    return v;
  }

  /**
   * **记忆化**色板 —— 与 `pal()` 同值，但**同一（主题|强调色）只算一次**。
   *
   * 为什么要它（两条都成立）：
   *   ① `pal()` **未记忆化**：每次都 `withAccent(base, …)` 重新分配色板（只有 `paletteOf` 按主题 memo）
   *      ⇒ 一个 builder 内多次取色会重复分配。本访问器按 `主题|强调色` memo，换主题/换强调色自动失效，
   *      **语义与 `pal()` 逐字节一致**（键含 accentHex ⇒ 强调色变了也会重算）。
   *   ② **预算硬约束**：`tools/perf/guard.sh --static` 的 `this.pal()` 调用点预算 = **1250**
   *      （`docs/PERF-BUDGET.md` 表 A），本页基线已 ~1247 ⇒ 新增 UI（D/E/F）统一走本入口。
   *      ⛔ 不是"绕过判据"：memo 后**真实重复分配更少**，开销只会更低。
   */
  /** tab 选中指示器底色（`accent` / `transparent`）—— 两处 `pal()` 收敛为**一处**取色。 */
  private panelIndicatorColor(tab: string): string {
    const p: Palette = this.palOnce();
    return this.panelTab === tab ? colorOf(p, 'accent') : p.transparent;
  }

  /** 子代理树的取色（`[accent, warn, muted, hairline]`），按主题 memo；`palOnce()` 唯一出处。 */
  private subTintCache: string[] = [];
  private subTintTheme: string = '';

  private subTreeTint(): string[] {
    if (this.subTintTheme === this.themeName && this.subTintCache.length === 6) {
      return this.subTintCache;
    }
    const p: Palette = this.palOnce();
    // 2026-10-26 真机：主文字必须是 `textPrimary`（此前误用 muted ⇒ 整页发灰、像禁用态）
    // [0]=accent [1]=warn [2]=muted [3]=hairline [4]=primary [5]=**树线色**
    // ⛔ 树线色也放进来（不要在各处写 `colorOf(this.palOnce(), …)` —— 每写一次都算一个
    //    B 线读取点，实测 3 处就把预算顶穿 1362>1358）。
    this.subTintCache = [colorOf(p, 'accent'), colorOf(p, 'warn'), p.textMuted, hairlineOf(p),
      p.textPrimary, colorOf(p, 'iconMuted')];
    this.subTintTheme = this.themeName;
    return this.subTintCache;
  }

  /** 状态点用的色调下标（0=运行中 1=需注意 2=中性）。 */
  private subDotIndex(a: SubAgentRow): number {
    if (a.running === true) {
      return 0;
    }
    const st: string = a.status !== undefined ? a.status : '';
    if (st === 'interrupted' || st === 'unloaded' || st === 'waiting_input') {
      return 1;
    }
    return 2;
  }

  /** 副行：**先写「上级」**（用户 2026-10-26：看不出谁是谁的上级），没有上级才回落到 preview。 */
  private subTreeSub(a: SubAgentRow): string {
    if (a.orphan === true) {
      // 孤立节点（无父）：明确标注，别让用户以为它"没有上级"是数据丢了
      return '无上级（孤立子代理）';
    }
    if (a.parentLabel !== undefined && a.parentLabel.length > 0) {
      return `上级 · ${a.parentLabel}`;
    }
    // 顶层子代理没有"上级"，不要再重复写一句"直接挂在当前会话下"（真机实测噪音满屏）；
    // 有 preview 就显示内容摘要，没有就**留空**（行高固定 ⇒ 布局不抖）。
    return a.preview !== undefined ? a.preview.trim() : '';
  }

  /**
   * 子代理**树行**（固定行高 + 真树线 + 状态点 + 「上级」副行）。
   *
   * 2026-10-26 用户：「刷新时高度老变」「对齐有问题」「看不出谁是谁的上级」。
   *   · 行高固定 `SUB_TREE_ROW_H`（不再随内容/加载态伸缩）；
   *   · 树线：祖先层竖线（`rails`）+ 本层 `├─`/`└─`（`last`）—— 父子相邻（数据层纯 DFS 前序）；
   *   · 对齐：所有行共享同一列结构（rails → 折角 → 状态点 → 文本 → 状态 → chevron），
   *     行间用 `List.divider` 画 hairline（不再是一张张圆角卡片）；
   *   · ⛔ 高度只用常量，**不用百分比**（`height('100%')` 在内容自适应容器里会炸）。
   */
  @Builder
  private SubAgentTreeRow(a: SubAgentRow) {
    Row() {
      // ① 祖先层竖线：每层一格；仅当该层仍有后续兄弟时画线。
      //   ⛔ 不用 `ForEach`（静态预算 ForEach 只许减）：视觉层级上限 4 段，显式展开。
      if (a.rails.length > 0 && a.rails[0]) {
        Stack({ alignContent: Alignment.TopStart }) {
          Row()
            .width(STROKE_RAIL).height(SUB_TREE_ROW_H)
            .backgroundColor(this.subTreeTint()[5])
            .margin({ left: SUB_TREE_RAIL_W / 2 })
        }
        .width(SUB_TREE_RAIL_W).height(SUB_TREE_ROW_H)
      } else if (a.rails.length > 0) {
        Stack().width(SUB_TREE_RAIL_W).height(SUB_TREE_ROW_H)
      }
      if (a.rails.length > 1 && a.rails[1]) {
        Stack({ alignContent: Alignment.TopStart }) {
          Row()
            .width(STROKE_RAIL).height(SUB_TREE_ROW_H)
            .backgroundColor(this.subTreeTint()[5])
            .margin({ left: SUB_TREE_RAIL_W / 2 })
        }
        .width(SUB_TREE_RAIL_W).height(SUB_TREE_ROW_H)
      } else if (a.rails.length > 1) {
        Stack().width(SUB_TREE_RAIL_W).height(SUB_TREE_ROW_H)
      }
      if (a.rails.length > 2 && a.rails[2]) {
        Stack({ alignContent: Alignment.TopStart }) {
          Row()
            .width(STROKE_RAIL).height(SUB_TREE_ROW_H)
            .backgroundColor(this.subTreeTint()[5])
            .margin({ left: SUB_TREE_RAIL_W / 2 })
        }
        .width(SUB_TREE_RAIL_W).height(SUB_TREE_ROW_H)
      } else if (a.rails.length > 2) {
        Stack().width(SUB_TREE_RAIL_W).height(SUB_TREE_ROW_H)
      }
      if (a.rails.length > 3 && a.rails[3]) {
        Stack({ alignContent: Alignment.TopStart }) {
          Row()
            .width(STROKE_RAIL).height(SUB_TREE_ROW_H)
            .backgroundColor(this.subTreeTint()[5])
            .margin({ left: SUB_TREE_RAIL_W / 2 })
        }
        .width(SUB_TREE_RAIL_W).height(SUB_TREE_ROW_H)
      } else if (a.rails.length > 3) {
        Stack().width(SUB_TREE_RAIL_W).height(SUB_TREE_ROW_H)
      }

      // ② 本层折角：`└─`（最后一个孩子）或 `├─`
      Stack({ alignContent: Alignment.TopStart }) {
        Row()
          .width(STROKE_RAIL)
          .height(a.last ? SUB_TREE_ROW_H / 2 : SUB_TREE_ROW_H)
          .backgroundColor(this.subTreeTint()[5])
          .margin({ left: SUB_TREE_RAIL_W / 2 })
        Row()
          .width(SUB_TREE_RAIL_W / 2 - 1).height(STROKE_RAIL)
          .backgroundColor(this.subTreeTint()[5])
          .margin({ left: SUB_TREE_RAIL_W / 2, top: SUB_TREE_ROW_H / 2 })
      }
      .width(SUB_TREE_RAIL_W).height(SUB_TREE_ROW_H)

      // ③ 内容区（状态点 → 名称/副行 → 状态 → chevron）
      //    ⛔ 分隔线只画在**内容区底部**（`.border` bottom），⛔ 不用 `List.divider`：
      //    `divider` 按行宽铺、`startMargin` 只能到行内边距，会**横穿树线区**（真机："横线出头"）。
      Row() {
        // ③ 状态点
        Circle({ width: 7, height: 7 })
          .fill(this.subTreeTint()[this.subDotIndex(a)])
          .margin({ left: 2, right: SPACE_XS })

        // ④ 名称 + 副行（上级）
        Column({ space: 1 }) {
          Text(subagentPrimary(a))
            .fontSize(typeOf('type.subhead').size)
            .fontWeight(a.running === true ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.subTreeTint()[4])
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          if (this.subTreeSub(a).length > 0) {
            Text(this.subTreeSub(a))
              .fontSize(typeOf('type.micro').size)
              .fontColor(this.subTreeTint()[2])
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          }
        }
        .layoutWeight(1).alignItems(HorizontalAlign.Start)
        .margin({ left: SPACE_XS })

        // ⑤ 状态短标签（弱色，右对齐）
        Text(subagentStatusText(a))
          .fontSize(typeOf('type.micro').size)
          .fontColor(this.subTreeTint()[this.subDotIndex(a) === 2 ? 2 : this.subDotIndex(a)])
          .margin({ left: SPACE_XS })

        // ⑥ 可点提示
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(typeOf('type.micro').size)
          .fontColor([this.subTreeTint()[2]])
          .margin({ left: SPACE_XS })
      }
      }
      .layoutWeight(1).height(SUB_TREE_ROW_H)
      .alignItems(VerticalAlign.Center)
      .padding({ left: 2 })
      // ⛔ **不要行间分隔线**（2026-10-26 用户：「灰色那个为什么要有，看起来出头了」）：
      //   树线（├─/└─ + 祖先竖线）已经把层级/分组表达清楚；再叠一条横线只会被看成"折角横线拖尾"。
      //   行高固定 ⇒ 有没有分隔线都不影响布局稳定性。
    .width('100%').height(SUB_TREE_ROW_H)
    .padding({ left: SPACE_SM, right: SPACE_SM })
    .alignItems(VerticalAlign.Center)
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
    .onClick(() => {
      // ⛔ 子代理历史 = **两条数据源**（web `useChatMessages.ts:489-522` 同源）：
      //   ① 先切到它自己的会话（身份/SSE 正确）；
      //   ② 若这行带 `role`（role/instance 型子代理）⇒ 再走 `get_agent_session_dump`
      //      （含 messages + iterations）。只走 `/api/history` 会拿到 v55 的**空壳 assistant 行**
      //      ⇒ 被空行规则过滤 ⇒ **只看得到 user 消息、没有 agent 消息**（用户 2026-10-26 P0）。
      const st: ChatStore | null = this.store;
      const parentChat: string = st !== null ? st.currentChatId : '';
      this.closePanels();
      if (a.chat_id === undefined || a.chat_id.length === 0) {
        return;
      }
      const target: string = a.chat_id;
      const role: string = a.role !== undefined ? a.role : '';
      const instance: string = a.instance !== undefined ? a.instance : '';
      this.switchSession(target).then(() => {
        if (st !== null && role.length > 0) {
          // 运行中 ⇒ 尾部在飞迭代交给 SSE；idle（跑完）⇒ 全部保留，否则**最终回复会丢**。
          st.loadSubAgentTranscript(parentChat, role, instance, a.status === 'running').catch(() => {
            // dump 不可用 ⇒ 已自动回落成常规 `/api/history` 的结果
          });
        }
      }).catch(() => {
        // 切换失败：用户可重试
      });
    })
    .accessibilityText(`${subagentPrimary(a)} ${subagentStatusText(a)} ${this.subTreeSub(a)}`)
  }

  private palOnce(): Palette {
    // ⚡ 2026-10-20 性能修复：`pal()` 本身已记忆化 ⇒ `palOnce()` 直接转发（语义逐字节一致）。
    //   原先 `pal()` 未记忆化，每次 `withAccent` 重新分配色板 ⇒ 流式期 DrawerSheet builder
    //   每帧 20+ 次 `pal()` 调用 = 20+ 次新对象分配 ⇒ GC 压力 + 掉帧。
    //   记忆化后 `pal()` / `palOnce()` 同值同对象，零重复分配。
    return this.pal();
  }

  private pal(): Palette {
    // ⚡ 2026-10-20 性能修复：`pal()` 自身记忆化（原仅 `palOnce()` 记忆化 ⇒ `pal()` 每次
    //   `withAccent` 重新分配色板对象）。流式期 DrawerSheet builder 每帧 20+ 次 `pal()` 调用
    //   = 20+ 次新 Palette 分配 ⇒ GC 压力 + 掉帧。记忆化后同（主题|强调色）只算一次。
    //   语义不变：键 = `主题|强调色`，换主题/换强调色自动失效重算（与原 `palOnce()` 逐字节一致）。
    const t: string = this.themeName;
    const a: string = this.accentHex();
    if (this.palMemoVal === null || this.palMemoTheme !== t || this.palMemoAccent !== a) {
      // 强调色叠加在主题色板之上（**只覆盖 accent 家族**，亮度阶梯保持不变）。
      // 对齐 web：`providers/theme.tsx` 把 accentColor 写进 --accent* CSS 变量。
      // ⚠️ 未显式设置时必须**原样返回主题色板**（不能回落 web 的默认强调色 ——
      //    那会把主题自己的强调色顶掉，整套配色的身份就没了）。
      const base: Palette = paletteOf(t);
      this.palMemoVal = a.length === 0 ? base : withAccent(base, a, !isLightPalette(base));
      this.palMemoTheme = t;
      this.palMemoAccent = a;
    }
    return this.palMemoVal as Palette;
  }

  /** 视觉效果 token（玻璃/光晕/渐变/层级阴影）—— 由当前色板派生，换主题即换效果。 */
  private eff(): Effects {
    return effectsOf(this.pal());
  }

  /**
   * G1「多层柔影」的**贴合层（near）** —— `shadowLayersOf(p, tier)[0]`（浅色 = `elev1`/大面 `elev2`
   * 小半径接触影；深色 = 透明/radius 0 ⇒ 不渲染）。
   *
   * 用法（**加性**迁移，⛔ 不丢既有语义）：把浮起面的**原单层 `.shadow()`（far）原样保留**在面容器上，
   * 另用一个**同 box 的背板**承载本层 ⇒ 浅色多一层"落在纸面上"的接触感；深色零变化。
   * ⛔ far 的色/半径/偏移（含 `offsetX`）一律留在调用点原表达式 ⇒ **深色逐字节不变**。
   */
  private contactLayer(tier: string): ShadowLayer {
    return shadowLayersOf(this.pal(), tier)[0];
  }

  /**
   * 毛玻璃的明暗模式 —— **跟随当前主题**。
   *
   * 为什么需要它：`backgroundBlurStyle` 的 `colorMode` 原先被硬编码为 `DARK`，
   * 于是切到浅色系主题（light / porcelain）后，白底卡片上会压一层深灰毛玻璃 ——
   * 正是历史文档警告过的「白卡 + 深灰玻璃」割裂形态。改为按主题判定后，
   * `effectsOf` 派生的 `glassBg/glassBorder/elev*`（已随色板走柔影分支）与 colorMode 同源一致。
   * 抽成本地辅助是为了避免 7 个调用点各自展开三元分支。
   */
  private glassMode(): ThemeColorMode {
    // ⛔ 深浅走**亮度口径**（`isLightPalette(paletteOf(t))`），不按主题名硬判（本仓铁律）。
    return isLightPalette(paletteOf(this.themeName)) ? ThemeColorMode.LIGHT : ThemeColorMode.DARK;
  }

  /** 上一次已应用到**系统表面**的主题（`''` = 还没应用过）；幂等用，避免重复打系统 API。 */
  private appliedSystemTheme: string = '';

  /**
   * 把当前主题应用到**系统表面**（应用级 colorMode + 状态栏/导航栏前景色）。
   *
   * 为什么必须：自绘色板由 `pal()` 负责，但**系统绘制的表面**（系统弹框 / 选择与长按菜单 /
   * 状态栏前景…）只听 `setColorMode` / `setWindowSystemBarProperties`（EntryAbility 冷启动
   * 已按缓存主题设过一次，这里覆盖运行期切换）。判据走**亮度口径**（`isLightPalette`，与 `glassMode()`
   * **同源**）⇒ 不会出现"状态栏深、玻璃浅"。
   *
   * 幂等：只在主题**真的变化**时打系统 API（`syncFrom` 每帧都会调它，不变即早返回）；
   * 同一处顺带把主题写进**本地缓存**（EntryAbility 冷启动据此定系统表面）。
   * 旁路：任何失败只记日志，绝不影响切主题本身。
   */
  private async syncSystemTheme(): Promise<void> {
    const t: string = this.themeName;
    if (t.length === 0 || t === this.appliedSystemTheme) {
      return;
    }
    this.appliedSystemTheme = t;
    const dark: boolean = !isLightPalette(paletteOf(t));   // 亮度口径（铁律），非主题名硬判
    // 本地缓存（冷启动 EntryAbility 读它）：只在主题变化时写一次盘。
    // ⛔ 写**色板名**而不是复合标识（`名字|强调色`）：EntryAbility 只按它定系统开屏/colorMode，
    //    缓存里混进强调色会让冷启动的 `normalizeTheme` 多一次无谓分支（且强调色与开屏无关）。
    this.config.saveTheme(themeBaseName(t)).catch(() => {
      // 缓存写盘失败不影响切主题
    });
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      ctx.getApplicationContext().setColorMode(dark
        ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK
        : ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
    } catch (e) {
      console.warn(`xbot theme: setColorMode 失败（已忽略）: ${errText(e as Object)}`);
    }
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const win: window.Window = await window.getLastWindow(ctx);
      await win.setWindowSystemBarProperties({
        statusBarContentColor: dark ? '#FFFFFF' : '#000000', // allow-color-literal: setWindowSystemBarProperties 只接受色值字符串（不接资源引用），已按 dark 分叉
        navigationBarContentColor: dark ? '#FFFFFF' : '#000000', // allow-color-literal: 同上（系统栏 API 参数，非 UI 渲染色）
      });
    } catch (e) {
      console.warn(`xbot theme: 状态栏更新失败（已忽略）: ${errText(e as Object)}`);
    }
  }






/**
   * 打字机驱动（用户语义）：
   *   · **正文任何时候都逐字**；但正文是 Markdown —— 逐字裁剪要按拍重解析整段文本，
   *     真机教训「打字机几秒动一次」正是 20 次/秒 × 上千字符的重解析把 UI 线程吃满。
   *     因此正文**每 3 拍推进一次（≈150ms）**：观感仍是逐字（6–7 次/秒），解析压力降 1/3。
   *   · **思考**（纯文本、代价低）：展开时每拍（50ms）逐字；**折叠时不推进**，
   *     只让「思考 N 字」的数字随流式跳动（用户明确要求）。
   */



/** 该迭代是否"仍在进行"（显示流式光标）。 */

  /** 统一的"轻动效"入口（时长/曲线只有一处，避免每个面板各自为政）。 */
  private anim(run: () => void): void {
    // 动效**统一走底座**（`components/anim.ets` 的 `AnimateParam` 工厂 = 唯一 import
    // `@ohos.curves` 处）；且用 `UIContext.animateTo`（全局 `animateTo` 自 API 18 deprecated）。
    this.getUIContext().animateTo(animBase(), run);
  }

  /** 最近一个迭代号（流式光标只挂在最后一个迭代上）。 */
  private lastIterationNo(row: ChatRow): number {
    const n: number = row.iterations.length;
    return n > 0 ? row.iterations[n - 1].iteration : 0;
  }

  /** 面板/弹层的统一出入场（唯一实现搬去了 `components/anim.ets`：动效只许一个出口）。 */

  // ── P11：输入体验 ────────────────────────────────────────────────────────

  /**
   * 命令表（镜像服务端命令注册表 `agent/command_builtin.go` 的 `r.Register(...)`）。
   * 不发明命令：这里逐条对应服务端真实注册的 usage/description。
   */
  private commands(): CommandItem[] {
    const out: CommandItem[] = [];
    const rows: string[] = [
      '/new|开始新对话（归档记忆后重置）',
      '/version|显示版本信息',
      '/help|显示帮助',
      '/prompt [query]|预览完整提示词（不调用 LLM）',
      '/llm|查看当前解析到的订阅与模型',
      '/llms|列出所有个人 LLM 订阅',
      '/compress|手动触发上下文压缩',
      '/continue|继续上一轮被中断的对话（基于 DB 断点恢复）',
      '/usage|查看 token 用量统计',
      '/context|查看上下文统计',
      '/models|列出可选模型（带正常/离线/禁用状态）',
      '/settings|打开个人设置',
      '/goal clear|清除当前目标',
      '/cancel|取消当前回合',
    ];
    for (let i = 0; i < rows.length; i++) {
      const parts: string[] = rows[i].split('|');
      const c: CommandItem = new CommandItem();
      c.name = parts[0];
      c.desc = parts.length > 1 ? parts[1] : '';
      out.push(c);
    }
    return out;
  }

  /** 输入变化时刷新补全（`/` 命令优先，其次 `@` 文件）；候选集合一变就把选中索引复位（web `:270`）。 */
  private refreshCompletion(text: string): void {
    const slash: string = activeToken(text, '/');
    if (slash.length > 0) {
      this.cmdToken = slash;
      this.cmdItems = matchCommands(this.commands(), slash);
      this.fsEntries = [];
      this.cmdSel = 0;
      return;
    }
    const at: string = activeToken(text, '@');
    if (at.length > 0) {
      this.cmdToken = at;
      this.cmdItems = [];
      const q: string = at.substring(1);
      // `@a/b` ⇒ 列 `/a/b` 的上一层；`@name` ⇒ 列上次用过的那一层
      const dir: string = q.indexOf('/') > 0 || q.indexOf('/') === 0 ? parentDir(q) : this.fsDir;
      this.loadFs(dir);
      this.cmdSel = 0;
      return;
    }
    this.cmdToken = '';
    this.cmdItems = [];
    this.fsEntries = [];
    this.cmdSel = 0;
  }

  private async loadFs(dir: string): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    try {
      this.fsDir = dir.length > 0 ? dir : '/';
      this.fsEntries = await store.listFs(this.fsDir);
    } catch (e) {
      this.fsEntries = [];
    }
  }

  /** 选中一条命令候选。 */
  private pickCommand(name: string): void {
    this.draft = applyCommand(this.draft, this.cmdToken, name);
    this.refreshCompletion(this.draft);
    this.buzz(HAPTIC_EVENT_SELECT);
  }

  // ── 补全浮层的选中态 / 键盘导航（纯语义全在 `core/composer.ets`，这里只做接线）──────────

  /** `@` 文件候选 = 服务器原始条目 **经前缀过滤**（`matchFiles`，对齐 web `useCompletion.ts:295-302`）。 */
  private fsMatches(): FsEntry[] {
    if (this.cmdToken.length === 0 || this.cmdToken.charAt(0) !== '@') {
      return [];
    }
    return matchFiles(this.fsEntries, this.cmdToken);
  }

  /** 浮层当前可见/可选的候选数（命令与文件互斥；各自受行数上限约束）。 */
  private completionCount(): number {
    if (this.cmdItems.length > 0) {
      return Math.min(this.cmdItems.length, CMD_ROWS);
    }
    const f: FsEntry[] = this.fsMatches();
    return Math.min(f.length, FS_ROWS);
  }

  /** 补全浮层当前是否打开。 */
  private completionOpen(): boolean {
    return this.cmdToken.length > 0 && (this.cmdItems.length > 0 || this.fsMatches().length > 0);
  }

  /** 当前补全的是文件（`@`）而非命令（`/`）。 */
  private fsActive(): boolean {
    return this.cmdItems.length === 0 && this.fsMatches().length > 0;
  }

  /** 接受当前选中候选（键盘 Tab/回车 或点击都汇到此处）。索引先夹回合法范围（空候选即返回）。 */
  private acceptCompletion(): void {
    const n: number = this.completionCount();
    if (n <= 0) {
      return;
    }
    const i: number = clampSel(this.cmdSel, n);
    if (this.cmdItems.length > 0) {
      this.pickCommand(this.cmdItems[i].name);
    } else {
      this.pickFile(this.fsMatches()[i]);
    }
  }

  /** 关闭补全浮层（Escape）。 */
  private closeCompletion(): void {
    this.cmdToken = '';
    this.cmdItems = [];
    this.fsEntries = [];
    this.cmdSel = 0;
  }

  /** 把 `KeyEvent.keyCode` 归一成 web 口径的键名（未识别 ⇒ 空串）。 */
  private completionKeyName(code: number): string {
    if (code === KeyCode.KEYCODE_DPAD_DOWN) {
      return 'ArrowDown';
    }
    if (code === KeyCode.KEYCODE_DPAD_UP) {
      return 'ArrowUp';
    }
    if (code === KeyCode.KEYCODE_TAB) {
      return 'Tab';
    }
    if (code === KeyCode.KEYCODE_ENTER || code === KeyCode.KEYCODE_NUMPAD_ENTER) {
      return 'Enter';
    }
    if (code === KeyCode.KEYCODE_ESCAPE) {
      return 'Escape';
    }
    return '';
  }

  /**
   * 输入框按键 → 补全导航（对齐 web `useCompletion.ts:369-397` handleKeyDown）。
   *
   * ⚠️ 只在浮层打开时消费；不认识的键**不** `stopPropagation` ⇒ 正常输入/换行不受影响。
   * ⚠️ 手机软键盘不产生方向键/Tab ⇒ 此路径主要服务**外接键盘 + 无障碍**（手感待真机验证）。
   * ⚠️ `Enter` 不在这里处理（走 `onSubmit`，见下）——避免与发送/换行打架。
   */
  private onComposerKey(e: KeyEvent): void {
    if (e.type !== KeyType.Down) {
      return;
    }
    if (!this.completionOpen()) {
      return;
    }
    const key: string = this.completionKeyName(e.keyCode);
    if (key.length === 0) {
      return;
    }
    const act: string = completionKeyAction(key, this.fsActive(), false);
    if (act === 'next') {
      this.cmdSel = selNext(this.cmdSel, this.completionCount());
      e.stopPropagation();
    } else if (act === 'prev') {
      this.cmdSel = selPrev(this.cmdSel, this.completionCount());
      e.stopPropagation();
    } else if (act === 'accept') {
      this.acceptCompletion();
      e.stopPropagation();
    } else if (act === 'close') {
      this.closeCompletion();
      e.stopPropagation();
    }
  }

  /** 选中一条文件候选（目录继续下钻，文件补完整）。 */
  private pickFile(e: FsEntry): void {
    this.draft = applyMention(this.draft, this.cmdToken, e.name, e.isDir);
    if (e.isDir) {
      this.loadFs(joinPath(this.fsDir, e.name));
    }
    this.refreshCompletion(this.draft);
    this.buzz(HAPTIC_EVENT_SELECT);
  }

  /**
   * 短震动反馈（**恒开**；无马达/无权限时**静默** —— 不打断任何流程）。
   *
   * 阶段 2（目标⑤）：**唯一入口收事件名** `buzz(event)`，档位由纯映射 `hapticFor(event)`
   * 决定（映射真源在 `core/haptics.ets`，登记表 `HAPTIC_EVENT_*`）。
   * ⛔ **未登记事件 ⇒ `hapticFor` 返 0（`HAPTIC_NONE_MS`）⇒ 不动**（安全默认；拼错/新造的名字
   *   只会静默不震，绝不误震、绝不抛错）。
   *
   * ⚠️ 2026-10-11 删死码：原实现这里有一段
   * `if (!parseBool(settingOf(this.settings, <代码换行开关>), true)) { …分支体只有注释… }`
   * —— **读错了键**（`KEY_CODE_WRAP` 是「代码换行」，与触觉无关）且**分支体只有注释** ⇒
   * 死代码 + 误导（看着像"受开关控制"，实际恒开）。现直接写明"恒开"。
   * 依据：手感反馈是"世界第一流畅"的一部分 ⇒ 有意恒开（web 权威零触觉 ⇒ 本仓不新增触觉点，
   * 只保留这一处既有约定；判据 = `tools/tests/haptics.test.ts`）。
   */
  private buzz(event: string): void {
    const ms: number = hapticFor(event);
    if (ms === HAPTIC_NONE_MS) {
      return; // 未登记事件 ⇒ 不动（安全默认）
    }
    try {
      vibrator.startVibration({ type: 'time', duration: ms }, { id: 0, usage: 'unknown' })
        .catch(() => {
          // 有意吞：无振动器件（平板/模拟器）—— 触觉反馈可选，失败不影响任何交互语义。
        });
    } catch (e) {
      // 无振动器件：忽略
    }
  }

  // ── P9：设置 ─────────────────────────────────────────────────────────────

  /** 当前字号缩放（来自设置；非法值回落 1）。 */
  private fontScale(): number {
    return fontScaleFrom(settingOf(this.settings, KEY_FONT_SCALE));
  }

  /** 当前强调色：**未设置返回空串 = 不覆盖主题本色**；设置了才规范化。
   *  （空串与非法值语义不同：非法值回落 DEFAULT_ACCENT，未设置则保持主题。） */
  private accentHex(): string {
    const raw: string = settingOf(this.settings, KEY_ACCENT);
    return raw.trim().length === 0 ? '' : normalizeAccent(raw);
  }

  /** 当前 Markdown 主题 id（与 web 共享 `web:ui:md-theme`；未知回落默认）。 */
  private mdThemeId(): string {
    return normalizeMdTheme(settingOf(this.settings, KEY_MD_THEME));
  }

  /** Markdown 主题可选项（与 web `MARKDOWN_THEMES` 同序同 id）。 */
  private mdThemeChoices(): string[] {
    const out: string[] = [];
    for (let i = 0; i < MD_THEMES.length; i++) {
      out.push(MD_THEMES[i].id);
    }
    return out;
  }

  /** 当前语言（仅展示；见 core/i18n.ets 顶部说明）。 */
  private localeId(): string {
    return normalizeLocale(settingOf(this.settings, KEY_LOCALE));
  }

  /** 已星标的会话 id 列表（与 web 共享 `web:session:starred`）。 */
  private starredIds(): string[] {
    return parseStarred(settingOf(this.settings, KEY_STARRED));
  }

  /**
   * 星标集合**预解析缓存**（A 线 2026-10-14）：行体每行调 3-4 次 `isStarredChat` ⇒ 原实现
   * 每次 `JSON.parse`（开抽屉全量构建 ≈2400+ 次解析）。同星标原始串 ⇒ 复用同一 Set；
   * `setSetting` 恒整串替换 ⇒ 键换即失效。（行为与 `isStarred(this.starredIds(), id)` 逐字等价。）
   */
  private starredSetRaw: string = '\u0000';
  private starredSetCache: Set<string> = new Set<string>();
  private starredSetOf(): Set<string> {
    const raw: string = settingOf(this.settings, KEY_STARRED);
    if (raw !== this.starredSetRaw) {
      const set: Set<string> = new Set<string>();
      const ids: string[] = parseStarred(raw);
      for (let i = 0; i < ids.length; i++) {
        const entry: string = ids[i];
        set.add(entry);
        // 兼容 Web `channel:chatID` 形态（如 `web:web-4`），同时索引裸 id 以便 `isStarredChat(chatId)` 命中
        const colon: number = entry.indexOf(':');
        if (colon > 0) {
          set.add(entry.substring(colon + 1));
        }
      }
      this.starredSetCache = set;
      this.starredSetRaw = raw;
    }
    return this.starredSetCache;
  }

  private isStarredChat(chatId: string): boolean {
    if (this.starredSetOf().has(chatId)) {
      return true;
    }
    for (let i = 0; i < this.sessions.length; i++) {
      if (this.sessions[i].chat_id === chatId
        && (this.sessions[i].pinned === true || (this.sessions[i].sort_order ?? 0) > 0)) {
        return true;
      }
    }
    return false;
  }

  /** 切换会话星标（同步 Web JSON 格式 `web:session:starred` + 服务端 `/api/chats/{id}/pin`）。 */
  private toggleStarChat(chatId: string): void {
    const ch: string = channelForChatIndexed(this.sessions, this.channelIdx(), chatId);
    const canonId: string = canonicalChatId(ch, chatId);
    const fullKey: string = `${ch}:${canonId}`;
    const wasStarred: boolean = this.isStarredChat(chatId);
    const cur: string[] = this.starredIds();
    const next: string[] = [];
    for (let i = 0; i < cur.length; i++) {
      const e: string = cur[i];
      const eColon: number = e.indexOf(':');
      const eBare: string = eColon > 0 ? e.substring(eColon + 1) : e;
      if (wasStarred && (e === chatId || e === fullKey || eBare === canonId)) {
        continue;
      }
      next.push(e);
    }
    if (!wasStarred) {
      next.push(fullKey);
    }
    const nextPinned: boolean = !wasStarred;
    // 乐观更新当前页面会话列表的 pinned 标志（新数组引用 ⇒ 抽屉当帧移入/移出「置顶」分组）
    const nextSessions: SessionItem[] = [];
    for (let i = 0; i < this.sessions.length; i++) {
      const s: SessionItem = this.sessions[i];
      if (s.chat_id === chatId || canonicalChatId(s.channel ?? 'web', s.chat_id) === canonId) {
        s.pinned = nextPinned;
        if (!nextPinned) {
          s.sort_order = 0;
        }
      }
      nextSessions.push(s);
    }
    this.sessions = nextSessions;
    this.setSetting(KEY_STARRED, serializeStarredJson(next));
    const st: ChatStore | null = this.store;
    if (st !== null && !st.demoMode) {
      st.pinSession(chatId, ch, nextPinned).catch(() => {
        // 服务端置顶同步失败不影响本地星标设置
      });
    }
    this.toast(nextPinned ? i18nT('已置顶') : i18nT('已取消置顶'));
    this.buzz(HAPTIC_EVENT_TOGGLE);
  }

  /** 代码是否自动换行（默认开）。 */
  private wrapCode(): boolean {
    return parseBool(settingOf(this.settings, KEY_CODE_WRAP), true);
  }

  /** 发送快捷键模式（默认 Enter 发送）。 */
  private sendKeyMode(): string {
    return normalizeSendKey(settingOf(this.settings, KEY_SEND_KEY));
  }

  private reasoningDefault(): boolean {
    return parseBool(settingOf(this.settings, KEY_REASONING_DEFAULT), false);
  }

  /** 「思考光球动效」是否开启（键 = `core/settings.KEY_ORB`；缺失回落开）。投到 `LiveTailView.orb`。 */
  private orbOn(): boolean {
    return orbEnabled(this.settings);
  }

  /** 从**系统**读通知授权状态（不本地另记；失败保守 false）。打开设置面板时刷新一次。 */
  private async refreshNotifyState(): Promise<void> {
    this.notifyOn = await notificationsEnabled();
  }

  /**
   * 设置面板的「通知提醒」开关动作。
   *
   * 状态**以系统为准**（不本地另记）：开 ⇒ 走既有 `ensureEnabled`（已授权无框；未授权弹系统框），
   * 之后**重新读系统状态**；关 ⇒ 应用**无法**自行关闭系统通知 ⇒ 只提示去系统设置，并把开关
   * 复原成系统真值。任何失败只 toast，绝不影响设置面板本身。
   */
  private async applyNotifyToggle(on: boolean): Promise<void> {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (on) {
        await ensureEnabled(ctx);
        this.notifyOn = await notificationsEnabled();
        if (!this.notifyOn) {
          this.toast(i18nT('未获得通知权限，可在系统设置中开启'));
        }
      } else {
        // 应用无权关闭自身通知 ⇒ 以系统真值覆盖回去，避免开关显示与系统不一致
        this.notifyOn = await notificationsEnabled();
        this.toast(i18nT('如需关闭，请在系统设置中关闭本应用的通知'));
      }
    } catch (e) {
      this.notifyOn = await notificationsEnabled();
      this.toast(`通知设置失败: ${errText(e as Object)}`);
    }
  }

  /**
   * 打开设置面板（`components/SettingsPanel`，全屏）—— 设置入口的**唯一实现**。
   *
   * 两个入口（抽屉底部「设置」行 / 右上角 ⚙）**曾并存**（用户报「为什么有两个设置按钮」）；
   * 顶栏 ⚙ 已删（`c673d26`），现仅抽屉底部成组行可进入 —— 本方法为它服务。
   */
  private async openSettingsPanel(): Promise<void> {
    // 浮层互斥：由抽屉进入时**先收抽屉**（否则两个浮层叠加，顶部既没被压暗也没被盖住）
    this.closeDrawer();
    this.anim(() => {
      this.showSettingsPanel = true;
    });
    // 刷新系统通知授权状态（通知分区开关反映系统真值；不本地另记）
    this.refreshNotifyState().catch(() => {
    });
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    try {
      await store.loadSettings();
    } catch (e) {
      this.toast(`读取设置失败: ${errText(e as Object)}`);
    }
  }

  /** 改一项设置（立刻生效 + 写回服务端；失败回滚显示）。 */
  private async setSetting(key: string, value: string): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    const prev: string = settingOf(this.settings, key);
    const pairs: Record<string, string> = {};
    pairs[key] = value;
    // 必须换新引用写入 `@State settings`（就地改属性在 ArkUI 中不会稳定触发 DrawerSheet 重渲）
    const nextSettings: Record<string, string> = {};
    const curKeys: string[] = Object.keys(this.settings);
    for (let i = 0; i < curKeys.length; i++) {
      nextSettings[curKeys[i]] = this.settings[curKeys[i]];
    }
    nextSettings[key] = value;
    this.settings = nextSettings;   // 乐观：界面立刻变
    if (key === KEY_LOCALE) {
      setLocale(value);
      // 本地镜像（冷启动首帧）；listener 也会写，双保险且幂等。
      // 写盘失败不影响当前切换（服务端 `xbot-locale` 仍是跨设备权威）。
      this.config.saveLocale(normalizeLocale(value)).catch(() => {
        // 有意吞：本地镜像失败不阻断当前切换
      });
    }
    // ⛔ 主题切换必须**同步**更新 themeName（`@StorageLink('appTheme')` 唯一真源）——
    //    原实现只在 `syncFrom` 从 `store.settings` 重算（依赖 saveSettings 异步返回），
    //    乐观更新只写了 `settings`、没写 `themeName` ⇒ 切换后色板**冻结在旧主题**
    //    （用户亲报「浅色看不清 / 所有 theme 不生效」的真根因）。这里立即派生同步，
    //    与 `syncFrom` 的取值**同源**（`appPaletteForMdTheme(KEY_MD_THEME)`），最终值一致。
    // 主题标识含**强调色** ⇒ 改 `KEY_ACCENT` 也必须重算标识（否则强调色只写进模块级覆盖、
    // 无任何可观察状态变化 ⇒ 全站零重渲染 ⇒「配色根本没起作用」，用户 2026-10-13 亲报）。
    if (key === KEY_MD_THEME || key === KEY_ACCENT) {
      this.themeName = renderThemeKey(
        appPaletteForMdTheme(settingOf(this.settings, KEY_MD_THEME)), this.accentHex());
      // 与 `syncFrom` 同址：乐观切换时必须**同步**推全局订阅，否则已存在行（`LazyForEach` 承载）
      // 的代码块/行内码配色停在旧 md 主题（同 `themeName` 的那条注释，用户亲报的"抽奖"）。
      AppStorage.setOrCreate<string>('appMdTheme', this.mdThemeId());
      this.syncSystemTheme();
      // ⛔ 2026-10-17 P0 第五修（用户五连怒报「不能有哪怕一秒看不清」）：本路径此前**只写
      //    themeName、不投 rowDs** ⇒ LazyForEach 收不到 reload 通知、键（含 `@theme`）不被
      //    重读 ⇒ 历史行**冻结在旧色板**（浅色下白字）；直到下一次 SSE 事件驱动 `syncFrom`
      //    的常规投递（:8845，即"一个迭代结束"）才重建恢复 —— 用户症状「切换后、迭代结束前
      //    看不清」的唯一根因。修法与 :2256/:8845 **完全同款**：当场带新主题强制投一次 ⇒
      //    `structural`（theme 变）⇒ `onDataReloaded` ⇒ 框架同帧重读全部行键 ⇒ 整窗重建。
      //    成本 O(窗口)：`tailRows` 只切尾窗、`onDataReloaded` 一发、重建仅已实例化项 ——
      //    ⛔ 不触碰全历史（2026-10-17 性能红线「整个窗口没有任何 O(n)，无论历史多长」）。
      this.feedRowDs(this.themeName);
    }
    try {
      await store.saveSettings(pairs);
      if (key === KEY_REASONING_DEFAULT) {
        this.showReasoning = parseBool(value, false);
        this.reasoningDefaultApplied = true;
      }
    } catch (e) {
      // 回滚显示（ArkTS 限制：不能用 Object.assign —— 受限标准库）
      const rollback: Record<string, string> = {};
      const ks: string[] = Object.keys(this.settings);
      for (let i = 0; i < ks.length; i++) {
        rollback[ks[i]] = this.settings[ks[i]];
      }
      rollback[key] = prev;
      this.settings = rollback;
      // 主题/强调色保存失败：乐观值已上屏、settings 却滚回旧值 —— themeName 必须当场一并
      // 滚回（并同款强制投 rowDs），否则主题停在乐观新值、行冻结到下一次 sync 才翻回
      // （期间历史行不可读 —— 同 P0 的「秒级不可读」红线）。
      if (key === KEY_MD_THEME || key === KEY_ACCENT) {
        this.themeName = renderThemeKey(
          appPaletteForMdTheme(settingOf(this.settings, KEY_MD_THEME)), this.accentHex());
        AppStorage.setOrCreate<string>('appMdTheme', this.mdThemeId());
        this.syncSystemTheme();
        this.feedRowDs(this.themeName);
      }
      this.toast(`保存失败: ${errText(e as Object)}`);
    }
  }

  private readonlySettings(): string[] {
    return [KEY_MD_THEME, KEY_ACCENT, KEY_LOCALE];
  }

  // ── P8：面板 ─────────────────────────────────────────────────────────────

  private panelCount(tab: string): number {
    if (tab === 'tasks') {
      return this.bgTasks.length;
    }
    if (tab === 'subs') {
      return this.subagents.length;
    }
    if (tab === 'term') {
      return this.terminals.length;
    }
    if (tab === 'runners') {
      return this.runners.length;
    }
    return this.cronTasks.length;
  }

  /**
   * 面板片条文案（web `SessionViewBar` 的两级：名 + 计数）。
   *
   * ⚠️ 2026-10-12（目标③）**计数为 0 时不显示后缀** —— Apple 徽标惯例：没有东西可提示就不画徽标。
   * 信息**不减**（面板正文本来就有空态），但 5 片能**单行放下**（真机实测带 ` 0` 时末片会被挤到第二行）。
   */
  private panelTabLabel(tab: string): string {
    const n: number = this.panelCount(tab);
    const suffix: string = n > 0 ? ` ${n}` : '';
    // ⚠️ 2026-10-12（目标③ 排版）：标签一律 **2 个汉字** —— tab 行改成 `Row` + `layoutWeight(1)`
    //    等分（5 片在 1320px 屏上每片 63vp），文字预算 = `63vp − 2×SPACE_XS` ≈ 3.9 个全角字；
    //    「2 字 + 空格 + 2 位数」= 3.8 个全角字 ⇒ **放得下**；3 字标签 + 计数会溢出（被挤/换行）。
    //    ⇒ `后台任务`→`后台`、`定时任务`→`定时`、`子代理`→`代理`、`Runner`→`机器`
    //    （`机器` 与本面板自己的空态文案「暂无受管机器」同源）。
    if (tab === 'tasks') {
      return `后台${suffix}`;
    }
    if (tab === 'subs') {
      return `代理${suffix}`;
    }
    if (tab === 'term') {
      return `终端${suffix}`;
    }
    if (tab === 'runners') {
      return `机器${suffix}`;
    }
    return `定时${suffix}`;
  }

  private panelTabs(): string[] {
    return ['cron', 'tasks', 'subs', 'runners', 'term'];
  }

  /** 刷新当前标签页的数据（每个标签只拉自己那一个端点）。 */
  /**
   * 任务列表的**渲染序**：运行中置顶（判据 `core/panels.ets:sortBgTasksActiveFirst`，
   * 页面不自己判）。
   *
   * 为什么需要：真机实测 354 条后台任务一屏平铺，"正在跑的那条"混在中段 ⇒ 用户报
   * 「任务管理做的很差」的第一观感就是"看不到任务"。
   */
  private bgTasksSorted(): BgTask[] {
    return sortBgTasksActiveFirst(this.bgTasks);
  }

  /** 运行中的后台任务 + 子代理总数（用于决定灵动状态岛点击打开运行面板还是会话状态面板）。 */
  private runningBgAndAgentCount(): number {
    let n: number = 0;
    for (let i = 0; i < this.bgTasks.length; i++) {
      if (bgTaskRunning(this.bgTasks[i])) {
        n++;
      }
    }
    for (let i = 0; i < this.subagents.length; i++) {
      if (this.subagents[i].running === true || this.subagents[i].status === 'running') {
        n++;
      }
    }
    return n;
  }

  /** V4 顶部灵动状态岛文案（纯逻辑在 `core/panels.dynamicIslandLabel`；空闲返回空串隐藏）。 */
  private dynamicIslandText(): string {
    let runAgents: number = 0;
    for (let i = 0; i < this.subagents.length; i++) {
      if (this.subagents[i].running === true || this.subagents[i].status === 'running') {
        runAgents++;
      }
    }
    return dynamicIslandLabel(this.bgTasks, runAgents, this.busy, this.busyPhase, Date.now());
  }

  /**
   * 快赢 3（2026-10-17）：列表**可见集**——开关开 ⇒ 只看运行中（`bgTaskRunning` 与状态
   * 文案/行内终止同一真源）；关 ⇒ 全量。渲染序仍走置顶排序（两职责正交）。
   */
  private bgTasksVisible(): BgTask[] {
    if (!this.panelBgOnlyRunning) {
      return this.bgTasksSorted();
    }
    const visible: BgTask[] = [];
    for (let i = 0; i < this.bgTasks.length; i++) {
      if (bgTaskRunning(this.bgTasks[i])) {
        visible.push(this.bgTasks[i]);
      }
    }
    return sortBgTasksActiveFirst(visible);
  }

  /** 快赢 1（2026-10-17）：tid 的 live 复合键（无记录 ⇒ 'none'——含进 ForEach key ⇒ 翻转即行重建）。 */
  private termLiveKey(tid: string): string {
    const v: string | undefined = this.terminalLive.get(tid);
    return v !== undefined ? v : 'none';
  }

  /** 快赢 1：tid 的列表行 tone（无记录 ⇒ muted 兜底——与 connecting 同 tone，首帧不闪）。 */
  private termLiveTone(tid: string): string {
    const v: string | undefined = this.terminalLive.get(tid);
    if (v === undefined) { return TONE_MUTED; }
    return terminalTone(v.split('|')[0]);
  }

  /**
   * 打开后台任务详情。
   * ⛔ 判据**全部**来自 `core/panels.ets`（`bgTaskStatusText`/`bgTaskMetaText`/`bgTaskOutputText`/
   *   `bgTaskRunning`）—— 与列表行 `bgTaskLine` 同一份纯函数 ⇒ 不可能"列表说运行中、详情说完成"。
   */
  private openTaskDetail(t: BgTask): void {
    this.taskDetailId = t.id !== undefined ? t.id : '';
    // ⚠️ 详情**标题**也走单行归一化（与列表主行 `bgTaskPrimary` 同一纯函数）：命令里的字面
    //    `\n` 若原样进标题，会在表头换行把布局撑乱。
    this.taskDetailTitle = t.command !== undefined ? cmdOneLine(t.command) : '';
    this.taskDetailStatus = bgTaskStatusText(t);
    this.taskDetailMeta = bgTaskMetaText(t, this.nowMs());
    this.taskDetailOutput = bgTaskOutputText(t);
    this.taskDetailRunning = bgTaskRunning(t);
    // 任务输出卡会占满下半屏 ⇒ 开卡前收键盘（否则输出正文被键盘压住）。
    this.dismissKeyboard();
    this.showTaskDetail = true;
  }

  /**
   * 后台任务详情的「跟随重投」（P0 修复详情页「开盖冻结」，2026-10-14）。
   *
   * web 权威 `BackgroundPanel.tsx:152-172` 用 SSE 增量 + 轮询双通道保证详情实时；
   * 原生无 SSE 支线（P1）前的最小闭环：**列表每次镜像更新**（`syncFromStore` 的
   * bgTasks 分支 ⇐ 轮询 `panelPollMs` / kill / promote 后就地重拉）⇒ 开着的
   * 详情页用同一组 `core/panels.ets` 纯函数重投四态：
   * - id 命中 ⇒ Status/Meta/Output/Running 全部按最新列表重算（判据同源 ⇒
   *   不可能「列表说运行中、详情说完成」；Output 增长 ⇒ TaskDetailSheet
   *   `onAreaChange + running` 既有逻辑自动跟底；自然结束 ⇒ running=false ⇒
   *   终止钮自动消失）。@State 同值赋值不触发重渲 ⇒ 无谓刷新为 0。
   * - id 从列表消失（服务端清理）⇒ 自动关详情——不吊死在已不存在的任务上。
   * ⛔ 不走 `openTaskDetail`：它含 `dismissKeyboard()` + `showTaskDetail=true`，
   *   每 2s 轮询都跑会把用户在别处的键盘无端收掉。
   */
  private refreshTaskDetailFrom(list: BgTask[]): void {
    if (!this.showTaskDetail) {
      return;
    }
    const id: string = this.taskDetailId;
    for (let i = 0; i < list.length; i++) {
      if (list[i].id === id) {
        const t: BgTask = list[i];
        this.taskDetailStatus = bgTaskStatusText(t);
        this.taskDetailMeta = bgTaskMetaText(t, this.nowMs());
        this.taskDetailOutput = bgTaskOutputText(t);
        this.taskDetailRunning = bgTaskRunning(t);
        return;
      }
    }
    this.showTaskDetail = false;
  }

  /**
   * 打开定时任务详情。
   * ⛔ 判据**全部**来自 `core/panels.ets`（`cronMessageText`/`scheduleText`/`cronTargetText`/`fmtDateTime`）
   *   —— 与列表行 `cronPrimary`/`cronSubText` 同一份纯函数 ⇒ 不可能"行里说 A、详情说 B"。
   * 为什么需要它：cron 主行是 `.maxLines(1)`（多行提示词只显示第一行），此前点按只复制一行摘要
   *   ⇒ **正文永久不可见**（web `TasksPanel.tsx:120-172` 的展开区正是为修这一条）。
   */
  private openCronDetail(job: CronJob): void {
    this.cronDetailMessage = cronMessageText(job);
    const one: string = job.one_shot === true ? ' · 一次性' : '';
    this.cronDetailSchedule = `${scheduleText(job)}${one}`;
    this.cronDetailNext = fmtDateTime(job.next_run);
    this.cronDetailTarget = cronTargetText(job);
    this.cronDetailCreated = fmtDateTime(job.created_at);
    this.cronDetailId = job.id !== undefined && job.id !== null ? job.id.trim() : '';
    // 详情卡会占掉下半屏 ⇒ 开卡前收键盘（与后台任务详情同一处置）。
    this.dismissKeyboard();
    this.showCronDetail = true;
  }

  // ── 终端（PTY）：列表 / 新建 / 关闭 / 打开 ─────────────────────────────────

  /** 终端 WS 的基址（`store.http.baseUrl`；`ws://` 由 `termWsUrl` 派生）。 */
  private termBaseUrl(): string {
    const store: ChatStore | null = this.store;
    return store !== null ? store.http.baseUrl : '';
  }

  /** 终端 WS 的会话 Cookie（与 `/api/*` 同一鉴权）。 */
  private termCookie(): string {
    const store: ChatStore | null = this.store;
    return store !== null ? store.http.cookieHeaderForStream() : '';
  }

  /** 打开终端面板（列表行点击）。 */
  private openTerminal(t: TerminalInfo): void {
    this.termTid = t.tid;
    this.termCwd = t.cwd !== undefined ? t.cwd : '';
    // ⛔ 必须先收起运行面板：面板是**底部**浮层，不收起会压住终端自己的输入行与快捷键行
    //    （真机 dump 实证：输入框在 y2144，而面板从 y2097 起 ⇒ 无法输入）。与「子代理行」同范式。
    this.closePanels();
    this.showTerminal = true;
    // 面板已收起 ⇒ 撤防轮询（⛔ 别让它在后台空转）
    this.syncPanelPoll();
  }

  /** 新建终端（`POST /api/terminal/create`）；成功后直接打开数据通道。 */
  private async newTerminal(): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    try {
      // P1（2026-10-14）：新建终端落**会话工作目录**——对齐 web `useTerminal.ts:329-337`
      // （fetchCwd → createTerminal(chatID, cwd)）。原生 `store.cwd` 由 `loadStatus()`
      // （`/api/session/status`）在打开会话/每轮 idle 时拉一次；空串 = 尚未拿到（未开盘的
      // 会话秒开终端）⇒ 服务端落沙箱默认目录（web_pty.go:550-555，与旧行为一致的兜底）。
      const tid: string = await store.createTerminal(store.cwd);
      if (tid.length > 0) {
        this.termTid = tid;
        this.termCwd = '';
        this.closePanels();
        this.showTerminal = true;
        // 面板已收起 ⇒ 撤防轮询（同 `openTerminal`）
        this.syncPanelPoll();
      } else {
        this.toast(i18nT('新建终端失败'));
      }
    } catch (e) {
      this.toast(`新建终端失败: ${errText(e as Object)}`);
    }
  }

  /** 关闭（删除）终端 —— 服务端 `Delete` 一并销毁 PTY（与 web 卸载面板同语义）。 */
  private async closeTerminal(tid: string): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null || tid.length === 0) {
      return;
    }
    try {
      await store.deleteTerminal(tid);
      if (this.termTid === tid) {
        this.showTerminal = false;
      }
    } catch (e) {
      this.toast(`关闭终端失败: ${errText(e as Object)}`);
    }
  }

  /**
   * 终止详情里的后台任务（RPC `kill_bg_task`；web `BackgroundPanel.tsx:172` 的
   * `ws.rpc('kill_bg_task', {task_id})` 同源）。
   * 成功后**就地刷新**详情（SIGTERM 在飞时状态可能还是"运行中" ⇒ 用户可自行关闭/再点，
   * ⛔ 不假装成功）；失败给可读 toast（服务端 `access denied: task not found` 是唯一原因来源）。
   */
  /**
   * **行内终止**运行中的后台任务（列表行的尾部动作）。
   *
   * 与 `killTaskDetail` 同一 RPC（`kill_bg_task`，web `TasksPanel.tsx:246-255` / `BackgroundPanel.tsx:172`
   * 同源），差别只在落点：这里不动详情卡（用户还在列表上）。
   * ⛔ `store.killBgTask` 内部已 `loadBgTasks()` ⇒ 列表**就地**刷新（不靠轮询那 2s/30s 一拍）；
   *    页面侧镜像由既有同步路径负责（`syncFromStore`）——⛔ 不另写一套取数。
   */
  private async killBgTaskRow(t: BgTask): Promise<void> {
    const st: ChatStore | null = this.store;
    const id: string = t.id !== undefined ? t.id : '';
    if (st === null || id.length === 0) {
      return;
    }
    try {
      await st.killBgTask(id);
      this.toast(i18nT('已请求终止'));
    } catch (e) {
      this.toast(`终止失败: ${errText(e as Object)}`);
    }
  }

  private async killTaskDetail(): Promise<void> {
    const id: string = this.taskDetailId;
    const st: ChatStore | null = this.store;
    if (id.length === 0 || st === null) {
      return;
    }
    try {
      await st.killBgTask(id);
      this.toast(i18nT('已请求终止'));
      // kill 成功 ⇒ store 已就地重拉列表（`store.killBgTask` 内部 `loadBgTasks`），
      // 从最新列表重投详情（与 syncFromStore 镜像分支共用 `refreshTaskDetailFrom`：
      // running=false ⇒ 终止钮立即消失；任务从列表消失 ⇒ 片头自动关）。
      // 旧内联「找 id → openTaskDetail / 消失 → 关」并入该方法，不再各写一份。
      this.refreshTaskDetailFrom(st.bgTasks);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      this.toast(`终止失败: ${err.message}`);
    }
  }

  /**
   * 「转后台」—— 把**正在执行的前台 shell** 转入后台（RPC `promote_shell`；web
   * `ShellPromoteBar`（`components/agent/ToolRender.tsx:491-516`）同源）。
   *
   * 成功：toast 报出新任务 id（store 内已就地重拉后台任务列表 ⇒ 任务面板立刻可见，
   * 不必等 web 那 30s 轮询）。失败：可读 toast + **向上抛**，让浮层卡片进入 error 态
   * （web 同款 `PromoteState.error`，⛔ 不假装成功）。
   */
  private async promoteShellAction(callId: string): Promise<string> {
    const st: ChatStore | null = this.store;
    if (st === null || callId.length === 0) {
      return '';
    }
    try {
      const taskId: string = await st.promoteShell(callId);
      this.toast(taskId.length > 0 ? `已转入后台：${taskId}` : i18nT('已转入后台'));
      return taskId;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      this.toast(`转后台失败: ${err.message}`);
      throw e as Error;
    }
  }

  private async refreshPanel(): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    if (this.panelBusy) {
      // ⛔ 2026-10-12（15g）**绝不静默丢弃**：原写法在此直接 `return` ⇒ 切 tab / 连点「刷新」时，
      //   若上一次拉取还在飞，**这次请求被整个吞掉** ⇒ 列表停在旧数据或空态。
      //   真机实证（决定性）：抽屉 → 运行（默认「定时任务」，打开即发请求）→ **马上**点「后台任务」
      //   ⇒ 显示「本会话暂无后台任务」；而 `POST /api/tasks/list` 对**同一会话**
      //   （`channel=web, chat_id=chat_EDE9F493EB26`）返回 **48 条**；随后点表头「刷新」
      //   （= 同一段代码、此时 `panelBusy` 已落回 false）⇒ 48 条**立刻全部出现**。
      //   ⇒ 结论：不是取数或渲染问题，就是**这次请求被守卫丢掉**。
      //   修法：记「待刷新」标志，等当前这次结束再按**当前** tab 补一次（幂等、⛔ 不加定时器）。
      this.panelRefreshQueued = true;
      return;
    }
    this.panelBusy = true;
    try {
      if (this.panelTab === 'cron') {
        await store.loadCronTasks();
      } else if (this.panelTab === 'tasks') {
        await store.loadBgTasks();
      } else if (this.panelTab === 'runners') {
        await store.loadRunners();
      } else if (this.panelTab === 'term') {
        await store.loadTerminals();
      } else {
        await store.loadSessions();  // 子代理来自会话树
      }
    } catch (e) {
      this.toast(`加载失败: ${errText(e as Object)}`);
    } finally {
      this.panelBusy = false;
      if (this.panelRefreshQueued) {
        // 先清标志再重入 ⇒ 不会自激循环（只补一次；期间再来请求会重新置位）
        this.panelRefreshQueued = false;
        this.refreshPanel();
      }
    }
  }

  /** 打开抽屉：立刻显示（不等网络），同时后台刷新会话列表（避免看到过期快照）。 */
  /**
   * 服务端权威的忙碌标记（会话树的 `running`）——与本地 busy 取或。
   *
   * 为什么必须这样：本地 `busy` 是事件驱动的快路径（SSE progress/idle），
   * 切会话、断线重连、或错过一条 idle 事件时它会漂移 ⇒ 界面出现
   * "idle 会话显示运行中 / busy 会话显示空闲"。会话树的 running 由服务端对账，
   * 是权威值（web 端同样以它为准）。
   */
  private serverRunning(): boolean {
    // ⛔ 规范化解析器（与 `tabLabel`/store 同一判据）：按原值精确比对会命中**幽灵行**
    //    （`chat_id='web:chat_X'`、无 `running` 字段）⇒ 服务端权威 running **永远拿不到**
    //    ⇒ `busySignals().freshServerRunning` 恒 false ⇒ 只剩 SSE 快路径 ⇒ 错过一条 idle
    //    就永远显示"运行中"（正是本方法存在的理由，却因为比对形态失效）。
    const node: SessionItem | null =
      resolveSessionNode(this.sessions, channelForChatIndexed(this.sessions, this.channelIdx(), this.currentChat), this.currentChat);
    return node !== null && node.running === true;
  }

  /**
   * 界面统一的"是否在跑"。
   *
   * busy 本身已被 loadSessions 对账（SSE 事件快路径 + 会话树权威值）；
   * `serverRunning()` 只在**快照新鲜**（20s 内拉过会话树）时采信 ——
   * 过期的 running=true 快照曾把 idle 会话显示成"运行中"（真机）。
   */
  /**
   * 采集判定"是否在跑"的全部信号 —— composer 与列表占用符**共用**（见 core/indicators.ets）。
   *
   * ⛔ 真机 P0（2026-10-10「发送完了连思考中都没来」）：按钮此前用 `runningNow()`、
   *   列表占位符用 `this.busy`，两套判据分叉 ⇒ 服务端已 running 但本地 turn_started 未到
   *   时按钮=停止、列表=空。统一到本方法 + `busyNow/showsBusyPlaceholder` 后不变量按构造成立。
   */
  /**
   * 终态失败的可解释原因（`SseClient.lastFailureReason`，由 `reasonForStreamStatus` 给出）。
   * 页面横幅只消费它，**不本地另判**（一个状态、一份判据）。
   */
  private sseTerminalReason(): string {
    const st: ChatStore | null = this.store;
    if (st === null) {
      return '连接被拒绝';
    }
    const r: string = st.sse.lastFailureReason;
    return r.length > 0 ? r : '连接被拒绝';
  }

  /**
   * 开屏/会话加载 splash **是否正在展示**（冷启动 T1/T2 = `showSplash`；切会话 = `switchSplash`）。
   *
   * ⛔ 用户 2026-10-16 亲报（严重）：「splash screen 还没消失，那个**小的『思考中』**就渲染了」。
   *    真机截图实证：同一屏并存「开始对话」+「会话加载中…」+「思考中…」。
   *    语义上 splash 自己就是"正在准备"的反馈 ⇒ 期间**列表侧任何"进行中/空态"渲染让位**：
   *      · busy 占位（「思考中…」）—— 经 `BusySignals.splashUp` 进 `showsBusyPlaceholder`；
   *      · live 行（思考光球/在飞块）—— 两个渲染点各自加闸；
   *      · 空态「开始对话」—— 同一屏既"开始对话"又"加载中"是矛盾 UI。
   *    ⚠️ **只抑制列表侧**：composer 的 cancel（会话确实在跑）**不受影响** ——「在跑 ⟹ 有信号」
   *    这条不变量在 splash 期间由 **splash 自身**承担（它就是那个"进行中"信号）。
   */
  private splashUp(): boolean {
    return this.showSplash || this.switchSplash;
  }

  /**
   * 本轮**是否还有运行中的工具**（已提交块 ∪ 在飞快照）。
   *
   * ⛔ 用户 2026-10-28 P0（第二次复发）：「running tool 居然和思考中 spinner 同时出现」。
   *   第一次修复只看 `liveTools`；但服务端常常**先提交迭代、工具还在跑** ⇒ running 工具
   *   住在**已提交块**里、`liveTools` 为空 ⇒ 占位符照常出现。
   *   ⇒ 必须扫"本轮所有可见工具"，任一 running ⇒ 列表不再显示「思考中…」。
   */
  private turnHasRunningTool(): boolean {
    // ⛔ **必须与渲染同源**（用户 2026-10-29：「只有最后一个 tool done 的时候才显示思考中，
    //   但你现在在别的情况也显示」）：判据直接扫**页面正在渲染的那份数据**——
    //   最后一条 assistant 行的 `iterations`（已提交块 + 在飞块同源）∪ `liveTools`。
    //   ⛔ 不要只看 `liveTools`：服务端常常先提交迭代、工具还在跑（running 工具住在已提交块里）。
    if (anyRunning(this.liveTools)) {
      return true;
    }
    for (let i = this.rows.length - 1; i >= 0; i--) {
      const row: ChatRow = this.rows[i];
      if (row.role !== 'assistant') {
        continue;
      }
      const its: HistoryIteration[] = row.iterations !== undefined && row.iterations !== null
        ? row.iterations : [];
      for (let k = its.length - 1; k >= 0; k--) {
        const ts: ToolProgress[] | undefined = its[k].tools;
        if (ts !== undefined && anyRunning(ts)) {
          return true;
        }
      }
      break;   // 只看最后一条 assistant 行（本轮）
    }
    return false;
  }


  private busySignals(): BusySignals {
    const store: ChatStore | null = this.store;
    // 会话隔离：切换瞬间 store / 页面 currentChat 可能短暂不一致；此时绝不能拿
    // 旧会话的 busy/rows/live 信号给新会话渲染占位符（会串成「别家会话思考中」）。
    const sameChat: boolean = store !== null && store.currentChatId === this.currentChat;
    return {
      // 页面 `busy` 可能因滚动/触摸 early-return 而滞后一帧；直接并上 store 的同步 getter
      // （含发送意图窗），保证"按下发送"同帧就有思考中反馈。
      localBusy: sameChat && (this.busy || (store !== null && store.busy)),
      sending: sameChat && store !== null && store.hasSendingUser(),
      liveHasContent: sameChat && store !== null && store.hasLiveRowWithContent(),
      // ⛔ 用户 2026-10-10 ①：尾部**在飞信号**才让位（末尾在飞块有 正文/思考/工具），
      //   绝不是「行非空」—— 后者含**已提交（历史）迭代块**。迭代刚 commit、下一迭代
      //   首个 delta 未到时行非空 ⇒ 旧判据抑制占位 ⇒ 空隙里什么都没有。见
      //   core/streammerge.rowHasInFlightSignal 与 docs/WEB-ALIGNMENT.md §10。
      // ⛔ 还必须乘 `store.busy`：权威 idle 只停流、保留 activeTurn ⇒ 若只看"行里有
      //   在飞内容"，idle 之后 composer 会永久 cancel（见 hasLiveRowWithContent 同注）。
      //    注意**顺序**：`this.hasLiveRow && rowHasInFlightSignal(...)` 必须连续，
      //    判据测试（iter_gap_indicator G1）按此形态扫描；busy 门放在其后。
      // ⛔ 末尾必须再乘 `this.liveActive`（用户 2026-10-29 P0：「迭代完成后思考中不立刻出现」）：
      //   迭代刚提交、下一迭代还没产出时，`rowHasInFlightSignal` 仍可能为真（行里的块刚提交）
      //   ⇒ 尾部占位被抑制 ⇒ 用户等待期间**一片空白**。只有"在飞块真的挂载并渲染"时才算
      //   尾部自带信号；否则必须让「思考中…」占位出场。
      // ⛔ 用户 2026-10-29 硬性口径：「busy 且**最后一个工具已 done** 时一定要显示思考中」。
      //   尾部自带信号只在"确实有在飞迹象"时成立：① 有 **running/queued** 工具；② 或在飞正文/
      //   思考正在流。仅有**已完成**的工具 ⇒ 不算信号 ⇒ 交给「思考中…」占位（而不是一片空白）。
      tailShowsIndicator: this.hasLiveRow && rowHasInFlightSignal(this.liveRowRef)
        && store !== null && store.busy && this.liveActive
        && (this.turnHasRunningTool() || this.liveText.length > 0 || this.liveReasoning.length > 0),
      // ⛔ 不能再用页面 `sessions` 的 running 作为 busy 的第二真源：它是慢轮询快照，
      //    text_final/phase_done 收尾后仍可能停在 true（下次轮询才翻）⇒ 正文完整后
      //    凭空「思考中」数秒（用户 2026-10-20 P0）。唯一 busy 真源 = store（SSE/意图/
      //    权威会话树对账）；页面 session tree 只用于抽屉展示。
      freshServerRunning: false,
      loading: sameChat && this.historyLoading,
      rowsLen: sameChat ? this.rows.length : 0,
      // splash 展示期间 ⇒ 列表侧"进行中"指示器一律让位（见 `splashUp()` / `BusySignals.splashUp`）。
      splashUp: this.splashUp(),
      // ⛔ 有运行中工具 ⇒ 工具 pill 已在表达"正在干活"，列表不再叠「思考中…」
      //   （用户 2026-10-28 截图：`task_wait: 执行中` 下面跟着「思考中…」）。
      hasRunningTool: sameChat && this.turnHasRunningTool(),
    };
  }

  private runningNow(): boolean {
    // ⛔ 会话隔离（用户要求）：busy 只能来自**当前会话自己的 store**，且身份必须一致。
    //   切换瞬间 store / currentChat 可能短暂不一致（或 store 已置空）⇒ 一律按"不在跑"处理，
    //   绝不用别的会话或上一会话的状态 —— 真机："隔壁会话 busy，我这也显示 busy"。
    const runningStore: ChatStore | null = this.store;
    if (runningStore === null || runningStore.currentChatId !== this.currentChat) {
      return false;
    }
    // ⛔ 与 web 同式：`currentSession.running || progressSnapshot.streaming || busyFallback(activeTurn!==null)`
    //   —— 只要本地还有"在飞的 live 迭代/行"就一定在跑；否则 SSE 抖动会让占位符一闪一没。
    return busyNow(this.busySignals());
  }

  // ── 主按钮语义（**逐字移植 web** `MessageInput.tsx:686-687/935-939`）────────────────
  //  web 原文：`canSend = hasContent || pendingUploads || annotations`；
  //            `sendDisabled = submitting || (canSend ? … : busy ? cancelling : true)`。
  //  ⇒ **busy 时只要用户输入了内容，主按钮就是「发送」**（按 `sendMode` 插队/排队），
  //    只有 **busy 且无内容** 时才是「停止」；停止请求在飞时按钮**转圈**。
  //  用户要求（2026-10-12）：*"用户如果在 busy 的时候输入了文字，那么 cancel 按钮应该自动
  //    变成插队或者排队按钮"* —— 与 web 同一语义，此前原生缺这一步（永远只显示停止）。

  /** 主按钮当前是否"可发送"（有正文或待发附件）—— web `canSend` 的原生对应。 */
  private composerCanSend(): boolean {
    return this.draft.trim().length > 0 || pendingCount(this.attachments) > 0;
  }

  /**
   * 主按钮簇的**同源语义**（chip 可见性 / 停止 / 转圈 / ⚡ 插话）——
   * 判据本体是纯函数 `core/composer.composerButtonState`（脱机单测 + mutation 自证）。
   *
   * ⛔ 页面里**只准**从本方法取这几个布尔；⛔ 不得再出现裸 `this.busy` 驱动按钮簇
   *   （2026-10-15 审计实测的缺陷：chip 曾用裸 `this.busy`，与按钮的 `runningNow()` 分叉 ⇒
   *    「停止按钮 + 无模式 chip」自相矛盾。本仓铁律：判据与渲染必须同源）。
   */
  private composerBtn(): ComposerButton {
    const st: ChatStore | null = this.store;
    const running: boolean = this.runningNow();
    return composerButtonState(running, this.composerCanSend(),
      st !== null && st.cancelling, isInterruptSend(running, this.sendMode));
  }

  /** 主按钮是否显示**停止**（= 回合在跑 且 不可发送）；其余情况显示**发送**。 */
  private composerShowStop(): boolean {
    // ⛔ **绝不** `|| cancelSpinHold`：那会把「有内容 ⇒ 应该是发送」的按钮伪装成停止，
    //   而 `cancelTurn` 在 hold 窗口内直接 return ⇒ 用户点发送**没有任何请求**
    //   （用户症状：特殊状态下发消息无效）。驻留视觉由 `composerCancelling` 单独负责。
    return this.composerBtn().showStop;
  }

  /** 停止按钮是否**转圈**（web `:938` `cancelling && !canSend && busy`）。 */
  private composerCancelling(): boolean {
    // 只在不**可发送**（输入框为空）时把驻留窗口画成 spinner；一旦用户输入了内容，
    // 主按钮必须立即回到"发送"语义（否则点击会被 hold 吃掉）。
    return this.composerBtn().cancelling || (this.cancelSpinHold && !this.composerCanSend());
  }

  /** 点「停止」= web `MessageInput.onCancel` ⇒ `chat.cancel()`；失败给可读提示（web 同款 toast）。 */
  private cancelTurn(): void {
    const st: ChatStore | null = this.store;
    if (st === null) {
      return;
    }
    if (this.cancelSpinHold) {
      // 驻留窗口内的重复点击：忽略（会话已在请求成功那一刻进 idle，再发一次取消没有意义）。
      return;
    }
    this.cancelSpinHold = true;
    const t0: number = Date.now();
    // ⛔ **硬看门狗**：即使底层 promise 永不 settle（半开连接/桥接异常），驻留窗口
    //   也必须在 12s 内收尾 —— 否则按钮永久转圈、且重复点击被上面的 return 吃掉
    //   （用户症状「cancel 后按钮永久卡死」）。正常路径会在 then/catch 里先清掉它。
    if (this.cancelHoldTimer !== -1) {
      clearTimeout(this.cancelHoldTimer);
    }
    this.cancelHoldTimer = setTimeout(() => {
      this.cancelHoldTimer = -1;
      this.cancelSpinHold = false;
    }, CANCEL_HOLD_MAX_MS);
    // ⛔ 2026-10-21（state-gate-12-7 P2）：页面的 `done()` 必须带身份 —— store 层已有守卫，
    //   但这里无条件写页面全局 `cancelSpinHold` 并清 `cancelHoldTimer`：A 的取消在飞时切到 B、
    //   在 B 点停止（布了新 timer），A 的迟到 resolve 会清掉 **B 的 12s 看门狗**并提前熄灭
    //   B 的 spinner（请求仍在飞，重复点击被上面的 return 吃掉）。
    const cGen: number = st.gen;
    const cChat: string = st.currentChatId;
    const done = (): void => {
      if (this.store !== st || st.gen !== cGen || st.currentChatId !== cChat) {
        return;
      }
      this.cancelSpinHold = false;
      if (this.cancelHoldTimer !== -1) {
        clearTimeout(this.cancelHoldTimer);
        this.cancelHoldTimer = -1;
      }
    };
    st.cancel().then(() => {
      // 请求成功 ⇒ 会话**已经**进 idle（`store.cancel()` 内的乐观 idle）；这里只补按钮的视觉驻留。
      const rest: number = spinHoldRemainingMs(Date.now() - t0);
      if (rest === 0) {
        done();
        return;
      }
      setTimeout(done, rest);
    }).catch(() => {
      done();
      this.toast(i18nT('取消失败，请重试'));
    });
  }

  /**
   * 把原生会话 cookie 同步进 ArkWeb 的 cookie 仓（**幂等**；与「承载方式」无关）。
   *
   * 为什么必须独立成方法：ArkWeb 有**独立的 cookie 仓**（**不**共享原生 `XbotHttp` 的内存 cookie），
   * 而下列**每一个**页面都是同源 `base/` 的 web 页面 ⇒ 都必须带上会话 cookie：
   *   · 完整 Web UI（`webUiUrl`）；· **插件宿主页 / 插件面板**（`panelUrl`/`pluginPageUrl` → `WebSurface`）。
   * ⛔ 此前只在 `prepareWebUI` 里注入，且其首行即 `if (!this.useWebUI) return` ⇒ **原生承载下**
   *   任何 `WebSurface` 打开服务器页面都是**未登录** ⇒ 服务端 **401** ⇒ 用户看到 web 登录页
   *   （2026-10-12 真机实测：插件目录点「迭代指标 → 打开」得到 `加载失败：HTTP 401 Unauthorized`；
   *   这正是「插件都打不开」的**客户端侧**根因）。
   * @returns 是否已把（非空）cookie 注入（false ⇒ 页面会落到登录页，可重登）。
   */
  private syncSessionCookieToWeb(store: ChatStore): boolean {
    const base: string = store.http.baseUrl;
    const cookie: string = store.http.exportSessionCookie();
    if (cookie.length === 0) {
      return false;
    }
    try {
      // 服务端 cookie 是 host-only；对根地址配置即可覆盖整站
      webview.WebCookieManager.configCookieSync(base + '/', cookie);
      return true;
    } catch (e) {
      // 注入失败不阻塞：webview 里会落到登录页，用户可再登一次
      return false;
    }
  }

  /**
   * 准备内嵌 web UI：先把会话 cookie 注入 ArkWeb（见 `syncSessionCookieToWeb`）再设地址
   * ⇒ 打开即已登录（与原生侧同一凭据，用户不用在 webview 里再登一次）。
   */
  private prepareWebUI(store: ChatStore): void {
    if (!this.useWebUI) {
      return;
    }
    this.webCookieReady = this.syncSessionCookieToWeb(store);
    this.webUiUrl = store.http.baseUrl + '/';
  }

  /** 切换"内嵌完整 web UI / 原生界面"（写进设置，两端口径一致）。 */
  private async setSurface(useWeb: boolean): Promise<void> {
    this.useWebUI = useWeb;
    // 用户已手动选择 ⇒ 后续 settings 到达不再用服务端值覆盖（只首帧套用一次）
    this.surfaceApplied = true;
    const store: ChatStore | null = this.store;
    if (useWeb && store !== null) {
      this.prepareWebUI(store);
      store.loadSettings().catch(() => {
        // 设置非关键路径
      });
    }
    if (this.webUiUrl.length > 0 && !useWeb) {
      // 切回原生时清掉 web 地址（卸载 ArkWeb，释放资源）
      this.webUiUrl = '';
    }
    if (store !== null) {
      const pairs: Record<string, string> = {};
      pairs[KEY_SURFACE] = useWeb ? 'web' : 'native';
      try {
        await store.saveSettings(pairs);
      } catch (e) {
        // 持久化失败不影响本次切换
      }
    }
  }

  private promptTextForTurn(turnID: number): string {
    if (turnID <= 0 || this.store === null) {
      return '';
    }
    const rows: ChatRow[] = this.store.rows;
    for (let i = rows.length - 1; i >= 0; i--) {
      if (rows[i].role === 'user' && rows[i].turnID === turnID) {
        const txt: string = rows[i].content.trim();
        return txt.length > 80 ? txt.slice(0, 80) : txt;
      }
    }
    return '';
  }

  private openDrawer(): void {
    // ⛔ 浮层互斥（**反方向**）：抽屉在渲染序里是**最底层的浮层**（build 里 `if (this.showDrawer)`
    //   最先渲染，运行面板/任务详情/设置面都在其后 ⇒ z 序更高）⇒ 开抽屉前必须收掉它们，
    //   否则真机表现为"抽屉背景里叠着一张任务卡 + 运行面板"，抽屉列表被盖住 ⇒ **看起来像坏了**
    //   （2026-10-12 实测三张浮层同屏）。与 `openPanels()`「面板由抽屉进入 ⇒ 先收抽屉」是同一条铁律。
    // ⛔ 开浮层前**先收软键盘**（`dismissKeyboard()`，与发送后同一出口）：聊天页 composer 常驻焦点
    //   ⇒ 键盘弹起；不收则**抽屉底部 5 键 / 运行面板内容被键盘压掉**（2026-10-12 真机实证：
    //   键盘弹起时抽屉 5 键从 y2667 被顶到 y1719，运行面板「终端」tab 下半屏被盖）。
    //   Apple 语义：打开新浮层 ⇒ 旧上下文的输入焦点一并撤销。
    this.dismissKeyboard();
    this.closeOverlaysAboveDrawer();
    this.drawerOpenChatFp = this.drawerChatFpOf(this.store);
    this.drawerDragX = 0;
    this.buzz(HAPTIC_EVENT_TOGGLE);
    // ⚡ 真实物理弹簧展开（curves.interpolatingSpring）
    this.getUIContext().animateTo(animDrawerOpen(), () => {
      this.showDrawer = true;
    });
    const store: ChatStore | null = this.store;
    if (store !== null) {
      if (!store.settingsFresh && !store.demoMode) {
        store.loadSettings().catch(() => {
          // 补拉账号设置（含 web:session:starred 置顶列表）
        });
      }
      store.loadSessionsPage(true).catch(() => {
        // 刷新失败保留旧列表（弱网下仍能看到上次的会话）
      });
    }
  }

  /**
   * 收掉所有**渲染在抽屉之上**的浮层（开抽屉前的互斥收口）——**唯一真源**。
   *
   * ⛔ 新增浮层时**必须**在这里登记（并补判据 `drawer_exclusive_wiring`：
   *   `showDrawer = true` 全仓**只许出现 1 处**＝就是 `openDrawer()` 里那句
   *   ⇒ 任何"绕过 openDrawer 直接开抽屉"的写法都会被抓红）。
   */
  private closeOverlaysAboveDrawer(): void {
    this.showNewSession = false;
    this.showQueue = false;
    this.showPlugins = false;
    this.showSkills = false;
    this.showFiles = false;
    this.showSelfCheck = false;
    this.showStatus = false;
    this.showReview = false;
    this.showV6Hub = false;
    this.showArtifactReader = false;
    this.showHandoffSheet = false;
    this.showMemory = false;
    this.showModel = false;
    this.showSettingsPanel = false;
    this.closePanels();
    this.showTaskDetail = false;
    this.showCronDetail = false;
    this.showTerminal = false;
    this.showSearchHits = false;
    this.showPluginHost = false;
    this.showSessionStats = false;
    // 原生 Git 面板（顶层浮层）——新增浮层必须在这里登记（本方法 = 唯一真源）。
    this.showGit = false;
    // 远程机器面板（同为顶层浮层）——同上，必须在此登记。
    this.showSsh = false;
    this.sessMenuId = '';
    this.ctxOpen = false;
    this.panelUrl = '';
    this.pluginPageUrl = '';
    // 图片查看器走既有收口（重置缩放/位移 + 释放 PixelMap），⛔ 不手写第二套。
    this.closeViewer();
    // 面板已被收（`showPanels = false`）⇒ 撤防轮询（本方法 = 浮层收口的唯一真源 ⇒ 必须在此撤防）
    this.syncPanelPoll();
  }

  private openPanels(): void {
    // 浮层互斥：面板由抽屉进入 ⇒ 先收抽屉（同一时刻只允许一个半屏/全屏浮层）
    this.closeDrawer();
    // ⛔ 面板内容（终端 / 任务列表）绝不能被**软键盘**压住（2026-10-12 真机实证：键盘弹起时
    //   「终端」tab 只剩标题+芯片可见，正文与输入行全在键盘之下）⇒ 开面板前先收键盘。
    this.dismissKeyboard();
    this.anim(() => {
            this.showPanels = true;
          });
    this.refreshPanel();
    // 面板开着 = 数据要活着（web `useTasks.ts:117-122` 的自适应轮询；见 `syncPanelPoll`）
    this.syncPanelPoll();
  }

  /** 关闭运行面板的**唯一出口**。 */
  private closePanels(): void {
    if (this.showPanels) {
      this.anim(() => {
        // ⛔ 这里**必须**是"置位本身"，绝不能是 `this.closePanels()` ——
        //   否则关面板 = 无限递归（2026-10-22 真机 100% 崩溃的根因：批量把
        //   `this.showPanels = false;` 全替换成 `this.closePanels();` 时把函数体也换了）。
        //   判据：`tools/tests/sheet_scrim_wiring.test.ts` 的 `closePanels 不自递归`。
        this.showPanels = false;
      });
    }
  }

  private switchPanelTab(tab: string): void {
    this.panelTab = tab;
    this.refreshPanel();
    // 切 tab 顺手把轮询倒计时重置（周期可能随新 tab 的数据变化 ⇒ 由 `syncPanelPoll` 重排）
    this.syncPanelPoll();
  }

  private async removeCron(jobId: string): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null || jobId.length === 0) {
      return;
    }
    try {
      await store.removeCronTask(jobId);
      this.toast(i18nT('定时任务已删除'));
    } catch (e) {
      this.toast(`删除失败: ${errText(e as Object)}`);
    }
  }

  private nowMs(): number {
    return Date.now();
  }

  /** 在当前会话里搜索消息（服务端只检索当前会话 —— 不是全局搜索）。 */
  private async runSearch(): Promise<void> {
    const store: ChatStore | null = this.store;
    const q: string = this.sessQuery.trim();
    if (store === null || q.length === 0 || this.searchBusy) {
      return;
    }
    this.searchBusy = true;
    try {
      const hits: SearchHit[] = await store.searchMessages(q);
      this.searchHits = hits;
      this.anim(() => {
            this.showSearchHits = true;
          });
      if (hits.length === 0) {
        this.toast(i18nT('当前会话里没有匹配的消息'));
      }
    } catch (e) {
      this.toast(`搜索失败: ${errText(e as Object)}`);
    } finally {
      this.searchBusy = false;
    }
  }

  // ── 帧内变更判定（官方性能规范：避免无效刷新）──
  // ⚠️ 为什么必须做：`syncFrom` 每帧都跑，而 `this.rows = store.rows.slice()` 这类
  // **数组/对象赋值在 ArkUI 里一定触发重渲染**（哪怕内容没变）⇒ 每个 SSE 帧都整页重刷，
  // 滚动与流式同时卡。指纹是 O(n) 字符串比较（n = 窗口内行数），**任何变化都会改变指纹**，
  // 所以"指纹没变就不赋值"既省渲染又不可能漏更新。
  private rowsFp: string = '';
  /**
   * `ChatStore.rowsGen` 的页面镜像（**结构代数**，O(1) 整数比较）。
   *
   * ⛔ 流式期**绝不能**按"内容变了"重投 `@State rows`：那会让整页 build 每个 SSE 事件跑一遍
   *   （页面 build 是万行级函数）。内容变化由 `@Observed ChatRow` + `@ObjectLink` 直接送达
   *   行组件 ⇒ 只有**行集合结构**变化（增删/换序/切会话）才需要重投（docs/PERF-BOUNDS.md §3）。
   */
  private rowsGenMirror: number = -1;
  /**
   * `ChatStore.rowsRev` 的镜像（**内容**代数）。
   *
   * ⛔ 2026-10-21 P0：`contentGrew` 一度被收窄成"只有结构变化"⇒ 流式期**不再自动跟随底部**
   *   （用户亲报「视角无法跟随最新消息，怎么滑都追不上」）。正确语义：
   *   · `grew`（内容代数变了）⇒ 决定**要不要跟到底部**（`shouldAutoScroll`）；
   *   · `structural`（行集合变了）⇒ 决定**要不要重投 `@State rows`**。
   *   两者必须分开（旧实现是同一个布尔，既想省整页 rebuild 又想保住跟随）。
   */
  private rowsRevMirror: number = -1;
  /**
   * 最后一次 `syncFrom`（= store 有任何更新/事件）的时刻。
   *
   * ⛔ 用户 2026-10-21 规则：「busy 变 IDLE 只能是**收到一个没有 toolcall 的迭代**，或
   *   **后端说 idle**；别的任何情况都不能」。而 stall 看门狗（`checkLiveSignalStall`）此前
   *   只看"有没有在飞内容"——回合**在两次迭代之间**必然短暂没有在飞内容 ⇒ 3 拍（1.8s）就误判
   *   stall ⇒ resync ⇒ 闪一下 idle ⇒ 下一帧 SSE 又 busy ⇒ **busy/idle 抽搐**。
   *   真 stall 的定义是"**事件流停了**"，不是"某一刻没有在飞内容" ⇒ 必须用本时刻做闸门。
   */
  private lastStoreUpdateAtMs: number = 0;
  /** busy 迁移日志的上一次值（⛔ F10：`wasBusy` 曾在 `this.busy = store.busy` **之后**读 ⇒ 恒相等 ⇒ 日志永不触发）。 */
  private lastLoggedBusy: boolean = false;
  /**
   * 本地 todo 编辑闸的**最后提交时刻**。
   *
   * ⛔ 用户 2026-10-21 P0（「我调了 todo_write，为什么我的 todo 没有立刻更新」）：
   *   `PendingEdit.accepts()` 是**无 TTL 的闩锁** —— 只有"服务端快照 == 本地期望指纹"才解锁。
   *   服务端会**重排/规整** todo（顺序、空白、状态词），本地期望指纹可能**永远**匹配不上
   *   ⇒ 之后**所有**服务端快照都被丢弃 ⇒ 面板停在旧值，看起来"todo_write 没生效"。
   *   修：本地覆盖只允许短期存在（`TODO_PENDING_TTL_MS`），过期即放弃覆盖、以服务端为权威。
   */
  private pendingTodosAtMs: number = 0;
  /**
   * 行集合的**结构**指纹（`core/rowdiff.structRowsFpOf`：`id#isLive#迭代数#末迭代在飞`）。
   *
   * 用途：`navAnchors()` 的记忆化键 —— ⛔ **不能**用含 `rev` 的 `rowsFp`（流式每帧都变 ⇒ 每帧
   * 重建整份锚点表 = 掉帧主因，真机计数取证 `sync/s≈33 · anchorsBuilds/s≈33`）。
   */
  private structFp: string = '';
  private sessionsFp: string = '';
  /**
   * 尾部窗口的**行键签名**（`id + sending/queued`）。
   *
   * ⛔ 2026-10-21（state-gate-12-5 确证）：`sending`/`queued`/`getLocale()` 只存在于
   *   LazyForEach 的**行键**里（键由 `applyRows` 重算 + `onDataChange` 下发）。而 busy 期的
   *   快路径以"历史行数不变"为由整段跳过 `applyRows` ⇒ 回合进行中用户气泡可整轮停在
   *   「发送中…／排队中…」（ack/turn_started 改的是键、不是行数，一帧都通知不到）；
   *   busy 期切语言同理（历史行通知正文不重译）。⇒ 快路径前先比这个签名（O(窗口)，与
   *   `applyRows` 同阶），变了就照走完整路径。
   */
  private tailKeySigCache: string = '';
  private queueFp: string = '';
  private todosFp: string = '';
  /**
   * live 行**内容代际**的页侧副本 —— `ChatRow.liveRevision`（整数）的镜像。
   * ⛔ 变化判据是**整数比较**（O(1)），不再拼 `blocksSignature`/`toolsSignature`/
   *    `subAgentsFingerprint` 字符串（O(内容)，且违反"禁止用字符串比较内容去重"）。
   *   行对象每次真正更新（`applyRow` 返回 true）都会 +1；引用不变的帧恒等 ⇒ 零投递。
   */
  private liveRevision: number = 0;
  /**
   * **当前 live 迭代的投递状态**。生命周期严格 = 一个迭代；迭代 key 变化时旧 lane
   * 连同 timer 一起被销毁，新 lane 是全新对象（不是把全局时间戳 reset 一遍）。
   */
  private liveLane: LiveDeliveryLane | null = null;
  /**
   * §21.122bx：live 行**此刻是否在视野内**（`onVisibleAreaChange` 维护，只在真变化时写）。
   *
   * 用户定向：「**一旦 live iter 看不到就不渲染它了，只记录状态**……它**快进入视野的时候再
   * 挂载回来**」⇒ 看不见时投递降频（`core/livedeliver`），回到视野立刻补一帧（用户无感）。
   * 初值 `true`：首帧必须投（⛔ 不能用 false 当默认 —— 那样开局就降频，内容会滞后）。
   */
  private liveRowVisible: boolean = true;
  /** busy 且无 live 信号的连续 pulse 拍数（用于缺失事件时触发一次权威 resync）。 */
  private liveWaitTicks: number = 0;
  /** 本轮 busy 是否已经为 live 信号缺失请求过 resync（一轮只请求一次）。 */
  private liveWaitResynced: boolean = false;

  private fingerprintRows(rows: ChatRow[], chatId: string): string {
    return rowsFpOf(rows, chatId);   // 纯函数在 core/rowdiff（带会话身份，有判别测试）
  }

  /**
   * **只镜像会话树**（抽屉开着时的轻量投影）。
   *
   * 抽屉的数据源就是 `this.sessions`；行投影/流式内容的冻结**不能**连带它一起冻
   * （否则用户在抽屉里 delete/rename/reorder 后行还在、别人的新会话永远看不见 ——
   * state-gate-10-5 确证）。O(sessions) 无重活，可每帧跑。
   */
  private mirrorSessions(store: ChatStore): void {
    if (store !== this.store) {
      return;
    }
    this.connState = store.connState;
    if (store.settingsFresh && store.settings !== this.settings) {
      this.settings = store.settings;
    }
    this.sessionsHasMore = store.sessionsHasMore;
    this.sessionsArchivedCount = store.sessionsArchivedCount;
    this.sessionsArchivedFilter = store.sessionsArchivedFilter;
    this.sessionsWorkDirFilter = store.sessionsWorkDirFilter;
    this.sessionsProjects = store.sessionsProjects.slice();
    this.loadingMoreSessions = store.loadingMoreSessions;
    const fp: string = this.fingerprintSessions(store.sessions, store.currentChatId);
    if (fp !== this.sessionsFp) {
      this.sessionsFp = fp;
      this.sessions = store.sessions.slice();
    }
  }

  /**
   * **唯一出口**：把当前行集喂给 `LazyForEach` 数据源（**排除 live 行** —— live 行走非懒尾项
   * 渲染，见 `syncRowDs`）。主题/强调色强刷路径也必须走它。
   *
   * ⛔ 2026-10-21（state-gate-10-5 确证）：强刷处原先各自拼 `tailRows(this.rows, …)` ——
   *   **把 live 行也塞进数据源** ⇒ 切主题那一刻最后一条 assistant 消息渲染**两份**
   *   （列表一份 + 页面 `LiveRowBody` 一份），idle 保留 live 行时能持续到下一次 store 更新。
   *   同一事实两套规则 ⇒ 抽成这一个出口，调用点不再自拼。
   */
  private feedRowDs(theme: string): void {
    const rest: ChatRow[] = [];
    for (let i = 0; i < this.rows.length; i++) {
      if (!this.rows[i].isLive) {
        rest.push(this.rows[i]);
      }
    }
    this.rowDs.applyRows(tailRows(rest, this.rowLimit), this.currentChat, theme);
  }

  private fingerprintSessions(items: SessionItem[], chatId: string): string {
    const parts: string[] = [];
    for (let i = 0; i < items.length; i++) {
      const s: SessionItem = items[i];
      const ch: string = s.channel !== undefined ? s.channel : '';
      const st: string = s.status !== undefined ? s.status : '';
      const la: string = s.last_active !== undefined ? s.last_active : '';
      const kids: number = s.children !== undefined && s.children !== null ? s.children.length : 0;
      parts.push(`${ch}:${s.chat_id}#${s.running === true ? 1 : 0}#${st}#${s.pinned === true ? 1 : 0}#${s.archived_at ?? 0}#${la}#${kids}#${s.label !== undefined ? s.label : ''}`);
    }
    return scopedFingerprint(chatId, parts);
  }

  private fingerprintQueue(items: QueueItem[], chatId: string): string {
    const parts: string[] = [];
    for (let i = 0; i < items.length; i++) {
      const it: QueueItem = items[i];
      // 字段都可选（协议里 msg_id/content 与 id/text 两套命名并存）⇒ 显式取值
      const id: string = it.msg_id !== undefined ? it.msg_id
        : (it.id !== undefined ? it.id : '');
      const body: string = it.content !== undefined ? it.content
        : (it.text !== undefined ? it.text : '');
      parts.push(`${id}#${body.length}`);
    }
    return scopedFingerprint(chatId, parts);
  }

  /** 尾部窗口的行键签名（`id` + `sending`/`queued` + 是否 live）—— 只用于"键是否脏"的判据。 */
  private tailKeySig(): string {
    const tail: ChatRow[] = tailRows(this.rows, this.rowLimit + 1);
    let out: string = '';
    for (let i = 0; i < tail.length; i++) {
      const r: ChatRow = tail[i];
      out += r.id + (r.sending ? 'S' : '') + (r.queued ? 'Q' : '') + (r.isLive ? 'L' : '') + '|';
    }
    return out;
  }

  /** 把「当前该显示的行」推给数据源（行窗口 + 真虚拟化两层叠加）。 */
  private syncRowDs(): boolean {
    // ⛔ 2026-10-15 streaming 掉帧终极修复：busy 且历史行数量不变时——
    //   只从末尾找 live 行——不遍历整个数组分离 rest——省 O(rows) 遍历+分配。
    if (this.busy && this.rowDs.count() > 0) {
      let live: ChatRow | undefined = undefined;
      for (let i = this.rows.length - 1; i >= 0; i--) {
        if (this.rows[i].isLive) {
          live = this.rows[i];
          break;
        }
      }
      // ⛔ 只在**真变化**时写 `@State`（每帧无条件写会让页级 build 跟着 SSE 帧率重跑）
      if (live !== undefined) {
        if (this.liveRowTrackId !== live.id) {
          this.liveRowTrackId = live.id;
          this.resetRunwayConsumed();
        }
        if (this.liveRowRef !== live) { this.liveRowRef = live; }
        if (!this.hasLiveRow) { this.hasLiveRow = true; }
      } else if (this.hasLiveRow) {
        this.hasLiveRow = false;
        this.liveRowTrackId = '';
        this.liveRowHighWaterH = 0;
        this.liveRowHeightRaw = 0;
        if (AppStorage.get<number>(RUNWAY_DIP_KEY) !== 0) {
          AppStorage.setOrCreate<number>(RUNWAY_DIP_KEY, 0);
        }
      }
      this.syncLiveTail();
      // 历史行数量 = this.rowDs.count()（不变）⇒ 跳过 applyRows + tailRows + 遍历
      // ⛔ 但**行键**可能变了（sending/queued/locale 不进行数）⇒ 先比签名，变了就必须走完整路径。
      const keySig: string = this.tailKeySig();
      const keysDirty: boolean = keySig !== this.tailKeySigCache;
      this.tailKeySigCache = keySig;
      if (!keysDirty && this.rows.length - (live !== undefined ? 1 : 0) === this.rowDs.count()) {
        // ⛔ 2026-10-20 滚动人机对抗修复：流式期行数不变 ⇒ 未调 applyRows ⇒
        //   未触发 onDataReloaded ⇒ List 滚动位置自然保持 ⇒ 返回 false 告知 syncFrom
        //   **不要** scrollTo（旧像素偏移在新内容高度下指向错误位置 → 视角跳跃）。
        return false;
      }
    }
    // ── live 行**整条**交给非懒尾项渲染（同气泡：已完成迭代 + 末尾在飞块）──
    // 为什么整条排除（而不是只排除"在飞那一块"）：① 在飞迭代现在是该消息气泡内的
    // 最后一块，与已完成迭代必须同一气泡 ⇒ 不能跨 LazyForEach 边界；② 虚拟列表条目
    // 在真机不可靠重建（流式期间什么都看不到的根因）⇒ live 行整条走非懒路径。
    // 绝不再是"列表里一条 live 行 + 尾部另一个 live 气泡"（真机 bug ② 根治点）。
    let live: ChatRow | undefined = undefined;
    const rest: ChatRow[] = [];
    for (let i = 0; i < this.rows.length; i++) {
      const r: ChatRow = this.rows[i];
      if (live === undefined && r.isLive) {
        live = r;
      } else {
        rest.push(r);
      }
    }
    if (live !== undefined) {
      if (this.liveRowTrackId !== live.id) {
        this.liveRowTrackId = live.id;
        this.resetRunwayConsumed();
      }
      if (this.liveRowRef !== live) { this.liveRowRef = live; }
      if (!this.hasLiveRow) { this.hasLiveRow = true; }
    } else if (this.hasLiveRow) {
      this.hasLiveRow = false;
      this.liveRowTrackId = '';
      this.liveRowHighWaterH = 0;
      this.liveRowHeightRaw = 0;
      if (AppStorage.get<number>(RUNWAY_DIP_KEY) !== 0) {
        AppStorage.setOrCreate<number>(RUNWAY_DIP_KEY, 0);
      }
    }
    // live 行「在飞内容」→ 页面 @State 镜像（**必须**：见 `liveText` 的注释 ——
    // 行对象只被就地修改，引用恒定，不产生 ArkUI 能看见的「值变化」）。
    this.syncLiveTail();
    // 必须把**会话身份**一起交给数据源：否则两个会话同形时它会判「骨架未变」=> 零通知 =>
    // LazyForEach 保留上一个会话的条目（真机「所有会话都显示第一个会话的内容」）。
    const tail: ChatRow[] = tailRows(rest, this.rowLimit);
    this.rowDs.applyRows(tail, this.currentChat, this.themeName);
    // applyRows 已调 ⇒ 可能触发 onDataReloaded ⇒ syncFrom 需要 scrollTo 恢复
    return true;
  }

  /**
   * 把当前 live 行的**在飞内容**同步进页面 `@State`（`liveText/liveReasoning/liveTools`）。
   *
   * 数据源 = live 行本身末尾那块 `live:true` 的在飞块（`core/render.ets` 从状态机在飞字段
   * 折叠而来）—— 与可见性判据 `rowIsEmpty`/`rowVisibleChars` **同源**（同一个块），
   * 因此「判据说有内容」与「@Prop 投递给渲染的内容」不可能分叉。
   *
   * ⛔ 为什么必须显式同步（而不是让组件直接读行对象）：ArkUI V1 只在「收到的值变化」时
   *   重建组件；对同一 `ChatRow` 引用的就地修改不构成值变化 ⇒ live 组件永不重建 ⇒
   *   流式期间渲染输入冻结在创建那一瞬（P55 回归）。这三项 `@State` 提供值变化。
   *
   * 赋值前先比较：内容未变（同一引用 / 同值）时**不赋值** ⇒ 不产生多余重建（零额外开销）。
   *
   * 除在飞块外，同时把**已完成块列表**（`completedBlocks(liveRowRef)`，与渲染读同一函数）
   * 镜像进 `@State liveBlocks` —— 这是「iter1 的 tool call 完成后 iter1 消失」的根治项：
   * 已完成块区必须走**值变化**通道，否则冻结在创建那一瞬（见 `liveBlocks` 的注释）。
   * 同样按 `blocksSignature` 门控（只在结构/内容变化时赋值 ⇒ 流式期间零额外重建）。
   */
  /**
   * **实况窗**（Live View Kit）投影 —— 每帧一次（幂等、可重入安全、⛔ 绝不抛）。
   *
   * 数据源与**渲染同源**：`this.busy`（在飞）+ 在飞块（迭代号 / 在飞工具）+ `liveText`/
   * `liveReasoning`（字数）。折叠/差分/节流全在 `core/liveview.ets`（纯函数，39 条判别力单测）；
   * 系统调用在 `LiveViewBridge`。本方法只负责"把页面已经有的真实信号喂过去"。
   */
  private syncLiveView(): void {
    const now: number = Date.now();
    if (this.busy && this.lvStartedAt === 0) {
      this.lvStartedAt = now;
    }
    if (!this.busy && this.lvStartedAt === 0) {
      return;   // 空闲且从未起过 ⇒ 不打扰桥接层（零成本）
    }
    const i: LiveViewInput = new LiveViewInput();
    i.busy = this.busy;
    if (this.hasLiveRow) {
      const its: HistoryIteration[] = this.liveRowRef.iterations;
      for (let k: number = its.length - 1; k >= 0; k--) {
        if (its[k].live === true) {
          i.iteration = its[k].iteration;
          break;
        }
      }
    }
    // 在飞工具：优先**仍在进行中**的那一枚（判据与 pill 观感同源 = `core/toolstatus`）；
    // 全完成了就报第一枚（让"最后一个动作"在实况窗里可见，而不是空白）。
    let fallbackLabel: string = '';
    let fallbackStatus: string = '';
    for (let k: number = 0; k < this.liveTools.length; k++) {
      const t: ToolProgress = this.liveTools[k];
      const status: string = t.status !== undefined ? t.status : '';
      const kind: string = toolStatusKind(t.status, t.exit_code);
      if (isToolInProgress(kind)) {
        i.toolLabel = t.label !== undefined && t.label.length > 0 ? t.label : t.name;
        i.toolStatus = status;
        break;
      }
      if (k === 0) {
        fallbackLabel = t.label !== undefined && t.label.length > 0 ? t.label : t.name;
        fallbackStatus = status;
      }
    }
    if (i.toolLabel.length === 0) {
      i.toolLabel = fallbackLabel;
      i.toolStatus = fallbackStatus;
    }
    // ⛔ runeCount 是 O(文本长度)：本函数每个 SSE 事件都会跑一次，而两次投递之间文本
    //   通常没变 ⇒ 按**串恒等**记忆化（字符串是不可变的，`===` 即内容恒等）⇒ O(1)。
    if (this.liveText !== this.lvTextMemo) {
      this.lvTextMemo = this.liveText;
      this.lvTextRunes = runeCount(this.liveText);
    }
    if (this.liveReasoning !== this.lvReasonMemo) {
      this.lvReasonMemo = this.liveReasoning;
      this.lvReasonRunes = runeCount(this.liveReasoning);
    }
    // 会话名进快照：切换会话时标题变化 ⇒ shouldPushLiveView 视为结构事件强制推送
    //（否则新旧会话的迭代号/工具/字数相同 ⇒ sameLiveView 判等 ⇒ 实况窗停在旧会话内容）。
    {
      const lvStore: ChatStore | null = this.store;
      if (lvStore !== null) {
        i.title = ChatStore.chatLabelOf(lvStore.sessions, lvStore.currentChatId);
      }
    }
    i.runes = this.lvTextRunes + this.lvReasonRunes;
    i.startedAtMs = this.lvStartedAt;
    LiveViewBridge.shared().sync(i, now);
    if (!this.busy) {
      this.lvStartedAt = 0;   // turn 完结 ⇒ 计时清零；下一次 busy 重新起算
    }
  }

  /**
   * 本机 **Push Token 静默登记**（无 UI、幂等；取时机与 SDK 建议一致：应用启动/回前台）。
   *
   * ⛔ 这里**不写任何设置界面**：推送插件的全部配置项由它的 `contributes.configuration`
   *    声明，后端就有对应设置接口（`plugin_config` 描述字段 / `plugin_config_set` 回写），
   *    App 的通用设置页自动渲染 —— 端侧只负责"HarmonyOS 才能做的那件事"：取 Token 并上报。
   * ⛔ 不弹 toast：未申请推送权益前它**必然**失败，弹窗会变噪音；结论落应用日志（tag `push`）。
   */
  private syncPushReg(): void {
    const st: ChatStore | null = this.store;
    if (st === null || !this.loggedIn) {
      return;
    }
    registerPushToken(st.http, this.pushReg).then((note: string) => {
      if (note.length > 0) {
        console.debug(`[PUSH] ${note}`);
      }
    }).catch(() => {
      // 桥接层已自吞并记日志；此处仅为不让异常逃逸
    });
  }

  private liveIterationKeyNow(): string {
    if (!this.hasLiveRow) {
      return '';
    }
    const its: HistoryIteration[] = this.liveRowRef.iterations;
    for (let i = its.length - 1; i >= 0; i--) {
      if (its[i].live === true) {
        return `${this.liveRowRef.id}#${its[i].iteration}`;
      }
    }
    return `${this.liveRowRef.id}#?`;
  }

  /**
   * 清空在飞内容持有者 + 挂载判据（切会话 / 无 live 行时）。
   *
   * ⛔ 必须**同时**清：持有者里残留着上一回合的正文时，新回合的 `LiveTailView`
   *   一挂载就会先画出旧内容（跨回合串内容）。`liveActive` 归 false ⇒ 在飞块卸载。
   */
  private clearLiveTail(): void {
    if (this.liveText.length > 0) { this.liveText = ''; }
    if (this.liveReasoning.length > 0) { this.liveReasoning = ''; }
    if (this.liveTools.length > 0) { this.liveTools = []; }
    if (this.liveActive) {
      this.liveActive = false;
    }
  }

  /** 销毁当前 lane；旧 timer 一并取消，旧状态对象从此不可达（生命周期结束）。 */
  private disposeLiveLane(): void {
    const lane: LiveDeliveryLane | null = this.liveLane;
    this.liveLane = null;
    if (lane === null) {
      return;
    }
    if (lane.timer !== -1) {
      clearTimeout(lane.timer);
      lane.timer = -1;
    }
  }

  private syncLiveTail(): void {
    // ⛔ 2026-10-17 用户 P0「流式期滚动掉帧到像卡死」：滚动/触摸期**一律不写任何页面 @State**
    //   （结构或内容）。流式期每 100ms 写 `liveText/liveBlocks/liveTools` 都会触发整页 rebuild，
    //   与滚动手势抢主线程 ⇒ 刷新率骤降。内容不会丢：`onScrollStop` 复位标志后
    //   `syncFrom` 会一次性补齐最新（结构 + 内容）。
    if (this.userScrolling || (this.userTouchActive && this.busy)) {
      return;
    }
    const rev: number = this.hasLiveRow ? this.liveRowRef.liveRevision : -1;
    // ── ① 结构投递（O(1) 引用比较；不拼任何字符串）──────────────────────────────
    if (rev !== this.liveRevision) {
      this.liveRevision = rev;
      if (!this.hasLiveRow) {
        if (this.liveBlocks !== EMPTY_BLOCKS) {
          this.liveBlocks = EMPTY_BLOCKS;
        }
        if (this.liveSubAgents.length > 0) {
          this.liveSubAgents = [];
        }
      } else {
        // 结构投递的唯一门控 = 上面那把**整数代际**（`liveRevision`）。这里直接赋值：
        // `completedBlocks` 由 `convertedBlocksMemo` 按源数组恒等缓存 ⇒ 同引用时赋值是 no-op，
        // 不再需要第二道"数组恒等"比较（那是同一个事实的第二个判据 —— 判据只该有一处）。
        this.liveBlocks = this.liveRowRef.completedBlocks;
        const subs: WebSubAgentProgress[] = this.liveRowRef.subAgents;
        if (this.liveSubAgents !== subs) {
          this.liveSubAgents = subs;
        }
      }
    }
    if (!this.hasLiveRow) {
      // 没有 live 行 ⇒ 必须没有 lane（状态不能活过所属行）。
      this.disposeLiveLane();
      this.clearLiveTail();
      return;
    }
    // ── ② lane 身份 = rowId#iteration；key 变化即旧对象销毁、新对象构造 ──
    const laneKey: string = this.liveIterationKeyNow();
    let lane: LiveDeliveryLane | null = this.liveLane;
    if (lane === null || lane.key !== laneKey) {
      this.disposeLiveLane();
      lane = new LiveDeliveryLane(laneKey);
      this.liveLane = lane;
    }
    if (rev === lane.contentRev) {
      return;
    }
    let text: string = '';
    let reasoning: string = '';
    let tools: ToolProgress[] = [];
    const its: HistoryIteration[] = this.liveRowRef.iterations;
    for (let i = its.length - 1; i >= 0; i--) {
      if (its[i].live === true) {
        text = displayContent(its[i]);
        reasoning = displayReasoning(its[i]);
        const t: ToolProgress[] | undefined = its[i].tools;
        if (t !== undefined) {
          tools = t;
        }
        break;
      }
    }
    // ── 工具状态/数量变化立刻直通（0ms 延迟），杜绝短 generating 被 100ms 限频吞掉导致“工具突然出现”──
    let toolSig: string = '';
    let hasGenerating: boolean = false;
    for (let i = 0; i < tools.length; i++) {
      const tp: ToolProgress = tools[i];
      const st: string = tp.status !== undefined ? tp.status : '';
      if (st === 'generating') {
        hasGenerating = true;
      }
      toolSig += `${tp.name}:${tp.call_id !== undefined ? tp.call_id : i}:${st}|`;
    }
    const toolLifecycleChanged: boolean = toolSig !== lane.lastToolSig;
    const minIntervalMs: number = hasGenerating ? 50 : 100;
    const now: number = Date.now();
    const throttled: boolean = this.busy && !toolLifecycleChanged && now - lane.lastNonFollowAtMs < minIntervalMs;
    const covered: boolean = !shouldDeliverLive(this.anyModalOpen(), this.liveRowVisible,
      this.busy, now, lane.lastDeliverAtMs);
    if (throttled || covered) {
      // ⛔ **尾随补偿**：只推迟、绝不丢弃。否则回合结束前最后一帧被闸门挡掉后
      //   若再无 SSE 帧，屏幕会永久停在被丢弃的那一帧（用户症状：内容不再更新）。
      this.scheduleLiveDeliver(throttled ? minIntervalMs - (now - lane.lastNonFollowAtMs) : 100);
      return;
    }
    if (lane.timer !== -1) {
      clearTimeout(lane.timer);
      lane.timer = -1;
    }
    lane.lastNonFollowAtMs = now;
    lane.lastDeliverAtMs = now;
    lane.contentRev = rev;
    lane.lastToolSig = toolSig;
    // 直接写**持有者**（`@Observed` ⇒ 只通知 `LiveTailView`；页面与行组件零重建）：
    // 不再用 `blocksSignature`/`toolsSignature` 之类的内容字符串比较 —— 变化信号就是
    // `liveRevision` 整数（O(1)）。页面自身只维护一个布尔（挂载判据），且只在翻转时写。
    // 值投递（内容未变时不赋值 ⇒ 不产生多余重建）
    if (this.liveText !== text) { this.liveText = text; }
    if (this.liveReasoning !== reasoning) { this.liveReasoning = reasoning; }
    // ⛔ 判据只该有一处：投递门控 = 上方的整数代际（`liveRevision`）。这里直接赋值 ——
    //   "数组恒等"是同一个事实的第二道判据，且它正是「tool 生成中 x 字不更新」的根因
    //   （行对象就地更新时引用可能不变）⇒ 删掉比较，别无脑复制旧形态。
    this.liveTools = tools;
    const active: boolean = text.length > 0 || reasoning.length > 0 || tools.length > 0;
    if (this.liveActive !== active) {
      this.liveActive = active;
    }
  }

  /** 高频内容投递的**尾随补偿**：只推迟、不丢弃（见 `syncLiveTail` 的注释）。 */
  private scheduleLiveDeliver(delayMs: number): void {
    const lane: LiveDeliveryLane | null = this.liveLane;
    if (lane === null || lane.timer !== -1) {
      return;
    }
    const wait: number = delayMs > 0 ? delayMs : 0;
    lane.timer = setTimeout(() => {
      // lane 已被销毁/被新迭代替换 ⇒ 旧 timer 不得触碰新状态。
      if (this.liveLane !== lane) {
        return;
      }
      lane.timer = -1;
      if (this.currentChat.length > 0) {
        this.syncLiveTail();
      }
    }, wait);
  }

  /**
   * live turn 是否已有**在飞信号**（决定「思考中…」占位符是否让位 —— 恰好一个指示器）。
   *
   * ⛔ 判据 = `rowHasInFlightSignal`（末尾在飞块里有 正文/思考/工具），**不是**「行非空」：
   *   行非空含**已提交（历史）迭代块**，用它当判据会让迭代空隙的「思考中」消失
   *   （用户 2026-10-10 ①）。与 `busySignals().tailShowsIndicator` 同一函数 —— 判据唯一。
   * 数据源 = live 行本身（其末尾在飞块由 `core/render.ets` 从状态机在飞字段折叠而来）——
   * 不再由页面从 `liveProgressFromState` 拼凑第二份在飞内容（那正是 bug ② 的来源）。
   * 会话隔离由 `syncRowDs` 保证（`this.rows` 只来自**当前** store）。
   */
  private liveTailHasContent(): boolean {
    // ⛔ 2026-10-17（用户亲报「占位→思考 streaming 高度闪烁：行突然消失，0.x 秒后才出现
    //   思考x字」）：让位判据原来只看 store 的在飞信号 —— 占位让位的**同一帧**，页面投递
    //   给 MessageRow 的 `@State liveBlocks` 可能还没到达（值传递晚一帧）⇒ 占位已删、思考块
    //   未渲染 = 空白一帧（高度塌了再涨）。加 **liveBlocks 已到达** 前置：占位与思考块
    //   同帧无缝交接，绝不出现间隙。
    return this.hasLiveRow && this.liveBlocks.length > 0 && rowHasInFlightSignal(this.liveRowRef);
  }

  /** 打字机可见正文（安全回退：定时器未跑 ⇒ 显示全文，绝不让内容不可见）。 */
/** 打字机可见正文（安全回退：定时器未跑 ⇒ 全文，绝不让内容不可见）。 */

/** 打字机可见思考（同上）。 */

  // ── P5 消息操作（长按菜单）─────────────────────────────────────────────────
  //
  // 对齐 Web（`MessageActions.tsx`）：复制粒度四档 reply/thinking/tools/raw；
  // 工具级复制输出/参数；链接走白名单（http/https/mailto），相对地址按服务端地址解析。

  private openCtx(kind: string, rowId: string, iter: number, tool: string): void {
    this.ctxKind = kind;
    this.ctxRowId = rowId;
    this.ctxIter = iter;
    this.ctxTool = tool;
    this.dismissKeyboard();
    this.anim(() => {
      this.ctxOpen = true;
    });
  }

  /**
   * 打开**工具组**菜单（`ctxKind === 'tools'`，对齐 web `MessageActions.tsx:302-312`）。
   * 在开菜单那一刻由 `ctxIteration()` 派生 `names/hasText/allHasText`（判据 =
   * `core/ctxmenu.toolsMenuItems`，组件内不另写过滤）。
   */
  private openToolsCtx(rowId: string, iter: number): void {
    this.ctxKind = 'tools';
    this.ctxRowId = rowId;
    this.ctxIter = iter;
    this.ctxTool = '';
    this.dismissKeyboard();
    const it: HistoryIteration | undefined = this.ctxIteration();
    const names: string[] = [];
    const hasText: boolean[] = [];
    const all: string[] = [];
    if (it !== undefined && it.tools !== undefined) {
      for (let i = 0; i < it.tools.length; i++) {
        const tw: ToolProgress | undefined = it.tools[i];
        if (tw === undefined) {
          continue;
        }
        names.push(tw.label !== undefined && tw.label.length > 0 ? tw.label : tw.name);
        const text: string = toolCopyText(tw.name, tw.args !== undefined ? tw.args : '',
          tw.detail !== undefined ? tw.detail : '');
        hasText.push(text.trim().length > 0);
        all.push(text);
      }
    }
    this.ctxToolNames = names;
    this.ctxToolHasText = hasText;
    this.ctxToolsAllHasText = all.join('\n\n').trim().length > 0;
    this.anim(() => {
      this.ctxOpen = true;
    });
  }

  private ctxRow(): ChatRow | undefined {    for (let i = 0; i < this.rows.length; i++) {
      if (this.rows[i].id === this.ctxRowId) {
        return this.rows[i];
      }
    }
    return undefined;
  }

  private ctxIteration(): HistoryIteration | undefined {
    const row: ChatRow | undefined = this.ctxRow();
    if (row === undefined) {
      return undefined;
    }
    for (let i = 0; i < row.iterations.length; i++) {
      if (row.iterations[i].iteration === this.ctxIter) {
        return row.iterations[i];
      }
    }
    return undefined;
  }

  private ctxToolObj(): ToolProgress | undefined {
    const it: HistoryIteration | undefined = this.ctxIteration();
    if (it === undefined || it.tools === undefined) {
      return undefined;
    }
    for (let i = 0; i < it.tools.length; i++) {
      if (it.tools[i].name === this.ctxTool) {
        return it.tools[i];
      }
    }
    return undefined;
  }

  /** 一个迭代的内容分段（正文/思考/工具/原文）。 */
  /**
   * 「迭代」长按菜单三项的**可用性**（判据与渲染同源 = `core/ctxmenu.iterMenuItems` 的空项过滤，
   * 对齐 web `MessageActions.tsx:298-301`）。三项皆空 ⇒ 菜单只剩「取消」。
   */
  private ctxIterCanReply(): boolean {
    const it: HistoryIteration | undefined = this.ctxIteration();
    return it !== undefined && displayContent(it).length > 0;
  }

  private ctxIterCanThinking(): boolean {
    const it: HistoryIteration | undefined = this.ctxIteration();
    return it !== undefined && displayReasoning(it).length > 0;
  }

  private ctxIterCanTools(): boolean {
    const it: HistoryIteration | undefined = this.ctxIteration();
    return it !== undefined && it.tools !== undefined && it.tools.length > 0;
  }

  /**
   * 「消息（行）」菜单各变体的**可复制文本**（判据与动作**同源**：动作也是
   * `composeCopy(this.partsForRow(row), this.variantOf(code))`，见 `runCtxAction`）。
   *
   * ⛔ **别按"单个字段非空"判** —— `COPY_THINKING` 的产物是**正文 + 思考**、
   *    `COPY_TOOLS` 是**正文 + 思考 + 工具**（`core/msgops.composeCopy`）：正文非空时产物即非空
   *    ⇒ 该项**应当**给出。按字段判会少给项（判据与动作脱节）。
   * 事故（2026-10-13 用户亲报「长按复制会提示没有可复制的内容」）：`ContextSheet` 的行分支
   *    此前**恒出 4 项** ⇒ 长按"最后无正文的助手消息"（工具收尾/空壳）点「复制回复」得空复制。
   */
  private ctxRowVariantText(variant: string): string {
    const row: ChatRow | undefined = this.ctxRow();
    return row === undefined ? '' : composeCopy(this.partsForRow(row), variant);
  }

  private partsForIteration(it: HistoryIteration): CopyParts {    const p: CopyParts = new CopyParts();
    p.reply = displayContent(it);
    p.thinking = displayReasoning(it);
    p.raw = it.content !== undefined ? it.content : '';
    const segs: string[] = [];
    if (it.tools !== undefined) {
      for (let i = 0; i < it.tools.length; i++) {
        const t: ToolProgress = it.tools[i];
        const args: string = t.args !== undefined ? t.args : '';
        const out: string = t.detail !== undefined ? t.detail : '';
        segs.push(toolCopyText(t.name, args, out));
      }
    }
    p.tools = segs.join('\n---\n');
    return p;
  }

  /**
   * 整条消息的分段 —— **逐字对齐 web `MessageActions.resolveCopyText` / `buildCopyVariant`**
   * （`web/src/components/agent/MessageActions.tsx:31-61`；⛔ 不是"只看最后一迭代"）：
   *   · `reply`    = 顶层 `content`，否则**从末迭代往前扫**（正文优先，再退一步推理）
   *                  —— 真源 = `core/streammerge.resolveRowReply`（可脱机单测）；
   *   · `thinking` = **跨全部迭代**的推理（web `its.filter(it=>it?.reasoning)`）；
   *   · `tools`    = **跨全部迭代**的工具（web `its.flatMap(it=>it.tools)`）。
   *
   * 事故（2026-10-13 用户亲报「长按复制会提示没有可复制的内容」）**取文侧根因**：
   *   旧实现 `reply` 只取**最后一个迭代**的 `displayContent` ⇒ 末迭代是「工具收尾 / 仅思考」
   *   时 `reply=''` ⇒ 即便该行**明明有正文**（在更早的迭代里），「复制回复」也产出空串
   *   （`ctxmenu.rowMenuItems` 的空项过滤只是把死项藏起来，取文侧不修用户**仍复制不到正文**）。
   */
  private partsForRow(row: ChatRow): CopyParts {
    const p: CopyParts = new CopyParts();
    p.reply = resolveRowReply(row.content, row.iterations);
    const thinks: string[] = [];
    const tools: string[] = [];
    const n: number = row.iterations.length;
    for (let i = 0; i < n; i++) {
      const ip: CopyParts = this.partsForIteration(row.iterations[i]);
      if (ip.thinking.length > 0) {
        thinks.push(ip.thinking);
      }
      if (ip.tools.length > 0) {
        tools.push(ip.tools);
      }
      if (i === n - 1) {
        p.raw = ip.raw;
      }
    }
    p.thinking = thinks.join('\n\n');
    p.tools = tools.join('\n---\n');
    if (n === 0) {
      p.raw = row.content;
    }
    return p;
  }

  /** 当前菜单目标的文本（用于抽链接与整体复制）。 */
  private ctxTargetText(): string {
    const row: ChatRow | undefined = this.ctxRow();
    if (row === undefined) {
      return '';
    }
    if (this.ctxKind === 'user') {
      return row.content;
    }
    if (this.ctxKind === 'iter') {
      const it: HistoryIteration | undefined = this.ctxIteration();
      return it !== undefined ? this.partsForIteration(it).reply : '';
    }
    if (this.ctxKind === 'tool') {
      const t: ToolProgress | undefined = this.ctxToolObj();
      return t !== undefined ? toolCopyText(t.name, t.args !== undefined ? t.args : '',
        t.detail !== undefined ? t.detail : '') : '';
    }
    return this.partsForRow(row).reply;
  }

  /** 当前菜单目标里的链接（最多 3 条，避免菜单过长）。 */
  private ctxLinks(): string[] {
    const all: string[] = linksIn(this.ctxTargetText());
    return all.length > 3 ? all.slice(0, 3) : all;
  }

  /** 复制到系统剪贴板（失败原样报错）。 */
  private async copyText(text: string, what: string): Promise<void> {
    if (text.trim().length === 0) {
      this.toast(i18nT('没有可复制的内容'));
      return;
    }
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      await pasteboard.getSystemPasteboard().setData(data);
      this.toast(`已复制${what}`);
    } catch (e) {
      this.toast(`复制失败: ${errText(e as Object)}`);
    }
  }

  /** 打开链接（协议白名单 + 相对地址按服务端地址解析）。 */
  private async openUrl(href: string): Promise<void> {
    const store: ChatStore | null = this.store;
    const base: string = store !== null ? store.http.baseUrl : normalizeServerUrl(this.serverUrl);
    const abs: string = resolveOpenable(href, base);
    if (abs.length === 0) {
      this.toast(i18nT('该链接不能打开（仅支持 http/https/mailto）'));
      return;
    }
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await ctx.startAbility({ action: 'ohos.want.action.viewData', uri: abs });
    } catch (e) {
      this.toast(`打开失败: ${errText(e as Object)}`);
    }
  }

  /**
   * 底部菜单项的**统一派发**（原 `@Builder CtxItem()` 内联的三分支，P2-2 抽出后**逐字留在页面**）：
   *   ① `cancel-hits` ⇒ 关搜索命中面板；
   *   ② `MOVE_*` / `rename` / `fork` / `delete` ⇒ 会话操作（`runSessAction`）；
   *   ③ 其余 ⇒ 长按菜单动作（`runCtxAction`）。
   * ⛔ 三个 sheet 组件只回调 `onItem(code)` —— 派发逻辑不在组件里（判据/派发不入组件）。
   */
  private onSheetItem(code: string): void {
    if (code === 'cancel-hits') {
      this.showSearchHits = false;
      return;
    }
    if (code === MOVE_TOP || code === MOVE_UP || code === MOVE_DOWN || code === 'rename'
      || code === 'fork' || code === 'delete' || code === 'star' || code === 'archive') {
      this.runSessAction(code);
      return;
    }
    this.runCtxAction(code);
  }

  private runCtxAction(code: string): void {
    const row: ChatRow | undefined = this.ctxRow();
    this.ctxOpen = false;
    if (code === 'cancel') {
      return;
    }
    if (code.indexOf('open-link:') === 0) {
      const idx: number = Number.parseInt(code.substring(10), 10);
      const ls: string[] = this.ctxLinks();
      if (idx >= 0 && idx < ls.length) {
        this.openUrl(ls[idx]);
      }
      return;
    }
    if (code.indexOf('copy-link:') === 0) {
      const idx: number = Number.parseInt(code.substring(10), 10);
      const ls: string[] = this.ctxLinks();
      if (idx >= 0 && idx < ls.length) {
        this.copyText(ls[idx], i18nT('链接地址'));
      }
      return;
    }
    if (code.indexOf('copy-tool:') === 0) {
      // 工具组菜单：复制**第 i 枚**工具的文本（逐枚项，web `MessageActions.tsx:304-306`）
      const it: HistoryIteration | undefined = this.ctxIteration();
      if (it === undefined || it.tools === undefined) {
        return;
      }
      const idx: number = Number.parseInt(code.substring(10), 10);
      if (idx >= 0 && idx < it.tools.length) {
        const tw: ToolProgress | undefined = it.tools[idx];
        if (tw === undefined) {
          return;
        }
        this.copyText(toolCopyText(tw.name, tw.args !== undefined ? tw.args : '',
          tw.detail !== undefined ? tw.detail : ''), '工具输出');
      }
      return;
    }
    if (code === 'copy-all-tools') {
      // 工具组菜单：复制**全部**工具输出（web `:308-312`）
      const it: HistoryIteration | undefined = this.ctxIteration();
      if (it === undefined || it.tools === undefined) {
        return;
      }
      const segs: string[] = [];
      for (let i = 0; i < it.tools.length; i++) {
        const tw: ToolProgress | undefined = it.tools[i];
        if (tw === undefined) {
          continue;
        }
        segs.push(toolCopyText(tw.name, tw.args !== undefined ? tw.args : '',
          tw.detail !== undefined ? tw.detail : ''));
      }
      this.copyText(segs.join('\n\n'), i18nT('全部工具输出'));
      return;
    }
    if (row === undefined) {
      return;
    }
    if (code === 'user-text') {
      this.copyText(row.content, i18nT('文本'));
      return;
    }
    if (code === 'user-rewind') {
      this.beginRewindEdit(row);
      return;
    }
    if (code.indexOf('row-') === 0) {
      this.copyText(composeCopy(this.partsForRow(row), this.variantOf(code)), i18nT('消息'));
      return;
    }
    if (code.indexOf('iter-') === 0) {
      const it: HistoryIteration | undefined = this.ctxIteration();
      if (it === undefined) {
        return;
      }
      this.copyText(composeCopy(this.partsForIteration(it), this.variantOf(code)), i18nT('该迭代'));
      return;
    }
    if (code.indexOf('tool-') === 0) {
      const t: ToolProgress | undefined = this.ctxToolObj();
      if (t === undefined) {
        return;
      }
      const args: string = t.args !== undefined ? t.args : '';
      const out: string = t.detail !== undefined ? t.detail : '';
      if (code === 'tool-out') {
        this.copyText(toolResultOnly(out), i18nT('工具输出'));
      } else if (code === 'tool-args') {
        this.copyText(toolArgsOnly(args), i18nT('工具参数'));
      } else {
        this.copyText(toolCopyText(t.name, args, out), i18nT('工具内容'));
      }
    }
  }

  // ── rewind（编辑并重发） ───────────────────────────────────────────────────
  //
  // 对齐 web：`UserMessage.tsx` 的内联编辑 + `AgentPanel.tsx:929 rewindTo`。
  // ⛔ 铁律顺序（rewind → reset 状态机 → reload → send）封装在 `store.rewindTo` 内，
  //    页面只负责"进入编辑态 / 提交"。

  /** 进入 rewind 编辑态：把该 user 行正文预填进输入框，标记编辑目标。 */
  private beginRewindEdit(row: ChatRow): void {
    if (row.role !== 'user') {
      return;
    }
    this.rewindEditRowId = row.id;
    this.draft = row.content;
    this.anim(() => {
      this.ctxOpen = false;
    });
    this.scheduleDraftSave(row.content);
    this.toast(i18nT('编辑后发送 = 回退此消息及其后的回复，并重发'));
  }

  /** 退出 rewind 编辑态（取消）。 */
  private cancelRewindEdit(): void {
    this.rewindEditRowId = '';
    this.draft = '';
  }

  /**
   * 提交 rewind —— 交给 `store.rewindToMessage`（内含"新鲜快照兜底解析 DB id" +
   * rewind → reset → reload → send 的铁律顺序）。
   */
  private async submitRewind(text: string): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    // 目标行**用时查得**（单一来源：只存行 id）。
    // ⛔ 查 **store 全量行**，不是页面窗口 `this.rows`（后者只含尾部 `rowLimit` 条）：
    //   被编辑的消息一旦滚出窗口就查不到 ⇒ 这里会**静默 `cancelRewindEdit()`** ⇒
    //   用户看到「点了发送没反应、也没退回该消息」（2026-10-22 亲报的回归）。
    //   web 同款：编辑态在完整 `agentChat.messages` 里按 id 查找（`AgentPanel.tsx:900+`）。
    let row: ChatRow | undefined = rowById(this.rows, this.rewindEditRowId);
    if (row === undefined) {
      row = rowById(store.rows, this.rewindEditRowId);
    }
    if (row === undefined) {
      this.cancelRewindEdit();
      return;
    }
    const target: RewindTarget = new RewindTarget(row.turnID, row.content);
    this.rewindEditRowId = '';
    this.draft = '';
    // ⛔ 2026-10-21（state-gate-12-7 P4）：失败回填必须带身份（同 sendDraft）——
    //   否则 A 的编辑稿会在切到 B 之后落进 B 的输入框。
    const rwGen: number = store.gen;
    const rwChat: string = store.currentChatId;
    try {
      const done: boolean = await store.rewindToMessage(target, text);
      if (!done) {
        this.toast(i18nT('暂时无法回退这条消息（尚未落库）'));
        return;
      }
      this.buzz(HAPTIC_EVENT_CONFIRM);
      // ⛔ web 同款（`AgentPanel.tsx:941` 注释：`sendMessage` 会 followResetToken ⇒ 视口回到底部）：
      //   rewind 删掉了这条消息之后的所有回复，若停在原滚动位置会**悬空/看不到新回复**
      //   ⇒ 必须立刻跟随到底（用户 2026-10-22：「发送后应该立刻退回到被编辑的会话」）。
      this.followBottom = true;
      this.listScroller.scrollEdge(Edge.Bottom);
      this.toast(i18nT('已回退并重发'));
    } catch (e) {
      if (this.store === store && store.gen === rwGen && store.currentChatId === rwChat) {
        this.draft = text;
      }
      this.toast(`回退失败: ${errText(e as Object)}`);
    }
  }

  private variantOf(code: string): string {
    if (code.endsWith('reply')) {
      return COPY_REPLY;
    }
    if (code.endsWith('thinking')) {
      return COPY_THINKING;
    }
    if (code.endsWith('tools')) {
      return COPY_TOOLS;
    }
    return COPY_RAW;
  }

  /**
   * 新建会话弹层（web `NewSessionDialog` 的等价物）—— 工作目录输入 + 最近目录候选。
   *
   * 无参 `@Builder`（读 `this` 状态）⇒ 满足"带参 @Builder 子树不随参数重建"纪律：
   * 候选/输入都是页面 `@State`，删一条立即反映（同 web `setRecentWorkDirs`）。
   * 样式与既有 sheet 同源（实底 overlay 面）；⛔ **不加**入场动效（见方法尾注释）；命中区全 ≥44 真实布局盒。
   */
  @Builder
  NewSessionSheet() {
    Column({ space: SPACE_SM }) {
      // 头部：标题 + 关闭（44 命中区）
      Row() {
        Text(i18nT('新建会话'))
          .fontSize(typeOf('type.headline').size)
          .fontWeight(typeOf('type.headline').weight)
          .fontColor(this.pal().textPrimary)
          .layoutWeight(1)
        Row() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(SHEET_ACTION_GLYPH)
            .fontColor([colorOf(this.pal(), 'iconMuted')])
        }
        .width(HIT_TARGET_MIN).height(HIT_TARGET_MIN)
        .justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText(i18nT('关闭'))
        .onClick(() => {
          this.closeNewSession();
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // ⚠️ 内容区必须可滚动 + 有最大高度：
      // 最近目录候选是**多条列表**；此前整张 sheet 无高度约束，条目一多就顶出屏幕
      // （头部/尾部按钮被裁、候选行画到面板外）。头尾固定，中间滚动。
      Scroll() {
        Column({ space: SPACE_SM }) {
      // 会话名称（web `NewSessionDialog.tsx:72-80`：Label「会话名称」+ Input，placeholder「留空则自动生成」）
      Text(i18nT('会话名称'))
        .fontSize(typeOf('type.micro').size)
        .fontColor(this.palOnce().textSecondary)
        .width('100%')
      TextInput({ placeholder: i18nT('留空则自动生成'), text: this.newSessionLabel })
        .onChange((v: string) => {
          this.newSessionLabel = v;
        })
        .placeholderColor(this.palOnce().textMuted)
        .backgroundColor(surfaceFillOf(this.palOnce(), 'surface.chip'))
        .fontColor(this.palOnce().textPrimary)
        .fontSize(typeOf('type.caption').size)
        .constraintSize({ minHeight: HIT_TARGET_MIN })
        .borderRadius(RADIUS_CARD)
        .padding({ left: SPACE_SM, right: SPACE_SM })

      // 工作目录（web `PathPicker`：输入面 + **自动补全下拉**，`PathPicker.tsx:135-192`）
      Text(i18nT('工作路径'))
        .fontSize(typeOf('type.micro').size)
        .fontColor(this.palOnce().textSecondary)
        .width('100%')
      TextInput({ placeholder: i18nT('输入绝对路径，例如 /root/Code/xbot'), text: this.newSessionPath })
        .onChange((v: string) => {
          this.newSessionPath = v;
          this.refreshPathDirs();
        })
        .onFocus(() => {
          this.refreshPathDirs();
        })
        .placeholderColor(this.palOnce().textMuted)
        .backgroundColor(surfaceFillOf(this.palOnce(), 'surface.chip'))
        .fontColor(this.palOnce().textPrimary)
        .fontSize(typeOf('type.caption').size)
        .constraintSize({ minHeight: HIT_TARGET_MIN })
        .borderRadius(RADIUS_CARD)
        .padding({ left: SPACE_SM, right: SPACE_SM })

      // 自动补全下拉（web `PathPicker.tsx:154-192`）：加载中 / 无结果 / 目录候选（点击下钻）。
      // ⛔ 行**纯文本**（不引 `sys.symbol.folder`：本 SDK 符号表无 `folder`，避免编译期资源缺失）。
      if (this.nsPathOpen) {
        Column({ space: SPACE_HAIR }) {
          if (this.nsPathLoading) {
            Row({ space: SPACE_XS }) {
              LoadingProgress().width(14).height(14).color(this.palOnce().accent)
              Text(i18nT('加载中…'))
                .fontSize(typeOf('type.micro').size).fontColor(this.palOnce().textMuted)
            }
            .width('100%').constraintSize({ minHeight: HIT_TARGET_MIN })
            .padding({ left: SPACE_SM, right: SPACE_SM })
            .alignItems(VerticalAlign.Center)
          } else if (this.nsPathDirs.length === 0) {
            Text(i18nT('无匹配结果'))
              .fontSize(typeOf('type.micro').size).fontColor(this.palOnce().textMuted)
              .width('100%').constraintSize({ minHeight: HIT_TARGET_MIN })
              .padding({ left: SPACE_SM, right: SPACE_SM })
          } else {
            ForEach(this.nsPathDirs, (e: FsEntry) => {
              Row() {
                Text(e.name)
                  .fontSize(typeOf('type.caption').size)
                  .fontColor(this.palOnce().textPrimary)
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
              }
              .width('100%').constraintSize({ minHeight: HIT_TARGET_MIN })
              .padding({ left: SPACE_SM, right: SPACE_SM })
              .alignItems(VerticalAlign.Center)
              .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
              .onClick(() => {
                this.pickPathDir(e.name);
              })
            }, (e: FsEntry) => `nsp-${e.name}`)
          }
        }
        .width('100%')
        .backgroundColor(surfaceFillOf(this.palOnce(), 'surface.chip'))
        .border({ width: STROKE_HAIRLINE, color: insetHairlineOf(this.palOnce()) })
        .borderRadius(RADIUS_CARD)
        .constraintSize({ maxHeight: 220 })
        .clip(true)
      }

      // 最近目录候选（web `NewSessionDialog.tsx:91-114`；空 ⇒ 整段不渲染，对齐 web 的 `: null`）
      // 2026-10-12（第四批排版）：原实现**每行各披一层 `surface.chip` 圆角底** ⇒ N 个药丸堆叠、
      // chrome 噪点大（web 侧本就是**纯列表**）。改 **iOS inset grouped**：一个圆角容器承载所有行、
      // 行间用**发丝线**分隔 —— 与本抽屉列表同一套结构语言（结构靠发丝，不靠卡片）。
      if (this.newSessionDirs.length > 0) {
        Text(i18nT('最近使用的工作路径'))
          .fontSize(typeOf('type.micro').size)
          .fontColor(this.pal().textSecondary)
          .width('100%')
        Column() {
          ForEach(this.newSessionDirs, (path: string, idx: number) => {
            if (idx > 0) {
              Divider()
                .strokeWidth(STROKE_HAIRLINE)
                .color(hairlineOf(this.palOnce()))
                .margin({ left: SPACE_SM, right: SPACE_SM })
            }
            Row({ space: SPACE_XS }) {
              // 点路径 = 填进输入框（web `:99 setWorkPath`）—— 自带 ≥44 布局盒
              Row() {
                Text(path)
                  .fontSize(typeOf('type.caption').size)
                  .fontColor(this.pal().textSecondary)
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
              }
              .layoutWeight(1)
              .constraintSize({ minHeight: HIT_TARGET_MIN })
              .alignItems(VerticalAlign.Center)
              .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
              .accessibilityText(`使用工作路径 ${path}`)
              .onClick(() => {
                this.newSessionPath = path;
              })
              // 删除这条（web `:103-110` 的 X）—— 44×44 真实布局盒
              Row() {
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(ICON_MD)
                  .fontColor([colorOf(this.palOnce(), 'iconMuted')])
              }
              .width(HIT_TARGET_MIN).height(HIT_TARGET_MIN)
              .justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
              .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
              .accessibilityText(i18nT('删除'))
              .onClick(() => {
                this.removeRecentDir(path);
              })
            }
            .width('100%')
            .padding({ left: SPACE_SM, right: SPACE_XXS })
            .alignItems(VerticalAlign.Center)
          }, (path: string) => `ns-${path}`)
        }
        .width('100%')
        .backgroundColor(surfaceFillOf(this.palOnce(), 'surface.chip'))
        .borderRadius(RADIUS_CARD)
        .clip(true)
      }

        }
        .width('100%')
      }
      .width('100%')
      .constraintSize({ maxHeight: '68%' })
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)

      // 取消 / 创建（自绘行按钮，各占一半、命中区 ≥44）
      Row({ space: SPACE_SM }) {
        Row() {
          Text(i18nT('取消'))
            .fontSize(typeOf('type.subhead').size)
            .fontColor(this.pal().textSecondary)
        }
        .layoutWeight(1)
        .constraintSize({ minHeight: HIT_TARGET_MIN })
        .justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => {
          this.closeNewSession();
        })
        Row() {
          Text(i18nT('创建'))
            .fontSize(typeOf('type.subhead').size)
            .fontColor(this.pal().onAccent)
        }
        .layoutWeight(1)
        .constraintSize({ minHeight: HIT_TARGET_MIN })
        .justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
        .backgroundColor(this.pal().accent)
        .borderRadius(RADIUS_PILL)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => {
          void this.confirmNewSession();
        })
      }
      .width('100%')
    }
    .width('100%').padding(SPACE_MD)
    .constraintSize({ maxHeight: '86%' })
    .clip(true)
    .backgroundColor(surfaceFillOf(this.pal(), 'surface.overlay'))
    .borderRadius({ topLeft: R_2XL, topRight: R_2XL })
    .border({ width: STROKE_HAIRLINE, color: hairlineOf(this.pal()) })
    .alignItems(HorizontalAlign.Start)
    // ⛔ 有意**不加** `.transition(sheetTransition())`：遵守「不新增未登记动效」——
    //    `pages/Index.ets` 的动效台账（`tools/tests/motion_budget.test.ts`）为 3，此处加第 4 处会
    //    破"只许缩短"。弹层**即刻出现**（无入场动效）；如要与兄弟 sheet 一致的滑入，请先登记台账。
  }

  /**
   * 面板空态：**居中**的一行（Apple 的空态是"有意留白"，⛔ 不是顶左的一小撮小字）。
   *
   * ⚠️ 参数是**字面量**、不随状态变 ⇒ 用页面自持的带参 `@Builder` 安全（不触发"带参 @Builder 的
   * 子树不随参数重建"那类失效 —— 那条只对"会变的内容"致命）。
   */
  /**
   * 面板表头**动作键**色（单一来源）：与抽屉「新建」（`DrawerSheet`）同口径 —— Apple 导航栏
   * 动作键 = **图标 + accentSoft 文字**（⛔ 不用实心色块抢占列表/页签层级）。
   *
   * 收成一个方法 = 性能预算 B 线（`pal() ∨ palOnce()` 读取总量，余量个位数）**净减**：
   * 「新建」原有 2 个读取点（`onAccent` + `accent`）+「刷新」1 个 ⇒ 收敛为这里的 1 个。
   * ⛔ 别为了"看着直白"再散回各动作键（会把 B 线顶穿）。
   */
  private panelActionTint(): string {
    return this.palOnce().accentSoft;
  }

  // ── 2026-10-13（对标 Apple）：空态从「顶部一行小字」升级为**大号弱化字形 + 说明**，
  //    并在内容区**真正居中**（真机取证：原实现贴在内容区**顶部**、下方留一大片空洞 ⇒
  //    观感「这个面板没做完」）。`layoutWeight(1)` 占满剩余空间才是"居中"的前提。
  //    ⚠️ 字形必须**已核对存在**（SDK `previewer/common/resources/entry/resources.txt` 资源表；
  //    本仓血债 =「猜字形」，见 AGENTS.md）：本面板用 `clock`/`hourglass`/`person_2`/`code` ——
  //    ⛔ **没有** `terminal` 字形（该表 9552 个字形里 0 命中）⇒ 终端改用 `code`。
  // ── 2026-10-13（S2，对标 Apple 空态**层级**）：Apple 的"什么都没有"从来不是**一句话**，
  //    而是 **字形 → 主行（说"没有什么"）→ 提示行（说"怎么才会有"）** 的三段层级：
  //      · 主行 `type.subhead` + `textSecondary`（读成"标题"）
  //      · 提示行 `type.caption` + `textMuted`（读成"补充"）
  //    ⇒ 由 1 行升为 2 行（`hint` 允许空串 ⇒ 自动退回单行形态）。
  @Builder
  PanelEmpty(icon: Resource, title: string, hint: string) {
    Column({ space: SPACE_XS }) {
      SymbolGlyph(icon)
        .fontSize(typeOf('type.display').size)
        .fontColor([colorOf(this.palOnce(), 'iconMuted')])
      Text(title)
        .fontSize(typeOf('type.subhead').size)
        .fontWeight(typeOf('type.subhead').weight)
        // ⚠️ 走 `palOnce()`（记忆化入口）：本页 `this.pal()` 调用点受性能预算 A 线（≤1250）约束，
        //    新增 UI 一律走 memo 入口（语义与 `pal()` 逐字节一致）。
        .fontColor(this.palOnce().textSecondary)
        .width('100%')
        .textAlign(TextAlign.Center)
        .padding({ top: SPACE_SM })
      if (hint.length > 0) {
        Text(hint)
          .fontSize(typeOf('type.caption').size)
          .fontColor(this.palOnce().textMuted)
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding({ bottom: SPACE_SM })
      }
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    // 与 tab 内容的 List 同一过渡（切 tab 时「空态 <-> 列表」也只淡入，不跳）
    .transition(fadeTransition())
  }

  /** 面板：四个标签各拉一个端点（定时任务 / 后台任务 / 子代理 / Runner）。 */
  @Builder
  PanelsSheet() {
    Column({ space: SPACE_SM }) {
      // V5 原生底部弹层拖拽条
      Row() {
        Row()
          .width(36).height(4)
          .borderRadius(RADIUS_FULL)
          .backgroundColor(this.barTint('rule'))
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ top: 2, bottom: 2 })

      Row({ space: SPACE_XS }) {
        Text(i18nT('运行面板')).fontSize(typeOf('type.headline').size).fontWeight(typeOf('type.headline').weight).fontColor(this.pal().textPrimary).layoutWeight(1)
        if (this.panelBusy) {
          LoadingProgress().width(16).height(16).color(this.pal().accent)
        }
        // ⚠️ 2026-10-12（目标③/④）：原「＋ 新建」是**内容区里一行右对齐的孤按钮**（真机取证：
        //    终端 tab 下它单独占一行、上下各留 ~150px 空隙、空态再沉到最底 ⇒ 看着"没做完"）。
        //    ⇒ 收进**表头**（与 刷新/✕ 同排，仅终端 tab 出现）：动作归动作、内容归内容，
        //    与 `SettingsPanel` / `PluginsSheet` 的表头动作惯例一致。
        if (this.panelTab === 'term') {
          // ── 2026-10-13（S2，对标 Apple）：由**实心 accent 胶囊**改 **Apple 导航栏动作键形态**
          //    = **图标 + accentSoft 文字**（与抽屉「新建」`DrawerSheet` 逐字同款）。原实心块与
          //    页签/标题抢层级（用户口径「实心色块 = 按钮墙」）。
          //    ⛔ 弃用全角「＋」——其字面宽度/基线与其他字形不同，真机观感是"＋ 新建"被拉开成两块。
          //    `.id('xbot-panel-new')` = 面板动作键的**稳定判据锚**（`sheet_chrome` ⑥ /
          //    `panel_terminal_wiring` ① 钉它，取代易随文案漂移的字面量）。
          Row({ space: SPACE_XS }) {
            SymbolGlyph($r('sys.symbol.plus'))
              .fontSize(ICON_SM)
              .fontColor([this.panelActionTint()])
            Text(i18nT('新建'))
              .fontSize(typeOf('type.subhead').size)
              .fontColor(this.panelActionTint())
          }
          // ⚠️ 用 `SPACE_XS`（⛔ **不是** `SPACE_HAIR`）：`status_sheet_drawer` 判据以
          //    「`SPACE_HAIR` 且后接块开头」那一行为**首个**锚去切"抽屉分段控件轨道"——本处若同用
          //    该间距常量会成为更早的首匹配 ⇒ 切片起点前移到本行、把 8916 的折叠动作卷进轨道
          //    ⇒ 那条"控制类型不混用"断言**假红**（本轮实测踩过；⛔ 注释里也不得复写该锚串）。
          // 真机实测 `responseRegion` 负偏移外扩**不生效**（AGENTS.md GOTCHA）⇒ 用真实 44 布局盒
          .id('xbot-panel-new')
          .height(HIT_TARGET_MIN)
          .padding({ left: SPACE_XS, right: SPACE_XS })
          .alignItems(VerticalAlign.Center)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .accessibilityText(i18nT('新建终端'))
          .onClick(() => {
            this.newTerminal();
          })
        }
        // ── 2026-10-14（要求③-2「所有面板」）：由**文字「刷新」**改 **Apple 导航栏图标键**，
        //    与 `SessionStatsSheet`（统计）/ `WebSurface`（Web 面板）的刷新**逐字段同款**
        //    （字形 `arrow_clockwise` · `ICON_MD` · 色 `textSecondary` · 44 布局盒 · a11y '刷新'）。
        //    理由：**同一个动作在三个面板必须是同一控件类型** —— 此前"统计=图标键 / 运行面板=文字键"
        //    并存 ⇒ 与用户口径「控件类型不自洽」同类（同 ③-1 抽屉两修的判据）。且本行原为
        //    「文字键 + 图标 ✕」混排，图标键后整排动作键形态收敛为字形。
        //    ⛔ 热区仍是**真实 ≥44 布局盒**（`responseRegion` 负偏移在本机/SDK21 实测无效，见 AGENTS.md）。
        //    ⛔ 本行**不得**改成 `SPACE_HAIR`：`status_sheet_drawer` 判据以「`SPACE_HAIR` 且后接块开头」
        //    那行为首个锚切"抽屉分段控件轨道"，此处更早匹配会把 8916 的折叠动作卷进轨道 ⇒ 假红。
        Row() {
          SymbolGlyph($r('sys.symbol.arrow_clockwise'))
            .fontSize(ICON_MD)
            .fontColor([this.pal().textSecondary])
        }
        .width(HIT_TARGET_MIN).height(HIT_TARGET_MIN)
        .justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText(i18nT('刷新'))
        .onClick(() => {
          this.refreshPanel();
        })
        Row() {
          SymbolGlyph($r('sys.symbol.xmark')).fontSize(SHEET_ACTION_GLYPH).fontColor([colorOf(this.pal(), 'iconMuted')])
        }
        .width(HIT_TARGET_MIN).height(HIT_TARGET_MIN)
        .justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText(i18nT('关闭运行面板'))
        .onClick(() => {
          this.showPanels = false;
        })
      }.width('100%').alignItems(VerticalAlign.Center)

      // ⚠️ 2026-10-12（目标③ 排版）：原 `Row({space:6})` 不换行 ⇒ 5 个 tab 右缘被裁（真机 dump：
      //    `终端 0` 落在 [1120,2536][1302,2623] 贴 sheet 右缘、像"坏了"）⇒ 先改 `Flex(wrap)`
      //    （不裁了，但**每片宽度随标签参差** 222/222/182/194/141px ⇒ 看着"没排过"）。
      //    本轮改 **`Row` + 每片 `layoutWeight(1)` 等分**：⛔ 不可能被裁（每片恰得 1/n 宽）、
      //    **也不可能参差**（无魔数、任何屏宽都齐平）—— 这就是 iOS `UISegmentedControl` 的形态。
      //    ⚠️ 前提 = 标签 ≤ 2 个汉字（含计数）：「2 字 + 空格 + 2 位数」= 3.8 个全角字 ≤ 每片预算
      //    3.9（见 `panelTabLabel` 头注）；判据 ③b 钉住这条不变式（标签槽位 + 等分形态）。
      //    ⚠️ 2026-10-13（目标③ 15z12）：由**实心 accent 芯片**改 **下划线式页签** —— 与
      //    `SettingsPanel.TabBar`（早一轮同项改造）**同一视觉语言**：选中 = 文字加重 + 一条 accent
      //    指示线，不是填充块。用户亲报「实心芯片」：5 枚同形实心块读起来是"按钮墙"，且实心色块
      //    的视觉重量（5 × 色块）会压过面板标题本身的层级。
      //    等分形态**保持不变**（每片 `layoutWeight(1)` ⇒ 任何屏宽都齐平、不可能被裁/参差）。
      // V5 现代圆角胶囊分段轨道（保留 panelIndicatorColor 契约 + 抬升选中胶囊）
      Row({ space: 2 }) {
        ForEach(this.panelTabs(), (tab: string) => {
          Column({ space: 3 }) {
            Text(this.panelTabLabel(tab))
              .fontSize(typeOf('type.caption').size)
              .fontWeight(this.panelTab === tab ? FontWeight.Medium : FontWeight.Normal)
              .animation(animBase())
              .fontColor(this.panelTab === tab ? this.pal().accentSoft : this.barTint('secondary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .textAlign(TextAlign.Center)
            Row()
              .width(16)
              .height(STROKE_RAIL)
              .borderRadius(RADIUS_FULL)
              .backgroundColor(this.panelIndicatorColor(tab))
              .animation(animBase())
          }
          .layoutWeight(1)
          .constraintSize({ minHeight: HIT_TARGET_MIN })
          .padding({ top: 6, bottom: 5 })
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .backgroundColor(this.panelTab === tab ? this.barTint('card') : Color.Transparent)
          .borderRadius(10)
          .animation(animBase())
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .onClick(() => {
            this.switchPanelTab(tab);
          })
        }, (tab: string) => `ptab-${tab}`)
      }
      .width('100%')
      .padding(3)
      .backgroundColor(this.barTint('surfaceAlt'))
      .borderRadius(RADIUS_CARD)
      .border({ width: STROKE_HAIRLINE, color: this.barTint('rule') })

      // ⛔ **不再有独立的「○ 加载中… / 断线」行**（2026-10-26 用户：每次刷新高度都跳一下）：
      //   这一行是条件渲染 ⇒ 出现/消失会把下方整片列表上下推 ~50vp。
      //   真实需求（"刷没刷新、断没断"）已有两处覆盖：
      //     · 表头标题旁本来就有 `panelBusy` 的转圈（`LoadingProgress(16)`，不改变布局）；
      //     · 断线由主界面弱网行 + `connState` 横幅负责（面板内再写一遍是重复信息）。
      //   ⇒ 面板内**不占布局**地表达状态：宁可少一行，也不要"内容随刷新上下跳"。

      if (this.panelTab === 'cron') {
        if (this.cronTasks.length === 0) {
          this.PanelEmpty($r('sys.symbol.clock'), '暂无定时任务', '定时任务到点会自动执行本会话')
        } else {
          List({ space: 6 }) {
            ForEach(this.cronTasks, (job: CronJob, i: number) => {
              ListItem() {
                PanelRowCard({
                  theme: this.themeName,
                  // 常驻 ⏰ 前导字形（web `TasksPanel.tsx:115` AlarmClock 同源；见 `LEAD_CRON` 注释）。
                  lead: LEAD_CRON,
                  primary: cronPrimary(job),
                  secondary: cronSubText(job),
                  tone: TONE_MUTED,
                  trailing: ROW_TRAIL_DELETE,
                  onTap: () => {
                    this.openCronDetail(job);
                  },
                  onTrailing: () => {
                    this.removeCron(job.id !== undefined ? job.id : '');
                  },
                })
              }
            }, (job: CronJob, i: number) => `cron-${job.id}#${i}`)
          }.layoutWeight(1).width('100%')
          // 切 tab = 分支移除 + 插入 => 用**出现过渡**（`fadeTransition`）。静息态恒为可见值
          // （⛔ 绝不写 `opacity(x?1:0)` + animateTo 那种「可读性是动画的函数」的形态，见门禁⑨）。
          .transition(fadeTransition())
        }
      } else if (this.panelTab === 'tasks') {
        // 快赢 3（2026-10-17）：过滤开关行——**tasks 分支公共头部**（空态/过滤空态/列表态
        // 恒在场；装机实证初版只放列表分支 ⇒ 过滤空态文案让用户「关闭开关」却无处可关）。
        // ⛔ 文本与开关之间用 `Blank()` 撑开（不用 `layoutWeight(1)`：①b 断言的 tabRow 窗口
        //    钉「layoutWeight(1) 恰 2 处」，本行落在窗口内会假红）。B 线预算：Text 不取色（继承）。
        if (this.bgTasks.length > 0) {
          Row({ space: SPACE_XS }) {
            Text(i18nT('只看运行中'))
              .fontSize(typeOf('type.caption').size)
            Blank()
            Toggle({ type: ToggleType.Switch, isOn: this.panelBgOnlyRunning })
              .onChange((on: boolean) => {
                this.panelBgOnlyRunning = on;
              })
          }
          .width('100%').padding({ left: SPACE_SM, right: SPACE_SM, top: 2, bottom: 2 })
        }
        if (this.bgTasks.length === 0) {
          this.PanelEmpty($r('sys.symbol.hourglass'), '暂无后台任务', '后台命令在服务端持续运行，不受会话切换影响')
        } else if (this.bgTasksVisible().length === 0) {
          // 快赢 3：过滤后空（全量非空）——明说「是过滤的结果」，⛔ 不误导成「暂无任务」。
          this.PanelEmpty($r('sys.symbol.hourglass'), '无运行中的后台任务',
            `共 ${this.bgTasks.length} 条历史，关闭「只看运行中」即可查看`)
        } else {
          List({ space: 6 }) {
            // ⛔ **运行中置顶**（判据 `core/panels.ets:sortBgTasksActiveFirst`）：真机实测 354 条
            //    任务一屏平铺、正在跑的那条混在中段 ⇒ 用户"看不到任务"。排序 + 前导状态字形
            //    （`bgTaskLeadCode`）让"哪条在跑 / 哪条失败"一眼可扫。
            ForEach(this.bgTasksVisible(), (t: BgTask, i: number) => {
              ListItem() {
                PanelRowCard({
                  theme: this.themeName,
                  lead: bgTaskLeadCode(t),
                  primary: bgTaskPrimary(t),
                  secondary: bgTaskSubText(t, this.nowMs()),
                  tone: bgTaskTone(t),
                  // 尾部动作按**状态**分流（判据 `bgTaskRunning` = 与状态文案/前导字形同一真源）：
                  //   运行中 ⇒ **行内终止**（web `TasksPanel.tsx:246-255` 只在 running 时给 `Square` 按钮）；
                  //   完成/失败 ⇒ chevron（进详情看输出 —— 原生比 web 多的一层，不因此丢掉）。
                  // ⛔ 行键含 `t.status`（见下方 ForEach key）⇒ 状态翻转时该行**重建**，
                  //    尾部动作随之切换（否则 `@Prop trailing` 不更新 = 完成的任务还挂着"终止"）。
                  trailing: bgTaskRunning(t) ? ROW_TRAIL_STOP : ROW_TRAIL_CHEVRON,
                  onTap: () => {
                    this.openTaskDetail(t);
                  },
                  onTrailing: () => {
                    this.killBgTaskRow(t);
                  },
                })
              }
            }, (t: BgTask, i: number) => `bg-${t.id}#${t.status}#${i}`)
          }.layoutWeight(1).width('100%')
          // 切 tab = 分支移除 + 插入 => 用**出现过渡**（`fadeTransition`）。静息态恒为可见值
          // （⛔ 绝不写 `opacity(x?1:0)` + animateTo 那种「可读性是动画的函数」的形态，见门禁⑨）。
          .transition(fadeTransition())
        }
      } else if (this.panelTab === 'subs') {
        // ── 子代理树（2026-10-26 用户：回滚结构化视图；要层级、"看得出谁的上级"、别抖别丑）──
        //   · 数据 = `subagentsAll`（全量：running/waiting/interrupted/idle/历史），
        //     `core/panels.allSubAgentRows` = **纯 DFS 前序**（父子相邻）+ `depth/last/rails/parentLabel`；
        //   · 视觉 = 真树线（祖先竖线 + ├─/└─）+ 状态点 + 「上级 · xxx」副行 + 右侧状态；
        //   · 行高固定（`SUB_TREE_ROW_H`）、行间 hairline（`List.divider`）⇒ 刷新不改变布局；
        //   · ⛔ key 只用 `chat_id`（不含 status/depth —— 否则状态一变就整行重建 ⇒ 闪 + 高度跳）。
        if (this.subagentsAll.length === 0) {
          this.PanelEmpty($r('sys.symbol.person_2'), '暂无子代理', '派发子代理后会出现在这里（含已空闲的）')
        } else {
          List() {
            ForEach(this.subagentsAll, (a: SubAgentRow, i: number) => {
              ListItem() {
                this.SubAgentTreeRow(a)
              }
            // ⛔ key 兜底：后端可能给没有 `chat_id` 的空壳节点 ⇒ 不能用空串当 key（会互相顶掉）
            }, (a: SubAgentRow, i: number) => a.chat_id.length > 0 ? `sub-${a.chat_id}` : `sub-idx-${i}`)
          }
          .layoutWeight(1).width('100%')
          // ⛔ 关掉滚动条（真机截图里那条贯穿整列的竖线就是它，视觉上像"画歪的树线"）
          .scrollBar(BarState.Off)
          .transition(fadeTransition())
        }
      } else if (this.panelTab === 'term') {
        // ⚠️ 取色一律走 `palOnce()`（记忆化入口，语义与 `pal()` 逐字节一致）：`this.pal()` 是
        //    **未 memo 的真分配**，性能预算 A 线（≤1250）只许减 ⇒ 新增 UI 按本页既定约定走本入口。
        // ⛔ 内容区**不再放计数**：面板 tab 标签本身已带计数（`panelTabLabel('term')` = `终端${n>0? ' '+n:''}`，
        //    `panelCount('term')` = `terminals.length`）⇒「共 N 个终端」与 tab「终端 N」**永远重复**
        //    （真机取证：tab 显示「终端 2」+ 内容区「共 2 个终端」）。留 tab 的计数即可（其空态自动隐后缀）。
        // ⛔ 内容区**无动作**：唯一的「＋ 新建」已上移到表头（见上）——此处只留列表 / 空态。
        if (this.terminals.length === 0) {
          this.PanelEmpty($r('sys.symbol.code'), '暂无终端', '新建终端即可在此设备上运行 shell')
        } else {
          List({ space: 6 }) {
            ForEach(this.terminals, (t: TerminalInfo, i: number) => {
              ListItem() {
                PanelRowCard({
                  theme: this.themeName,
                  primary: terminalPrimary(t, i),
                  secondary: terminalSubText(t, this.nowMs()),
                  // ⛔ 终端**列表**无连接状态数据（状态只在 `TerminalSheet` 的本地 @State）⇒ 恒 muted
                  tone: this.termLiveTone(t.tid),
                  trailing: ROW_TRAIL_CLOSE,
                  onTap: () => {
                    this.openTerminal(t);
                  },
                  onTrailing: () => {
                    this.closeTerminal(t.tid);
                  },
                })
              }
            }, (t: TerminalInfo, i: number) => `term-${t.tid}#${this.termLiveKey(t.tid)}#${i}`)
          }.layoutWeight(1).width('100%')
          // 切 tab = 分支移除 + 插入 => 用**出现过渡**（`fadeTransition`）。静息态恒为可见值
          // （⛔ 绝不写 `opacity(x?1:0)` + animateTo 那种「可读性是动画的函数」的形态，见门禁⑨）。
          .transition(fadeTransition())
        }
      } else {
        if (this.runners.length === 0) {
          this.PanelEmpty($r('sys.symbol.computer'), '暂无受管机器', '在服务端注册 Runner 后可在此查看')
        } else {
          List({ space: 6 }) {
            ForEach(this.runners, (r: RunnerRow, i: number) => {
              ListItem() {
                PanelRowCard({
                  theme: this.themeName,
                  primary: runnerPrimary(r),
                  secondary: runnerSubText(r),
                  tone: runnerTone(r),
                  trailing: ROW_TRAIL_NONE,
                  tappable: false,
                })
              }
            }, (r: RunnerRow, i: number) => `run-${r.name}#${r.online}#${i}`)
          }.layoutWeight(1).width('100%')
          // 切 tab = 分支移除 + 插入 => 用**出现过渡**（`fadeTransition`）。静息态恒为可见值
          // （⛔ 绝不写 `opacity(x?1:0)` + animateTo 那种「可读性是动画的函数」的形态，见门禁⑨）。
          .transition(fadeTransition())
        }
      }
    }
    .width('100%')
    // ⚠️ 2026-10-12（目标③/④，用户点名「**任务管理做的很差**」）：原先是**按内容撑高**的底部
    //    sheet（真机量测只有 640px = 189vp），列表又被 `maxHeight: 420` 卡住 ⇒ 一屏看不下 3 行。
    //    改**固定 60%**（iOS 中档 detent 量级）：高度稳定、列表 `layoutWeight(1)` 吃满剩余
    //    ⇒ 一屏能看 ~6 行；空态仍在顶部（内容少时 sheet 不塌、也不留突兀空白）。
    .height('60%')
    .padding(SPACE_MD)
    .backgroundColor(surfaceFillOf(this.pal(), 'surface.overlay'))
    .borderRadius({ topLeft: R_2XL, topRight: R_2XL })
    .border({ width: STROKE_HAIRLINE, color: hairlineOf(this.pal()) })
    .alignItems(HorizontalAlign.Start)
    .transition(sheetTransition())
  }

  /** 一行的主体（用户气泡 / 助手块）——由 `LazyForEach` 的 `ListItem` 调用。 */
  @Builder
  ChatRowBody(row: ChatRow) {
    if (row.role === 'user') {
      if (row.notification !== null || row.isNotification === true) {
        SystemEventCard({
          envelope: row.notification,
          fallbackContent: row.content,
          inline: false,
          theme: this.themeName,
          mdTheme: this.mdThemeId(),
          fontScaleV: this.fontScale(),
          wrapCodeV: this.wrapCode(),
          onImage: (src: string) => {
            this.openImage(src);
          },
          loadImage: (src: string) => {
            return this.loadImageBytes(src);
          },
          onToast: (msg: string) => {
            this.toast(msg);
          },
          onCopy: (text: string, what: string) => {
            this.copyText(text, what);
          },
        })
      } else {
        UserBubbleView({
          text: row.content,
          isNotification: false,
          sending: row.sending === true,
          queued: row.queued === true,
          mdTheme: this.mdThemeId(),
          onImage: (src: string) => {
            this.openImage(src);
          },
          loadImage: (src: string) => {
            return this.loadImageBytes(src);
          },
          onLongPress: () => {
            this.openCtx('user', row.id, 0, '');
          },
        })
      }
    } else if (!rowIsEmpty(row)) {
      // 空气泡守卫：无正文/思考/工具的行（含等待首帧的 live 行）不渲染卡片；
      // 等待态由列表尾部的「思考中…」占位承担（与 web 的 ShimmerThinking 同语义）
      MessageRowView({
        row: row,
        mdTheme: this.mdThemeId(),
        fontScaleV: this.fontScale(),
        wrapCodeV: this.wrapCode(),
        orb: this.orbOn(),
        // ⚡ 历史已提交行没有在飞光球/打字机（`paused` 仅被 `LiveIterationBlock` 消费，见 MessageRow.ets:571）。
        //   传常量 `true` 避免开关侧边栏/弹层、滚动起停、触摸抬起时触发整屏历史行全量重绘！
        paused: true,
        onImage: (src: string) => {
          this.openImage(src);
        },
        loadImage: (src: string) => {
          return this.loadImageBytes(src);
        },
        onLoadMoreRegions: () => {
          return this.loadMoreRegions(row);
        },
        onOpenCtx: (iter: number, name: string) => {
          this.openCtx(name.length > 0 ? 'tool' : 'iter', row.id, iter, name);
        },
        onOpenToolsCtx: (iter: number) => {
          this.openToolsCtx(row.id, iter);
        },
        onToggleTool: (iter: number, name: string, toolIter?: number) => {
          this.toggleToolByKey(row, iter, name, toolIter);
        },
        // 折叠面板（`+N`）：每枚工具**只取数**、不改展开态（见 `ensureToolDetails` 的注释）
        onEnsureToolDetail: (iter: number, name: string, toolIter?: number) => {
          void this.ensureToolDetails(row, iter, name, toolIter);
        },
        // 浮层里批量取数要 await（子组件靠它自增代数刷新自己）
        onEnsureToolDetailAsync: (iter: number, name: string, toolIter?: number): Promise<void> => {
          return this.ensureToolDetails(row, iter, name, toolIter);
        },
        onRowLongPress: () => {
          this.openCtx('row', row.id, 0, '');
        },
        onCopy: (text: string, what: string) => {
          this.copyText(text, what);
        },
        onOpenFile: (path: string) => {
          this.openFileInViewer(path);
        },
        onOpenArtifact: (artifactId: string) => {
          this.openArtifactReader(artifactId);
        },
        // B6：代码块「复制」反馈落点 = **品牌 toast**（`TOAST_KIND_COPY` ⇒ 文案「已复制」、时长 1200ms，
        // 与消息级复制**同一落点**/同一句）。⛔ 组件内不再用系统 `promptAction.showToast`。
        onToast: (msg: string) => {
          this.toast(msg, TOAST_KIND_COPY);
        },
        subAgentOpenable: true,
        cwd: this.store !== null ? this.store.cwd : '',
        onOpenReview: (summary: TurnDiffSummary, focusPath: string) => {
          this.buzz(HAPTIC_EVENT_SELECT);
          this.reviewTurnLabel = this.promptTextForTurn(row.turnID);
          this.reviewTurnID = row.turnID;
          this.reviewFiles = summary.files;
          this.reviewTotalAdded = summary.totalAdded;
          this.reviewTotalRemoved = summary.totalRemoved;
          this.reviewFocusPath = focusPath;
          animateTo(animPhysicsSpring(0), () => {
            this.showReview = true;
          });
        },
        onRateFeedback: (target: number) => {
          this.buzz(HAPTIC_EVENT_TOGGLE);
          if (this.store !== null) {
            void this.store.submitFeedback(row, target, this.promptTextForTurn(row.turnID));
          }
        },
        onOpenSubAgent: (sessionKey: string) => {
          this.openSubAgentSession(sessionKey);
        },
        // 转后台：进行中的 shell 工具浮层里出现「转后台」条（RPC `promote_shell` + toast）。
        onPromoteShell: (callId: string) => {
          return this.promoteShellAction(callId);
        },
        // GenUI（`display_html`）面板：工具卡片 → 建分享 + 落 `WebSurface` URL（层内不留 IO）。
        onOpenGenui: (code: string, title: string) => {
          this.openGenuiPanel(code, title);
        },
        // 分享 chip（web ShareablePanel 对等物）：页面建分享链 + 回 URL（复制由卡片 pasteboard 落地）。
        onShareGenui: (code: string, title: string): Promise<string> => {
          return this.shareGenuiLink(code, title);
        },
      })
    }
  }



  /**
   * live turn 的整条 assistant 消息体（同气泡：已完成迭代 ⊕ 末尾在飞块）。
   *
   * ⛔ **无参** @Builder，内部全部读页面 `@State`（`liveRowRef` / `liveText` /
   *   `liveReasoning` / `liveTools`）—— 这是本回归的根治点：
   *   · live 行**不能**带参调用（`this.ChatRowBody(this.liveRowRef)`）：@Builder 按值
   *     传参是"调用那一刻的快照"，`ChatRow` 又是就地更新的（引用恒定）⇒ 组件永不重建
   *     ⇒ 流式期间渲染输入冻结（真机「第一条 SSE 到达就消失、中间全空」）。见
   *     docs/ARKTS-GOTCHAS.md §4 与 `liveText` 的注释。
   *   · 三项 `live*` 由 `syncLiveTail()` 从**同一个** live 行的末尾在飞块派生
   *     （与 `rowIsEmpty` 判据同源）⇒ 投递给渲染的内容与判据不可能分叉。
   */
  @Builder
  LiveRowBody() {
    if (!rowIsEmpty(this.liveRowRef)) {
      MessageRowView({
        row: this.liveRowRef,
        liveActive: this.liveActive,
        liveText: this.liveText,
        liveReasoning: this.liveReasoning,
        liveTools: this.liveTools,
        liveSubAgents: this.liveSubAgents,
        // ⛔ 已提交块**值投递**（用户 2026-11-18 P0：「迭代完成就消失，idle 后才出现」——
        //   live 行由页面直驱、row 引用恒定，`@ObjectLink` 驱动不了 IterBlocksView.build()）。
        liveBlocks: this.liveBlocks,
        mdTheme: this.mdThemeId(),
        fontScaleV: this.fontScale(),
        wrapCodeV: this.wrapCode(),
        orb: this.orbOn(),
        // §21.122bx：仅 live 行持有 30fps 光球与打字机，浮层遮挡/滚动时停表。
        paused: this.anyModalOpen() || this.userScrolling || (this.userTouchActive && this.busy),
        onImage: (src: string) => {
          this.openImage(src);
        },
        loadImage: (src: string) => {
          return this.loadImageBytes(src);
        },
        onLoadMoreRegions: () => {
          return this.loadMoreRegions(this.liveRowRef);
        },
        onOpenCtx: (iter: number, name: string) => {
          this.openCtx(name.length > 0 ? 'tool' : 'iter', this.liveRowRef.id, iter, name);
        },
        onOpenToolsCtx: (iter: number) => {
          this.openToolsCtx(this.liveRowRef.id, iter);
        },
        onToggleTool: (iter: number, name: string, toolIter?: number) => {
          // ⛔ 2026-10-21：live 路径此前**漏传第三个参数**（只剩 committed 路径带 `toolIter`）
          //   ⇒ 在飞块的详情按"块 head 号"取 ⇒ 被吸收的工具点开看不到自己的详情。
          //   与 committed 路径逐字对齐（同一出口 `toggleToolByKey` 同一签名）。
          this.toggleToolByKey(this.liveRowRef, iter, name, toolIter);
        },
        onEnsureToolDetail: (iter: number, name: string, toolIter?: number) => {
          void this.ensureToolDetails(this.liveRowRef, iter, name, toolIter);
        },
        // 浮层里批量取数要 await（子组件靠它自增代数刷新自己）
        onEnsureToolDetailAsync: (iter: number, name: string, toolIter?: number): Promise<void> => {
          return this.ensureToolDetails(this.liveRowRef, iter, name, toolIter);
        },
        onRowLongPress: () => {
          this.openCtx('row', this.liveRowRef.id, 0, '');
        },
        onCopy: (text: string, what: string) => {
          this.copyText(text, what);
        },
        onOpenFile: (path: string) => {
          this.openFileInViewer(path);
        },
        onOpenArtifact: (artifactId: string) => {
          this.openArtifactReader(artifactId);
        },
        // B6：live 在飞正文里的代码块「复制」—— 落点 = 品牌 toast（同 committed 侧）。
        onToast: (msg: string) => {
          this.toast(msg, TOAST_KIND_COPY);
        },
        // 转后台：live 侧 shell 工具浮层里的「转后台」条（RPC `promote_shell` + toast）。
        onPromoteShell: (callId: string) => {
          return this.promoteShellAction(callId);
        },
        // GenUI（`display_html`）面板：工具卡片 → 建分享 + 落 `WebSurface` URL（层内不留 IO）。
        onOpenGenui: (code: string, title: string) => {
          this.openGenuiPanel(code, title);
        },
        // 分享 chip（web ShareablePanel 对等物）：页面建分享链 + 回 URL（复制由卡片 pasteboard 落地）。
        onShareGenui: (code: string, title: string): Promise<string> => {
          return this.shareGenuiLink(code, title);
        },
      })
    }
  }

  /** 一个迭代 = 思考(T) / 正文(O) / 工具(C)。 */



  /** live 行的行 id（长按菜单用）。 */
  private liveRowIdOf(): string {
    return this.hasLiveRow ? this.liveRowRef.id : '';
  }




  /**
   * **一段可长按复制的完整取证文本** = 渲染规模 + 各页实测几何。
   *
   * 为什么合成一段：取证的最低摩擦路径不是截图，而是「长按 → 复制 → 粘贴到对话里」
   * —— 截图受限于截图工具/传输，纯文本不会丢信息、也不用修代理。
   */
  private auditText(): string {
    const geo: string = this.geoText.length > 0
      ? this.geoText
      : '几何未采集：请点上面的「采集各页版面几何」按钮';
    return `===== xbot-harmony 自检取证（长按可复制）=====\n`
      + `[渲染规模]\n${this.sessionStats()}\n\n[各页几何 x/y/w/h]\n${geo}`;
  }

  /**
   * 当前会话的**渲染规模统计**（设备侧实测）。
   *
   * 与 tools/tests/live_dump.test.ts（服务端侧测量）互为印证：一张自检页截图即可带回
   * "这台手机上到底要渲染多少块"——用于确认"卡到没法用"是否已由迭代上限解决。
   */
  private sessionStats(): string {
    const rows: ChatRow[] = this.rows;
    let iterTotal: number = 0;
    let maxIter: number = 0;
    let regionRows: number = 0;
    let regionTotal: number = 0;
    for (let i = 0; i < rows.length; i++) {
      const r: ChatRow = rows[i];
      const n: number = r.iterations.length;
      iterTotal += n;
      if (n > maxIter) {
        maxIter = n;
      }
      if (r.regionsBefore > 0) {
        regionRows++;
        regionTotal += r.regionsBefore;
      }
    }
    // 迭代**全量渲染**（对齐 web：无「点击展开全部」）⇒ 渲染块数 = 迭代总数
    return `rows=${rows.length}\n迭代总数=${iterTotal}（全量渲染）\n单行最多迭代=${maxIter}\n`
      + `带更早区域的行=${regionRows}（共 ${regionTotal} 个区域可上滑加载）\n`
      + `会话=${this.currentChat}\nbusy=${this.busy}\n`
      + mdCacheText() + '\n' + streamStatsText();
  }

  /**
   * 加载该 turn 更早的展示区域（服务端折叠视图按需取回）。
   *
   * 返回是否成功 —— 行组件据此显示 idle / error（**失败不自动重试**，与 web
   * `useRegionWindow` 一致：避免弱网下的自动请求循环）。
   */
  private async loadMoreRegions(row: ChatRow): Promise<boolean> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return false;
    }
    try {
      await store.loadEarlierRegions(row);
      return true;
    } catch (e) {
      this.toast(`加载更早区域失败: ${errText(e as Object)}`);
      return false;
    }
  }


  /**
   * 工具状态颜色 —— web 的「色彩只表达状态」法则：
   * 运行/生成中保留注意力色（琥珀会被误读为警告，改用强调色）；完成/排队中性；失败红。
   */

  /** 工具状态角标（web 五态：generating 带字数、running 带时长、error 带 exit）。 */

  /** pill 显示名（名字 + 状态角标）。 */

  // ── 弹层：会话抽屉 ────────────────────────────────────────────────────────

  /**
   * 渠道筛选**下拉内容**（web `ChannelPicker.tsx:120-142` 的 `PopoverContent` 等价物）。
   *
   * ⛔ 纯客户端派生（`availableChannels`），只作用于列表视图；**不动** `channelForChat`
   *    （真机事故：否则点开非 web 会话报 `session not found`）。
   * ⛔ 无参 `@Builder`（读 `this`，非带参 ⇒ 不触 `ARKTS-GOTCHAS` 的"带参 @Builder 快照"坑）。
   *    浮层内容会随 `activeChannel` 变（accent 跟随当前值），开合即重建，故不缓存快照。
   */
  @Builder
  ChannelPickerMenu() {
    Column() {
      // 「全部」（web `data-channel="__all__"`）：当前值走 accent 强调
      // （对齐 web `!current ? 'font-medium text-accent'`）—— 判据同源（`activeChannel`）。
      Text(activeChannelLabel(''))
        .width('100%')
        .constraintSize({ minHeight: HIT_TARGET_MIN })
        .fontSize(typeOf('type.subhead').size)
        // ⚡ 2026-10-20 丝滑动画：选中态文字颜色缓动
        .animation(animBase())
        .fontColor(this.activeChannel.length === 0 ? this.pal().accentText : this.pal().textSecondary)
        .padding({ left: SPACE_SM, right: SPACE_SM, top: SPACE_XS, bottom: SPACE_XS })
        .borderRadius(RADIUS_CHIP)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => {
          this.activeChannel = '';
          // 切换成功后落盘（对齐 web localStorage；失败不影响本次过滤）
          this.config.saveActiveChannel('').catch(() => {
          });
        })
      ForEach(availableChannels(this.sessions), (ch: string) => {
        Text(activeChannelLabel(ch))
          .width('100%')
          .constraintSize({ minHeight: HIT_TARGET_MIN })
          .fontSize(typeOf('type.subhead').size)
          // ⚡ 2026-10-20 丝滑动画：选中态文字颜色缓动
          .animation(animBase())
          .fontColor(this.activeChannel === ch ? this.pal().accentText : this.pal().textSecondary)
          .padding({ left: SPACE_SM, right: SPACE_SM, top: SPACE_XS, bottom: SPACE_XS })
          .borderRadius(RADIUS_CHIP)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .onClick(() => {
            this.activeChannel = ch;
            // 切换成功后落盘（对齐 web localStorage；失败不影响本次过滤）
            this.config.saveActiveChannel(ch).catch(() => {
            });
          })
      }, (ch: string) => `chmenu-${ch}`)
    }
    .padding(SPACE_HAIR)
    // 菜单宽度**显式给**：行内的 `width('100%')` 若没有父宽度约束，会被 ArkUI 按浮层**最大宽**
    // 解析 ⇒ popup 被撑到 ~375vp（真机实测），菜单项左右各留一大片空白。给死宽度后行面 = 菜单宽
    // （点按热区随之满行）。
    .width(200)
  }

  /**
   * 侧边栏「视图与筛选」菜单（1:1 对齐 Web `SessionViewBar.tsx:SessionFilterMenu`）：
   *   1. 分组视图（时间流 / 按项目 / 按状态）+ 全部折叠/展开
   *   2. 归档视图切换（已归档 N / 返回活跃）
   *   3. 按项目目录筛选（来自 `/api/sessions/list` 的 `projects` 列表）
   *   4. 批量归档 30 天前闲置会话
   *   5. 快捷入口（任务面板 / 插件管理）
   */
  @Builder
  CollapseMenu() {
    Column({ space: 2 }) {
      // ① 分组视图（紧凑三段切换：时间 / 项目 / 状态 — 收进菜单，释放侧栏顶部空间）
      Row({ space: SPACE_HAIR }) {
        ForEach(SESSION_CATEGORIES, (c: string) => {
          Row() {
            Text(sessionCategoryLabel(c))
              .fontSize(typeOf('type.caption').size)
              .fontWeight(c === this.sessionCategory() ? FontWeight.Medium : FontWeight.Regular)
              .fontColor(c === this.sessionCategory() ? this.barTint('primary') : this.barTint('text'))
              .maxLines(1)
          }
          .layoutWeight(1)
          .height(30)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .backgroundColor(c === this.sessionCategory() ? this.barTint('pillSelected') : Color.Transparent)
          .borderRadius(RADIUS_CHIP)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .onClick(() => {
            this.setSessionCategory(c);
          })
        }, (c: string) => `mcat-${c}`)
      }
      .width('100%')
      .padding(2)
      .backgroundColor(this.barTint('chip'))
      .borderRadius(RADIUS_PILL)
      .margin({ bottom: SPACE_XXS })

      // ② 全部折叠 / 全部展开
      if (this.collapseAllPlanNow().visible) {
        Row({ space: SPACE_XS }) {
          SymbolGlyph($r('sys.symbol.list_bullet'))
            .fontSize(ICON_SM).fontColor([this.barTint('muted')])
          Text(this.collapseAllPlanNow().allCollapsed ? i18nT('全部展开') : i18nT('全部折叠'))
            .fontSize(typeOf('type.subhead').size)
            .fontColor(this.barTint('primary'))
            .layoutWeight(1)
        }
        .width('100%')
        .constraintSize({ minHeight: HIT_TARGET_MIN })
        .padding({ left: SPACE_SM, right: SPACE_SM })
        .alignItems(VerticalAlign.Center)
        .borderRadius(RADIUS_CHIP)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => {
          this.applyCollapseAll();
        })
      }

      // ③ 归档视图切换
      Row({ space: SPACE_XS }) {
        SymbolGlyph($r('sys.symbol.archivebox'))
          .fontSize(ICON_SM)
          .fontColor([this.sessionsArchivedFilter === 'only' ? this.barTint('accentText') : this.barTint('muted')])
        Text(this.sessionsArchivedFilter === 'only' ? i18nT('返回活跃会话') : i18nT('已归档会话'))
          .fontSize(typeOf('type.subhead').size)
          .fontColor(this.sessionsArchivedFilter === 'only' ? this.barTint('accentText') : this.barTint('primary'))
          .layoutWeight(1)
        if (this.sessionsArchivedCount > 0) {
          Text(`${this.sessionsArchivedCount}`)
            .fontSize(typeOf('type.caption').size)
            .fontColor(this.barTint('textMuted'))
        }
      }
      .width('100%')
      .constraintSize({ minHeight: HIT_TARGET_MIN })
      .padding({ left: SPACE_SM, right: SPACE_SM })
      .alignItems(VerticalAlign.Center)
      .borderRadius(RADIUS_CHIP)
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      .onClick(() => {
        const st: ChatStore | null = this.store;
        if (st !== null) {
          void st.setSessionsArchivedFilter(this.sessionsArchivedFilter === 'only' ? 'exclude' : 'only');
        }
      })

      // ④ 按项目目录筛选（Web SessionFilterMenu 同源 `projects`）
      if (this.sessionsProjects.length > 0) {
        Divider().strokeWidth(STROKE_HAIRLINE).color(this.barTint('rule')).margin({ top: SPACE_HAIR, bottom: SPACE_HAIR })
        Text(i18nT('按项目筛选'))
          .fontSize(typeOf('type.micro').size)
          .fontColor(this.barTint('textMuted'))
          .width('100%')
          .padding({ left: SPACE_SM, right: SPACE_SM, top: 2, bottom: 2 })
        Row({ space: SPACE_XS }) {
          SymbolGlyph($r('sys.symbol.folder'))
            .fontSize(ICON_SM)
            .fontColor([this.sessionsWorkDirFilter.length === 0 ? this.barTint('accentText') : this.barTint('muted')])
          Text(i18nT('全部项目'))
            .fontSize(typeOf('type.caption').size)
            .fontColor(this.sessionsWorkDirFilter.length === 0 ? this.barTint('accentText') : this.barTint('primary'))
            .layoutWeight(1)
          if (this.sessionsWorkDirFilter.length === 0) {
            SymbolGlyph($r('sys.symbol.checkmark'))
              .fontSize(ICON_SM).fontColor([this.barTint('accentText')])
          }
        }
        .width('100%')
        .constraintSize({ minHeight: 36 })
        .padding({ left: SPACE_SM, right: SPACE_SM })
        .alignItems(VerticalAlign.Center)
        .borderRadius(RADIUS_CHIP)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => {
          const st: ChatStore | null = this.store;
          if (st !== null) {
            void st.setSessionsWorkDirFilter('');
          }
        })
        ForEach(this.sessionsProjects.slice(0, 8), (proj: SessionProjectStat) => {
          Row({ space: SPACE_XS }) {
            SymbolGlyph($r('sys.symbol.folder'))
              .fontSize(ICON_SM)
              .fontColor([this.sessionsWorkDirFilter === proj.work_dir ? this.barTint('accentText') : this.barTint('muted')])
            Text(basename(proj.work_dir))
              .fontSize(typeOf('type.caption').size)
              .fontColor(this.sessionsWorkDirFilter === proj.work_dir ? this.barTint('accentText') : this.barTint('primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text(`${proj.count}`)
              .fontSize(typeOf('type.micro').size)
              .fontColor(this.barTint('textMuted'))
            if (this.sessionsWorkDirFilter === proj.work_dir) {
              SymbolGlyph($r('sys.symbol.checkmark'))
                .fontSize(ICON_SM).fontColor([this.barTint('accentText')])
            }
          }
          .width('100%')
          .constraintSize({ minHeight: 36 })
          .padding({ left: SPACE_SM, right: SPACE_SM })
          .alignItems(VerticalAlign.Center)
          .borderRadius(RADIUS_CHIP)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .onClick(() => {
            const st: ChatStore | null = this.store;
            if (st !== null) {
              void st.setSessionsWorkDirFilter(this.sessionsWorkDirFilter === proj.work_dir ? '' : proj.work_dir);
            }
          })
        }, (proj: SessionProjectStat) => `proj-${proj.work_dir}#${proj.count}`)
      }

      // ⑤ 批量归档 + 原生快捷面板
      Divider().strokeWidth(STROKE_HAIRLINE).color(this.barTint('rule')).margin({ top: SPACE_HAIR, bottom: SPACE_HAIR })
      Row({ space: SPACE_XS }) {
        SymbolGlyph($r('sys.symbol.clock'))
          .fontSize(ICON_SM).fontColor([this.barTint('muted')])
        Text(i18nT('归档 30 天前闲置'))
          .fontSize(typeOf('type.caption').size)
          .fontColor(this.barTint('text'))
          .layoutWeight(1)
      }
      .width('100%')
      .constraintSize({ minHeight: 38 })
      .padding({ left: SPACE_SM, right: SPACE_SM })
      .alignItems(VerticalAlign.Center)
      .borderRadius(RADIUS_CHIP)
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      .onClick(() => {
        const st: ChatStore | null = this.store;
        if (st !== null) {
          st.batchArchiveIdleSessions(30).then((n: number) => {
            this.toast(n > 0 ? `已归档 ${n} 个闲置会话` : i18nT('没有超过 30 天未活跃的会话'));
          }).catch((e: Object) => {
            this.toast(`归档失败: ${errText(e)}`);
          });
        }
      })
      Divider().strokeWidth(STROKE_HAIRLINE).color(this.barTint('rule')).margin({ top: SPACE_HAIR, bottom: SPACE_HAIR })
      Row({ space: SPACE_XS }) {
        Text(i18nT('任务面板'))
          .fontSize(typeOf('type.caption').size)
          .fontColor(this.barTint('primary'))
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .height(36)
          .borderRadius(RADIUS_CHIP)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .onClick(() => {
            this.openSurface(SURF_TASKS);
          })
        Column().width(STROKE_HAIRLINE).height(16).backgroundColor(this.barTint('rule'))
        Text(i18nT('插件管理'))
          .fontSize(typeOf('type.caption').size)
          .fontColor(this.barTint('primary'))
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .height(36)
          .borderRadius(RADIUS_CHIP)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .onClick(() => {
            this.openPlugins();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .padding(SPACE_XS)
    .width(232)
  }

  private sessDotRole(s: SessionItem): string {
    return sessionStatusRole(s.status, s.running === true);
  }

  @Builder
  DrawerGroupHeader(g: DrawerGroup, gIdx: number) {
    Row({ space: SPACE_XXS }) {
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(10)
        .fontColor([this.barTint('muted')])
        .rotate({ angle: this.isGroupCollapsed(this.sessionCategory(), g.key) ? 0 : 90 })
        .animation(animFast())
        .margin({ right: 2 })
      if (g.key === 'live') {
        Row()
          .width(6).height(6).borderRadius(3)
          .backgroundColor(this.barTint('success'))
          .margin({ right: 2 })
      }
      Text(g.title)
        .fontSize(typeOf('type.caption').size)
        .fontWeight(typeOf('type.subhead').weight)
        .fontColor(g.key === 'live' ? this.barTint('primary') : this.barTint('textMuted'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      Text(`${g.items.length}`)
        .fontSize(typeOf('type.micro').size)
        .fontColor(this.barTint('textMuted'))
    }
    .width('100%')
    .constraintSize({ minHeight: 34 })
    .padding({ left: SPACE_XS, right: SPACE_XS, top: gIdx > 0 ? SPACE_SM : 2, bottom: 4 })
    .alignItems(VerticalAlign.Center)
    .backgroundColor(surfaceFillOf(this.palOnce(), 'surface.overlay'))
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
    .onClick(() => {
      this.toggleGroup(this.sessionCategory(), g.key);
    })
  }

  @Builder
  DrawerSheet() {
    Column() {
      // ── 极简单行顶栏（1:1 对齐 Web V5 Editorial `SessionSidebar.tsx`）──────────
      // 左：xbot 品牌 + 幽灵渠道筛选下拉（全部/Web/CLI/飞书）；
      // 右：搜索开关 + 视图与筛选菜单（含项目/归档/分组/折叠）+ 新建 + 关闭。
      Row({ space: SPACE_HAIR }) {
        // 品牌标志 + 渠道幽灵下拉（合并于左侧，腾出全部纵向高度给会话流）
        Row({ space: SPACE_XS }) {
          Row() {
            Text('X')
              .fontSize(typeOf('type.caption').size)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.barTint('onAccent'))
          }
          .width(24).height(24)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .backgroundColor(this.barTint('accent'))
          .borderRadius(RADIUS_CHIP)
          Text('xbot')
            .fontSize(typeOf('type.headline').size)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.barTint('primary'))
        }
        .alignItems(VerticalAlign.Center)

        // 渠道幽灵触发器（Web `ChannelPicker.tsx` 同款：无底色、无描边）
        Row({ space: 2 }) {
          Text(activeChannelLabel(this.activeChannel))
            .fontSize(typeOf('type.caption').size)
            .fontWeight(this.activeChannel.length > 0 ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(this.activeChannel.length > 0 ? this.barTint('accentText') : this.barTint('textMuted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          SymbolGlyph($r('sys.symbol.chevron_down'))
            .fontSize(10)
            .fontColor([this.activeChannel.length > 0 ? this.barTint('accentText') : this.barTint('muted')])
        }
        .height(HIT_TARGET_MIN)
        .padding({ left: SPACE_XS, right: SPACE_XS })
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .backgroundColor(Color.Transparent)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .bindMenu(this.ChannelPickerMenu, {
          placement: Placement.BottomLeft,
          enableArrow: false,
        })

        Blank().layoutWeight(1)

        // 搜索展开/收起开关
        Row() {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(ICON_LG)
            .fontColor([this.drawerSearchOpen || this.sessQuery.length > 0
              ? this.barTint('accent') : this.barTint('muted')])
        }
        .width(38).height(HIT_TARGET_MIN)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText(i18nT('筛选会话…'))
        .onClick(() => {
          this.anim(() => {
            this.drawerSearchOpen = !this.drawerSearchOpen;
            if (!this.drawerSearchOpen && this.sessQuery.length > 0) {
              this.sessQuery = '';
              this.sessSearchHits = [];
              this.sessSearchLoading = false;
            }
          });
        })

        // 视图与筛选菜单（对齐 Web `SessionFilterMenu`：分组/折叠/归档/项目筛选/批量归档；激活时显示角标点）
        Stack({ alignContent: Alignment.TopEnd }) {
          Row() {
            SymbolGlyph($r('sys.symbol.ellipsis_circle'))
              .fontSize(ICON_LG)
              .fontColor([this.hasActiveDrawerFilter() ? this.barTint('accent') : this.barTint('muted')])
          }
          .width(38).height(HIT_TARGET_MIN)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          if (this.hasActiveDrawerFilter()) {
            Row()
              .width(6).height(6).borderRadius(3)
              .backgroundColor(this.barTint('accent'))
              .margin({ top: 10, right: 6 })
          }
        }
        .width(38).height(HIT_TARGET_MIN)
        .accessibilityText(i18nT('筛选与视图选项'))
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .bindMenu(this.CollapseMenu, { placement: Placement.BottomRight, enableArrow: false })

        // 新建会话紧凑胶囊
        Row({ space: 3 }) {
          SymbolGlyph($r('sys.symbol.plus'))
            .fontSize(13)
            .fontColor([this.barTint('accentText')])
          Text(i18nT('新建'))
            .fontSize(typeOf('type.caption').size)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.barTint('accentText'))
        }
        .height(30)
        .padding({ left: SPACE_XS + 2, right: SPACE_XS + 4 })
        .backgroundColor(this.barTint('accentDeep'))
        .borderRadius(RADIUS_PILL)
        .alignItems(VerticalAlign.Center)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => {
          this.openNewSession();
        })

        // 关闭抽屉
        Row() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(SHEET_ACTION_GLYPH)
            .fontColor([this.barTint('muted')])
        }
        .width(38).height(HIT_TARGET_MIN)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText(i18nT('关闭'))
        .onClick(() => {
          this.closeDrawer();
          this.renamingId = '';
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ bottom: SPACE_XXS })

      // ── 激活态筛选胶囊条（Web `SessionViewBar.tsx`：无筛选时 0px 零占位！）────────
      if (this.hasActiveDrawerFilter()) {
        Row({ space: SPACE_XS }) {
          if (this.sessionsArchivedFilter === 'only') {
            Row({ space: 4 }) {
              SymbolGlyph($r('sys.symbol.archivebox'))
                .fontSize(11).fontColor([this.barTint('accentText')])
              Text(i18nT('已归档'))
                .fontSize(typeOf('type.micro').size)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.barTint('accentText'))
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize(10).fontColor([this.barTint('accentText')])
            }
            .height(26)
            .padding({ left: SPACE_XS, right: SPACE_XS })
            .backgroundColor(this.barTint('accentDeep'))
            .borderRadius(RADIUS_PILL)
            .alignItems(VerticalAlign.Center)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .accessibilityText(i18nT('退出归档视图'))
            .onClick(() => {
              const st: ChatStore | null = this.store;
              if (st !== null) {
                void st.setSessionsArchivedFilter('exclude');
              }
            })
          }
          if (this.sessionsWorkDirFilter.length > 0) {
            Row({ space: 4 }) {
              SymbolGlyph($r('sys.symbol.folder'))
                .fontSize(11).fontColor([this.barTint('primary')])
              Text(basename(this.sessionsWorkDirFilter))
                .fontSize(typeOf('type.micro').size)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.barTint('primary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: 150 })
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize(10).fontColor([this.barTint('muted')])
            }
            .height(26)
            .padding({ left: SPACE_XS, right: SPACE_XS })
            .backgroundColor(this.barTint('chip'))
            .borderRadius(RADIUS_PILL)
            .alignItems(VerticalAlign.Center)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .accessibilityText(i18nT('清除项目筛选'))
            .onClick(() => {
              const st: ChatStore | null = this.store;
              if (st !== null) {
                void st.setSessionsWorkDirFilter('');
              }
            })
          }
          Blank().layoutWeight(1)
        }
        .width('100%')
        .padding({ top: 2, bottom: SPACE_XS })
        .alignItems(VerticalAlign.Center)
      }

      // ── 可收起搜索框（本地即时筛选 + 服务端跨会话全历史搜索 + 搜本会话）──────────
      if (this.drawerSearchOpen || this.sessQuery.length > 0) {
        Row({ space: SPACE_XS }) {
          Row() {
            Row({ space: SPACE_XS }) {
              SymbolGlyph($r('sys.symbol.magnifyingglass'))
                .fontSize(ICON_MD).fontColor([this.barTint('muted')])
                .margin({ left: SPACE_SM })
              TextInput({ placeholder: i18nT('搜索会话或历史…'), text: this.sessQuery })
                .onChange((v: string) => {
                  this.sessQuery = v;
                  this.scheduleCrossSessionSearch(v);
                })
                .onEditChange((isEditing: boolean) => {
                  this.searchFocused = isEditing;
                })
                .layoutWeight(1)
                .backgroundColor(Color.Transparent)
                .fontColor(this.barTint('primary'))
                .fontSize(typeOf('type.subhead').size)
                .padding({ left: 0, right: 0 })
              if (this.sessQuery.length > 0) {
                Row() {
                  SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
                    .fontSize(ICON_MD).fontColor([this.barTint('muted')])
                }
                .width(HIT_TARGET_MIN).height(HIT_TARGET_MIN)
                .justifyContent(FlexAlign.Center)
                .alignItems(VerticalAlign.Center)
                .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                .accessibilityText(i18nT('清空筛选'))
                .onClick(() => {
                  this.sessQuery = '';
                  this.sessSearchHits = [];
                  this.sessSearchLoading = false;
                })
              }
            }
            .width('100%')
            .height(SEG_TRACK_H)
            .backgroundColor(this.barTint('overlayRow'))
            .animation(animBase())
            .border({ width: STROKE_HAIRLINE, color: this.searchFocused ? this.barTint('accent') : insetHairlineOf(this.palOnce()) })
            .borderRadius(RADIUS_CARD)
            .alignItems(VerticalAlign.Center)
          }
          .layoutWeight(1)
          .constraintSize({ minHeight: HIT_TARGET_MIN })
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)

          Row() {
            Row({ space: SPACE_XXS }) {
              if (this.searchBusy) {
                LoadingProgress().width(SPACE_MD).height(SPACE_MD).color(this.barTint('accent'))
              } else {
                SymbolGlyph($r('sys.symbol.text_and_magnifyingglass'))
                  .fontSize(ICON_SM)
                  .fontColor([this.sessQuery.trim().length > 0 ? this.barTint('accentSoft') : this.barTint('muted')])
                Text(i18nT('搜本会话'))
                  .fontSize(typeOf('type.caption').size)
                  .fontColor(this.sessQuery.trim().length > 0 ? this.barTint('accentSoft') : this.barTint('text'))
              }
            }
            .height(SEG_TRACK_H)
            .padding({ left: SPACE_XXS, right: SPACE_XXS })
            .justifyContent(FlexAlign.Center)
            .alignItems(VerticalAlign.Center)
            .backgroundColor(Color.Transparent)
          }
          .height(HIT_TARGET_MIN)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .accessibilityText(i18nT('在当前会话的消息中搜索（服务端）'))
          .onClick(() => {
            if (!this.searchBusy) {
              this.runSearch();
            }
          })
        }
        .width('100%')
        .padding({ bottom: SPACE_XS })
      }

      Divider()
        .strokeWidth(STROKE_HAIRLINE)
        .color(this.barTint('rule'))
        .margin({ bottom: SPACE_XXS })

      // ── 会话流列表 / 空态（V5 Quiet Editorial Chrono-Stream）───────────────────
      if (this.drawerEmpty() !== DRAWER_EMPTY_NONE) {
        Column({ space: SPACE_SM }) {
          SymbolGlyph($r('sys.symbol.square_grid_2x2'))
            .fontSize(typeOf('type.display').size)
            .fontColor([this.barTint('muted')])
          Text(drawerEmptyHint(this.drawerEmpty()))
            .fontSize(typeOf('type.subhead').size)
            .fontColor(this.barTint('primary'))
            .wordBreak(WordBreak.BREAK_ALL)
          if (this.drawerEmpty() === DRAWER_EMPTY_NO_SESSIONS) {
            Text(i18nT('新建一个会话，开始对话'))
              .fontSize(typeOf('type.caption').size)
              .fontColor(this.barTint('text'))
              .textAlign(TextAlign.Center)
            Row() {
              Text(i18nT('＋ 新建会话'))
                .fontSize(typeOf('type.subhead').size)
                .fontColor(this.barTint('onAccent'))
            }
            .constraintSize({ minHeight: HIT_TARGET_MIN })
            .padding({ left: SPACE_MD, right: SPACE_MD })
            .justifyContent(FlexAlign.Center)
            .alignItems(VerticalAlign.Center)
            .backgroundColor(this.barTint('accent'))
            .borderRadius(RADIUS_PILL)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .onClick(() => {
              this.openNewSession();
            })
          } else {
            Row() {
              Text(i18nT('清除筛选'))
                .fontSize(typeOf('type.subhead').size)
                .fontColor(this.barTint('accentText'))
            }
            .constraintSize({ minHeight: HIT_TARGET_MIN })
            .padding({ left: SPACE_MD, right: SPACE_MD })
            .justifyContent(FlexAlign.Center)
            .alignItems(VerticalAlign.Center)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .onClick(() => {
              this.clearSessFilters();
            })
          }
        }
        .width('100%').layoutWeight(1)
        .padding({ left: SPACE_MD, right: SPACE_MD })
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else {
        List() {
          ForEach(this.drawerGroups(), (g: DrawerGroup, gIdx: number) => {
            ListItemGroup({ header: this.DrawerGroupHeader(g, gIdx) }) {
              if (g.tip.length > 0) {
                ListItem() {
                  Text(g.tip)
                    .fontSize(typeOf('type.micro').size).fontColor(this.barTint('textMuted'))
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%').padding({ left: SPACE_MD, bottom: SPACE_HAIR })
                }
              }
              if (!this.isGroupCollapsed(this.sessionCategory(), g.key)) {
                LazyForEach(g.ds, (row: DrawerRow) => {
                  ListItem() {
                    if (row.kind === 'pinned-toggle') {
                      Row({ space: SPACE_XXS }) {
                        Text(row.pinnedExpanded
                          ? i18nT('收起置顶 ▴')
                          : `展开其余 ${row.hiddenCount} 条置顶 ▾`)
                          .fontSize(typeOf('type.caption').size)
                          .fontColor(this.barTint('textMuted'))
                      }
                      .width('100%')
                      .height(34)
                      .padding({ left: SPACE_MD, right: SPACE_SM })
                      .alignItems(VerticalAlign.Center)
                      .borderRadius(RADIUS_PILL)
                      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                      .onClick(() => {
                        this.pinnedExpanded = !this.pinnedExpanded;
                      })
                    } else if (row.session !== null) {
                      Column() {
                        if (this.renamingId === row.session.chat_id) {
                          Row({ space: SPACE_XS }) {
                            TextInput({ text: this.renameText })
                              .onChange((v: string) => {
                                this.renameText = v;
                              })
                              .layoutWeight(1).constraintSize({ minHeight: 36 })
                              .backgroundColor(this.barTint('overlayRow'))
                              .fontColor(this.barTint('primary'))
                              .fontSize(typeOf('type.subhead').size)
                              .borderRadius(RADIUS_PILL)
                            Text(i18nT('保存'))
                              .fontSize(typeOf('type.caption').size)
                              .fontWeight(FontWeight.Medium)
                              .fontColor(this.barTint('accentText'))
                              .padding(SPACE_XS)
                              .onClick(() => {
                                const store: ChatStore | null = this.store;
                                const s: SessionItem | null = row.session;
                                if (store !== null && s !== null && s.chat_id !== undefined) {
                                  void store.renameSession(s.chat_id, this.renameText, s.channel);
                                }
                                this.renamingId = '';
                              })
                            Text(i18nT('取消'))
                              .fontSize(typeOf('type.caption').size)
                              .fontColor(this.barTint('text'))
                              .padding(SPACE_XS)
                              .onClick(() => {
                                this.renamingId = '';
                              })
                          }
                          .width('100%')
                          .padding({ left: SPACE_XS, right: SPACE_XS, top: 4, bottom: 4 })
                        } else {
                          // ── V5 Quiet Editorial 会话行（1:1 对齐 Web `SessionItem.tsx`）──
                          // · 选中态 = 柔和低饱和色块 `overlayRowHover` + Medium 字重（无边框/无阴影/无重竖条）；
                          // · 静息态无状态点（dotless），仅 running（转圈）/ waiting_input（琥珀点）/ error（红点）显式呈现；
                          // · 子代理 / Fork 子会话带 `╰` 弯折连线与阶梯缩进；
                          // · 标星金星在「置顶」分组内隐藏（避免满屏黄星噪音）；
                          // · 单行高密度：`[连线/状态] 标题 [#turn] [★] [紧凑时间] [⋯]`。
                          Row({ space: SPACE_XXS + 2 }) {
                            // 子代理 / Fork 缩进 + 弯折连线 `╰`
                            if (row.depth > 0) {
                              Row() {
                                Row()
                                  .width(9)
                                  .height(14)
                                  .border({
                                    width: { left: 1, bottom: 1 },
                                    color: this.barTint('rule'),
                                    radius: { bottomLeft: 5 },
                                  })
                                  .margin({ bottom: 6 })
                              }
                              .padding({ left: (row.depth - 1) * 14 + 4 })
                              .alignItems(VerticalAlign.Center)
                              if (row.isSubAgent) {
                                SymbolGlyph($r('sys.symbol.person_2'))
                                  .fontSize(12)
                                  .fontColor([this.barTint('muted')])
                              } else if (row.isForkChild) {
                                SymbolGlyph($r('sys.symbol.split'))
                                  .fontSize(12)
                                  .fontColor([this.barTint('muted')])
                              }
                            }

                            // 仅活跃/需关注会话渲染状态槽（静息行无点，标题左对齐最清爽）
                            if (this.sessDotRole(row.session) === 'statusRunning') {
                              LoadingProgress()
                                .width(13).height(13)
                                .color(this.barTint('running'))
                            } else if (this.sessDotRole(row.session) === 'statusWaiting') {
                              Row()
                                .width(7).height(7).borderRadius(3.5)
                                .backgroundColor(this.barTint('statusWaiting'))
                            } else if (this.sessDotRole(row.session) === 'statusError') {
                              Row()
                                .width(7).height(7).borderRadius(3.5)
                                .backgroundColor(this.barTint('statusError'))
                            }

                            // 标题（单行，吃满剩余空间）
                            Text(this.drawerRowLabel(row))
                              .fontSize(row.depth > 0 ? typeOf('type.caption').size : typeOf('type.subhead').size)
                              .fontWeight(this.isCurrentSession(row.session.chat_id) ? FontWeight.Medium : FontWeight.Regular)
                              .fontColor(this.isCurrentSession(row.session.chat_id)
                                ? this.barTint('primary')
                                : (row.depth > 0 ? this.barTint('text') : this.barTint('primary')))
                              .maxLines(1)
                              .textOverflow({ overflow: TextOverflow.Ellipsis })
                              .layoutWeight(1)

                            // Fork `#turn` 微标
                            if (row.isForkChild && row.session.fork_turn_id !== undefined && row.session.fork_turn_id > 0) {
                              Text(`#${row.session.fork_turn_id}`)
                                .fontSize(10)
                                .fontColor(this.barTint('textMuted'))
                                .padding({ left: 4, right: 4, top: 1, bottom: 1 })
                                .backgroundColor(this.barTint('chip'))
                                .borderRadius(4)
                            }

                            // 金星标（在「置顶」分组内隐藏，避免满屏黄星）
                            if (!row.isSubAgent && !row.inPinnedGroup
                              && (row.session.pinned === true || this.isStarredChat(row.session.chat_id))) {
                              SymbolGlyph($r('sys.symbol.star_fill'))
                                .fontSize(11)
                                .fontColor([this.barTint('accent')])
                            }

                            // 紧凑相对时间（对齐 Web V5 右侧静默时间注记）
                            if (this.compactRelTimeOf(row.session.last_active).length > 0) {
                              Text(this.compactRelTimeOf(row.session.last_active))
                                .fontSize(typeOf('type.micro').size)
                                .fontColor(this.barTint('textMuted'))
                                .maxLines(1)
                            }

                            // 尾部操作菜单键（非子代理显示）
                            if (!row.isSubAgent) {
                              Text('⋯')
                                .fontSize(typeOf('type.subhead').size)
                                .fontColor(this.isCurrentSession(row.session.chat_id)
                                  ? this.barTint('primary') : this.barTint('textMuted'))
                                .width(34).height(HIT_TARGET_MIN).textAlign(TextAlign.Center)
                                .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                                .accessibilityText(i18nT('更多操作'))
                                .onClick(() => {
                                  const s: SessionItem | null = row.session;
                                  if (s !== null) {
                                    this.anim(() => {
                                      this.sessMenuId = s.chat_id;
                                    });
                                    this.sessConfirmDelete = '';
                                  }
                                })
                            }
                          }
                          .width('100%')
                          .constraintSize({ minHeight: row.depth > 0 ? 38 : HIT_TARGET_MIN })
                          .padding({ left: SPACE_SM - 2, right: row.isSubAgent ? SPACE_SM : 2 })
                          .alignItems(VerticalAlign.Center)
                          .backgroundColor(this.isCurrentSession(row.session.chat_id)
                            ? this.barTint('overlayRowHover')
                            : Color.Transparent)
                          .borderRadius(10)
                          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                          .gesture(LongPressGesture().onAction(() => {
                            const s: SessionItem | null = row.session;
                            if (s !== null && !row.isSubAgent) {
                              this.anim(() => {
                                this.sessMenuId = s.chat_id;
                              });
                              this.sessConfirmDelete = '';
                            }
                          }))
                          .onClick(() => {
                            const s: SessionItem | null = row.session;
                            if (s !== null && s.chat_id !== undefined && this.renamingId.length === 0) {
                              const ch: string = row.isSubAgent ? 'agent'
                                : (s.channel !== undefined ? s.channel : '');
                              this.switchSession(s.chat_id, ch);
                            }
                          })
                        }
                      }
                      .width('100%')
                      .padding({ top: 1, bottom: 1 })
                    }
                  }
                }, (row: DrawerRow) => row.session !== null
                  ? `${row.key}#${row.session.label ?? ''}#${row.session.running === true ? 1 : 0}#${row.session.status ?? ''}#${row.session.pinned === true ? 1 : 0}#${this.isCurrentSession(row.session.chat_id) ? 1 : 0}`
                  : row.key)
              }
            }
          }, (g: DrawerGroup) => `${this.sessionCategory()}#${g.key}#${g.items.length}#${g.rows.length}#${this.isGroupCollapsed(this.sessionCategory(), g.key)}`)

          // ── 跨会话服务端全历史搜索结果（找回尚未分页加载的任意历史会话）──────────
          if (this.sessQuery.trim().length >= 2 && (this.sessSearchLoading || this.sessSearchHits.length > 0)) {
            ListItem() {
              Column({ space: 2 }) {
                Row({ space: SPACE_XS }) {
                  Text(i18nT('全历史匹配'))
                    .fontSize(typeOf('type.caption').size)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.barTint('textMuted'))
                    .layoutWeight(1)
                  if (this.sessSearchLoading) {
                    LoadingProgress().width(14).height(14).color(this.barTint('accent'))
                  } else {
                    Text(`${this.sessSearchHits.length}`)
                      .fontSize(typeOf('type.micro').size)
                      .fontColor(this.barTint('textMuted'))
                  }
                }
                .width('100%')
                .padding({ left: SPACE_XS, right: SPACE_XS, top: SPACE_SM, bottom: 4 })

                ForEach(this.sessSearchHits, (hit: SessionSearchHit) => {
                  Column({ space: 2 }) {
                    Row({ space: SPACE_XS }) {
                      Text(sessionTitle(
                        hit.session.label !== undefined ? hit.session.label : '',
                        hit.session.chat_id,
                        hit.session.preview !== undefined ? hit.session.preview : '',
                      ))
                        .fontSize(typeOf('type.subhead').size)
                        .fontWeight(this.isCurrentSession(hit.session.chat_id) ? FontWeight.Medium : FontWeight.Regular)
                        .fontColor(this.barTint('primary'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                      if (this.compactRelTimeOf(hit.session.last_active).length > 0) {
                        Text(this.compactRelTimeOf(hit.session.last_active))
                          .fontSize(typeOf('type.micro').size)
                          .fontColor(this.barTint('textMuted'))
                      }
                    }
                    .width('100%')
                    if (hit.snippet !== undefined && hit.snippet.trim().length > 0) {
                      Text(hit.snippet.trim())
                        .fontSize(typeOf('type.micro').size)
                        .fontColor(this.barTint('textMuted'))
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                    }
                  }
                  .width('100%')
                  .padding({ left: SPACE_SM - 2, right: SPACE_SM - 2, top: SPACE_XS, bottom: SPACE_XS })
                  .backgroundColor(this.isCurrentSession(hit.session.chat_id)
                    ? this.barTint('overlayRowHover') : Color.Transparent)
                  .borderRadius(10)
                  .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                  .onClick(() => {
                    this.switchSession(
                      hit.session.chat_id,
                      hit.session.channel !== undefined ? hit.session.channel : '',
                    );
                  })
                }, (hit: SessionSearchHit) => `sh-${hit.session.channel ?? 'web'}:${hit.session.chat_id}#${hit.message_id ?? 0}`)
              }
              .width('100%')
            }
          }

          // ── 分页尾项（滚动自动触发 + 手动兜底）────────────────────────────────────
          if (this.sessionsHasMore && this.sessQuery.trim().length === 0) {
            ListItem() {
              Row({ space: SPACE_XS }) {
                if (this.loadingMoreSessions) {
                  LoadingProgress().width(14).height(14).color(this.barTint('accent'))
                }
                Text(this.loadingMoreSessions ? i18nT('正在加载更多…') : i18nT('加载更多会话'))
                  .fontSize(typeOf('type.caption').size)
                  .fontColor(this.barTint('textMuted'))
              }
              .width('100%')
              .height(HIT_TARGET_MIN)
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
              .onClick(() => {
                const st: ChatStore | null = this.store;
                if (st !== null) {
                  void st.loadSessionsPage(false);
                }
              })
            }
          }
        }
        .layoutWeight(1).width('100%')
        .cachedCount(6)
        .scrollBar(BarState.Off)
        .sticky(StickyStyle.Header)
        .onScrollIndex((_start: number, end: number) => {
          const gs: DrawerGroup[] = this.drawerGroups();
          if (
            this.sessionsHasMore
            && !this.loadingMoreSessions
            && this.sessQuery.trim().length === 0
            && gs.length > 0
            && end >= gs.length - 1
          ) {
            const st: ChatStore | null = this.store;
            if (st !== null) {
              void st.loadSessionsPage(false);
            }
          }
        })
        .onTouch((event: TouchEvent) => {
          if (event.type === TouchType.Down) {
            this.userTouchActive = true;
          } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
            this.userTouchActive = false;
          }
        })
      }

      // ── 底部动作：**紧凑工具栏**（单行 4 键；图标 + micro 标签）──────────────────
      // ⛔ 2026-10-12 用户亲报（原话）：「只有那么一点点区域真的用于会话，用户要频繁的滚动…
      //    按钮占据一大半？你要么侧边栏彻底给按钮重设计会话的交互，要么按钮改别的布局」。
      //    原实现 = 4 个**整行**条目（每行 ≥44vp + 3 条发丝线 + 16vp 空带 ≈ 195vp ≈ 22% 屏高）
      //    ⇒ 会话列表只剩 ~25% 屏高（真机截图量：列表仅 ~720px / 2848px）。
      //    改**单行 4 键**：热区仍 ≥44vp、`accessibilityText` 逐字保留（含全量枚举）⇒
      //    释放 ~140vp ≈ 18% 屏高给列表。破坏性动作仍**独立在最右**（Apple：不可逆动作与
      //    导航项拉开），但不再单独占一整行。
      // ⚡ 取色**收敛**（性能预算 B 线 `this.pal()∨palOnce()` **只许减不许增**）：§21.122c 加
      //    「终端」键时若每键各读两次会顶穿 1353 ⇒ 整条底栏统一走记忆化助手 `barTint(role)`
      //    （实现见 `barTint` 注释：`@Builder` 体内不许声明局部量，只能在方法里收敛）。
      Row() {
        Column({ space: 3 }) {
          SymbolGlyph($r('sys.symbol.gearshape'))
            .fontSize(19).fontColor([this.barTint('muted')])
          Text(i18nT('设置'))
            .fontSize(typeOf('type.micro').size).fontColor(this.barTint('text'))
        }
        .layoutWeight(1).height(HIT_TARGET_MIN)
        .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
        .borderRadius(RADIUS_CHIP)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText(i18nT('设置'))
        .onClick(() => {
          this.openSettingsPanel();
        })
        Column({ space: 3 }) {
          SymbolGlyph($r('sys.symbol.folder'))
            .fontSize(19).fontColor([this.barTint('muted')])
          Text(i18nT('文件'))
            .fontSize(typeOf('type.micro').size).fontColor(this.barTint('text'))
        }
        .layoutWeight(1).height(HIT_TARGET_MIN)
        .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
        .borderRadius(RADIUS_CHIP)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText(i18nT('文件管理：原生文件面板（浏览/搜索/预览/加入聊天）'))
        .onClick(() => {
          this.panelUrl = '';
          this.showFiles = false;
          this.openFiles();
        })
        Column({ space: 3 }) {
          SymbolGlyph($r('sys.symbol.code'))
            .fontSize(19).fontColor([this.barTint('muted')])
          Text(i18nT('终端'))
            .fontSize(typeOf('type.micro').size).fontColor(this.barTint('text'))
        }
        .layoutWeight(1).height(HIT_TARGET_MIN)
        .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
        .borderRadius(RADIUS_CHIP)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText(i18nT('终端：原生终端（新建/切换会话终端；与运行面板终端页同一实现）'))
        .onClick(() => {
          this.openSurface(SURF_TERMINAL);
        })
        Column()
          .width(STROKE_HAIRLINE)
          .height(SPACE_LG)
          .backgroundColor(this.barTint('rule'))
          .margin({ left: SPACE_XXS, right: SPACE_XXS })
        Column({ space: 3 }) {
          SymbolGlyph($r('sys.symbol.power'))
            .fontSize(19).fontColor([this.barTint('danger')])
          Text(i18nT('退出'))
            .fontSize(typeOf('type.micro').size).fontColor(this.barTint('danger'))
        }
        .layoutWeight(1).height(HIT_TARGET_MIN)
        .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
        .borderRadius(RADIUS_CHIP)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText(i18nT('退出登录'))
        .onClick(() => {
          this.doLogout();
        })
      }
      .width('100%')
      .padding({ left: SPACE_XXS, right: SPACE_XXS, top: SPACE_XXS, bottom: SPACE_XXS })
      .margin({ top: SPACE_XS })
      .backgroundColor(this.barTint('surfaceAlt'))
      .borderRadius(RADIUS_CARD)
      .border({ width: STROKE_HAIRLINE, color: this.barTint('rule') })
      .alignItems(VerticalAlign.Center)
    }
    // ⚠️ 88%（原 82%）：真机量测行内容仅 919px ⇒ 标题在"已标星 + 有相对时间 + ⋯"时被截断
    //    （`harmony-ui-dev` → `harmony-ui…`）。侧栏是**主动航面**，Apple 在 iPhone 上也逼近全宽。
    .width('88%').height('100%')
    // ── 键盘让位（⛔ 见 `kbHeightPx` 注释）：焦点在**抽屉自己的搜索框/行内重命名框**时 `RESIZE` 不生效
    //    ⇒ 抽屉内容留在窗口底、被软键盘盖死（真机 dump：节点被 IME 窗口整批裁掉）。
    //    让位**落根容器**（而非底栏那一排）：整片内容区上缩 ⇒ 底部 5 键顶到键盘上方，
    //    **且**列表一起缩短 ⇒ 行内重命名输入框能被滚进可见区（只抬底栏做不到后者）。
    //    键盘收起 = 0 ⇒ 与原先逐字节一致。
    .padding({ top: SP_3, left: SP_3, right: SP_3, bottom: SP_3 + px2vp(this.kbHeightPx) })
    // ⚠️ 2026-10-12（用户「侧边栏丑的要死 · 你要考虑**所有的面板**」）：抽屉原先**只有它是玻璃**
    //    （`eff().glassBg` alpha 0.84 + `BlurStyle.Regular`），其余 **7 个浮层全是实底**
    //    `surfaceFillOf(pal,'surface.overlay')`（Plugins/Queue/SessionStats/TaskDetail/Terminal/
    //    Status/Files）。真机截图实锤：抽屉背后是**高密度正文**（代码 + 思考），0.84 的玻璃把它透上来
    //    ⇒ 满屏模糊灰斑 =「脏」，列表可读性反而下降（大面积 ≠ 小芯片，玻璃在小面上是质感、在大面上是噪点）。
    //    ⇒ 与所有面板统一**面语言**：实底 overlay 面（去 blur，保留右缘发丝线 + 投影 + 滑入过渡）。
    .backgroundColor(surfaceFillOf(this.pal(), 'surface.overlay'))
    .borderWidth({ right: STROKE_HAIRLINE }).borderColor(hairlineOf(this.pal()))
    .shadow({ radius: shadowRadiusOf(this.pal(), 'drawer'), color: this.eff().elev3, offsetX: SPACE_XS, offsetY: 0 })
    .position({ x: 0, y: 0 })
    .translate({ x: this.drawerDragX })
    // 抽屉出入场：非对称真实物理弹簧（展开轻弹 + 缩放，收起临界阻尼零回弹）
    .transition(drawerTransition())
    // 跟手左滑关闭：1:1 跟随手指 + 甩动速度感知 + 未达阈值弹性回弹
    .gesture(
      PanGesture({ direction: PanDirection.Horizontal, distance: 8 })
        .onActionUpdate((event: GestureEvent) => {
          if (event.offsetX <= 0) {
            this.drawerDragX = event.offsetX;
          } else {
            this.drawerDragX = Math.min(20, event.offsetX * 0.12);
          }
        })
        .onActionEnd((event: GestureEvent) => {
          if (event.offsetX < -72 || event.velocityX < -380) {
            const v: number = Math.min(8, Math.max(0, Math.abs(event.velocityX) / 280));
            this.closeDrawer(v);
          } else {
            this.getUIContext().animateTo(animDrawerOpen(), () => {
              this.drawerDragX = 0;
            });
          }
        })
        .onActionCancel(() => {
          this.getUIContext().animateTo(animDrawerOpen(), () => {
            this.drawerDragX = 0;
          });
        }),
    )
  }

  // ── 弹层：队列 ────────────────────────────────────────────────────────────

  /**
   * 渲染自检：把每类渲染构件分块画出来（带序号标签）。
   * 用途：截一张图即可定位"到底哪类构件渲染错乱"，不必逐页猜。
   *
   * 注意：ArkUI 的 @Builder **不能接受函数/回调参数**（需 @BuilderParam 组件才行），
   * 所以这里把每格内联展开，不做回调包装。
   */
  /**
   * LLM 选择栏：按订阅分组的模型列表 + 上下文上限预设/手输。
   *
   * 契约：`GET /api/llm-config`（model_entries[].{sub_id,sub_name,model,status,vision}、max_context）；
   * 切换 `POST /api/llm-config/model {sub_id, model}`（**必带 sub_id**：绝不裸模型名解析）；
   * 上限 `POST /api/llm-max-context {max_context}`。
   */
  @Builder
  ModelSheet() {
    // ── 根面统一（L1 顶层弹层）：`surfaceFillOf(p,'surface.overlay')` + 结构性发丝 `hairlineOf`
    //    + **两层柔影**（同 `StatusSheet`/`QueueSheet`/`SelfCheckSheet`/`AskUserSheet` 同通道；
    //    此前是**裸 `pal().appBg` + 裸 `border`**，与同层级弹层割裂 ⇒ 本轮补齐。
    Stack() {
    // 内容（上下文/模型列表/思考模式）可能超过可用高度（键盘弹起时更明显）
    // ⇒ 外层滚动 + 最大高度；否则顶部/底部被裁（用户截图：面板顶出屏幕、聊天内容透出）。
    Scroll() {
    Column({ space: 10 }) {
      Row() {
        Text(i18nT('模型与上下文')).fontSize(typeOf('type.headline').size).fontWeight(typeOf('type.headline').weight).fontColor(this.pal().textPrimary).layoutWeight(1)
        // ⛔ 用户 2026-10-11 报「关闭**不好点到**」。**真机装机实测（08:35）结论**：
        //    ① 点 X **视觉中心** ⇒ 关闭 ✓；② 点它**框外 11px（上方）/ 15px（左侧，仍在父 Row 内）**
        //       ⇒ **不关闭** ✗ ⇒ **`responseRegion` 的负偏移外扩在真机（SDK21）上不生效**
        //       （此前那版就是靠它外扩到 44 —— 等于没修）。
        //    ⇒ 改用**真实 44×44 布局盒**（`HIT_TARGET_MIN`）承载 `onClick`：热区 = 布局盒本身，
        //      不依赖 `responseRegion` 的越界扩展；图标**视觉尺寸不变**（仍 17，盒内居中）。
        Row() {
          SymbolGlyph($r('sys.symbol.xmark')).fontSize(SHEET_ACTION_GLYPH).fontColor([colorOf(this.pal(), 'iconMuted')])
        }
        .width(HIT_TARGET_MIN).height(HIT_TARGET_MIN)
        .justifyContent(FlexAlign.Center)
        .stateStyles({ pressed: { .opacity(0.75) }, normal: { .opacity(1) } })
        .accessibilityText(i18nT('关闭'))
        .onClick(() => {
          this.showModel = false;
        })
      }.width('100%')

      Text(`当前：${this.currentModelName()}`)
        .fontSize(typeOf('type.caption').size).fontColor(this.pal().successText).width('100%')
        .wordBreak(WordBreak.BREAK_ALL)

      // 上下文上限
      Text(`上下文上限：${this.ctxText().length > 0 ? this.ctxText() : i18nT('未设置')}`)
        .fontSize(typeOf('type.caption').size).fontColor(this.pal().textSecondary).width('100%')
      Row({ space: 6 }) {
        ForEach(this.ctxPresets(), (p: number, i: number) => {
          // ⛔ 命中区 ≥ `HIT_TARGET_MIN`(44, Apple HIG)：原先仅靠 `padding(…5)` 撑到 ≈22 ⇒ 低于阈值。
          //    改**真实 ≥44 布局盒**承载 `onClick`（同本面板「思考模式」chip 与全仓浮层口径）。
          Row() {
            Text(this.ctxPresetText(p))
              .fontSize(typeOf('type.caption').size).fontColor(this.pal().accentSoft)
              .padding({ left: SPACE_XS, right: SPACE_XS })
          }
          .constraintSize({ minHeight: HIT_TARGET_MIN })
          .justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
          .backgroundColor(surfaceFillOf(this.pal(), 'surface.chip')).borderRadius(RADIUS_CHIP)
          .border({ width: STROKE_HAIRLINE, color: hairlineOf(this.pal()) })
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .onClick(() => {
            this.applyMaxContext(p);
          })
        }, (p: number, i: number) => `ctx-preset-${p}`)
      }.width('100%')

      Row({ space: 6 }) {
        TextInput({ placeholder: i18nT('自定义，如 200k / 1m'), text: this.ctxInput })
          .onChange((v: string) => {
            this.ctxInput = v;
          })
          .layoutWeight(1).constraintSize({ minHeight: HIT_TARGET_MIN })
          .backgroundColor(this.pal().surfaceAlt).fontColor(this.pal().textPrimary).fontSize(typeOf('type.caption').size)
        // ⛔ 命中区 ≥ `HIT_TARGET_MIN`(44)：原仅靠 `padding(…SPACE_XS)` 撑到 ≈28 ⇒ 低于阈值。
        Row() {
          Text(i18nT('应用')).fontSize(typeOf('type.caption').size).fontColor(this.pal().onAccent)
        }
        .constraintSize({ minHeight: HIT_TARGET_MIN })
        .padding({ left: SPACE_SM, right: SPACE_SM })
        .justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
        .backgroundColor(this.pal().accent).borderRadius(RADIUS_CHIP)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => {
            const n: number = parseContext(this.ctxInput);
            if (n <= 0) {
              this.toast(i18nT('上下文上限格式不对（示例：200k / 1m / 200000）'));
              return;
            }
            this.applyMaxContext(n);
          })
      }.width('100%')

      // 模型列表（按订阅分组）—— **三态**：加载中 / 加载失败(+重试) / 已加载但空。
      // 判据与渲染同源：`core/llmfmt.ets:modelPanelStatus`（只消费它，⛔ 不在页面另算一套）。
      // ⛔ 旧实现只判 `llmCfg === undefined` ⇒ **恒**转圈（后端不可用/超时/报错时**永久转圈**，
      //    用户读不出"是慢还是坏了"）。失败态来自既有取数路径的真结果（`reloadModelList`→`store.loadLlmConfig`）。
      if (this.modelPanelStatusNow().state === MODEL_PANEL_ERROR) {
        Column({ space: SPACE_XS }) {
          Text(this.modelPanelStatusNow().text)
            .fontSize(typeOf('type.caption').size).fontColor(colorOf(this.pal(), 'dangerText'))
            .width('100%')
            // 失败详情可能含 URL / 不可断串 ⇒ 必须允许任意字符处断行（同 `PluginsSheet` 状态行）。
            .wordBreak(WordBreak.BREAK_ALL)
          // 错误态标准样式 = 一行语义色小字 + 「重试」（同 `SettingsErrorBar` / `PluginsSheet`）。
          // 重试走**既有取数入口**（`reloadModelList` → `store.loadLlmConfig`）；真实 ≥44 布局盒。
          Row() {
            Text(i18nT('重试')).fontSize(typeOf('type.caption').size).fontColor(colorOf(this.pal(), 'accentSoft'))
          }
          .width('100%').constraintSize({ minHeight: HIT_TARGET_MIN })
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .onClick(() => {
            this.reloadModelList();
          })
        }.width('100%').padding(10)
      } else if (this.modelPanelStatusNow().state === MODEL_PANEL_LOADING) {
        Row({ space: 8 }) {
          LoadingProgress().width(16).height(16).color(this.pal().accent)
          Text(this.modelPanelStatusNow().text)
            .fontSize(typeOf('type.caption').size).fontColor(colorOf(this.pal(), this.modelPanelStatusNow().colorRole))
            // 横向约束（H1：Row 内动态文本无布局约束会顶出屏宽）+ 任意处断行（H3）。
            .layoutWeight(1)
            .wordBreak(WordBreak.BREAK_ALL)
        }.padding(10)
      } else if (this.modelPanelStatusNow().state === MODEL_PANEL_EMPTY) {
        Text(this.modelPanelStatusNow().text)
          .fontSize(typeOf('type.caption').size).fontColor(colorOf(this.pal(), this.modelPanelStatusNow().colorRole))
          .width('100%')
          .wordBreak(WordBreak.BREAK_ALL)
      } else {
        Scroll() {
          Column({ space: 8 }) {
            ForEach(this.modelGroups(), (g: ModelGroup) => {
              Column({ space: 4 }) {
                Text(g.name).fontSize(typeOf('type.caption').size).fontColor(this.pal().textMuted).width('100%')
                ForEach(g.entries, (e: LlmModelEntry, i: number) => {
                  Row({ space: 8 }) {
                    Text(this.labelOfModel(e)).fontSize(typeOf('type.subhead').size)
                      // ⚡ 2026-10-20 丝滑动画：可选/不可选状态文字颜色缓动
                      .animation(animBase())
                      .fontColor(this.modelSelectable(e) ? this.pal().textPrimary : this.pal().textMuted)
                      .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (this.modelBusy === `${g.subId}#${e.model}`) {
                      LoadingProgress().width(14).height(14).color(this.pal().accent)
                    } else if (e.model === this.currentModelName() && g.subId === this.currentModelSubId()) {
                      Text(i18nT('当前')).fontSize(typeOf('type.caption').size).fontColor(this.pal().successText)
                    }
                  }
                  // ⛔ 命中区 ≥44（原 `padding(SPACE_XS)` 仅撑到 ≈29）⇒ 行真实 ≥44 布局盒（Apple 列表行口径）。
                  .width('100%')
                  .constraintSize({ minHeight: HIT_TARGET_MIN })
                  .padding({ left: SPACE_XS, right: SPACE_XS })
                  .alignItems(VerticalAlign.Center)
                  .backgroundColor(surfaceFillOf(this.pal(), 'surface.chip')).borderRadius(RADIUS_CHIP)
                  .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                  .onClick(() => {
                    if (!this.modelSelectable(e)) {
                      this.toast(i18nT('该模型已禁用'));
                      return;
                    }
                    this.pickModel(g.subId, g.name, e.model !== undefined ? e.model : '');
                  })
                }, (e: LlmModelEntry, i: number) => `${g.subId}#${e.model}`)
              }.width('100%')
            }, (g: ModelGroup) => `grp-${g.subId}`)
          }.width('100%')
        }
        // ⛔ 用户 2026-10-11 报「**滚动栏挡住交互**」：默认 `BarState.Auto` 的滚动条**叠在列表右缘**
        //    并参与命中测试 ⇒ 点行右侧（如「当前」角标那一带）会打到滚动条而非行。
        //    这里是**面板内的短列表**（≤420 高、外层已有空白区可点关闭）⇒ 关掉滚动条
        //    （与本仓既有口径一致：`DrawerSheet`/`SettingsPanel:359`/`AskUserSheet`/`PluginHost` 同为 `Off`）。
        .constraintSize({ maxHeight: 420 }).width('100%')
        .scrollBar(BarState.Off)
      }

      // ── 思考模式（web `ModelSelector.tsx:154-164` 的 popover 底部 `ThinkingModeControl`）──────
      // 落点：web 把它挂在「模型选择器」popover 内 ⇒ 原生等价物即本 `ModelSheet`（最小改动）。
      // 形态（2026-10-13，15z12，目标③「对标苹果」）：由 **实心 accent 芯片 ×4** 改
      //   **iOS 分段控件**（`UISegmentedControl`）—— 与抽屉「分类」分段控件**同一形态/同一尺寸**
      //   （`SEG_TRACK_H`/`SEG_PILL_H` 见文件头）。病根与同批改造的运行面板页签**同一个**：
      //   实心色块读起来是"按钮墙"；而"选一个值"的语义 Apple 一律用**分段控件**，不是 4 个实心块。
      //   ⛔ 不新增视觉语言：下沉轨道（`surface.chip` + 内凹发丝）+ 选中段**浮起**（`surface.card`）+
      //   文字加重 —— 这三点全部照抄抽屉那一处（单一真源在**令牌层**，⛔ 不另发明一套配色）。
      // **步骤语义/文案**逐字对齐 web composer
      //   （`core/settings.ets` 的 `thinkingStepLabel` = `关/思考/思考+/思考++`）。
      // ⛔ 行**真实 ≥44 布局盒**（`HIT_TARGET_MIN`，不靠 `responseRegion`）；写库走 `set_user_thinking_mode` 裸值。
      Column({ space: SPACE_XS }) {
        Row() {
          Text(i18nT('思考模式'))
            .fontSize(typeOf('type.micro').size).fontColor(this.palOnce().textMuted)
            .layoutWeight(1)
          Text(thinkingStepLabel(this.thinkStep))
            .fontSize(typeOf('type.micro').size).fontColor(this.palOnce().textSecondary)
            // 横向约束（同 H1：表达式取显示文案，给收缩能力）
            .constraintSize({ maxWidth: 120 })
        }
        .width('100%')
        // 结构 = `Stack[ 轨道层 | 命中层 ]`（同抽屉分类分段控件）：轨道是**画**出来的背景（垂直居中），
        // 命中层承载点击 ⇒ 视觉 36、热区 44（⛔ 不能靠 `responseRegion` 外扩：真机实测无效）。
        Stack() {
          Row()
            .width('100%').height(SEG_TRACK_H)
            .backgroundColor(surfaceFillOf(this.palOnce(), 'surface.chip'))
            // chip 面补**内凹发丝**（深色才有值、浅色 transparent ⇒ 浅色逐字节不变）
            .border({ width: STROKE_HAIRLINE, color: insetHairlineOf(this.palOnce()) })
            .borderRadius(RADIUS_PILL)
          Row({ space: SPACE_HAIR }) {
            ForEach(THINKING_STEP_LABELS, (label: string, i: number) => {
              Row() {
                Row() {
                  Text(label)
                    .fontSize(typeOf('type.caption').size)
                    .fontWeight(i === this.thinkStep ? FontWeight.Medium : FontWeight.Regular)
                    // ⚡ 2026-10-20 丝滑动画：选中态文字颜色缓动（与选中芯背景色缓动同步）
                    .animation(animBase())
                    .fontColor(i === this.thinkStep ? this.palOnce().textPrimary : this.palOnce().textSecondary)
                    // ⛔ 横向约束（`horizontal_overflow_gate` H1：`label` 是**变量**、长度无上限
                    //    ⇒ 必须给收缩能力，否则该站点判红）。`layoutWeight(1)` + `textAlign(Center)`
                    //    在分段控件里是**天然**语义：段内文字占满芯宽、超出走省略号。
                    .layoutWeight(1)
                    .textAlign(TextAlign.Center)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .width('100%').height(SEG_PILL_H)
                .justifyContent(FlexAlign.Center)
                .alignItems(VerticalAlign.Center)
                .backgroundColor(i === this.thinkStep
                  ? surfaceFillOf(this.palOnce(), 'surface.card')
                  : Color.Transparent)
                .borderRadius(RADIUS_CHIP)
                // 选中态缓动（Apple 分段控件的选中是**渐变**、不是硬切）：走底座 `animBase()`
                // ⛔ 不新建曲线对象（受 `anim*()` ≤20 预算约束）；只动底色 ⇒ 不碰不透明度语义。
                .animation(animBase())
              }
              .layoutWeight(1)
              .height(HIT_TARGET_MIN)
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              // 提交在飞（`thinkBusy`）⇒ 整段降不透明度（与旧形态同一语义；初值 1 ⇒ 失败方向安全）
              .opacity(this.thinkBusy ? 0.5 : 1)
              .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
              .onClick(() => {
                if (!this.thinkBusy && i !== this.thinkStep) {
                  void this.commitThinkingStep(i);
                }
              })
            }, (label: string, i: number) => `think-step-${i}`)
          }
          .width('100%')
        }
        .width('100%')
        .height(HIT_TARGET_MIN)
      }
      .width('100%')
      .padding({ top: SPACE_SM })
      .border({ width: { top: STROKE_HAIRLINE }, color: hairlineOf(this.pal()) })
    }
    .width('100%').padding(SPACE_MD)
    .backgroundColor(surfaceFillOf(this.pal(), 'surface.overlay'))
    .borderRadius(RADIUS_CARD)
    // 顶层弹层根边界 = **结构性发丝**（与 `QueueSheet`/`SelfCheckSheet`/`StatusSheet` 等同层级 ⇒ 同通道）。
    .border({ width: STROKE_HAIRLINE, color: hairlineOf(this.pal()) })
    // 贴合层（near）：浅色 = 接触影；深色 = 透明（不渲染 ⇒ 净观感不变）。
    .shadow({
      radius: this.contactLayer('overlay').radius,
      color: this.contactLayer('overlay').color,
      offsetX: 0, offsetY: this.contactLayer('overlay').offsetY,
    })
    }
    .width('100%')
    .align(Alignment.TopStart)
    .scrollBar(BarState.Off)
    }
    .width(SHEET_WIDTH)
    .constraintSize({ maxHeight: '86%' })
    .clip(true)
    .backgroundColor(surfaceFillOf(this.pal(), 'surface.overlay'))
    .borderRadius(RADIUS_CARD)
    // 环境层（far）：浅色 = 大半径环境柔影；深色 = 该档原值。
    .shadow({
      radius: shadowLayersOf(this.pal(), 'overlay')[1].radius,
      color: shadowLayersOf(this.pal(), 'overlay')[1].color,
      offsetX: 0, offsetY: shadowLayersOf(this.pal(), 'overlay')[1].offsetY,
    })
    .transition(sheetTransition())
  }

  /**
   * 拉模型列表 —— **唯一取数入口** = `store.loadLlmConfig()`（三态由它写 `llmConfigState`/`llmConfigError`）。
   * 打开面板与失败态「重试」都经此（⛔ 不自造第二套 RPC / 状态）。
   * store 未连接 ⇒ 直接落**失败态**（可重试），⛔ 不静默留一个转不完的圈。
   */
  private reloadModelList(): void {
    const store: ChatStore | null = this.store;
    if (store === null) {
      this.llmCfgState = 'error';
      this.llmCfgError = '尚未连接服务端';
      return;
    }
    void store.loadLlmConfig();
  }

  /**
   * 读一次思考模式（**唯一取数入口** = `get_user_thinking_mode`，与设置页 `SettingsLlm` 同 RPC）。
   * 库值 → 步骤：`thinkingModeToStep`（判据在 `core/settings.ets`，web `ThinkingModeControl.tsx:19-31`）。
   */
  private async loadThinkingMode(): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    try {
      const mode: string = await rpc<string>(store.http, RpcMethod.getUserThinkingMode);
      this.thinkStep = thinkingModeToStep(mode);
    } catch (e) {
      // 读失败 ⇒ 保持当前档（⛔ 不假装成"自动"；与设置页"读失败不落假值"同口径）。
    }
  }

  /**
   * 写思考模式：`set_user_thinking_mode {mode}`（**裸值**，web `components/agent/api.ts:823`）。
   * 失败 ⇒ 回滚到上一档 + toast（⛔ 不留"看起来已生效"的假值，同 `commitThinking`）。
   */
  private async commitThinkingStep(step: number): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null || this.thinkBusy) {
      return;
    }
    const prev: number = this.thinkStep;
    this.thinkBusy = true;
    this.thinkStep = step;
    try {
      await rpc<void>(store.http, RpcMethod.setUserThinkingMode,
        new ThinkingModeParams(thinkingStepToMode(step)));
      this.toast(i18nT('已保存'));
    } catch (e) {
      this.thinkStep = prev;
      this.toast(`保存失败: ${errText(e as Object)}`);
    } finally {
      this.thinkBusy = false;
    }
  }

  /** 可选模型**条目**总数（三态纯函数输入；0 ⟺ 无任何可选模型）。 */
  private modelEntryCount(): number {
    const gs: ModelGroup[] = this.modelGroups();
    let n: number = 0;
    for (let i = 0; i < gs.length; i++) {
      n += gs[i].entries.length;
    }
    return n;
  }

  /** 模型列表面板三态（**判据与渲染同源**：`core/llmfmt.ets:modelPanelStatus`；⛔ 不在页面另算一套）。 */
  private modelPanelStatusNow(): ModelPanelStatus {
    return modelPanelStatus(this.llmCfgState, this.modelEntryCount(), this.llmCfgError);
  }

  /** 切模型（带 sub_id；防连点；失败把原因原样告诉用户）。 */
  private async pickModel(subId: string, subName: string, model: string): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null || model.length === 0 || subId.length === 0 || this.modelBusy.length > 0) {
      return;
    }
    this.modelBusy = `${subId}#${model}`;
    try {
      // 对齐 web：RPC `select_model {sub_id, model, chat_id, channel}`（`store.setModel`）。
      // ⛔ 旧实现打 `POST /api/llm-config {action:'set_model'}`（配置 upsert 路由）⇒ 静默无效；
      //    2026-10-17 P0 已改走 RPC（见 `store.setModel` 注释与 `tools/tests/model_switch.test.ts`）。
      await store.setModel(subId, model);
      this.toast(`已切换到 ${model}`);
      this.showModel = false;
    } catch (e) {
      this.toast(`切换失败: ${errText(e as Object)}`);
    } finally {
      this.modelBusy = '';
    }
  }

  /** 设置上下文上限（服务端权威；成功后刷新显示）。 */
  private async applyMaxContext(n: number): Promise<void> {
    const store: ChatStore | null = this.store;
    if (store === null) {
      return;
    }
    try {
      await store.setMaxContext(n);
      this.toast(`上下文上限已设为 ${contextText(n)}`);
      this.ctxInput = '';
    } catch (e) {
      this.toast(`设置失败: ${errText(e as Object)}`);
    }
  }

  // ── @Builder 可用的包装（ArkUI 的 @Builder 里裸标识符会被解析为类成员 ⇒ 必须经 this） ──

  /**
   * 当前生效的模型名：**会话级优先**（`store.sessionModel` → 用户级 llm-config → usage）。
   * 判据收敛在 `core/llmfmt.modelBadgeText`（可脱机单测，与渲染同源）。
   */
  private currentModelName(): string {
    const store: ChatStore | null = this.store;
    const sess: string = store !== null ? store.sessionModel : '';
    return modelBadgeText(sess, this.llmCfg, modelText(this.usage));
  }

  /**
   * 当前生效模型的**订阅 ID**（用户 2026-11-04：「同名模型全显示选中」——只比模型名会命中
   * 不同订阅下的同名模型；必须同时比 `subId`）。
   */
  private currentModelSubId(): string {
    const store: ChatStore | null = this.store;
    return store !== null ? store.sessionSubscription : '';
  }

  /** 上下文上限文本（拿不到则空串）。 */
  private ctxText(): string {
    return contextText(this.llmCfg !== undefined ? this.llmCfg.max_context : undefined);
  }

  /** 按订阅分组的模型列表。 */
  private modelGroups(): ModelGroup[] {
    return this.llmCfg !== undefined ? groupModels(this.llmCfg.model_entries) : [];
  }

  /** 上下文预设。 */
  private ctxPresets(): number[] {
    return contextPresets();
  }

  /** 预设的可读文本。 */
  private ctxPresetText(p: number): string {
    return contextText(p);
  }

  /** 模型条目显示名。 */
  private labelOfModel(e: LlmModelEntry): string {
    return modelLabel(e);
  }

  /** 该模型是否可选（禁用的不给点）。 */
  private modelSelectable(e: LlmModelEntry): boolean {
    return selectable(e);
  }

  // ── 弹层：图片查看 ────────────────────────────────────────────────────────

}

/**
 * `LazyForEach` 的数据源（ArkUI `IDataSource` 壳子）。
 *
 * 为什么放在页面文件里而不是 `core/`：它引用 ArkUI 全局类型（`IDataSource`/`DataChangeListener`），
 * 而 `tools/tests/run.sh` 会把 `core/*.ets` 当纯 TS 在 Node 里编译（没有这些全局）⇒ 放 core 会直接编译失败。
 * 可脱机单测的 diff 逻辑在 `core/rowdiff.ets`。
 *
 * 只做一件事：把「当前该显示哪些行」告诉框架，并按最小代价通知变化
 * （身份不变 ⇒ 逐行 `onDataChange`；身份变了 ⇒ 整表 reload）。
 */
class ChatRowDataSource implements IDataSource {
  private rows: ChatRow[] = [];
  /** 当前承载的**会话身份**（切会话必须整表重建，见 needsFullReload） */
  private chatId: string = '';
  /**
   * 上一帧的 `id#rev` 键快照。
   *
   * ⛔ 必须快照（不能用 `changedRowIndices(this.rows, next)`）：`ChatRow` 是**就地更新**
   * 的（保 @ObjectLink 恒等，见 core/render.ets）⇒ `this.rows[i]` 与 `next[i]` 是
   * **同一对象引用**，`rowKey` 读到的 `rev` 是同一个（已自增）⇒ 恒相等 ⇒ 零通知 ⇒
   * `LazyForEach` 永不重建该行（bug ①「迭代 commit 后消失」的根因之一）。见
   * core/rowdiff.changedByKeys。
   */
  private keys: string[] = [];
  private listeners: DataChangeListener[] = [];
  /** 上一帧的行色板（`themeName`）。与 `chatId` 同责：变了就必须整表 reload（键含主题）。 */
  private theme: string = '';

  totalCount(): number {
    return this.rows.length;
  }

  getData(index: number): ChatRow {
    // ⛔ **绝不返回 `undefined`**（2026-10-12 真机 P0）：`LazyForEach` 的 key 生成器
    //    `sessionScopedRowKey(this.currentChat, row)` 会立刻读 `row.id` —— 拿到 `undefined`
    //    即**抛异常**，ArkUI 随即**中断整个子树**的构建 ⇒ `List` 与它之后的一切（**输入框**）
    //    都不渲染 = 用户看到的"列表空 + 输入框都没出来"（白屏）。索引越界只可能发生在
    //    "框架缓存的 count 与数组已换"的竞态窗口里 ⇒ 这里给一个**空行兜底**，保证不炸。
    const r: ChatRow | undefined = this.rows[index];
    return r !== undefined && r !== null ? r : new ChatRow();
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const i: number = this.listeners.indexOf(listener);
    if (i >= 0) {
      this.listeners.splice(i, 1);
    }
  }

  /** 当前持有行数（滚动位置的项数计算用）。 */
  count(): number {
    return this.rows.length;
  }

  /**
   * 用新行集替换（骨架不变则只通知变更行，避免整表重建丢滚动锚点）。
   *
   * ⛔ 主题变化必须走**整表 reload**（`themeChanged` ⇒ fullReload 分支）：键里**不含**主题
   *   （含主题会让切主题销毁/重建全部 item = 闪烁，2026-10-15 修），所以"键变了"不能作为
   *   重建依据；行色板由每个组件的 `@StorageProp('appTheme')` + build 内 `AppStorage.get()`
   *   直读解决。整表 reload 只是让框架重新走一遍 item builder 的**兜底**。
   *   （`themeGen` 那个"赋值即通知"的触发器是死字段：全仓零写入者 ⇒ 已删除。）
   */
  applyRows(next: ChatRow[], chatId: string, theme: string): void {
    // 骨架重建判据必须含**会话身份**（见 core/rowdiff.needsFullReload 的事故注释）
    const themeChanged: boolean = theme !== this.theme;
    // ⛔ 主题变化必须**强制整表 reload**（2026-10-21 结构性收口）：键里不含主题（含主题会
    //   让切主题销毁/重建全部 item = 闪烁），所以"键变了"不能当重建依据；而缓存 item 上的
    //   `@StorageProp('appTheme')` 实测不可靠（正是 `theme_row_delivery` 的 F7 守着的那条）。
    //   ⇒ 唯一可靠路径就是这里显式重建（切主题是用户主动、低频操作，重建代价可接受；
    //   流式期的高频闪烁是另一条判据，二者不冲突）。
    //   （旧机制 `row.themeGen++` 是死字段：全仓零写入者 ⇒ 已删除，别再复活。）
    const fullReload: boolean = needsFullReload(this.rows, next, this.chatId, chatId) || themeChanged;
    const prevRows: ChatRow[] = this.rows;
    this.theme = theme;
    // ⚠️ 2026-10-17 键去 rev 后：**内容更新不再走 onDataChange**（同键 item 被
    //    LazyForEach 用 onDataChange 触发重建 = 闪烁根源）—— @Observed 属性刷新接管：
    //    ChatRow 是 @Observed、render.applyRow 对 iterations 等赋值替换引用 ⇒
    //    @ObjectLink 组件自动重渲（与 web 的 React 状态更新同语义）。changed 恒空。
    const changed: number[] = [];
    const prevKeys: string[] = this.keys;
    this.rows = next;
    this.chatId = chatId;
    AppStorage.setOrCreate<string>('activeChatId', chatId);
    const keys: string[] = [];
    for (let i = 0; i < next.length; i++) {
      keys.push(sessionScopedRowKey(chatId, next[i]));
    }
    // ⛔ 键里现在含 sending/queued（见 sessionScopedRowKey）：ack/turn_started 清发送中
    //   只改变这两个布尔，`needsFullReload` 仍为 false（只比 id）且 changed 原本恒空 ⇒
    //   LazyForEach **收不到任何通知** ⇒ 已存在 item 永远停在使用旧键创建的
    //   UserBubbleView(sending=true) = 用户看到的「永久发送中」。
    //   因此必须把**键变化的下标**显式 onDataChange；内容/rev 更新仍不走这条路（防闪烁）。
    if (!fullReload && !themeChanged && prevKeys.length === keys.length) {
      for (let i = 0; i < keys.length; i++) {
        if (prevKeys[i] !== keys[i]) changed.push(i);
      }
    }
    // ⛔ 重复键检测（2026-10-12 真机 P0：`AceLazyForEach: Use repeat key for index: 0 / 9`
    //    ⇒ LazyForEach 因键重复不建项 ⇒ **列表不渲染（整片空白）**。键 = `chatId#id#rev`
    //    由页面 key 生成器算（`sessionScopedRowKey`），任何两行同 id+rev 就会撞。）
    {
      const seen: Map<string, number> = new Map<string, number>();
      const dups: string[] = [];
      for (let i = 0; i < next.length; i++) {
        const k: string = keys[i];
        const prev: number | undefined = seen.get(k);
        if (prev !== undefined) {
          dups.push(`#${prev}/#${i}:id=${next[i].id},rev=${next[i].rev}`);
        } else {
          seen.set(k, i);
        }
      }
      if (dups.length > 0) {
        console.debug(`[KEYDUP] chatId=${chatId} n=${next.length} dups=${dups.length} ${dups.slice(0, 6).join(' | ')}`);
      }
    }
    this.keys = keys;
    if (fullReload) {
      // ⛔ 2026-10-15 闪烁修复：如果只是末尾新增行（prev 是 next 的前缀）——
      //   用 onDataAdd() 通知新增行——不用 onDataReloaded()——避免整表重建闪烁。
      //   切会话/骨架变化仍走 onDataReloaded()。
      // ⛔ 2026-10-21（state-gate-11-5 确证）：主题变化时**不得**走"末尾新增行"快路径 ——
      //   那条路径只发 `onDataAdd`，框架不重建已存在条目 ⇒ 历史行停在旧色板，
      //   而 `this.theme` 已落定 ⇒ **永不重试**（切主题恰逢追加行时最易命中）。
      let prefixMatch: boolean = !themeChanged && prevRows.length > 0 && prevRows.length < next.length;
      if (prefixMatch) {
        for (let i = 0; i < prevRows.length; i++) {
          if (prevRows[i].id !== next[i].id) {
            prefixMatch = false;
            break;
          }
        }
      }
      if (prefixMatch) {
        for (let i = prevRows.length; i < next.length; i++) {
          for (let j = 0; j < this.listeners.length; j++) {
            this.listeners[j].onDataAdd(i);
          }
        }
        return;
      }
      for (let i = 0; i < this.listeners.length; i++) {
        this.listeners[i].onDataReloaded();
      }
      return;
    }
    // ⛔ 2026-10-15 闪烁终极修复（用户亲报「上下文闪烁偶现，本质是突然重建某iter的单元」）：
    //   逐行 onDataChange(i) 强制框架重建每个可见 item ⇒ 闪烁。现在所有组件都有
    //   @StorageProp('appTheme') 全局订阅 ⇒ theme 变化时 @StorageProp 变化 ⇒ build() 重跑
    //   ⇒ 色板更新 ⇒ 不需要逐行 onDataChange。去掉逐行 onDataChange 彻底消除闪烁。
    if (themeChanged) {
      console.debug('[THEME5] applyRows themeChanged → skip onDataChange (rely on @StorageProp) chat=' + chatId + ' theme=' + theme + ' n=' + next.length);
      return;
    }
    for (let i = 0; i < changed.length; i++) {
      const idx: number = changed[i];
      for (let j = 0; j < this.listeners.length; j++) {
        this.listeners[j].onDataChange(idx);
      }
    }
  }
}
