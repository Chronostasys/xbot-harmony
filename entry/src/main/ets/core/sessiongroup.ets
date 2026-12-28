/**
 * 会话列表「分组 / 分类 / 折叠」的**纯逻辑**（可脱机单测）。
 *
 * 权威基准：web `src/lib/session-grouping.ts`（逐函数移植）+ 分类的**持久化/迁移**
 * 语义取自 web `src/hooks/useSessionStore.ts:210-266`（loadCategory / persistCategory /
 * loadCollapsedGroups / persistCollapsedGroups）+ 组标题文案取自 web
 * `src/components/session/SessionGroup.tsx:184-208`（groupTitle/basename/statusKey）
 * 与 i18n `web/src/i18n/zh-CN.ts`。
 *
 * ⚠️ 铁律（见 AGENTS.md）：`core/*.ets` 会被 `tools/tests/run.sh` 当**纯 TS** 编译 ⇒
 * 本文件**禁止 import ArkUI 全局类型或 `@ohos.*`**；也禁止用对象字面量作类型标注
 * （ArkTS 严格规则）⇒ 结构一律用 `class` 承载。
 *
 * 手工移植说明（不等于"重写规则"）：web 用 `Map`/`for…of`/对象字面量，这里改成
 * ArkTS 可接受的 `Map` + 下标循环 + `class`，**比较函数与键的生成逐字对应**。
 */
// ⚠️ 只 import **纯类型/纯逻辑**（本文件被 `tools/tests/run.sh` 当纯 TS 编译 ⇒ 仍禁 ArkUI/@ohos）。
//    `core/types.ets` 是纯接口声明、无反向依赖，不构成环。
import { SessionItem } from './types';
import { t } from './i18n';

// ─────────────────────────────────────────────────────────────────────────────
// 1. 分类（category）常量与归一化
// ─────────────────────────────────────────────────────────────────────────────

/** 分类：按项目（= 工作目录 `workDir`）。web `SESSION_CATEGORIES[0]`。 */
export const SESSION_CATEGORY_PATH: string = 'path';
/** 分类：按会话状态。web `SESSION_CATEGORIES[1]`。 */
export const SESSION_CATEGORY_STATUS: string = 'status';
/** 分类：按时间桶。web `SESSION_CATEGORIES[2]`。 */
export const SESSION_CATEGORY_TIME: string = 'time';

/**
 * 分类的展示顺序（**唯一来源**）。
 *
 * web `session-grouping.ts:77`：`['time', 'path', 'status']` —— `time`（Chrono-Stream）
 * 排第一作为默认组织方式；组件里**不得**再列一遍分类。
 */
export const SESSION_CATEGORIES: string[] = [
  SESSION_CATEGORY_TIME, SESSION_CATEGORY_PATH, SESSION_CATEGORY_STATUS,
];

/** 默认分类：Chrono-Stream 时间流（`time`）。web `session-grouping.ts:80` DEFAULT_SESSION_CATEGORY。 */
export const DEFAULT_SESSION_CATEGORY: string = SESSION_CATEGORY_TIME;

/** 没有工作目录的会话归入这个特殊组键。web `session-grouping.ts:122` `'__unset__'`。 */
export const UNSET_WORK_PATH: string = '__unset__';

/** 判断任意值是否是已知分类。web `session-grouping.ts:78-80` isSessionCategory。 */
export function isSessionCategory(v: string | undefined): boolean {
  return v === SESSION_CATEGORY_TIME || v === SESSION_CATEGORY_STATUS || v === SESSION_CATEGORY_PATH;
}

/**
 * 归一化**存储值** ⇒ 生效分类（含历史 `time → path` 单向迁移）。
 *
 * 逐字对应 web `useSessionStore.ts:212-234` 的 `loadCategory()`：
 * ```
 * const raw = localStorage.getItem(CATEGORY_KEY)          // 这里 = v
 * if (isSessionCategory(raw)) {
 *   if (raw === 'time' && !localStorage.getItem(CATEGORY_MIGRATED_KEY)) {  // 这里 = !migrated
 *     localStorage.setItem(CATEGORY_MIGRATED_KEY, '1')     // ⇒ 调用方应置位 marker（见 needsCategoryMigration）
 *     localStorage.setItem(CATEGORY_KEY, DEFAULT)          // ⇒ 调用方应回写 DEFAULT
 *     return DEFAULT
 *   }
 *   return raw
 * }
 * return DEFAULT                                           // 非法/缺失 ⇒ 默认
 * ```
 *
 * 语义要点（web 注释 `214-219`）：`time` 曾是**硬编码默认值**，所以"存着 time 且从未
 * 迁移过"几乎必然是历史残留而非用户选择 ⇒ **一次性**迁到新默认 `path`；一旦用户显式
 * 写过（marker 置位）就永久尊重其选择。若同时写了服务端（web `225` 注释），迁移结果要
 * 同步到服务端，否则下次「服务端 → 本地」的同步会把 `time` 复活。
 *
 * @param v        存储里的原始值（可能缺失/脏）
 * @param migrated web 的 `CATEGORY_MIGRATED_KEY` 是否已置位；**默认 true**（= 已迁移过）。
 *                 ⚠️ 默认取 `true` 是**有意的保守值**：不确定时尊重已存的选择、不悄悄改写；
 *                 只有明确知道"这是本特性上线前的老存储"时才传 `false` 触发迁移。
 */
export function normalizeSessionCategory(v: string | undefined, migrated: boolean = true): string {
  if (!isSessionCategory(v)) {
    return DEFAULT_SESSION_CATEGORY;
  }
  if (v === SESSION_CATEGORY_TIME && !migrated) {
    return DEFAULT_SESSION_CATEGORY;
  }
  return v as string;
}

/**
 * 读入该值时是否**需要一次性迁移写盘**（web `220-227` 的三个 setItem 分支）。
 *
 * 调用方据此决定是否落盘 `DEFAULT` + 置位 migrated marker（并同步服务端）。
 * 与 `normalizeSessionCategory(v, migrated)` 的迁移条件严格同源，避免"判据与写盘两套规则"。
 */
export function needsCategoryMigration(v: string | undefined, migrated: boolean): boolean {
  return v === SESSION_CATEGORY_TIME && !migrated;
}

/**
 * 分组折叠键：`<category>:<groupKey>`。
 *
 * web `session-grouping.ts:89-91` collapseKey。**必须带分类前缀**：组键在不同分类下会
 * 撞名（时间桶 `today` vs 名叫 today 的目录），不带前缀会让折叠状态串味。
 * 项目维度因此 = `collapseKey('path', workDir)` ——「按项目记住折叠」。
 */
export function collapseKey(category: string, groupKey: string): string {
  return `${category}:${groupKey}`;
}

// ─────────────────────────────────────────────────────────────────────────────
// 2. 会话输入结构（class 承载 —— ArkTS 禁无类型对象字面量）
// ─────────────────────────────────────────────────────────────────────────────

/**
 * 分组/排序的输入条目。
 *
 * 字段与 web `SessionInfo`（`web/src/types/shared.ts:82-120`）**子集同构**：
 * 只保留分组/排序判定真正读到的字段。服务端下发的 `SessionItem`
 * （`entry/src/main/ets/core/types.ets:32`）字段较少，缺失字段保持默认值即可
 * （缺 `type/parentChatId` ⇒ 判不出 SubAgent ⇒ 视作主会话，与 web 对普通会话一致）。
 */
export class GroupSession {
  /** 会话 id（web `chatID`；服务端 `chat_id`）。 */
  chatId: string = '';
  /** 渠道（web 缺失时按 `'web'` 处理，见 sessionKey）。 */
  channel: string = '';
  /** 显示名（仅备用，分组/排序不读）。 */
  label: string = '';
  /** RFC3339 最后活跃时间 —— **时间分桶的唯一依据**（web `session-grouping.ts:149`）。 */
  lastActive: string = '';
  /** 服务端最后活跃纳秒时间戳（keyset 排序更精确）。 */
  lastActiveNs: number = 0;
  /** RFC3339 创建时间 —— 无 lastActive 时的排序回落键。 */
  createdAt: string = '';
  /** 服务端创建纳秒时间戳。 */
  createdAtNs: number = 0;
  /** 用户自定义排序（0 = 未设；>0 = 越小越靠前）。web `249-257`。 */
  sortOrder: number = 0;
  /** 服务端持久化置顶标记（`/api/chats/{id}/pin`）。 */
  pinned: boolean = false;
  /** 归档时间戳（>0 = 已归档）。 */
  archivedAt: number = 0;
  /** 是否在运行中（服务端 running 布尔）。 */
  running: boolean = false;
  /** 是否有活跃中的子代理后代（用于 Chrono-Stream `live` 桶）。 */
  hasActiveChild: boolean = false;
  /** 是否为合成占位父会话（无活跃子代理时过滤）。 */
  synthetic: boolean = false;
  /** 状态（`running`/`waiting_input`/`pending`/`unread`/`idle`/`error`）。web `98`。 */
  status: string = 'idle';
  /** 服务端持久化的工作目录（path 分组的首选依据）。web `112`。 */
  workDir: string = '';
  /** `'main'` / `'agent'`（`'agent'` ⇒ SubAgent）。web `22`。 */
  type: string = '';
  /** SubAgent 的父会话 id（有值 ⇒ SubAgent）。 */
  parentChatId: string = '';
  /** SubAgent 的父会话渠道。 */
  parentChannel: string = '';
  /** TUI 交互式 SubAgent 全键 `<parent-channel>:<parent-chat-id>/<role>[:instance]`。 */
  fullKey: string = '';
  /** 持久化的 agent tenant chatID（历史 SubAgent 行）。 */
  agentChatId: string = '';
  /** 是否历史遗留行（web `SessionGroup.tsx:181` 只对 SubAgent 渲染读它）。 */
  historical: boolean = false;
}

/** 一个分组（web `SessionGroup` `session-grouping.ts:195-198`）。 */
export class SessionGroup {
  /** 组键：path = 完整工作目录 / `__unset__`；time = 桶名；status = 状态名。 */
  key: string = '';
  /** 已排好序的组成员（**不含** SubAgent —— 它们由父行嵌套渲染）。 */
  sessions: GroupSession[] = [];
}

/** SubAgent 全键的解析结果（web `ParsedAgentChatID` `session-grouping.ts:33-38`）。 */
export class ParsedAgentChatID {
  parentChannel: string = '';
  parentChatID: string = '';
  role: string = '';
  instance: string = '';
}

// ─────────────────────────────────────────────────────────────────────────────
// 3. 会话身份 & SubAgent 判定（web `session-grouping.ts:13-62`）
// ─────────────────────────────────────────────────────────────────────────────

/** 会话唯一键 `channel:chatID`（web `13-15`；channel 缺失按 `'web'`）。 */
export function sessionKey(s: GroupSession): string {
  const ch: string = s.channel.length > 0 ? s.channel : 'web';
  return `${ch}:${s.chatId}`;
}

/** 两个会话是否同一个（web `17-19`）。 */
export function sameSession(a: GroupSession | undefined, b: GroupSession | undefined): boolean {
  if (a === undefined || b === undefined) {
    return false;
  }
  const ca: string = a.channel.length > 0 ? a.channel : 'web';
  const cb: string = b.channel.length > 0 ? b.channel : 'web';
  return ca === cb && a.chatId === b.chatId;
}

/**
 * 解析 TUI 交互式 SubAgent tenant 键 `<parent-channel>:<parent-chat-id>/<role>[:instance]`。
 *
 * web `47-62`：父 chatID 里可能含 `:` 和 `/`，所以**从最后一个 `/` 切**、
 * 父 channel **只按第一个 `:` 切**。解析不出返回 `undefined`（web 返回 null）。
 */
export function parseAgentChatID(chatID: string): ParsedAgentChatID | undefined {
  const slash: number = chatID.lastIndexOf('/');
  if (slash <= 0 || slash === chatID.length - 1) {
    return undefined;
  }
  const parent: string = chatID.substring(0, slash);
  const roleInstance: string = chatID.substring(slash + 1);
  const channelSep: number = parent.indexOf(':');
  if (channelSep <= 0 || channelSep === parent.length - 1) {
    return undefined;
  }
  const roleSep: number = roleInstance.lastIndexOf(':');
  const hasInstance: boolean = roleSep > 0 && roleSep < roleInstance.length - 1;
  const out: ParsedAgentChatID = new ParsedAgentChatID();
  out.parentChannel = parent.substring(0, channelSep);
  out.parentChatID = parent.substring(channelSep + 1);
  out.role = hasInstance ? roleInstance.substring(0, roleSep) : roleInstance;
  out.instance = hasInstance ? roleInstance.substring(roleSep + 1) : '';
  return out;
}

/** Web 子代理 chatID 形态（`<root>/<role>:<instance>`，非绝对路径）。web `22-29`。 */
export function isWebSubAgentChatID(chatID: string): boolean {
  if (chatID.length === 0 || chatID.startsWith('/')) {
    return false;
  }
  const slash: number = chatID.lastIndexOf('/');
  if (slash <= 0 || slash === chatID.length - 1) {
    return false;
  }
  const tail: string = chatID.substring(slash + 1);
  const colon: number = tail.indexOf(':');
  return colon > 0 && colon < tail.length - 1;
}

/** web `31-38` isInteractiveSubAgentTenant。 */
export function isInteractiveSubAgentTenant(channel: string | undefined, chatID: string): boolean {
  const ch: string = channel !== undefined && channel.length > 0 ? channel : 'web';
  if (ch === 'agent' || chatID.startsWith('agent:')) {
    return true;
  }
  if (ch === 'web' && isWebSubAgentChatID(chatID)) {
    return true;
  }
  if (parseAgentChatID(chatID) !== undefined) {
    return true;
  }
  const prefix: string = `${ch}:`;
  return chatID.startsWith(prefix) && chatID.substring(prefix.length).indexOf('/') >= 0;
}

/**
 * 是否 SubAgent 会话（web `21-23`）。SubAgent **不进主分组** —— 它们由父行
 * 嵌套渲染（web `SessionGroup.tsx:112` childrenForParent）。
 */
export function isSubAgentSession(s: GroupSession): boolean {
  if (s.type === 'agent') {
    return true;
  }
  if (s.parentChatId.length > 0) {
    return true;
  }
  const full: string = s.fullKey.length > 0 ? s.fullKey : (s.agentChatId.length > 0 ? s.agentChatId : s.chatId);
  return isInteractiveSubAgentTenant(s.channel, full);
}

// ─────────────────────────────────────────────────────────────────────────────
// 4. 分组键：time 桶 / status / path（web `93-161`）
// ─────────────────────────────────────────────────────────────────────────────

/** Chrono-Stream 固定时间桶顺序：web `session-grouping.ts:176` `TIME_BUCKETS`。 */
export const TIME_BUCKETS: string[] = ['live', 'pinned', 'today', 'yesterday', 'last7d', 'last30d', 'earlier'];
const TOP_CHRONO_HORIZONS: string[] = ['live', 'pinned', 'today', 'yesterday', 'last7d', 'last30d'];

/** 状态分组顺序（UI 直接遍历它保证稳定序）：web `173` `STATUS_ORDER`。 */
export const STATUS_ORDER: string[] = ['running', 'waiting_input', 'pending', 'unread', 'idle', 'error'];

/** 解析月份桶键 `month:YYYY-MM`（web `session-grouping.ts:181-185`）。 */
export class MonthBucketParts {
  year: string = '';
  month: string = '';
}

export function parseMonthBucketKey(key: string): MonthBucketParts | null {
  const m: RegExpExecArray | null = /^month:(\d{4})-(\d{2})$/.exec(key);
  if (m === null) {
    return null;
  }
  const out: MonthBucketParts = new MonthBucketParts();
  out.year = m[1];
  out.month = String(Number(m[2]));
  return out;
}

/** 是否属于进行中（`live` 桶）：running / waiting_input / pending / 存在活跃子代理（web `107-112`）。 */
export function isLiveActiveSession(s: GroupSession): boolean {
  if (s.running === true || s.status === 'running' || s.status === 'waiting_input' || s.status === 'pending') {
    return true;
  }
  return s.hasActiveChild === true;
}

/** 是否已置顶/标星（服务端 `pinned` / `sort_order > 0` 或客户端 `starredIds`；对齐 Go `session_catalog_callbacks.go:504` + Web `114-116`）。 */
export function isPinnedOrStarred(s: GroupSession, starredIds: string[]): boolean {
  return s.pinned === true || s.sortOrder > 0 || isStarred(starredIds, s);
}

/** 会话最近活跃时间戳（ms；web `session-grouping.ts:220-231`）。 */
export function sessionActiveEpochMs(s: GroupSession): number {
  if (s.lastActiveNs > 0) {
    return s.lastActiveNs / 1000000;
  }
  const activeMs: number = Date.parse(s.lastActive);
  if (!Number.isNaN(activeMs)) {
    return activeMs;
  }
  if (s.createdAtNs > 0) {
    return s.createdAtNs / 1000000;
  }
  const createdMs: number = Date.parse(s.createdAt);
  return Number.isNaN(createdMs) ? 0 : createdMs;
}

/**
 * 会话状态 ⇒ **语义取色 role**（渲染层用 `colorOf(p, role)` 解析成色值；空串 ⇒ **不画点**）。
 *
 * 权威基准 web `components/session/SessionItem.tsx`：
 *   · `STATUS_COLOR`（`:57-64`）= running `--status-running` / waiting·pending·unread `--status-waiting`
 *     / idle `--status-idle` / error `--status-error`；
 *   · `executing`（`:92-94`）= **`status !== 'waiting_input'`** 且（`running === true` ∨ `running` ∨ `pending`）
 *     —— ⚠️ 注释原文："a stale running flag must never light the spinner while the waiting dot is
 *     the truth" ⇒ **`waiting_input` 优先级最高**，陈旧 `running` 不许盖过"该你说话了"。
 *
 * 与 web 的**唯一有意差异**（原生克制，逐条可核）：
 *   · `idle` ⇒ **空串（不画点）**。web 给 idle 画一枚灰点（`--status-idle`）；31 行列表里 25+ 枚灰点
 *     只是噪点、不表意 ⇒ 原生只在"**需要注意力**"（等回答 / 跑着 / 失败）时占一个视觉锚点。
 *     前导槽 `MARKER_GUTTER` 本就恒宽占位（`state gutter` 测试）⇒ **标题竖轴不受影响**。
 *   · 未知状态 ⇒ 空串（web 走 `STATUS_COLOR[status]` ⇒ `undefined` 底色，等于不画）。
 */
export function sessionStatusRole(status: string | undefined, running: boolean): string {
  const s: string = status === undefined ? '' : status;
  // 等用户回答 —— **最高优先**（web `:92-94`：与 running 互斥，陈旧 running 不得覆盖）。
  if (s === 'waiting_input') { return 'statusWaiting'; }
  // 跑着（含服务端 `running` 布尔与 `pending` 队列态）—— web `executing` 同判据。
  if (running === true || s === 'running' || s === 'pending') { return 'statusRunning'; }
  if (s === 'error') { return 'statusError'; }
  if (s === 'unread') { return 'statusWaiting'; }
  // idle / 空 / 未知 ⇒ 不画点（见上方注释：原生克制，⛔ 别改成 statusIdle 灰点）。
  return '';
}

/**
 * Chrono-Stream 时间分桶（web `session-grouping.ts:187-218` `chronoTimeBucket`，本地时区）：
 *   1. `isLiveActiveSession(s)` ⇒ `'live'`
 *   2. `isPinnedOrStarred(s, starredIds)` ⇒ `'pinned'`
 *   3. `>= 今天 0 点` ⇒ `'today'`
 *   4. `>= 昨天 0 点` ⇒ `'yesterday'`
 *   5. `>= 7 天前 0 点` ⇒ `'last7d'`
 *   6. `>= 30 天前 0 点` ⇒ `'last30d'`
 *   7. 更早且有效时间 ⇒ `'month:YYYY-MM'`
 *   8. 无法解析时间 ⇒ `'earlier'`
 */
export function chronoTimeBucket(s: GroupSession, starredIds: string[] = [], nowMs?: number): string {
  if (isLiveActiveSession(s)) {
    return 'live';
  }
  if (isPinnedOrStarred(s, starredIds)) {
    return 'pinned';
  }
  const ts: number = sessionActiveEpochMs(s);
  if (ts <= 0) {
    return 'earlier';
  }
  const startOfToday: Date = nowMs !== undefined ? new Date(nowMs) : new Date();
  startOfToday.setHours(0, 0, 0, 0);
  if (ts >= startOfToday.getTime()) {
    return 'today';
  }
  const startOfYesterday: Date = new Date(startOfToday.getTime());
  startOfYesterday.setDate(startOfYesterday.getDate() - 1);
  if (ts >= startOfYesterday.getTime()) {
    return 'yesterday';
  }
  const startOf7d: Date = new Date(startOfToday.getTime());
  startOf7d.setDate(startOf7d.getDate() - 7);
  if (ts >= startOf7d.getTime()) {
    return 'last7d';
  }
  const startOf30d: Date = new Date(startOfToday.getTime());
  startOf30d.setDate(startOf30d.getDate() - 30);
  if (ts >= startOf30d.getTime()) {
    return 'last30d';
  }
  const dt: Date = new Date(ts);
  const year: number = dt.getFullYear();
  const mm: number = dt.getMonth() + 1;
  const monthStr: string = mm < 10 ? `0${mm}` : `${mm}`;
  return `month:${year}-${monthStr}`;
}

/** 兼容既有纯时间分桶签名（不考虑 live/pinned）。 */
export function timeBucket(lastActive: string): string {
  const ts: number = Date.parse(lastActive);
  if (Number.isNaN(ts)) {
    return 'earlier';
  }
  const now: Date = new Date(ts);
  const startOfToday: Date = new Date();
  startOfToday.setHours(0, 0, 0, 0);
  if (now.getTime() >= startOfToday.getTime()) {
    return 'today';
  }
  const startOfYesterday: Date = new Date(startOfToday.getTime());
  startOfYesterday.setDate(startOfYesterday.getDate() - 1);
  if (now.getTime() >= startOfYesterday.getTime()) {
    return 'yesterday';
  }
  return 'earlier';
}

/**
 * path 分组的组键（完整工作目录）。web `111-123` pathBucket：
 *   1. 优先用持久化的 `workDir`（`normalizeWorkDir` 去尾部斜杠）；
 *   2. 否则若是有父会话的 SubAgent ⇒ **继承父会话的 path 组**（递归）；
 *   3. 否则 CLI 会话从 chatID 里抽 `/path/to/workdir:session-name` 的目录部分；
 *   4. 都不行 ⇒ `__unset__`。
 */
export function pathBucket(s: GroupSession): string {
  const explicit: string = normalizeWorkDir(s.workDir);
  if (explicit.length > 0) {
    return explicit;
  }
  if (s.parentChatId.length > 0 && s.parentChannel.length > 0) {
    const parent: GroupSession = new GroupSession();
    parent.chatId = s.parentChatId;
    parent.channel = s.parentChannel;
    parent.workDir = '';
    return pathBucket(parent);
  }
  if (s.channel === 'cli') {
    const workDir: string = extractWorkDir(s.chatId);
    if (workDir.length > 0) {
      return normalizeWorkDir(workDir);
    }
  }
  return UNSET_WORK_PATH;
}

/** 从 CLI 风格 chatID `/path/to/workdir:session-name` 里抽工作目录（web `126-134`）。 */
export function extractWorkDir(chatID: string): string {
  const idx: number = chatID.lastIndexOf(':');
  const candidate: string = idx > 1 && idx < chatID.length - 1 ? chatID.substring(0, idx) : chatID;
  // 必须"像路径"：以 `/` 开头 / 盘符 `C:\` / 以 `~` 开头
  if (candidate.startsWith('/') || /^[A-Za-z]:[\\/]/.test(candidate) || candidate.startsWith('~')) {
    return candidate;
  }
  return '';
}

/** 去尾部斜杠（web `136-140` normalizeWorkDir；根目录本身不去）。 */
function normalizeWorkDir(path: string): string {
  const trimmed: string = path.trim();
  if (trimmed === '/' || /^[A-Za-z]:[\\/]$/.test(trimmed)) {
    return trimmed;
  }
  return trimmed.replace(/[\\/]+$/, '');
}

/** 单条会话 ⇒ 当前分类下的组键（web `119-133` sessionGroupKey）。 */
export function sessionGroupKey(
  s: GroupSession, category: string, starredIds: string[] = [], nowMs?: number,
): string {
  if (category === SESSION_CATEGORY_TIME) {
    return chronoTimeBucket(s, starredIds, nowMs);
  }
  if (category === SESSION_CATEGORY_STATUS) {
    return s.status;
  }
  return pathBucket(s);
}

// ─────────────────────────────────────────────────────────────────────────────
// 5. 排序（web `240-264` sortSessions）
// ─────────────────────────────────────────────────────────────────────────────

/**
 * 排序（1:1 对齐 web `session-grouping.ts:240-264`）：
 *   1. 过滤 SubAgent（`!isSubAgentSession`）及无活跃子代理的 synthetic 行；
 *   2. 置顶/星标优先；
 *   3. 自定义 sortOrder（>0 的按升序排在 0 之前）；
 *   4. **最近活跃时间降序**（`sessionActiveEpochMs` desc — 最新活跃的排最前面！）；
 *   5. `chatId` 升序兜底。
 */
export function sortSessions(sessions: GroupSession[], starredIds: string[]): GroupSession[] {
  const pool: GroupSession[] = [];
  for (let i = 0; i < sessions.length; i++) {
    const s: GroupSession = sessions[i];
    if (!isSubAgentSession(s) && (!s.synthetic || s.hasActiveChild)) {
      pool.push(s);
    }
  }
  return pool.sort((a: GroupSession, b: GroupSession): number => {
    const sa: number = isPinnedOrStarred(a, starredIds) ? 1 : 0;
    const sb: number = isPinnedOrStarred(b, starredIds) ? 1 : 0;
    if (sa !== sb) {
      return sb - sa;
    }
    const oa: number = a.sortOrder;
    const ob: number = b.sortOrder;
    if (oa > 0 && ob > 0) {
      if (oa !== ob) {
        return oa - ob;
      }
    } else if (oa > 0) {
      return -1;
    } else if (ob > 0) {
      return 1;
    }
    const ta: number = sessionActiveEpochMs(a);
    const tb: number = sessionActiveEpochMs(b);
    if (ta !== tb) {
      return tb - ta;
    }
    return a.chatId.localeCompare(b.chatId);
  });
}

function isStarred(starredIds: string[], s: GroupSession): boolean {
  const key: string = sessionKey(s);
  for (let i = 0; i < starredIds.length; i++) {
    const id: string = starredIds[i];
    if (id === key || id === s.chatId) {
      return true;
    }
    const colon: number = id.indexOf(':');
    if (colon > 0 && id.substring(colon + 1) === s.chatId) {
      return true;
    }
  }
  return false;
}

// ─────────────────────────────────────────────────────────────────────────────
// 6. 分组（web `200-236` groupSessions）
// ─────────────────────────────────────────────────────────────────────────────

/**
 * 分组 + 排序。**组间顺序**（web `200-207` 注释 + `222-234` 代码）：
 *   - `time`：`today → yesterday → earlier`（`TIME_BUCKETS` 过滤空桶）；
 *   - `status`：`STATUS_ORDER` 过滤空桶；
 *   - `path`：按**完整目录**字母序，`__unset__` **永远排最后**。
 *
 * **组内顺序**：完整排序（星标优先 → sortOrder → createdAt 升序）—— 所以星标项在
 * 自己组内也浮到顶部。SubAgent 被 `sortSessions` 过滤掉，不出现在任何组里。
 *
 * @param sessions   输入会话（会被排序，但不会就地改动；返回的是新数组）
 * @param category   分类（未知值按 `path` 处理，与 `normalizeSessionCategory` 安全回落一致）
 * @param starredIds 星标键（可省；默认无星标）
 */
export function groupSessions(
  sessions: GroupSession[], category: string, starredIds: string[] = [], nowMs?: number,
): SessionGroup[] {
  const cat: string = isSessionCategory(category) ? category : DEFAULT_SESSION_CATEGORY;
  const sorted: GroupSession[] = sortSessions(sessions, starredIds);
  const map: Map<string, GroupSession[]> = new Map<string, GroupSession[]>();
  for (let i = 0; i < sorted.length; i++) {
    const s: GroupSession = sorted[i];
    const key: string = sessionGroupKey(s, cat, starredIds, nowMs);
    const arr: GroupSession[] | undefined = map.get(key);
    if (arr !== undefined) {
      arr.push(s);
    } else {
      map.set(key, [s]);
    }
  }
  const out: SessionGroup[] = [];
  if (cat === SESSION_CATEGORY_STATUS) {
    for (let i = 0; i < STATUS_ORDER.length; i++) {
      pushIfPresent(out, map, STATUS_ORDER[i]);
    }
  } else if (cat === SESSION_CATEGORY_TIME) {
    for (let i = 0; i < TOP_CHRONO_HORIZONS.length; i++) {
      pushIfPresent(out, map, TOP_CHRONO_HORIZONS[i]);
    }
    const months: string[] = [];
    map.forEach((_v: GroupSession[], k: string) => {
      if (k.startsWith('month:')) {
        months.push(k);
      }
    });
    months.sort((a: string, b: string): number => b.localeCompare(a));
    for (let i = 0; i < months.length; i++) {
      pushIfPresent(out, map, months[i]);
    }
    pushIfPresent(out, map, 'earlier');
  } else {
    const keys: string[] = [];
    map.forEach((_v: GroupSession[], k: string) => {
      keys.push(k);
    });
    keys.sort((a: string, b: string): number => {
      if (a === UNSET_WORK_PATH) {
        return 1;
      }
      if (b === UNSET_WORK_PATH) {
        return -1;
      }
      return a.localeCompare(b);
    });
    for (let i = 0; i < keys.length; i++) {
      pushIfPresent(out, map, keys[i]);
    }
  }
  return out;
}

function pushIfPresent(out: SessionGroup[], map: Map<string, GroupSession[]>, key: string): void {
  const arr: GroupSession[] | undefined = map.get(key);
  if (arr === undefined) {
    return;
  }
  const g: SessionGroup = new SessionGroup();
  g.key = key;
  g.sessions = arr;
  out.push(g);
}

// ─────────────────────────────────────────────────────────────────────────────
// 7. 组标题文案（web `SessionGroup.tsx:184-208` groupTitle/basename/statusKey）
// ─────────────────────────────────────────────────────────────────────────────

/**
 * status 键 ⇒ i18n 键的映射（web `205-208` statusKey：`waiting_input → waiting`）。
 * 只在 `waiting_input` 上改写，其余原样。
 */
export function statusGroupKey(key: string): string {
  return key === 'waiting_input' ? 'waiting' : key;
}

/** 时间桶的中文标题（对齐 web Chrono-Stream `SessionGroup.tsx` + `i18n/zh-CN.ts`）。 */
export function timeBucketLabel(key: string): string {
  if (key === 'live') {
    return '进行中';
  }
  if (key === 'pinned') {
    return '置顶';
  }
  if (key === 'today') {
    return '今天';
  }
  if (key === 'yesterday') {
    return '昨天';
  }
  if (key === 'last7d') {
    return '近 7 天';
  }
  if (key === 'last30d') {
    return '近 30 天';
  }
  const mp: MonthBucketParts | null = parseMonthBucketKey(key);
  if (mp !== null) {
    return `${mp.year} 年 ${mp.month} 月`;
  }
  if (key === 'earlier') {
    return '更早';
  }
  return key;
}

/** 紧凑单行相对时间（对齐 web V5 `SessionItem` 单行尾注：`刚刚` / `5m` / `2h` / `3d` / `11/28`）。 */
export function compactRelativeTime(lastActive: string, nowMs: number): string {
  const ts: number = Date.parse(lastActive);
  if (Number.isNaN(ts)) {
    return '';
  }
  const diff: number = nowMs - ts;
  const min: number = Math.floor(diff / 60000);
  if (min < 1) {
    return t('刚刚');
  }
  if (min < 60) {
    return `${min}m`;
  }
  const hr: number = Math.floor(min / 60);
  if (hr < 24) {
    return `${hr}h`;
  }
  const day: number = Math.floor(hr / 24);
  if (day < 30) {
    return `${day}d`;
  }
  const d: Date = new Date(ts);
  return `${d.getMonth() + 1}/${d.getDate()}`;
}

/**
 * 会话行的「相对时间」标签（web `SessionItem.tsx:332-347 relativeTime` 的逐条移植）。
 *
 * 规则（与 web **逐字同源**，文案取 `i18n/zh-CN.ts:145-148`）：
 *   1. `Date.parse(lastActive)` 解析失败（NaN）⇒ `''`（**空串**，不是"刚刚" —— 缺时间不撒谎）；
 *   2. `diff < 1min`  ⇒ `'刚刚'`；
 *   3. `diff < 60min` ⇒ `'N 分钟前'`；
 *   4. `diff < 24h`   ⇒ `'N 小时前'`；
 *   5. `diff < 30d`   ⇒ `'N 天前'`；
 *   6. 否则           ⇒ 本地 `YYYY/M/D`（web 落 `toLocaleDateString`；原生端显式格式化 ⇒ 无 locale 依赖）。
 *
 * ⚠️ `nowMs` **必须注入**（⛔ 不读 `Date.now()`）：纯函数才好判据（web 靠真实时钟 ⇒ 不可测）。
 *    页面调用点传 `Date.now()`。
 * ⚠️ 未来时间（`diff < 0`，时钟漂移/服务端时区偏）⇒ 落 `'刚刚'`（与 `min < 1` 同支，⛔ 不吐负数）。
 */
export function relativeTimeLabel(lastActive: string, nowMs: number): string {
  const ts: number = Date.parse(lastActive);
  if (Number.isNaN(ts)) {
    return '';
  }
  const diff: number = nowMs - ts;
  const min: number = Math.floor(diff / 60000);
  if (min < 1) {
    return t('刚刚');
  }
  if (min < 60) {
    return t('{{n}} 分钟前').replace('{{n}}', String(min));
  }
  const hr: number = Math.floor(min / 60);
  if (hr < 24) {
    return t('{{n}} 小时前').replace('{{n}}', String(hr));
  }
  const day: number = Math.floor(hr / 24);
  if (day < 30) {
    return t('{{n}} 天前').replace('{{n}}', String(day));
  }
  const d: Date = new Date(ts);
  return `${d.getFullYear()}/${d.getMonth() + 1}/${d.getDate()}`;
}

/** 测试期内只读：`[from, from+count)` 是否全是 ASCII 数字（⛔ 不用 `Number.parseInt`：`'1a'` 会被吃成 `1`）。 */
function allDigits(a: string, from: number, count: number): boolean {
  for (let i = from; i < from + count; i++) {
    const c: number = a.charCodeAt(i);
    if (c < 48 || c > 57) {
      return false;
    }
  }
  return true;
}

/**
 * 「最后活跃」的**展示时间**（真机截图 `/tmp/s_status.jpeg` 抓到的细节缺陷，目标③「超越 web」）：
 * 状态面板把服务端原值**直出** ⇒ 用户看到机器时间戳 `2026-10-14T15:06:53+08:00`
 * （`T`、秒、时区偏移全裸奔；web `SessionInfo.tsx:175` 亦直出 ⇒ 这是"比 web 干净"的地方）。
 * ⇒ 归一成 Apple 风格的 `YYYY-MM-DD HH:mm`。
 * ⚠️ **保留原串里的墙钟时刻、不做时区换算**：服务端附带的偏移就是它的本地时间；换算成设备时区
 *    会让同一条会话在不同设备显示不同的「最后活跃」，反而更难核对。
 * ⛔ **fail-open**：形状不认识（纯日期/垃圾串/缺字段）⇒ **原样返回**（⛔ 不返回空串 ——
 *    面板会因此静默少一行；"格式不完美"远好过"信息缺失"）。
 */
export function formatLastActive(raw: string): string {
  const s: string = raw.trim();
  if (s.length < 16) {
    return s;
  }
  const shapeOk: boolean = s.charAt(4) === '-' && s.charAt(7) === '-'
    && (s.charAt(10) === 'T' || s.charAt(10) === ' ')
    && s.charAt(13) === ':'
    && allDigits(s, 0, 4) && allDigits(s, 5, 2) && allDigits(s, 8, 2)
    && allDigits(s, 11, 2) && allDigits(s, 14, 2);
  if (!shapeOk) {
    return s;
  }
  return `${s.substring(0, 10)} ${s.substring(11, 16)}`;
}

/** 状态组的中文标题（web `i18n/zh-CN.ts` session.status.*）。 */
export function statusGroupLabel(key: string): string {
  const k: string = statusGroupKey(key);
  if (k === 'running') {
    return '运行中';
  }
  if (k === 'waiting') {
    return '等待输入';
  }
  if (k === 'pending') {
    return '等待中';
  }
  if (k === 'unread') {
    return '未读';
  }
  if (k === 'idle') {
    return '空闲';
  }
  if (k === 'error') {
    return '异常';
  }
  return key;
}

/**
 * 目录末段（web `199-203` basename）：根目录（`/` 或 `C:\`）原样返回，否则取最后一个
 * `/` 或 `\` 之后的部分。
 */
export function basename(path: string): string {
  const trimmed: string = path.trim();
  if (trimmed === '/' || /^[A-Za-z]:[\\/]$/.test(trimmed)) {
    return trimmed;
  }
  const clean: string = trimmed.replace(/[\\/]+$/, '');
  if (clean.length === 0) {
    return trimmed;
  }
  const slash: number = Math.max(clean.lastIndexOf('/'), clean.lastIndexOf('\\'));
  return slash >= 0 ? clean.substring(slash + 1) : clean;
}

/**
 * 组标题（web `184-197` groupTitle，逐分支对应）：
 *   - `time`   → 今天/昨天/更早；
 *   - `status` → 运行中/…；
 *   - `path`   → `__unset__` ⇒「未设置工作路径」（web `i18n/zh-CN.ts:112`
 *                `session.unsetWorkPath`），否则目录末段（完整路径留给 tooltip 消歧 —— web
 *                `SessionGroup.tsx:82` 的 `title=` 属性）。
 */
export function groupTitle(key: string, category: string): string {
  if (category === SESSION_CATEGORY_TIME) {
    return t(timeBucketLabel(key));
  }
  if (category === SESSION_CATEGORY_STATUS) {
    return t(statusGroupLabel(key));
  }
  return key === UNSET_WORK_PATH ? t('未设置工作路径') : basename(key);
}

/** path 组的完整路径 tooltip（web `SessionGroup.tsx:82`：仅 path 分类且非 unset 时给出）。 */
export function pathGroupTooltip(key: string, category: string): string {
  return category === SESSION_CATEGORY_PATH && key !== UNSET_WORK_PATH ? key : '';
}

/** 分类的**界面标签**（web `SessionViewBar.tsx:23-31` labelForCategory + i18n `zh-CN.ts:105-107`）。 */
export function sessionCategoryLabel(category: string): string {
  if (category === SESSION_CATEGORY_TIME) {
    return t('时间');
  }
  if (category === SESSION_CATEGORY_STATUS) {
    return t('状态');
  }
  return t('项目');
}

// ─────────────────────────────────────────────────────────────────────────────
// 8. 接线层：后端会话行 ⇒ 分组输入（`pages/Index.ets` 抽屉列表用）
// ─────────────────────────────────────────────────────────────────────────────

/**
 * `GET /api/session-tree` 会话行的**完整后端形状**（snake_case = 服务端 JSON 原样）。
 *
 * ⛔ 为什么本模块要自己声明一份：本仓 `core/types.ets:33-39` 的 `SessionItem` 只声明了
 *   `chat_id/channel/label/last_active/running` **5 个字段**（该文件本波禁改），而
 *   `path`/`status` 分组需要的 `work_dir`/`status`，以及排序需要的
 *   `created_at`/`sort_order`、SubAgent 判定需要的 `type`/`parent_chat_id` **都由同一个 RPC 一起下发** ——
 *   权威结构见服务端 `channel/web/web.go:268-289`（`UserChatWithPreview` 的 json 标签），
 *   web 端亦从同一 RPC 取（`web/src/hooks/useSessionStore.ts:1028` POST `/api/session-tree`）。
 *   所以这不是"客户端私有改判"，而是**把同一份后端数据里已被声明之外的字段读出来**：
 *   每个字段都**原样直传**给 `GroupSession`，本模块不做任何语义改写。
 *
 * ⚠️ 除 `chat_id` 外全部可选：`SessionItem` → 本接口是**加宽**转换（目标多出的字段都可选，
 *   两个方向都成立），元素级 `as` 因此合法；字段缺失时按 web 的默认值语义回落
 *   （缺 `work_dir` ⇒ `__unset__` 组）。
 */
export interface SessionGroupRow {
  chat_id: string;
  channel?: string;
  label?: string;
  /** 服务端持久化的工作目录 —— path 分组的首选依据（web `session-grouping.ts:112`）。 */
  work_dir?: string;
  /** RFC3339 最后活跃 —— 时间分桶唯一依据（web `session-grouping.ts:149`）。 */
  last_active?: string;
  last_active_ns?: number;
  /** RFC3339 创建时间 —— 排序回落键。 */
  created_at?: string;
  created_at_ns?: number;
  /** 用户自定义排序（0/缺失 = 未设；越小越靠前）。 */
  sort_order?: number;
  /** 服务端置顶标记。 */
  pinned?: boolean;
  /** 归档时间戳。 */
  archived_at?: number;
  /** 是否合成占位行。 */
  synthetic?: boolean;
  /** 状态（`running`/`waiting_input`/`pending`/`unread`/`idle`/`error`）—— **服务端权威**。 */
  status?: string;
  /** `'agent'` ⇒ 历史 SubAgent 行（web `SessionInfo.type`）。 */
  type?: string;
  /** SubAgent 的父会话 id / 渠道（有值 ⇒ SubAgent）。 */
  parent_chat_id?: string;
  parent_channel?: string;
  /** TUI 交互式 SubAgent 全键。 */
  full_key?: string;
  /** 是否历史遗留行。 */
  historical?: boolean;
  /** 会话是否在跑（服务端会话树权威忙态）。 */
  running?: boolean;
  /** 子代理子节点（用于判断是否存在活跃子代理）。 */
  children?: SessionGroupRow[];
  /** 分支（fork/rewind）父会话信息（用于区分主会话分支与 SubAgent，web `useSessionStore.ts:604`）。 */
  fork_parent_chat_id?: string;
  fork_parent_channel?: string;
  fork_upto_history_id?: number;
  fork_kind?: string;
  lineage_depth?: number;
  role?: string;
  instance?: string;
}

function isLineageForkRow(r: SessionGroupRow): boolean {
  if (r.fork_kind !== undefined && r.fork_kind.length > 0) {
    return true;
  }
  if (r.fork_parent_chat_id !== undefined && r.fork_parent_chat_id.length > 0) {
    return true;
  }
  if (r.fork_upto_history_id !== undefined && r.fork_upto_history_id > 0) {
    return true;
  }
  if (r.lineage_depth !== undefined && r.lineage_depth > 0) {
    return true;
  }
  return false;
}

function isRawAgentRow(r: SessionGroupRow): boolean {
  const ch: string = r.channel !== undefined && r.channel.length > 0 ? r.channel : 'web';
  const full: string = r.full_key !== undefined && r.full_key.length > 0 ? r.full_key : r.chat_id;
  if (r.type === 'agent' || r.type === 'subagent' || ch === 'agent') {
    return true;
  }
  if ((r.role !== undefined && r.role.length > 0) || (r.instance !== undefined && r.instance.length > 0)) {
    return true;
  }
  if (parseAgentChatID(full) !== undefined) {
    return true;
  }
  if (ch === 'web' && isWebSubAgentChatID(r.chat_id)) {
    return true;
  }
  // 主会话（含 rewind/fork 产生的父子谱系）绝不是 SubAgent（对齐 Web `useSessionStore.ts:575-630`）
  if (r.type === 'main' || isLineageForkRow(r)) {
    return false;
  }
  return r.parent_chat_id !== undefined && r.parent_chat_id.length > 0;
}

function hasActiveChildRow(children: SessionGroupRow[] | undefined, depth: number = 0): boolean {
  if (children === undefined || children === null || depth > 8) {
    return false;
  }
  for (let i = 0; i < children.length; i++) {
    const c: SessionGroupRow = children[i];
    if (c.running === true || c.status === 'running' || c.status === 'waiting_input' || c.status === 'pending') {
      return true;
    }
    if (hasActiveChildRow(c.children, depth + 1)) {
      return true;
    }
  }
  return false;
}

/**
 * 后端行 ⇒ 分组输入（**只做字段搬运**，缺字段按默认值回落）。
 */
export function sessionRowToGroup(r: SessionGroupRow): GroupSession {
  const g: GroupSession = new GroupSession();
  const isAgent: boolean = isRawAgentRow(r);
  g.chatId = r.chat_id;
  g.channel = r.channel !== undefined ? r.channel : '';
  g.label = r.label !== undefined ? r.label : '';
  g.lastActive = r.last_active !== undefined ? r.last_active : '';
  g.lastActiveNs = r.last_active_ns !== undefined ? r.last_active_ns : 0;
  g.createdAt = r.created_at !== undefined ? r.created_at : '';
  g.createdAtNs = r.created_at_ns !== undefined ? r.created_at_ns : 0;
  g.sortOrder = r.sort_order !== undefined ? r.sort_order : 0;
  g.pinned = r.pinned === true;
  g.archivedAt = r.archived_at !== undefined ? r.archived_at : 0;
  g.running = r.running === true;
  g.hasActiveChild = hasActiveChildRow(r.children, 0);
  g.synthetic = r.synthetic === true;
  g.status = r.status !== undefined && r.status.length > 0 ? r.status : 'idle';
  g.workDir = r.work_dir !== undefined ? r.work_dir : '';
  g.type = isAgent ? 'agent' : (r.type !== undefined ? r.type : '');
  // 只有真正 SubAgent 行才保留 parentChatId；主会话的 fork/rewind parent_chat_id 不能触发 isSubAgentSession 过滤！
  g.parentChatId = isAgent && r.parent_chat_id !== undefined ? r.parent_chat_id : '';
  g.parentChannel = isAgent && r.parent_channel !== undefined ? r.parent_channel : '';
  g.fullKey = isAgent && r.full_key !== undefined ? r.full_key : '';
  g.historical = r.historical === true;
  return g;
}

/**
 * 抽屉列表的**唯一分组入口**：后端会话行 ⇒ 分组（组间/组内顺序见 `groupSessions`）。
 *
 * ⚠️ 为什么入参是 `SessionItem[]`（5 字段的欠声明类型）而不是 `SessionGroupRow[]`：
 *   页面手里的 `store.sessions` 就是这个类型（`core/types.ets` 本波禁改）。这里做**元素级加宽**
 *   转换读出同 RPC 已下发的其余字段（理由见 `SessionGroupRow` 注释）。
 *   —— 判据（分组键/排序）**全部**来自服务端字段，客户端不重新判定任何状态。
 */
export function groupSessionsFromItems(
  items: SessionItem[], category: string, starredIds: string[],
): SessionGroup[] {
  const rows: GroupSession[] = [];
  for (let i = 0; i < items.length; i++) {
    const r: SessionGroupRow = items[i] as SessionGroupRow;
    rows.push(sessionRowToGroup(r));
  }
  return groupSessions(rows, category, starredIds);
}

// ─────────────────────────────────────────────────────────────────────────────
// 9. 会话分组「全部折叠 / 全部展开」（web `SessionViewBar.tsx:34-79` +
//    `useSessionStore.ts:1241-1252` setGroupsCollapsed）
// ─────────────────────────────────────────────────────────────────────────────

/**
 * 「全部折叠 / 全部展开」控件的一体化结果（**判据与渲染同源**的唯一出口）。
 *
 * web 把同一份判据在两处展开（`SessionViewBar.tsx:35-38` + `:73`）：
 *   · `keys         = groupKeys.map((k) => collapseKey(category, k))`
 *   · `allCollapsed = keys.length > 0 && keys.every((k) => collapsedGroups.has(k))`
 *   · 按钮**图标/文案**由 `allCollapsed` 决定；点击动作 = `setGroupsCollapsed(keys, !allCollapsed)`
 * 原生化后**收进这一个纯函数**：组件只读 `plan.visible / allCollapsed / target / keys`，
 * ⛔ 不得在组件里再判一次（否则"图标显示展开、点的却是折叠"这类两套判据必会分叉）。
 */
export class CollapseAllPlan {
  /** 当前分类下所有分组的折叠键（`collapseKey(category, groupKey)` 形态；顺序同入参 groupKeys）。 */
  keys: string[] = [];
  /** 是否应显示该控件（web：`keys.length > 0` 才渲染按钮）。 */
  visible: boolean = false;
  /** 是否**全部**已折叠（web：`keys.length > 0 && every(∈ collapsed)`；**空集 ⇒ false**）。 */
  allCollapsed: boolean = false;
  /** 点击后的目标折叠态 = `!allCollapsed`（web：`setGroupsCollapsed(keys, !allCollapsed)`）。 */
  target: boolean = false;
}

/** 数组包含（纯函数；`core/*.ets` 用数组而非 `Set`，对齐 ArkUI 可观测数组语义）。 */
function includesStr(arr: string[], v: string): boolean {
  for (let i = 0; i < arr.length; i++) {
    if (arr[i] === v) {
      return true;
    }
  }
  return false;
}

/** 当前分类下所有分组的折叠键（web `SessionViewBar.tsx:35`）。 */
export function allCollapseKeys(category: string, groupKeys: string[]): string[] {
  const out: string[] = [];
  for (let i = 0; i < groupKeys.length; i++) {
    out.push(collapseKey(category, groupKeys[i]));
  }
  return out;
}

/**
 * 是否**全部**已折叠（web `SessionViewBar.tsx:35` 的 `allCollapsed`）。
 *
 * ⚠️ 边界：`keys` 为空 ⇒ **false**（不是 true）—— 空集若算"全部折叠"，空列表会显示"全部展开"，
 *    与 web 显式 `keys.length > 0 && …` 相悖。
 */
export function allGroupsCollapsed(keys: string[], collapsed: string[]): boolean {
  if (keys.length === 0) {
    return false;
  }
  for (let i = 0; i < keys.length; i++) {
    if (!includesStr(collapsed, keys[i])) {
      return false;
    }
  }
  return true;
}

/**
 * 折叠态**合成**：把 `keys` 全部并入（`collapsed=true`）或全部剔除（`false`）折叠集，返回**新数组**。
 *
 * 逐条对齐 web `useSessionStore.ts:1241-1252 setGroupsCollapsed`：
 *   · `keys` 为空 ⇒ **状态不变**（web `if (keys.length === 0) return`）⇒ 本函数返回内容相同的副本；
 *   · 并入：去重（web 用 `Set`），已在集里的键不重复追加，**新键按入参顺序追加在末尾**；
 *   · 剔除：不在集里的键是 **no-op**（web `Set.delete` 对不存在键无副作用）；
 *   · 顺序：保留原集顺序（web `[...next]` 保持 Set 插入序）。
 */
export function applyGroupsCollapsed(current: string[], keys: string[], collapsed: boolean): string[] {
  const out: string[] = [];
  if (collapsed) {
    for (let i = 0; i < current.length; i++) {
      out.push(current[i]);
    }
    for (let i = 0; i < keys.length; i++) {
      if (!includesStr(out, keys[i])) {
        out.push(keys[i]);
      }
    }
  } else {
    for (let i = 0; i < current.length; i++) {
      if (!includesStr(keys, current[i])) {
        out.push(current[i]);
      }
    }
  }
  return out;
}

/**
 * 「全部折叠 / 全部展开」的**唯一判据出口**（组件只消费它 ⇒ 判据与渲染同源）。
 *
 * @param category  当前分类（给组键加前缀 —— 见 `collapseKey`）。
 * @param groupKeys 当前分类下的**组键**（不含分类前缀；如 `groupSessions(...).map(g => g.key)`）。
 * @param collapsed 当前已折叠键集（`collapseKey` 形态）。
 */
export function collapseAllPlan(category: string, groupKeys: string[], collapsed: string[]): CollapseAllPlan {
  const plan: CollapseAllPlan = new CollapseAllPlan();
  plan.keys = allCollapseKeys(category, groupKeys);
  plan.visible = plan.keys.length > 0;
  plan.allCollapsed = allGroupsCollapsed(plan.keys, collapsed);
  plan.target = !plan.allCollapsed;
  return plan;
}
