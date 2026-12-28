/**
 * core/notification.ts — Pure TS contract & helpers for unified system/async
 * notification events (`xbot.notification/v1`).
 *
 * Shared across core/*.ts, core/*.ets, and components/SystemEventCard.ets
 * (zero ArkUI / @ohos imports; strict ArkTS compatible — no `is` predicates,
 * no object-literal type annotations, explicit field reads).
 */

export const NOTIFICATION_SCHEMA: string = 'xbot.notification/v1';

export type NotificationKind =
  | 'bg_task'
  | 'subagent'
  | 'cron'
  | 'interrupt'
  | 'async'
  | 'delivered'
  | 'structured'
  | 'pre_turn_end'
  | 'loop'
  | 'cancel'
  | 'restart'
  | 'system_reminder'
  | 'dynamic_context'
  | 'auto_retry'
  | 'llm_error'
  | 'truncated'
  | 'compaction'
  | 'ask_answer';

export type NotificationStatusTone = 'success' | 'error' | 'warning' | 'neutral';

export interface NotificationItem {
  readonly kind: NotificationKind;
  readonly id?: string;
  readonly title?: string;
  readonly task?: string;
  readonly role?: string;
  readonly instance?: string;
  readonly status?: string;
  readonly exit_code?: number;
  readonly elapsed_ms?: number;
  readonly source?: string;
  readonly message?: string;
  readonly output?: string;
  readonly error?: string;
  readonly selected?: readonly string[];
  readonly note?: string;
  readonly mode?: string;
}

export interface NotificationEnvelope {
  readonly schema: string;
  readonly hidden?: boolean;
  readonly items: readonly NotificationItem[];
}

function isHiddenNotificationKind(kind: NotificationKind): boolean {
  return kind === 'system_reminder' || kind === 'dynamic_context' || kind === 'compaction';
}

export function isHiddenNotificationEnvelope(env: NotificationEnvelope | undefined): boolean {
  if (env === undefined) return false;
  if (env.hidden === true) return true;
  if (env.items.length === 0) return false;
  for (let i = 0; i < env.items.length; i++) {
    if (!isHiddenNotificationKind(env.items[i].kind)) return false;
  }
  return true;
}

function asObj(v: unknown): Record<string, unknown> | null {
  if (v === null || v === undefined || typeof v !== 'object' || Array.isArray(v)) {
    return null;
  }
  return v as Record<string, unknown>;
}

function optNonEmptyStr(v: unknown): string | undefined {
  return typeof v === 'string' && v.length > 0 ? v : undefined;
}

function optFiniteNum(v: unknown): number | undefined {
  return typeof v === 'number' && Number.isFinite(v) ? v : undefined;
}

function normalizeNotificationKind(raw: unknown): NotificationKind {
  if (raw === 'bg_task') return 'bg_task';
  if (raw === 'subagent') return 'subagent';
  if (raw === 'cron') return 'cron';
  if (raw === 'interrupt') return 'interrupt';
  if (raw === 'async') return 'async';
  if (raw === 'delivered') return 'delivered';
  if (raw === 'structured') return 'structured';
  if (raw === 'pre_turn_end') return 'pre_turn_end';
  if (raw === 'loop') return 'loop';
  if (raw === 'cancel') return 'cancel';
  if (raw === 'restart') return 'restart';
  if (raw === 'system_reminder') return 'system_reminder';
  if (raw === 'dynamic_context') return 'dynamic_context';
  if (raw === 'auto_retry') return 'auto_retry';
  if (raw === 'llm_error') return 'llm_error';
  if (raw === 'truncated') return 'truncated';
  if (raw === 'compaction') return 'compaction';
  if (raw === 'ask_answer') return 'ask_answer';
  return 'async';
}

function optNonEmptyStrArray(v: unknown): string[] | undefined {
  if (!Array.isArray(v) || v.length === 0) return undefined;
  const out: string[] = [];
  for (let i = 0; i < v.length; i++) {
    const entry = v[i];
    if (typeof entry === 'string' && entry.trim().length > 0) {
      out.push(entry.trim());
    }
  }
  return out.length > 0 ? out : undefined;
}

export function normalizeNotificationEnvelope(raw: unknown): NotificationEnvelope | undefined {
  const r = asObj(raw);
  if (r === null) return undefined;
  const rawItems = r.items;
  if (!Array.isArray(rawItems) || rawItems.length === 0) return undefined;
  const items: NotificationItem[] = [];
  for (let i = 0; i < rawItems.length; i++) {
    const e = asObj(rawItems[i]);
    if (e === null) continue;
    items.push({
      kind: normalizeNotificationKind(e.kind),
      id: optNonEmptyStr(e.id),
      title: optNonEmptyStr(e.title),
      task: optNonEmptyStr(e.task),
      role: optNonEmptyStr(e.role),
      instance: optNonEmptyStr(e.instance),
      status: optNonEmptyStr(e.status),
      exit_code: optFiniteNum(e.exit_code),
      elapsed_ms: optFiniteNum(e.elapsed_ms),
      source: optNonEmptyStr(e.source),
      message: optNonEmptyStr(e.message),
      output: optNonEmptyStr(e.output),
      error: optNonEmptyStr(e.error),
      selected: optNonEmptyStrArray(e.selected),
      note: optNonEmptyStr(e.note),
      mode: optNonEmptyStr(e.mode),
    });
  }
  if (items.length === 0) return undefined;
  const schema = optNonEmptyStr(r.schema);
  return {
    schema: schema !== undefined ? schema : NOTIFICATION_SCHEMA,
    hidden: r.hidden === true ? true : undefined,
    items,
  };
}

export function normalizeNotificationEnvelopes(raw: unknown): NotificationEnvelope[] | undefined {
  if (!Array.isArray(raw) || raw.length === 0) return undefined;
  const out: NotificationEnvelope[] = [];
  for (let i = 0; i < raw.length; i++) {
    const env = normalizeNotificationEnvelope(raw[i]);
    if (env !== undefined) {
      out.push(env);
    }
  }
  return out.length > 0 ? out : undefined;
}

function defaultNotificationTitle(kind: NotificationKind): string {
  switch (kind) {
    case 'bg_task': return '后台任务';
    case 'subagent': return '子代理完成';
    case 'cron': return '定时任务';
    case 'interrupt': return '补充';
    case 'async': return '异步消息';
    case 'delivered': return '消息送达';
    case 'structured': return '交互回执';
    case 'pre_turn_end': return '继续检查';
    case 'loop': return '循环中断';
    case 'cancel': return '已取消';
    case 'restart': return '服务重启';
    case 'system_reminder': return '系统提醒';
    case 'dynamic_context': return '环境变更';
    case 'auto_retry': return '自动续跑';
    case 'llm_error': return 'LLM 请求失败';
    case 'truncated': return '输出达到长度上限';
    case 'compaction': return '上下文压缩';
    case 'ask_answer': return '已决策';
  }
}

export function notificationTitleOf(item: NotificationItem): string {
  if (item.title !== undefined && item.title.length > 0) {
    return item.title;
  }
  return defaultNotificationTitle(item.kind);
}

function firstNonEmptyLine(text: string | undefined): string {
  if (text === undefined || text.length === 0) return '';
  const lines = text.split('\n');
  for (let i = 0; i < lines.length; i++) {
    const trimmed = lines[i].trim();
    if (trimmed.length > 0) return trimmed;
  }
  return '';
}

export function notificationSubjectOf(item: NotificationItem): string {
  if (item.kind === 'subagent' && item.role !== undefined && item.role.length > 0) {
    return item.instance !== undefined && item.instance.length > 0
      ? `${item.role}/${item.instance}`
      : item.role;
  }
  const taskLine = firstNonEmptyLine(item.task);
  if (taskLine.length > 0) return taskLine;
  const msgLine = firstNonEmptyLine(item.message);
  if (msgLine.length > 0) return msgLine;
  if (item.id !== undefined && item.id.length > 0) return item.id;
  return '';
}

export function notificationBodyOf(item: NotificationItem): string {
  if (item.output !== undefined && item.output.length > 0) return item.output;
  if (item.message !== undefined && item.message.length > 0) return item.message;
  if (item.error !== undefined && item.error.length > 0) return item.error;
  if (item.task !== undefined && item.task.length > 0) return item.task;
  return '';
}

export function notificationHasDetails(item: NotificationItem): boolean {
  const body = notificationBodyOf(item);
  if (body.length > 0) return true;
  if (item.error !== undefined && item.error.length > 0) return true;
  const subject = notificationSubjectOf(item);
  if (item.task !== undefined && item.task.length > 0 && item.task !== subject) return true;
  return false;
}

export function notificationStatusToneOf(item: NotificationItem): NotificationStatusTone {
  const raw = item.status !== undefined ? item.status.toLowerCase() : '';
  if (item.kind === 'cancel' || raw === 'cancelled') return 'neutral';
  if (item.kind === 'llm_error') return 'error';
  if (item.kind === 'restart' || raw === 'restarting' || item.kind === 'loop' || raw === 'interrupted'
    || item.kind === 'truncated' || item.kind === 'auto_retry') {
    return 'warning';
  }
  if (raw === 'error' || raw === 'failed' || raw === 'killed'
    || (item.exit_code !== undefined && item.exit_code !== 0)) {
    return 'error';
  }
  if (raw === 'done' || raw === 'completed' || item.kind === 'bg_task' || item.kind === 'subagent') {
    return 'success';
  }
  return 'neutral';
}

export function notificationStatusTextOf(item: NotificationItem): string {
  const raw = item.status !== undefined ? item.status.toLowerCase() : '';
  if (item.kind === 'cancel' || raw === 'cancelled') return '已取消';
  if (item.kind === 'llm_error') return '失败';
  if (item.kind === 'truncated') return '已截断';
  if (item.kind === 'auto_retry') return '已续跑';
  if (item.kind === 'restart' || raw === 'restarting') return '重启暂停';
  if (item.kind === 'loop') return '已拦截';
  if (raw === 'killed') return '已终止';
  if (raw === 'error' || raw === 'failed' || (item.exit_code !== undefined && item.exit_code !== 0)) {
    return '失败';
  }
  if (raw === 'interrupted') return '已中断';
  if (raw === 'done' || raw === 'completed' || item.kind === 'bg_task' || item.kind === 'subagent') {
    return '完成';
  }
  if (item.kind === 'cron') return '已触发';
  return '';
}

export function formatNotificationDuration(ms?: number): string {
  if (ms === undefined || !Number.isFinite(ms) || ms <= 0) return '';
  if (ms < 1000) return `${Math.round(ms)}ms`;
  const sec = ms / 1000;
  if (sec < 60) {
    return sec < 10 ? `${sec.toFixed(1)}s` : `${Math.round(sec)}s`;
  }
  const mins = Math.floor(sec / 60);
  const rem = Math.round(sec % 60);
  return rem > 0 ? `${mins}m ${rem}s` : `${mins}m`;
}

export function notificationBatchHeader(count: number): string {
  return `异步事件 · ${count}`;
}

export function isInterjectEnvelope(env: NotificationEnvelope): boolean {
  return env.items.length === 1 && env.items[0].kind === 'interrupt';
}

export function isAskAnswerEnvelope(env: NotificationEnvelope): boolean {
  return env.items.length === 1 && env.items[0].kind === 'ask_answer';
}

export function notificationSignature(env: NotificationEnvelope): string {
  const parts: string[] = [];
  for (let i = 0; i < env.items.length; i++) {
    const it = env.items[i];
    parts.push(`${it.kind}:${it.id ?? ''}:${it.title ?? ''}:${it.message ?? ''}`);
  }
  return parts.join('|');
}

/**
 * Fallback parser for legacy isNotification user rows that predate structured
 * NotificationEnvelope metadata (or raw <task-notification> / <user-interject> XML).
 */
export function buildFallbackNotificationEnvelope(raw: string): NotificationEnvelope {
  const text = raw.trim();
  if (text.length === 0) {
    return {
      schema: NOTIFICATION_SCHEMA,
      items: [{ kind: 'async', title: '系统通知' }],
    };
  }
  const interjectRe = /^<user-interject(?:\s+[^>]*)?>\s*([\s\S]*?)\s*<\/user-interject>$/;
  const im = interjectRe.exec(text);
  if (im !== null) {
    return {
      schema: NOTIFICATION_SCHEMA,
      items: [{ kind: 'interrupt', title: '补充', message: im[1].trim() }],
    };
  }
  const items: NotificationItem[] = [];
  const tagRe = /<task-notification\s+type="([^"]+)"(?:\s+id="([^"]*)")?[^>]*>\s*([\s\S]*?)\s*<\/task-notification>/g;
  let m: RegExpExecArray | null = tagRe.exec(text);
  while (m !== null) {
    const kind = normalizeNotificationKind(m[1]);
    const id = m[2] !== undefined && m[2].length > 0 ? m[2] : undefined;
    items.push({
      kind,
      id,
      title: defaultNotificationTitle(kind),
      message: m[3].trim(),
    });
    m = tagRe.exec(text);
  }
  if (items.length > 0) {
    return { schema: NOTIFICATION_SCHEMA, items };
  }
  const isCron = text.indexOf('⏰') === 0;
  return {
    schema: NOTIFICATION_SCHEMA,
    items: [
      {
        kind: isCron ? 'cron' : 'async',
        title: isCron ? '定时任务' : '系统通知',
        message: isCron ? text.slice(1).trim() : text,
      },
    ],
  };
}
