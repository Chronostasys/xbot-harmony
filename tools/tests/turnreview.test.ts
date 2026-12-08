declare const process: { exit: (c: number) => void };

import {
  ctxBreakdownSegments,
  ctxHeadroom,
  ctxStatusLabel,
} from '../../entry/src/main/ets/core/ctxring';
import {
  aggregateTurnDiffs,
  formatRelativeTime,
  splitDiffIntoHunks,
} from '../../entry/src/main/ets/core/turnreview';
import { parseUnifiedDiff } from '../../entry/src/main/ets/core/diffparse';
import { toggleFeedbackRating } from '../../entry/src/main/ets/core/msgfeedback';
import { ChangedFileStat, HistoryIteration, TokenUsage } from '../../entry/src/main/ets/core/types';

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

// 1. 5-color ContextRing breakdown segments
const u: TokenUsage = {
  available: true,
  prompt_tokens: 100000,
  max_context_tokens: 200000,
  usage_percent: 50,
  breakdown: {
    system: 20000,
    user: 10000,
    assistant: 30000,
    thinking: 20000,
    tools: 20000,
    message_count: 12,
  },
};
const segs = ctxBreakdownSegments(u);
eq('breakdown has 5 segments', segs.length, 5);
eq('system pct = 10', Math.round(segs[0].pct), 10);
eq('assistant offset = 15', Math.round(segs[2].offsetPct), 15);
eq('headroom = 100000', ctxHeadroom(u), 100000);
eq('status 50 = NOMINAL', ctxStatusLabel(50), 'NOMINAL');
eq('status 70 = ELEVATED', ctxStatusLabel(70), 'ELEVATED');
eq('status 85 = CRITICAL', ctxStatusLabel(85), 'CRITICAL');

// 2. aggregateTurnDiffs (live tool_hints + folded changed_files fallback)
const diffA = [
  '```diff',
  '--- a/workspace/src/foo.ts',
  '+++ b/workspace/src/foo.ts',
  '@@ -1,2 +1,3 @@',
  ' const a = 1',
  '-const b = 2',
  '+const b = 3',
  '+const c = 4',
  '```',
].join('\n');

const iters: HistoryIteration[] = [
  {
    iteration: 1,
    tools: [
      { name: 'FileReplace', label: 'edit foo', status: 'done', tool_hints: diffA },
    ],
  },
];
const sum = aggregateTurnDiffs(iters, 'workspace');
eq('live diff files count', sum.files.length, 1);
eq('live diff fileName', sum.files[0].fileName, 'foo.ts');
eq('live diff dirPath', sum.files[0].dirPath, 'src');
eq('live diff added', sum.totalAdded, 2);
eq('live diff removed', sum.totalRemoved, 1);

const foldedFallback: ChangedFileStat[] = [
  { path: '/home/smith/docs/a.md', added: 5, removed: 2 },
];
const foldedSum = aggregateTurnDiffs([{ iteration: 1, tools: [] }], '/home/smith', foldedFallback);
eq('folded fallback files count', foldedSum.files.length, 1);
eq('folded fallback fileName', foldedSum.files[0].fileName, 'a.md');
eq('folded fallback totalAdded', foldedSum.totalAdded, 5);
eq('folded fallback totalRemoved', foldedSum.totalRemoved, 2);

// 3. splitDiffIntoHunks
const parsed = parseUnifiedDiff(sum.files[0].diff);
const hunks = splitDiffIntoHunks(parsed[0]);
eq('hunks count = 1', hunks.length, 1);
eq('hunk newStart = 1', hunks[0].newStart, 1);
eq('hunk newEnd = 3', hunks[0].newEnd, 3);

// 4. formatRelativeTime
const now = Date.UTC(2026, 11, 8, 2, 0, 0);
eq('rel 10s', formatRelativeTime(new Date(now - 10000).toISOString(), now), '刚刚');
eq('rel 4m', formatRelativeTime(new Date(now - 4 * 60000).toISOString(), now), '4m ago');
eq('rel 3h', formatRelativeTime(new Date(now - 3 * 3600000).toISOString(), now), '3h ago');
eq('rel 2d', formatRelativeTime(new Date(now - 2 * 86400000).toISOString(), now), '2d ago');

// 5. toggleFeedbackRating
eq('toggle 0 -> +1', toggleFeedbackRating(0, 1), 1);
eq('toggle +1 -> 0', toggleFeedbackRating(1, 1), 0);
eq('toggle +1 -> -1', toggleFeedbackRating(1, -1), -1);
eq('toggle -1 -> 0', toggleFeedbackRating(-1, -1), 0);

console.log(`turnreview.test: ${pass} passed, ${fail} failed`);
if (fail > 0) {
  process.exit(1);
}
