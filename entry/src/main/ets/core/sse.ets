/**
 * SseClient —— xbot 的 SSE 事件流客户端（ArkTS 自研）。
 *
 * 为什么必须自研：**ArkTS 没有浏览器 `EventSource`**（`@kit.NetworkKit` 只提供
 * `http`/`rcp` 的流式接收）。服务端 `/api/sse`（`channel/web/web_sse.go`）的契约：
 *   · 必须带 `?chat_id=`；
 *   · 帧格式 `id:<seq>\nevent:<type>\ndata:<JSON>\n\n`，另有 `event: heartbeat`（15s）；
 *   · 断线重连用 `Last-Event-ID` **或** `?last_event_id=`（`sseResumeCursor`）；
 *   · 环形缓冲 512 条，淘汰时服务端发 `resync_required` ⇒ 客户端必须回退到
 *     `/api/history` 权威快照；
 *   · 响应可能带 `Content-Encoding: zstd|gzip`（按 Accept-Encoding 协商）——
 *     本客户端**不声明**这两个编码，让服务端回明文。
 */
import { http } from '@kit.NetworkKit';
import { recordSseFrame } from './sse_recorder';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
// SSE 录制器（纯逻辑；开关**默认关**，关闭时 push 立即返回 ⇒ 零额外开销）。
// 生产端在这里埋点，消费端是 components/SettingsDeveloper（同一 ES module 单例）。
import { sseRecorder, SSEE_EV_ERROR, SSEE_EV_OPEN, SSEE_EV_RECONNECT, SSEE_EV_STATE } from './sserec';

export type SseListener = (event: string, data: string) => void;

/**
 * 本客户端**强制**使用的 HTTP 协议（原生增强的诊断字段）。
 *
 * 取值依据：`openStream` 里 `usingProtocol: http.HttpProtocol.HTTP1_1` —— 这是「新建会话后一直在
 * 连接中」的**根因修复**（系统默认协商 HTTP/3，流式写回调在复用连接上 ~1s 崩
 * `errCode:2300023 / CURLE_WRITE_ERROR`）。⚠️ SDK 21 的 `requestInStream` **不返回**
 * `ConnectionExtraInfo.networkProtocolName`（那是 `@since 24`）⇒ 面板只能显示**请求协议**
 * 这个已知量（不是从响应里读回来的实测值，故字段名 `httpVer` 但语义 = "请求协议"）。
 */
export const SSE_REQUEST_PROTOCOL: string = 'HTTP/1.1';

// ── 强制探活的**判定层**（纯函数，无 `@ohos.*` 依赖 ⇒ 可脱机单测）──────────────
//
// 背景（真机契约）：`readTimeout: 0` ⇒ 连接被中间设备（NAT/运营商/系统）**静默掐死**时
// 客户端收不到 `dataEnd`，`dataEnd → scheduleReconnect` 那条路根本不会走 ⇒ 切后台再回
// 前台会出现"看着在连、其实早死了"（表现为消息不再更新）。因此需要页面在 `onPageShow`
// 调 `forceReconnect()`：**判定**（这里）与**动作**（客户端方法）分离，判定可测。

/**
 * 静默阈值：超过它没收到**任何**帧（含心跳）⇒ 认为底层连接已被静默掐死。
 *
 * 取值依据（不是拍的）：服务端心跳是 **15s**（见文件头契约）⇒ 45s = **连续 3 个心跳
 * 都没来**（容忍 2 个心跳的排队/调度抖动；真机切后台被冻结时静默会远超 45s，回前台
 * 必然触发）。取更小（如 20s）会把"后台 20s 但连接仍健康"的会话无谓掐断（多付一次
 * 重连 + 服务端重放 `sync_progress`）；取更大（如 60s）则回前台恢复更慢。
 */
export const SSE_SILENCE_THRESHOLD_MS: number = 45000;

/**
 * 强制探活的**节流窗口**：`onPageShow` 在快速切前后台时会连续触发。
 *
 * 取值依据：`scheduleReconnect` 的退避起步就是 1s（`1000 * 2^0`）⇒ 2s 窗口刚好覆盖
 * "上一次强制重连还没连上"的时段，避免连环拆连接（拆一次服务端就要多做一次订阅）。
 */
export const SSE_FORCE_RECONNECT_THROTTLE_MS: number = 2000;

/**
 * **自主看门狗**的巡检周期。
 *
 * 为什么要自主看门狗（2026-10-11 真机缺陷的根因）：`readTimeout: 0` ⇒ 连接被中间设备
 * **静默掐死**（没有 FIN/RST）时既不会有 `dataEnd`、也不会有 `err` ⇒ 客户端永远停在
 * `connecting`/`reconnecting`，界面**永久**显示"连接断开，正在重连…"，且**再也不重试**。
 * 权威基准（web `src/providers/sseConnection.ts:32,85-88,250-258`）正是用"**45s 半开看门狗**"
 * 兜住这件事，且**在 onerror 里也布防**（"onopen never fires ⇒ watchdog never armed"）。
 * 本类的看门狗等价于它，但由客户端自己周期性巡检（不依赖页面 `onPageShow`）。
 */
export const SSE_WATCHDOG_TICK_MS: number = 5000;

/**
 * 一次连接尝试的**挂死阈值**：超过它仍没收到任何帧（连心跳都没有）⇒ 判定这次尝试死了、重试。
 *
 * 取值依据：服务端心跳 **15s**（`channel/web/web_sse.go:24 sseHeartbeatInterval`）⇒ 健康连接
 * 最迟 ~15s 内必有第一帧；20s 覆盖"首个心跳 + 调度抖动"，同时比 `connectTimeout`(15s) 略长，
 * 因此**不会**与"TCP 层连接超时"打架（那种情况由 err 回调走既有退避）。
 */
export const SSE_ATTEMPT_STALL_MS: number = 20000;

/**
 * 退避计时器**迟到宽限**（ms）—— 判定"计时器是否真的在跑"。
 *
 * 为什么必须有它（2026-10-16 用户 P0「回前台永远卡在重新连接」，实测根因）：
 * `scheduleReconnect` 用 `setTimeout` 布防退避，并把 `reconnectTimer >= 0` 当作
 * "退避在跑"（`watchdogDecision` 的 `retryPending` 据此**一律 IDLE**，不许看门狗抢方向盘）。
 * 但**切后台时系统会挂起/丢弃 JS 定时器** ⇒ `reconnectTimer` 永远留在 `>= 0`（回调永不执行、
 * 也不复位）⇒ 看门狗**永久 IDLE**、`forceReconnect` 又因 `state !== 'open'` 早退 ⇒ **永久重连中**。
 * ⇒ 记录"这个计时器**本应**在何时触发"（`reconnectDueAt`），迟到超过本宽限即判定它已丢失
 * （`retryPending = false`）⇒ 看门狗/D RESTART 可接管。宽限覆盖"事件循环短暂繁忙"的合法迟到。
 */
export const SSE_RECONNECT_TIMER_GRACE_MS: number = 3000;

/**
 * 是否该**强制重连**（纯函数）。
 *
 * 只有"**看着已连上、但久无帧**"才值得动手：
 *   · `state !== 'open'`（`connecting`/`reconnecting`/`idle`）⇒ `false`：
 *     连接尝试或重连已在进行 ⇒ 动手只会造成**双连接**；
 *   · 无底层连接（`connected === false`）⇒ `false`：既有 `dataEnd` 路径会接手；
 *   · `lastFrameAtMs <= 0`（标记着已连上却从无帧记录 —— 异常态）⇒ `true`：
 *     无法证明它活着，恢复优先（节流兜住重复调用）。
 *
 * @param state          `idle` | `connecting` | `open` | `reconnecting`
 * @param connected      是否持有底层 `HttpRequest`
 * @param lastFrameAtMs  最后一帧（含心跳）到达时刻；`0` = 本次订阅以来从未收到
 * @param nowMs          当前时刻（**注入** ⇒ 可测）
 * @param silenceMs      静默阈值（**注入** ⇒ 可测）
 */
export function shouldForceReconnect(
  state: string,
  connected: boolean,
  lastFrameAtMs: number,
  nowMs: number,
  silenceMs: number,
): boolean {
  if (state !== 'open') {
    return false;
  }
  if (!connected) {
    return false;
  }
  if (lastFrameAtMs <= 0) {
    return true;
  }
  return nowMs - lastFrameAtMs >= silenceMs;
}

/**
 * 是否**抑制**这次强制重连（纯函数，节流）。
 * 从没强探活过（`lastForceAtMs <= 0`）⇒ 不抑制。
 */
export function shouldThrottleForceReconnect(
  nowMs: number,
  lastForceAtMs: number,
  throttleMs: number,
): boolean {
  if (lastForceAtMs <= 0) {
    return false;
  }
  return nowMs - lastForceAtMs < throttleMs;
}

/**
 * 拼事件流 URL（纯函数）。
 *
 * 为什么单独抽出来：**续传游标**（`last_event_id`）是"重连不丢事件"的唯一凭据 ——
 * 抽成纯函数后可以在脱机测试里直接钉死"带/不带游标"两种形态，不依赖真实运输层。
 *
 * @param lastEventId 空串 ⇒ 不带该 query（首次订阅）
 */
export function buildStreamUrl(
  baseUrl: string,
  chatId: string,
  channel: string,
  lastEventId: string,
): string {
  const base: string = baseUrl.replace(/\/+$/, '');
  let url: string = `${base}/api/sse?chat_id=${encodeURIComponent(chatId)}`
    + `&channel=${encodeURIComponent(channel)}`;
  if (lastEventId.length > 0) {
    url += `&last_event_id=${encodeURIComponent(lastEventId)}`;
  }
  return url;
}

/** 看门狗动作：一切正常，什么都不做。 */
export const WATCHDOG_IDLE: string = 'idle';
/** 看门狗动作：拆掉当前连接并走既有退避重连（半开连接 / 尝试挂死）。 */
export const WATCHDOG_RECONNECT: string = 'reconnect';
/** 看门狗动作：连接也没了、退避计时器也没了（异常态）⇒ 直接重开一次。 */
export const WATCHDOG_RESTART: string = 'restart';

// ── 失败分类（纯函数）：把「服务端明确拒绝」与「网络抖动」分开 ───────────────────
//
// 为什么必须有它（用户亲报缺陷「一直在连接中」的第二个面）：`requestInStream` 的**完成
// 回调对任何失败都走 `scheduleReconnect()`** ⇒ 若服务端**明确拒绝**（例如 `/api/sse` 对
// 未知/已删除会话回 404 `session not found`、对无权限回 403 `access denied`，见
// `channel/web/web_sse.go:68,216`），客户端会**无限重连**、界面**永久**显示
// 「连接断开，正在重连…」——用户看到的正是这个死循环（重连只会一直拿到同一个 4xx）。
// 这类"终态"必须**停止重连**并给出可解释的终态，而不是假装"网络不好、待会就好"。

/** 终态：服务端明确拒绝，重连没有意义（**不应**无限重试）。 */
export const SSE_OUTCOME_TERMINAL: string = 'terminal';
/** 瞬态：网络抖动 / 5xx / 超时 ⇒ 值得退避重试。 */
export const SSE_OUTCOME_TRANSIENT: string = 'transient';

/**
 * 终态下的连接状态。页面据此显示「可解释的终态」而不是「正在重连」。
 * （`pages/Index.ets` 的横幅判据当前只认 `connecting`/`reconnecting` ⇒ `failed`
 * 天然不再显示"正在重连"；页面若要显示终态文案需加一个分支，见交付报告。）
 */
export const SSE_STATE_FAILED: string = 'failed';

/**
 * 把一次流式请求的 HTTP 状态码归类为**终态**或**瞬态**（纯函数，可脱机单测）。
 *
 * 判据：**4xx（客户端错误）** = 服务端已"看懂并明确拒绝"⇒ 重试只会得到同一个答案 ⇒ 终态。
 * 两个例外按**瞬态**处理（重试有意义）：
 *   · `408 Request Timeout` —— 本请求超时，未必是持续拒绝；
 *   · `429 Too Many Requests` —— 限流，退避后可能恢复。
 * 其余（`0` = 无响应 / 网络层失败、`5xx` 服务端临时故障、`3xx`）一律**瞬态**。
 *
 * ⚠️ `401` 归终态，但它的语义由调用方**单独**路由（`onUnauthorized` → 退回登录），
 *    本函数只负责"要不要无限重连"这一个判据。
 *
 * @param httpCode 响应状态码（`0` = 未拿到响应）
 */
export function classifyStreamOutcome(httpCode: number): string {
  if (httpCode >= 400 && httpCode < 500 && httpCode !== 408 && httpCode !== 429) {
    return SSE_OUTCOME_TERMINAL;
  }
  return SSE_OUTCOME_TRANSIENT;
}

/**
 * 终态下给用户/日志的**可解释原因**（纯函数，绝不空手而归）。
 *
 * 取值依据：服务端 `/api/sse` 的拒绝语义（`channel/web/web_sse.go`）——
 *   · `404 session not found`（第 68-70 行 `isUnknownSession`：会话不存在/已删除）；
 *   · `403 access denied`（第 216-218 行 `canAccessSession`：无权访问）；
 *   · `400 chat_id is required` / `405 method not allowed`（参数/方法错误）；
 *   · `401 unauthorized`（会话失效，另走登录）。
 */
export function reasonForStreamStatus(httpCode: number): string {
  if (httpCode === 404) {
    return '会话不存在或已被删除';
  }
  if (httpCode === 403) {
    return '无权访问该会话';
  }
  if (httpCode === 400) {
    return '请求参数不合法';
  }
  if (httpCode === 405) {
    return '请求方法不被支持';
  }
  if (httpCode === 401) {
    return '登录已失效';
  }
  return `服务端拒绝连接（HTTP ${httpCode}）`;
}

/**
 * 看门狗的一次巡检决策（**纯函数**，可脱机单测）。
 *
 * 覆盖三种"没人管会永久卡住"的形态：
 *   ① `open` + 久无帧（≥ `silenceMs`）⇒ `reconnect`：半开连接（中间设备静默掐死，
 *      既无 `dataEnd` 也无 `err`）—— 这就是真机"永久显示正在重连"的那一类；
 *   ② `connecting`/`reconnecting` + 尝试已跑 ≥ `stallMs` 且**没有任何帧/错误**⇒ `reconnect`：
 *      尝试挂死（TCP 被中间设备接受但从不转发，`connectTimeout` 已过、`readTimeout:0` 永不超时）；
 *   ③ `connecting`/`reconnecting` + 既无底层连接、也无退避计时器 ⇒ `restart`（计时器丢失的异常态）。
 *
 * ⚠️ `retryPending === true`（退避计时器在跑）时**一律 IDLE**：不许和既有退避抢方向盘（否则重连风暴）。
 *
 * @param state        `idle` | `connecting` | `open` | `reconnecting`
 * @param reqHeld      是否持有底层 `HttpRequest`
 * @param attemptAtMs  本次尝试的开始时刻（`0` = 无尝试）
 * @param lastFrameAtMs 最后一帧到达时刻（`0` = 从未收到）
 * @param retryPending 退避计时器是否在跑
 */
export function watchdogDecision(
  state: string,
  reqHeld: boolean,
  attemptAtMs: number,
  lastFrameAtMs: number,
  nowMs: number,
  silenceMs: number,
  stallMs: number,
  retryPending: boolean,
): string {
  if (state === 'idle' || state === SSE_STATE_FAILED) {
    return WATCHDOG_IDLE; // 未订阅 / 服务端明确拒绝（终态）⇒ 不许看门狗再踢它重连
  }
  if (state === 'open') {
    if (!reqHeld) {
      return WATCHDOG_RECONNECT; // 自称已连上却没有连接（异常态）⇒ 立刻接管
    }
    return shouldForceReconnect(state, reqHeld, lastFrameAtMs, nowMs, silenceMs)
      ? WATCHDOG_RECONNECT
      : WATCHDOG_IDLE;
  }
  // connecting / reconnecting
  if (retryPending) {
    return WATCHDOG_IDLE; // 退避计时器在跑：交给它，别抢
  }
  if (!reqHeld) {
    return WATCHDOG_RESTART; // 无连接、无计时器 ⇒ 卡死态，直接重开
  }
  if (attemptAtMs > 0 && nowMs - attemptAtMs >= stallMs) {
    return WATCHDOG_RECONNECT;
  }
  return WATCHDOG_IDLE;
}

export class SseClient {
  private baseUrl: string = '';
  private req: http.HttpRequest | null = null;
  private stopped: boolean = true;
  private chatId: string = '';
  private channel: string = 'web';
  private cookie: string = '';
  private lastEventId: string = '';
  private buffer: string = '';
  private decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
  private retry: number = 0;
  private listener: SseListener | null = null;
  private reconnectTimer: number = -1;
  /**
   * 退避计时器**本应**触发时刻（`0` = 无计时器）。见 `SSE_RECONNECT_TIMER_GRACE_MS`：
   * 切后台挂起会丢计时器回调，靠它把"标志还在、其实早该响"识别出来 ⇒ 看门狗可接管。
   */
  private reconnectDueAt: number = 0;
  /** 最后一帧（含心跳）到达时刻 —— 强制探活的**静默判据**。0 = 本次订阅以来从未收到。 */
  private lastFrameAt: number = 0;
  /** 上次强制探活的发起时刻（节流用）。0 = 从未。 */
  private lastForceReconnectAt: number = 0;
  /** 本次连接尝试的开始时刻（`0` = 无尝试）—— 看门狗判"尝试是否挂死"用。 */
  private attemptAt: number = 0;
  /** 看门狗是否已布防（自续期的 `setTimeout`，避免依赖 `setInterval` 可用性）。 */
  private watchdogArmed: boolean = false;
  /** 看门狗下一次巡检的定时器句柄（`-1` = 无）。 */
  private watchdogTimer: number = -1;
  /** 看门狗下一次巡检本应触发的时刻（`0` = 无）；用于识破系统 Freeze 丢定时器。 */
  private watchdogDueAt: number = 0;
  /** 最近一次**终态**失败的可解释原因（页面可读；空串 = 无终态失败）。 */
  lastFailureReason: string = '';
  /** 动态 Cookie 提供者（避免服务端轮换 session cookie 后重连仍带旧值）。 */
  cookieProvider: (() => string) | null = null;

  constructor(baseUrl: string) {
    this.baseUrl = baseUrl.replace(/\/+$/, '');
  }

  /**
   * 连接状态：`idle` | `connecting` | `open` | `reconnecting`。
   * 界面据此显示「连接断开，正在重连…」——弱网下用户必须知道"消息会不会丢"。
   */
  state: string = 'idle';
  /** 401（会话失效）回调：停止重连并交给页面退回登录（重连只会一直 401）。 */
  onUnauthorized: () => void = () => {
  };
  /** 状态变化回调（页面订阅） */
  onState: (state: string) => void = (state: string) => {
  };

  private setState(next: string): void {
    if (this.state === next) {
      return;
    }
    const prev: string = this.state;
    this.state = next;
    // 录制埋点（原生增强）：状态快照 + （开关打开时）记一条生命周期事件。
    sseRecorder.status.state = next;
    // ⛔ 排障埋点（**必须**保留）：流"静默死掉"时**没有任何回调**（`readTimeout:0` ⇒ 无
    // `dataEnd`、无 `err`），而诊断面板的卡片在屏外（惰性构建 ⇒ `dumpLayout` 读不到）
    // ⇒ **这里是"流到底断没断"唯一的可观测点**（2026-10-14 实证：只有 hilog 拿得到）。
    console.debug(`xbot sse: 状态 ${prev}->${next}`);
    if (sseRecorder.isEnabled()) {
      sseRecorder.push(SSEE_EV_STATE, next, Date.now());
    }
    this.onState(next);
  }

  isOpen(): boolean {
    return this.req !== null;
  }

  /**
   * **自主看门狗**：布防一次周期巡检（自续期 `setTimeout`，不依赖 `setInterval` 可用性）。
   *
   * 为什么必须有它（真机 2026-10-11 缺陷根因）：`readTimeout: 0` ⇒ 中间设备（hdc 反向隧道/
   * NAT/系统）**静默**掐断长连接时，既没有 `dataEnd` 也没有 `err` ⇒ 客户端**永远**停在
   * `reconnecting`，界面永久显示"连接断开，正在重连…"，且**再也不重试**。权威基准 web
   * （`src/providers/sseConnection.ts:32,85-88,250-258`）用 45s 半开看门狗兜住同一件事。
   * 这里由客户端自己巡检（不依赖页面 `onPageShow` 调 `forceReconnect`）。
   */
  private armWatchdog(): void {
    if (this.watchdogArmed && this.watchdogTimer >= 0) {
      return;
    }
    this.watchdogArmed = true;
    this.scheduleWatchdogTick();
  }

  /** 强制换掉可能被系统 Freeze 挂起/丢弃的看门狗定时器（与页面 `restartPulse` 同源）。 */
  private rearmWatchdog(): void {
    if (this.stopped || this.state === 'idle' || this.state === SSE_STATE_FAILED) {
      return;
    }
    if (this.watchdogTimer >= 0) {
      clearTimeout(this.watchdogTimer);
      this.watchdogTimer = -1;
    }
    this.watchdogDueAt = 0;
    this.watchdogArmed = true;
    this.scheduleWatchdogTick();
  }

  /** 若看门狗定时器丢失或已逾期超过宽限期，立刻重新布防（防止后台冻结后看门狗永久死亡）。 */
  private ensureWatchdogAlive(nowMs: number): void {
    if (this.stopped || this.state === 'idle' || this.state === SSE_STATE_FAILED) {
      return;
    }
    const overdue: boolean = this.watchdogDueAt > 0
      && nowMs >= this.watchdogDueAt + SSE_RECONNECT_TIMER_GRACE_MS;
    if (!this.watchdogArmed || this.watchdogTimer < 0 || overdue) {
      this.rearmWatchdog();
    }
  }

  /** 停表（`close()` 时调用；避免切会话/退出后仍有定时器在跑）。 */
  private stopWatchdog(): void {
    this.watchdogArmed = false;
    this.watchdogDueAt = 0;
    if (this.watchdogTimer >= 0) {
      clearTimeout(this.watchdogTimer);
      this.watchdogTimer = -1;
    }
  }

  private scheduleWatchdogTick(): void {
    if (!this.watchdogArmed) {
      return;
    }
    if (this.watchdogTimer >= 0) {
      clearTimeout(this.watchdogTimer);
      this.watchdogTimer = -1;
    }
    this.watchdogDueAt = Date.now() + SSE_WATCHDOG_TICK_MS;
    this.watchdogTimer = setTimeout(() => {
      this.watchdogTimer = -1;
      this.watchdogDueAt = 0;
      this.watchdogTick(Date.now());
      if (this.watchdogArmed) {
        this.scheduleWatchdogTick(); // 自续期：一次巡检后安排下一次
      }
    }, SSE_WATCHDOG_TICK_MS);
  }

  /**
   * 巡检一次并按纯函数结论动作（判定在 `watchdogDecision`，这里只做副作用 + 不抛）。
   * @param nowMs 注入的当前时刻（脱机测试/页面可显式驱动；真实巡检传 `Date.now()`）
   * @returns 实际采取的动作（`WATCHDOG_IDLE`/`WATCHDOG_RECONNECT`/`WATCHDOG_RESTART`）
   */
  /**
   * 退避计时器是否**真的**在跑。
   *
   * ⛔ 判据**必须**含到期时刻（不是只看 `reconnectTimer >= 0`）：切后台挂起会丢 `setTimeout`
   *    回调 ⇒ 标志永远留在 `>= 0`。若只看标志，`watchdogDecision` 的 `retryPending` 恒真 ⇒
   *    看门狗**永久 IDLE**、`forceReconnect` 又因 `state !== 'open'` 早退 ⇒ **永久"重新连接中"**
   *    （用户 2026-10-16 P0）。迟到超过 `SSE_RECONNECT_TIMER_GRACE_MS` ⇒ 视为已丢失（可被接管）。
   */
  private retryPending(nowMs: number): boolean {
    if (this.reconnectTimer < 0) {
      return false;
    }
    if (this.reconnectDueAt <= 0) {
      return true;
    }
    return nowMs < this.reconnectDueAt + SSE_RECONNECT_TIMER_GRACE_MS;
  }

  probeNow(nowMs: number): string {
    try {
      if (this.stopped) {
        this.stopWatchdog();
        return WATCHDOG_IDLE;
      }
      this.ensureWatchdogAlive(nowMs);
      const action: string = watchdogDecision(
        this.state,
        this.req !== null,
        this.attemptAt,
        this.lastFrameAt,
        nowMs,
        SSE_SILENCE_THRESHOLD_MS,
        SSE_ATTEMPT_STALL_MS,
        this.retryPending(nowMs),
      );
      if (action !== WATCHDOG_IDLE) {
        // ⛔ 排障埋点（**必须**保留）：看门狗是"流静默死掉"时**唯一**的被动接管者
        // ⇒ 它动了手却无日志的话，界面上只能看到"突然开始重连"，无从归因。
        console.debug(`xbot sse: watchdog ${action} state=${this.state} 帧龄=${nowMs - this.lastFrameAt}ms`);
      }
      if (action === WATCHDOG_RECONNECT) {
        this.scheduleReconnect();
      } else if (action === WATCHDOG_RESTART) {
        this.openStream();
      }
      return action;
    } catch (e) {
      const err: Error = e as Error;
      console.warn(`xbot sse: watchdog 失败（已忽略）: ${err.message}`);
      return WATCHDOG_IDLE;
    }
  }

  /**
   * 回前台即时恢复（专治系统 Freeze 丢掉退避定时器与看门狗定时器导致“永远卡在重连态”）：
   *   1. 无条件重建看门狗定时器（防止冻结前注册的 `setTimeout` 句柄失效）；
   *   2. 若当前正停在 `reconnecting`（退避等待中或定时器已被系统丢弃），清零退避并立刻重连；
   *   3. 若停在 `connecting` 且已持续 ≥3s（大概率是冻结前挂死的旧 socket），拆掉旧连接立刻重开。
   */
  resumeFromForeground(nowMs: number = Date.now()): boolean {
    try {
      if (this.stopped || this.state === 'idle' || this.state === SSE_STATE_FAILED) {
        return false;
      }
      this.rearmWatchdog();
      if (this.state === 'reconnecting') {
        if (this.reconnectTimer >= 0) {
          clearTimeout(this.reconnectTimer);
          this.reconnectTimer = -1;
        }
        this.reconnectDueAt = 0;
        this.retry = 0;
        this.releaseReq();
        this.openStream();
        return true;
      }
      if (this.state === 'connecting' && this.attemptAt > 0 && nowMs - this.attemptAt >= 3000) {
        this.retry = 0;
        this.releaseReq();
        this.openStream();
        return true;
      }
      return false;
    } catch (e) {
      const err: Error = e as Error;
      console.warn(`xbot sse: resumeFromForeground 失败（已忽略）: ${err.message}`);
      return false;
    }
  }

  /**
   * 显式立即重连（用户点击横幅「重试」出口）：
   * 支持 `reconnecting` / `connecting` / `failed` / `open` 全部状态，清零退避并立刻拉起新流。
   */
  retryNow(): boolean {
    try {
      if (this.chatId.length === 0 || this.listener === null) {
        return false;
      }
      this.stopped = false;
      this.retry = 0;
      this.lastFailureReason = '';
      if (this.reconnectTimer >= 0) {
        clearTimeout(this.reconnectTimer);
        this.reconnectTimer = -1;
      }
      this.reconnectDueAt = 0;
      this.releaseReq();
      this.rearmWatchdog();
      this.openStream();
      return true;
    } catch (e) {
      const err: Error = e as Error;
      console.warn(`xbot sse: retryNow 失败（已忽略）: ${err.message}`);
      return false;
    }
  }

  /** 巡检（内部定时器用）。 */
  private watchdogTick(nowMs: number): void {
    this.probeNow(nowMs);
  }

  /**
   * 强制探活 / 重连 —— 供页面在 `onPageShow`（回前台）调用。
   *
   * 解决什么：`readTimeout: 0` ⇒ 连接被静默掐死时**收不到 `dataEnd`**，只看状态会一直
   * 以为"还连着"（消息不再更新）。这里用一个"久无帧"的判据主动拆掉旧连接重连。
   *
   * 语义（三条硬约束）：
   *   · **续传**：复用既有 `scheduleReconnect()` ⇒ `openStream()` 会带上 `last_event_id`
   *     （不丢事件、不清会话状态；本方法**不碰** `lastEventId`）；
   *   · **幂等**：`connecting`/`reconnecting`/`idle` 一律不动手（见 `shouldForceReconnect`）
   *     ⇒ 不可能产生双连接；
   *   · **静默**：任何异常只记日志并返回 false（探活是旁路，绝不影响聊天主链路）。
   *
   * 不改 `dataEnd` 既有行为（那条路仍然照旧退避重连）。
   *
   * @param nowMs 当前时刻（**可注入** ⇒ 脱机单测能模拟"静默很久"）
   * @returns 是否**真的发起**了强制重连
   */
  forceReconnect(nowMs: number = Date.now()): boolean {
    try {
      if (this.stopped || this.state === 'idle') {
        return false;
      }
      if (shouldThrottleForceReconnect(nowMs, this.lastForceReconnectAt, SSE_FORCE_RECONNECT_THROTTLE_MS)) {
        return false;
      }
      if (!shouldForceReconnect(this.state, this.req !== null, this.lastFrameAt, nowMs, SSE_SILENCE_THRESHOLD_MS)) {
        return false;
      }
      this.lastForceReconnectAt = nowMs;
      // 显式动作不继承退避：一次性把它归零，让 scheduleReconnect 从 1s 起步（而不是等满 15s）。
      this.retry = 0;
      this.scheduleReconnect();
      return true;
    } catch (e) {
      const err: Error = e as Error;
      console.warn(`xbot sse: forceReconnect 失败（已忽略）: ${err.message}`);
      return false;
    }
  }

  /** 订阅（chatId 变化时必须重新订阅 —— 服务端按 route 单订阅）。 */
  connect(chatId: string, channel: string, cookie: string, listener: SseListener): void {
    // ⛔ **换会话必须复位续传游标**：`lastEventId` 是**上一个 chat/channel** 的
    //   水位；带旧游标去订阅新会话会被服务端当成"从 k 之后续传" ⇒ 新会话更早的
    //   事件被跳过（或错放）。旧实现只 close 不清游标（真机症状：切会话后迭代缺段）。
    const targetChanged: boolean = this.chatId !== chatId || this.channel !== channel;
    this.close();
    if (targetChanged) {
      this.lastEventId = '';
    }
    this.chatId = chatId;
    this.channel = channel;
    this.cookie = cookie;
    this.listener = listener;
    this.stopped = false;
    this.retry = 0;
    // 新订阅 ⇒ 探活计时从零开始（旧订阅的帧时刻/强探活时刻不属于它）
    this.lastFrameAt = 0;
    this.lastForceReconnectAt = 0;
    this.attemptAt = 0;
    this.lastFailureReason = '';
    // 录制状态：新订阅 ⇒ 状态快照归零（协议/计数/错误码；`httpVer` 是"请求协议"已知量）
    sseRecorder.status.httpVer = SSE_REQUEST_PROTOCOL;
    sseRecorder.status.attemptCount = 0;
    sseRecorder.status.reconnectCount = 0;
    sseRecorder.status.frameCount = 0;
    sseRecorder.status.connectedAtMs = 0;
    sseRecorder.status.lastFrameAtMs = 0;
    sseRecorder.status.lastErrCode = 0;
    sseRecorder.status.lastRespCode = 0;
    // 自主看门狗：只要订阅着就周期巡检（半开连接 / 尝试挂死 / 计时器丢失三种卡死态）
    this.armWatchdog();
    this.setState('connecting');
    this.openStream();
  }

  close(): void {
    this.stopped = true;
    this.setState('idle');
    this.stopWatchdog();
    this.attemptAt = 0;
    if (this.reconnectTimer >= 0) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = -1;
    }
    this.reconnectDueAt = 0;
    if (this.req !== null) {
      const r: http.HttpRequest = this.req;
      this.req = null;
      r.off('dataReceive');
      r.off('dataEnd');
      r.off('headersReceive');
      r.destroy();
    }
  }

  /** 包装：把 `openStreamRaw` 的**同步抛错**转成退避重连（否则 `state` 停在 `reconnecting` ⇒ 永久卡）。 */
  private openStream(): void {
    if (this.stopped) {
      return;
    }
    // ⛔ 每次尝试都显式回到 `connecting`：`openStream` 被 timer 回调 / 看门狗 RESTART 调用时
    //    `state` 可能仍是 `reconnecting`；若本轮请求同步抛错，就永远停在 `reconnecting`
    //    （用户 2026-10-16 P0「永久卡在重新连接」的第二处死点）。
    this.setState('connecting');
    try {
      this.openStreamRaw();
    } catch (e) {
      console.warn(`xbot sse: openStream 抛错（转退避重连）: ${(e as Error).message}`);
      this.scheduleReconnect();
    }
  }

  private openStreamRaw(): void {
    if (this.stopped) {
      return;
    }
    // 防止残留旧请求句柄未释放造成双连接/幽灵回调
    this.releaseReq();
    this.ensureWatchdogAlive(Date.now());
    const req: http.HttpRequest = http.createHttp();
    this.req = req;
    this.buffer = '';
    // 本次尝试的开始时刻（看门狗据此判"尝试挂死"：TCP 被中间设备接受却永不转发时，
    // connectTimeout 已过、readTimeout:0 永不超时 ⇒ 只有这里能救）
    this.attemptAt = Date.now();
    // 录制状态：本次是一次连接尝试（面板显示"已尝试 N 次"）
    sseRecorder.status.attemptCount += 1;
    // 排障埋点：每次尝试一行（含是否带续传游标）—— 重连风暴/游标丢失一眼可辨。
    console.debug(`xbot sse: 发起尝试 #${sseRecorder.status.attemptCount} 续传=${this.lastEventId === '' ? '无' : this.lastEventId}`);
    // 续传游标由**纯函数**拼（`buildStreamUrl`）⇒ 脱机测试能直接钉死"带/不带 last_event_id"
    const url: string = buildStreamUrl(this.baseUrl, this.chatId, this.channel, this.lastEventId);
    if (sseRecorder.isEnabled()) {
      // url 只含 chat_id/channel/last_event_id（无凭据；Cookie 在 header 里，不进这个 url）——原样记
      sseRecorder.push(SSEE_EV_OPEN, url, Date.now());
    }

    req.on('dataReceive', (chunk: ArrayBuffer) => {
      // ⛔ 身份守卫：旧请求的迟到帧绝不能污染新连接
      if (this.stopped || this.req !== req) {
        return;
      }
      // 最后一帧（含心跳）到达时刻 —— 强制探活的静默判据（只记录时刻，不改解析语义）
      const now: number = Date.now();
      this.lastFrameAt = now;
      sseRecorder.status.lastFrameAtMs = now;
      if (sseRecorder.status.connectedAtMs === 0) {
        sseRecorder.status.connectedAtMs = now; // 首次收到帧 = 连上了
      }
      // 收到第一帧即视为已连上（心跳也算）
      this.setState('open');
      this.retry = 0;
      const text: string = this.decoder.decodeToString(new Uint8Array(chunk), { stream: true });
      this.buffer += text;
      this.drain();
    });
    req.on('dataEnd', () => {
      // ⛔ 身份守卫：已被替换/销毁的旧连接不得误杀新连接
      if (this.stopped || this.req !== req) {
        return;
      }
      // 服务端关闭（重启/网络切换）→ 退避重连
      console.debug('xbot sse: dataEnd（服务端关闭）');
      this.scheduleReconnect();
    });

    const freshCookie: string = this.cookieProvider !== null ? this.cookieProvider() : this.cookie;
    const cookieToSend: string = freshCookie.length > 0 ? freshCookie : this.cookie;
    const headers: Record<string, string> = {
      'Accept': 'text/event-stream',
      // 刻意不声明 zstd/gzip：避免客户端解压负担（服务端按 Accept-Encoding 协商）
      'Accept-Encoding': 'identity',
      'Cookie': cookieToSend,
    };
    req.requestInStream(url, {
      method: http.RequestMethod.GET,
      header: headers,
      connectTimeout: 15000,
      readTimeout: 0,
      // ⚠️ 强制 HTTP/1.1 —— 用户亲报缺陷「新建会话后一直在连接中」的**根因修复**：
      // 不指定时系统默认协商到 **HTTP/3(QUIC)**，而本模块的**流式写回调**在复用连接上
      // ~1 秒即崩：hilog `http_exec.cpp:741 CURLcode result 23`（= CURLE_WRITE_ERROR）+
      // `isStream:true, errCode:2300023, RespCode:200, httpVer:3, reuse:1`，`size:407`
      // （刚收到一小段就写失败）⇒ SSE 每 ~1s 断一次、界面**永久**「连接断开，正在重连…」。
      // 判别实验（curl 对同一远程服务端，三种 Accept-Encoding）：identity/gzip/zstd 在
      // HTTP/2 下**都能持续收流 20s+** ⇒ 服务端与压缩都无辜，问题锁定在**客户端 h3 流式路径**。
      // SSE 是长连接、不需要多路复用 ⇒ 取最稳的 h1.1（h2 在本模块有已知 framing 缺陷，见
      // SDK 的 2300016，且无收益）。
      usingProtocol: http.HttpProtocol.HTTP1_1,
    }, (err: BusinessError, code: number) => {
      // ⛔ 身份守卫（根治自杀重连死循环）：旧 req1 销毁后异步抛出的 CURLcode 28 / abort 回调
      //    绝不能触发 scheduleReconnect() 把已经建好的 req2 掐死！
      if (this.stopped || this.req !== req) {
        return;
      }
      // 录制状态：留下本次尝试的**错误码 / 响应码**（原生增强，排障核心 —— 对应 hilog 里
      // 的 `errCode:2300023, RespCode:200`；面板一眼可见，不必再抓日志）
      const errCode: number = err !== undefined && err !== null ? err.code : 0;
      sseRecorder.status.lastErrCode = errCode;
      sseRecorder.status.lastRespCode = code;
      // ⛔ 排障埋点（**必须**保留）：见 `setState` 处的理由 —— 流失败若不留日志，
      // 界面只会显示"正在重连…"，**无法区分**是 h3 写崩（2300023）、被拒（4xx）还是
      // 中间设备静默掐断（本行只会以 code=0 errCode=0 的形态出现）。
      console.debug(`xbot sse: 尝试结束 code=${code} errCode=${errCode}`);
      if (sseRecorder.isEnabled()) {
        sseRecorder.push(SSEE_EV_ERROR, `code=${code} errCode=${errCode}`, Date.now());
      }
      // ① 会话失效：交给页面退回登录（重连只会一直 401）
      if (code === 401) {
        this.stopped = true;
        this.stopWatchdog();
        this.releaseReq();
        this.lastFailureReason = reasonForStreamStatus(code);
        this.setState(SSE_STATE_FAILED);
        this.onUnauthorized();
        return;
      }
      // ② 服务端**明确拒绝**（4xx，如 404 session not found / 403 access denied）⇒ 终态：
      //    停止无限重连，并留下可解释的终态（否则界面永久"正在重连…"）。
      if (classifyStreamOutcome(code) === SSE_OUTCOME_TERMINAL) {
        this.stopped = true;
        this.stopWatchdog();
        this.releaseReq();
        this.lastFailureReason = reasonForStreamStatus(code);
        this.setState(SSE_STATE_FAILED);
        console.warn(`xbot sse: 服务端拒绝流式连接（终态，停止重连）：${this.lastFailureReason}`);
        return;
      }
      // ③ 瞬态（网络抖动 / 5xx(err=null!) / 429 / 408 / 超时 / 无 dataEnd 正常 EOF）⇒ 一律退避重连
      this.scheduleReconnect();
    });
  }

  /** 拆掉并释放当前底层连接（终态时用；与 close() 里的清理同形）。 */
  private releaseReq(): void {
    if (this.req === null) {
      return;
    }
    const r: http.HttpRequest = this.req;
    this.req = null;
    r.off('dataReceive');
    r.off('dataEnd');
    r.off('headersReceive');
    r.destroy();
  }

  private scheduleReconnect(): void {
    if (this.stopped) {
      return;
    }
    this.ensureWatchdogAlive(Date.now());
    // 录制状态：进入重连（面板显示"重连 N 次" —— 弱网/半开连接的直接证据）
    sseRecorder.status.reconnectCount += 1;
    if (sseRecorder.isEnabled()) {
      sseRecorder.push(SSEE_EV_RECONNECT, `retry=${Math.min(this.retry + 1, 6)}`, Date.now());
    }
    this.setState('reconnecting');
    this.releaseReq();
    this.retry = Math.min(this.retry + 1, 6);
    const delay: number = Math.min(1000 * Math.pow(2, this.retry - 1), 15000);
    if (this.reconnectTimer >= 0) {
      clearTimeout(this.reconnectTimer);
    }
    this.reconnectDueAt = Date.now() + delay;
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = -1;
      this.reconnectDueAt = 0;
      this.openStream();
    }, delay);
  }

  /** 解析缓冲区里完整的 SSE 帧（`\n\n` 分隔）。 */
  private drain(): void {
    for (;;) {
      const idx: number = this.buffer.indexOf('\n\n');
      if (idx < 0) {
        return;
      }
      const block: string = this.buffer.substring(0, idx);
      this.buffer = this.buffer.substring(idx + 2);
      this.dispatch(block);
    }
  }

  private dispatch(block: string): void {
    // ⛔ 全量录制（用户要求「一个不漏」）：在**解析之前**落盘原始帧，含心跳/控制帧。
    recordSseFrame(`${this.baseUrl}|${this.channel}|${this.chatId}`, block);
    const lines: string[] = block.split('\n');
    let event: string = 'message';
    let data: string = '';
    for (let i = 0; i < lines.length; i++) {
      const line: string = lines[i];
      if (line.length === 0 || line.startsWith(':')) {
        continue;
      }
      const colon: number = line.indexOf(':');
      const field: string = colon >= 0 ? line.substring(0, colon) : line;
      let value: string = colon >= 0 ? line.substring(colon + 1) : '';
      if (value.startsWith(' ')) {
        value = value.substring(1);
      }
      if (field === 'event') {
        event = value;
      } else if (field === 'data') {
        data = data.length === 0 ? value : `${data}\n${value}`;
      } else if (field === 'id') {
        this.lastEventId = value;
      }
    }
    if (data.length === 0) {
      return; // 纯注释/心跳保活块
    }
    // 录制埋点：一帧真实事件（`data` 已在 push 内部脱敏 —— 安全红线）
    if (sseRecorder.isEnabled()) {
      sseRecorder.status.frameCount += 1;
      sseRecorder.push(event, data, Date.now());
    }
    const cb: SseListener | null = this.listener;
    if (cb !== null) {
      cb(event, data);
    }
  }
}
