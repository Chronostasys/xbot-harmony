/**
 * 助手轮次 Artifact 产物卡片聚合单测（对齐 Web `turnArtifactSummary.ts`）。
 */
declare const process: { exit: (c: number) => void };
import {
  aggregateTurnArtifacts,
  formatCompactArtifactBytes,
  formatWriteArtifactPillParam,
  parseWriteArtifactTool,
  turnHasRawArtifacts,
} from '../../entry/src/main/ets/core/turnartifact';
import { V6Artifact } from '../../entry/src/main/ets/core/interactions';
import type { HistoryIteration, ToolProgress, TurnArtifactRef } from '../../entry/src/main/ets/core/types';

let pass = 0;
let fail = 0;
function ok(name: string, cond: boolean, detail: string = ''): void {
  if (cond) { pass++; } else { fail++; console.log(`  ✗ ${name}${detail ? ` (${detail})` : ''}`); }
}
function eq(name: string, got: unknown, want: unknown): void {
  ok(name, got === want, `got=${JSON.stringify(got)} want=${JSON.stringify(want)}`);
}

// 1. 解析 live WriteArtifact 工具调用（summary 正则 + args JSON）
{
  const tool: ToolProgress = {
    name: 'WriteArtifact',
    status: 'done',
    summary: 'Artifact published (id=art_101, slug=plan-fix, file=plan-fix.md, kind=markdown, version=v2, request_feedback=true)',
    args: JSON.stringify({ title: '修复方案设计', summary: '包含 Bug A 与 Bug B 完整修改清单' }),
  };
  const ref = parseWriteArtifactTool(tool);
  ok('解析 WriteArtifact 非空', ref !== null);
  eq('id 提取正确', ref?.id, 'art_101');
  eq('slug 提取正确', ref?.slug, 'plan-fix');
  eq('title 优先取 args.title', ref?.title, '修复方案设计');
  eq('version 提取正确', ref?.version, 2);
  eq('request_feedback 提取正确', ref?.request_feedback, true);
  eq('pill 标题干净带版本', formatWriteArtifactPillParam(tool), '修复方案设计 · v2');
}

// 2. 忽略进行中或失败的 WriteArtifact，去重保留最新版本并与 live V6Artifact 水合
{
  const iters: HistoryIteration[] = [
    {
      iteration: 1,
      tools: [
        {
          name: 'WriteArtifact',
          status: 'done',
          summary: 'Artifact published (id=art_101, slug=plan-fix, file=plan-fix.md, kind=markdown, version=v1, request_feedback=true)',
          args: JSON.stringify({ title: '初版方案', summary: '第一版摘要' }),
        },
        {
          name: 'WriteArtifact',
          status: 'running',
          summary: '',
          args: JSON.stringify({ title: '还在写的草稿' }),
        },
      ],
    },
    {
      iteration: 2,
      tools: [
        {
          name: 'WriteArtifact',
          status: 'done',
          summary: 'Artifact published (id=art_101, slug=plan-fix, file=plan-fix.md, kind=markdown, version=v2, request_feedback=true)',
          args: JSON.stringify({ title: '终版方案', summary: '第二版摘要' }),
        },
      ],
    },
  ];
  const live = new V6Artifact();
  live.id = 'art_101';
  live.slug = 'plan-fix';
  live.title = '终版方案（H1）';
  live.fileName = 'plan-fix.md';
  live.kind = 'markdown';
  live.version = 3;
  live.requestFeedback = true;
  live.reviewStatus = 'waiting';
  live.draftCommentCount = 2;
  live.sizeBytes = 4096;

  ok('turnHasRawArtifacts 命中', turnHasRawArtifacts(iters, undefined));
  const out = aggregateTurnArtifacts(iters, undefined, [live], true);
  eq('同 id 去重合并为 1 张卡', out.length, 1);
  eq('本轮版本保留最高 v2', out[0].turnVersion, 2);
  eq('实时最新版本水合为 v3', out[0].latestVersion, 3);
  eq('状态水合为 waiting', out[0].reviewStatus, 'waiting');
  eq('批注草稿数水合为 2', out[0].draftCommentCount, 2);
  eq('未删除', out[0].deleted, false);
}

// 3. 折叠历史回落到 backend fallbackArtifacts + 已删除标记
{
  const foldedIters: HistoryIteration[] = [
    { iteration: 1, tools: [{ name: 'WriteArtifact', status: 'done', label: 'WriteArtifact: 历史文档' }] },
  ];
  const fallback: TurnArtifactRef[] = [
    { id: 'art_old', slug: 'old-plan', title: '历史文档', file_name: 'old-plan.md', kind: 'markdown', version: 1 },
  ];
  const out = aggregateTurnArtifacts(foldedIters, fallback, [], true);
  eq('折叠历史回落出 1 张卡', out.length, 1);
  eq('回落 id 正确', out[0].id, 'art_old');
  eq('实时列表已加载且不存在 ⇒ deleted=true', out[0].deleted, true);
}

eq('字节格式化', formatCompactArtifactBytes(2048), '2.0 KB');

console.log(`turnartifact: ${pass} passed, ${fail} failed`);
process.exit(fail > 0 ? 1 : 0);
