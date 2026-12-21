declare const process: { exit: (c: number) => void };

import {
  artifactKindLabel,
  canSubmitAsk,
  draftCommentsForTarget,
  filterMemoryItems,
  normalizeSessionMode,
  parseArtifactList,
  parseArtifactListEnvelope,
  parseAskCard,
  parseAskList,
  parseAskListEnvelope,
  parseAskSseEnvelope,
  parseMemoryListEnvelope,
  parseReviewCommentList,
  parseReviewCommentListEnvelope,
  parseSessionLineage,
  pendingAsksForSession,
  removeArtifactById,
  upsertArtifact,
  upsertAskCard,
  V6Artifact,
  V6AskCard,
  V6MemoryItem,
} from '../../entry/src/main/ets/core/interactions';
import { formatCostUsd, overviewCells, parseSessionUsage } from '../../entry/src/main/ets/core/sessionstats';
import { TurnRevertRequest } from '../../entry/src/main/ets/core/turnreview';

let passed: number = 0;
let failed: number = 0;

function ok(cond: boolean, msg: string): void {
  if (cond) {
    passed += 1;
  } else {
    failed += 1;
    console.error(`  ✗ ${msg}`);
  }
}

function eq<T>(got: T, want: T, msg: string): void {
  if (got === want) {
    passed += 1;
  } else {
    failed += 1;
    console.error(`  ✗ ${msg}: got=${String(got)} want=${String(want)}`);
  }
}

// 1. AskCard parse (bare + REST envelope + SSE ask_card envelope), upsert, filter & validation
{
  const list: V6AskCard[] = parseAskListEnvelope({
    ok: true,
    global_pending: 1,
    items: [
      {
        id: 'ask-1',
        channel: 'web',
        chat_id: 'c1',
        title: 'Deploy to prod?',
        prompt: 'Choose target',
        mode: 'single',
        severity: 'warning',
        status: 'pending',
        origin_agent: 'deploy-bot',
        options: [
          { id: 'yes', label: 'Yes', recommended: true },
          { id: 'no', label: 'No' },
        ],
      },
      {
        id: 'ask-2',
        channel: 'web',
        chat_id: 'c2',
        title: 'Already answered',
        status: 'answered',
      },
    ],
  });
  eq(list.length, 2, 'parsed 2 asks from envelope');
  eq(parseAskList([]).length, 0, 'empty ask list');
  eq(pendingAsksForSession(list, '').length, 1, '1 pending across all sessions');
  eq(pendingAsksForSession(list, 'c1').length, 1, '1 pending for c1');
  eq(pendingAsksForSession(list, 'c2').length, 0, '0 pending for c2');
  eq(list[0].originAgent, 'deploy-bot', 'origin_agent preserved');

  eq(canSubmitAsk(list[0], [], ''), false, 'empty single ask cannot submit');
  eq(canSubmitAsk(list[0], ['yes'], ''), true, 'selected option can submit');
  eq(canSubmitAsk(list[0], [], 'custom note'), true, 'free text can submit');

  const sseCard: V6AskCard = parseAskSseEnvelope({
    ask_card: { id: 'ask-1', status: 'answered', title: 'Deploy to prod?' },
  });
  eq(sseCard.id, 'ask-1', 'SSE ask_card envelope parsed');
  const next: V6AskCard[] = upsertAskCard(list, sseCard);
  eq(pendingAsksForSession(next, '').length, 0, 'upsert marks ask-1 answered');
  eq(parseAskCard({ id: 'a3' }).status, 'pending', 'default ask status is pending');
}

// 2. Artifact envelope parse, upsert, delete & ReviewComments envelope draft filter
{
  const arts: V6Artifact[] = parseArtifactListEnvelope({
    ok: true,
    items: [
      { id: 'art-1', title: 'Architecture Plan', kind: 'markdown', version: 1, request_feedback: true },
      { id: 'art-2', title: 'Diff Patch', kind: 'diff', version: 1 },
    ],
  });
  eq(arts.length, 2, 'parsed 2 artifacts from envelope');
  eq(artifactKindLabel(arts[0].kind), 'MD', 'markdown kind label');
  eq(arts[0].requestFeedback, true, 'request_feedback preserved');

  const v2: V6Artifact = parseArtifactList([{ id: 'art-1', title: 'Architecture Plan', kind: 'markdown', version: 2 }])[0];
  const merged: V6Artifact[] = upsertArtifact(arts, v2);
  eq(merged.length, 2, 'upsert replaces existing artifact id');
  eq(merged[0].version, 2, 'version updated to 2');

  const afterDel: V6Artifact[] = removeArtifactById(merged, 'art-2');
  eq(afterDel.length, 1, 'removeArtifactById deletes matching id');
  eq(afterDel[0].id, 'art-1', 'remaining artifact is art-1');

  const comments = parseReviewCommentListEnvelope({
    ok: true,
    items: [
      { id: 'rc-1', target_type: 'artifact', target_id: 'art-1', body: 'Check section 2', status: 'draft', anchor: { line_start: 10, line_end: 12 } },
      { id: 'rc-2', target_type: 'artifact', target_id: 'art-1', body: 'Done', status: 'submitted' },
    ],
  });
  const drafts = draftCommentsForTarget(comments, 'art-1');
  eq(drafts.length, 1, 'only 1 draft comment for art-1');
  eq(drafts[0].lineStart, 10, 'line_start preserved');
  eq(parseReviewCommentList([]).length, 0, 'empty review comment list');
}

// 3. SessionLineage (real Go nodes + side_sessions wire format), ExecutionMode, TurnRevert & SessionStats USD cost
{
  const lin = parseSessionLineage({
    root_id: 1,
    nodes: [
      { tenant_id: 1, chat_id: 'chat-main', channel: 'web', custom_label: 'main', is_current: false, own_turn_count: 10 },
      { tenant_id: 2, chat_id: 'chat-rw', channel: 'web', first_user_text: 'fix build', fork_kind: 'rewind', is_current: true, own_turn_count: 6 },
    ],
    side_sessions: [
      { tenant_id: 3, chat_id: 'chat-side-1', channel: 'web', custom_label: 'btw auth?', fork_kind: 'side', is_current: false, own_turn_count: 2 },
    ],
  });
  eq(lin.rootTenantId, 1, 'root_id parsed');
  eq(lin.activeTenantId, 2, 'active tenant derived from is_current');
  eq(lin.branches.length, 2, '2 branches parsed from nodes');
  eq(lin.branches[1].active, true, 'branch 2 active');
  eq(lin.branches[1].label, 'fix build', 'first_user_text fallback label');
  eq(lin.sideSessions.length, 1, '1 side session parsed');
  eq(lin.sideSessions[0].chatId, 'chat-side-1', 'side session chatId preserved');

  eq(normalizeSessionMode('PLAN'), 'plan', 'normalize plan');
  eq(normalizeSessionMode('autonomous'), 'autonomous', 'normalize autonomous');
  eq(normalizeSessionMode('unknown'), 'normal', 'fallback to normal');

  const req = new TurnRevertRequest('web', 'chat-1', 7, 'main.go');
  eq(req.turn_id, 7, 'revert turn_id');
  eq(req.path, 'main.go', 'revert path');

  const usage = parseSessionUsage({
    input_tokens: 100000,
    output_tokens: 20000,
    cached_tokens: 50000,
    iteration_count: 3,
    turn_count: 1,
    llm_total_ms: 4200,
    estimated_cost_usd: 0.415,
  });
  eq(formatCostUsd(usage.estimatedCostUsd), '$0.4150', 'format USD cost');
  const cells = overviewCells(usage);
  ok(cells[3].sub.indexOf('$0.4150') >= 0, 'overviewCells includes formatted USD cost');
}

// 4. Long-term Memory envelope parse & filter
{
  const mems: V6MemoryItem[] = parseMemoryListEnvelope({
    ok: true,
    total: 2,
    items: [
      { id: 101, type: 'preference', content: 'Prefer zero-CGO Go builds', keywords: 'go,riscv', tags: 'build', importance: 5, scope: 'global' },
      { id: 102, type: 'decision', content: 'Use SSE for ask_updated events', keywords: 'sse,v6', tags: 'web', importance: 4, scope: 'session' },
    ],
  });
  eq(mems.length, 2, 'parsed 2 memories');
  eq(filterMemoryItems(mems, 'all', '').length, 2, 'filter all returns 2');
  eq(filterMemoryItems(mems, 'preference', '').length, 1, 'filter preference returns 1');
  eq(filterMemoryItems(mems, 'all', 'riscv').length, 1, 'query matches keywords');
  eq(filterMemoryItems(mems, 'decision', 'sse').length, 1, 'type + query filter matches');
  eq(filterMemoryItems(mems, 'fact', '').length, 0, 'non-matching type returns 0');
}

console.log(`  v6_interactions: ${passed} passed, ${failed} failed`);
if (failed > 0) {
  process.exit(1);
}
