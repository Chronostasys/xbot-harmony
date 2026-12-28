declare const process: { exit: (c: number) => void };

import {
  buildFallbackNotificationEnvelope,
  formatNotificationDuration,
  isAskAnswerEnvelope,
  isInterjectEnvelope,
  NOTIFICATION_SCHEMA,
  notificationBatchHeader,
  notificationStatusTextOf,
  notificationStatusToneOf,
  notificationSubjectOf,
  normalizeNotificationEnvelope,
  type NotificationEnvelope,
} from '../../entry/src/main/ets/core/notification';
import { normalizeEvent } from '../../entry/src/main/ets/core/normalize';
import { adapt } from '../../entry/src/main/ets/core/model_adapter';
import { stepAll } from '../../entry/src/main/ets/core/model_step';
import { emptyState, type TurnID } from '../../entry/src/main/ets/core/model_types';
import { project, type PAssistantRow, type PUserRow } from '../../entry/src/main/ets/core/model_project';

let pass = 0;
let fail = 0;
function eq(name: string, got: unknown, want: unknown): void {
  const g = JSON.stringify(got);
  const w = JSON.stringify(want);
  if (g === w) {
    pass++;
  } else {
    fail++;
    console.log(`  ✗ ${name}\n      got  ${g}\n      want ${w}`);
  }
}
function ok(name: string, cond: boolean): void {
  if (cond) {
    pass++;
  } else {
    fail++;
    console.log(`  ✗ ${name}`);
  }
}

// 1) Normalize & formatting helpers
const env = normalizeNotificationEnvelope({
  schema: NOTIFICATION_SCHEMA,
  items: [
    {
      kind: 'bg_task',
      id: 'bg-9',
      title: '后台任务完成',
      task: 'go test -race ./...',
      status: 'done',
      exit_code: 0,
      elapsed_ms: 4200,
      output: 'PASS',
    },
    {
      kind: 'subagent',
      id: 'sub-1',
      role: 'research',
      instance: 'inst-2',
      status: 'error',
      output: 'timeout',
    },
  ],
});
ok('envelope normalizes', env !== undefined);
eq('envelope item count', env?.items.length, 2);
eq('bg_task subject', env ? notificationSubjectOf(env.items[0]) : '', 'go test -race ./...');
eq('subagent subject', env ? notificationSubjectOf(env.items[1]) : '', 'research/inst-2');
eq('bg_task tone', env ? notificationStatusToneOf(env.items[0]) : '', 'success');
eq('subagent tone', env ? notificationStatusToneOf(env.items[1]) : '', 'error');
eq('bg_task status text', env ? notificationStatusTextOf(env.items[0]) : '', '完成');
eq('subagent status text', env ? notificationStatusTextOf(env.items[1]) : '', '失败');
eq('duration format', formatNotificationDuration(4200), '4.2s');
eq('batch header', notificationBatchHeader(2), '异步事件 · 2');
eq('batch not interject', env ? isInterjectEnvelope(env) : true, false);

// 2) Fallback parser for legacy <task-notification> & <user-interject> XML
const interject = buildFallbackNotificationEnvelope('<user-interject id="i1">\n先看 auth.go\n</user-interject>');
eq('interject detected', isInterjectEnvelope(interject), true);
eq('interject message', interject.items[0].message, '先看 auth.go');

const legacyXml = buildFallbackNotificationEnvelope('<task-notification type="cron" id="c1">\n⏰ daily check\n</task-notification>');
eq('legacy xml count', legacyXml.items.length, 1);
eq('legacy xml kind', legacyXml.items[0].kind, 'cron');
eq('legacy xml id', legacyXml.items[0].id, 'c1');

// 3) End-to-end SSE normalize -> adapt -> stepAll -> project (idle + mid-turn)
const idleEnv: NotificationEnvelope = {
  schema: NOTIFICATION_SCHEMA,
  items: [{ kind: 'cron', id: 'c-42', title: '定时任务', message: 'daily audit' }],
};
const midEnv: NotificationEnvelope = {
  schema: NOTIFICATION_SCHEMA,
  items: [{ kind: 'bg_task', id: 'bg-7', title: '后台任务完成', task: 'cargo test', status: 'done', exit_code: 0 }],
};

let st = emptyState('web-4', 1, 0);
const evStart = normalizeEvent({
  type: 'progress_structured',
  chat_id: 'web:web-4',
  progress: {
    phase: 'turn_started',
    turn_id: 10,
    seq: 1,
    turn_start: {
      trigger: 'notification',
      content: '<task-notification type="cron" id="c-42">daily audit</task-notification>',
      notification: idleEnv,
    },
  },
}, 'web-4');
ok('turn_started normalized', evStart !== null && evStart.length === 1);
st = stepAll(st, adapt(evStart![0] as never, 'web-4', 1) as never, '2026-12-22T06:00:00Z').state;

const evInjected = normalizeEvent({
  type: 'progress_structured',
  chat_id: 'web:web-4',
  progress: {
    phase: 'notification_injected',
    turn_id: 10,
    iteration: 1,
    seq: 2,
    notification_injected: {
      iteration: 1,
      notification: midEnv,
    },
  },
}, 'web-4');
ok('notification_injected normalized', evInjected !== null && evInjected.length === 1);
st = stepAll(st, adapt(evInjected![0] as never, 'web-4', 1) as never, '2026-12-22T06:00:01Z').state;

// Idempotent duplicate replay must not double-append.
st = stepAll(st, adapt(evInjected![0] as never, 'web-4', 1) as never, '2026-12-22T06:00:02Z').state;

const rows = project(st);
eq('projected row count', rows.length, 2);
const uRow = rows[0] as PUserRow;
eq('user row kind', uRow.kind, 'user');
eq('user row isNotification', uRow.isNotification, true);
eq('user row notification id', uRow.notification?.items[0].id, 'c-42');

const aRow = rows[1] as PAssistantRow;
eq('assistant row kind', aRow.kind, 'assistant');
eq('assistant row turnID', aRow.turnID, 10 as TurnID);
eq('assistant block count', aRow.blocks.length, 1);
eq('block notifications count', aRow.blocks[0].notifications?.length, 1);
eq('block notification id', aRow.blocks[0].notifications?.[0].items[0].id, 'bg-7');

// Structured ask_answer envelope normalization & live user_echo propagation
const askEnv = normalizeNotificationEnvelope({
  schema: 'xbot.notification/v1',
  items: [{
    kind: 'ask_answer',
    id: 'ask-9',
    title: '选择评测后端',
    mode: 'single',
    status: 'answered',
    selected: ['先用 docker 后端跑一版 v4 评测'],
    note: '保留日志',
  }],
});
ok('ask_answer normalized', askEnv !== undefined && isAskAnswerEnvelope(askEnv));
eq('ask_answer selected[0]', askEnv?.items[0].selected?.[0], '先用 docker 后端跑一版 v4 评测');
eq('ask_answer note', askEnv?.items[0].note, '保留日志');

const evAskEcho = normalizeEvent({
  type: 'user_echo',
  chat_id: 'web:web-4',
  id: 'req-ask-9',
  turn_id: 11,
  content: '[Decision: 选择评测后端]\nSelected: 先用 docker 后端跑一版 v4 评测',
  notification: askEnv,
}, 'web-4');
ok('ask user_echo normalized with notification', evAskEcho !== null && evAskEcho.length === 1 && evAskEcho[0].type === 'user_echo' && evAskEcho[0].row.isNotification === true && evAskEcho[0].row.notification?.items[0].kind === 'ask_answer');

console.log(`notification_card: ${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
