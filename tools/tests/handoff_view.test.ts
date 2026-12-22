/**
 * handoff_view.test.ts —— Compaction v3 `# Session Handoff` 鸿蒙端解析与接线回归测试。
 */
export {};

declare const process: { exit: (c: number) => void };

import {
  HANDOFF_KIND_CONSTRAINTS,
  HANDOFF_KIND_FILES,
  HANDOFF_KIND_GOAL,
  HANDOFF_KIND_NEXT,
  HANDOFF_KIND_PROGRESS,
  HANDOFF_KIND_RUNTIME,
  ParsedHandoff,
  handoffCapsuleStats,
  handoffTagDisplay,
  parseHandoffDocument,
} from '../../entry/src/main/ets/core/compaction';

let pass = 0;
let fail = 0;
function ok(name: string, cond: boolean, extra?: string): void {
  if (cond) {
    pass++;
  } else {
    fail++;
    console.log(`  ✗ ${name}${extra !== undefined ? `\n      ${extra}` : ''}`);
  }
}

const SAMPLE: string = `[Compacted context]

# Session Handoff

> Handoff file: /home/smith/.xbot/handoffs/42/web_chat_1-2026-12-22-abc.md
> Session: web:chat_1
> Created: 2026-12-22T11:00:00Z
> Self-contained: the complete handoff document is embedded verbatim below.

## Goal & Requests
- Ship Compaction v3 file-handoff engine.

## Constraints & Decisions
- Keep CompressionThreshold at 0.90.

## Progress & Status
- [done/verified] Removed Mask logic and recall_masked.
- [done/unverified] Added HandoffSheet UI.
- [in-progress] Running HarmonyOS offline gates.
- [blocked] Pending device test.

## Files & Codebase Context
- [modified] agent/compress.go — token-budgeted tail retention
- [read] agent/engine_run.go — maybeCompress
- [searched] recall_masked — 0 matches

## Next Actions
- Restart xbot-server and push both repos.

## Live Runtime State (Host-Verified)
- **CWD**: \`/home/smith/src/xbot-exp\`
- **Active Offload Recall Handles**:
  - 📂 [offload:ol_cafebabe] Read(big.log) — 50KB`;

const doc: ParsedHandoff = parseHandoffDocument(SAMPLE);
ok('识别为 Handoff 文档', doc.isHandoff === true);
ok('解析出实体文件名', doc.fileName === 'web_chat_1-2026-12-22-abc.md', doc.fileName);
ok('解析出 sessionId', doc.sessionId === 'web:chat_1', doc.sessionId);
ok('识别 selfContained 声明', doc.selfContained === true);
ok('解析出全部 6 个章节', doc.sections.length === 6, `len=${doc.sections.length}`);
ok('章节分类准确',
  doc.sections[0].kind === HANDOFF_KIND_GOAL &&
  doc.sections[1].kind === HANDOFF_KIND_CONSTRAINTS &&
  doc.sections[2].kind === HANDOFF_KIND_PROGRESS &&
  doc.sections[3].kind === HANDOFF_KIND_FILES &&
  doc.sections[4].kind === HANDOFF_KIND_NEXT &&
  doc.sections[5].kind === HANDOFF_KIND_RUNTIME);
ok('统计 verifiedCount=1', doc.verifiedCount === 1);
ok('统计 unverifiedCount=1', doc.unverifiedCount === 1);
ok('统计 inProgressCount=1', doc.inProgressCount === 1);
ok('统计 blockedCount=1', doc.blockedCount === 1);
ok('统计 modifiedCount=1', doc.modifiedCount === 1);
ok('统计 offloadCount=1', doc.offloadCount === 1);
ok('胶囊短标含 ✓1 与 ✕1', handoffCapsuleStats(doc) === '✓1 ✕1', handoffCapsuleStats(doc));
ok('标签展示映射正确', handoffTagDisplay('done/verified') === 'verified' && handoffTagDisplay('done/unverified') === 'unverified');

// 旧版非 Handoff 摘要降级检查
const legacy: ParsedHandoff = parseHandoffDocument('[Compacted context]\n\n### Task Summary\nLegacy text');
ok('旧版摘要不误判为 Handoff', legacy.isHandoff === false);
ok('旧版摘要保留 rawBody', legacy.rawBody.indexOf('Legacy text') >= 0);
ok('旧版胶囊短标为空', handoffCapsuleStats(legacy) === '');

console.log(`handoff_view: ${pass} passed, ${fail} failed`);
process.exit(fail > 0 ? 1 : 0);
