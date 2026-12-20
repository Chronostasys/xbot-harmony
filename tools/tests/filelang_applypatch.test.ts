/**
 * ApplyPatch & 文件语言徽标 / diff +/- 统计纯逻辑单测。
 * 覆盖：折叠历史 JSON 转义 label、完整 args.patch / args.input、多文件 patch、
 * tool_hints 结构化 JSON、summary M/A/D/R、后端预计算 diff_adds/diff_dels 及回退统计。
 */
declare const process: { exit: (c: number) => void };

import {
  extractApplyPatchPaths, extractToolFilePath, formatApplyPatchPillLabel,
  getFileLangMeta, shortFileParamForPill,
} from '../../entry/src/main/ets/core/filelang';
import { extractDiffStats } from '../../entry/src/main/ets/core/diffparse';

let pass = 0;
let fail = 0;
function ok(name: string, cond: boolean): void {
  if (cond) { pass++; } else { fail++; console.log(`  ✗ ${name}`); }
}
function eq(name: string, got: unknown, want: unknown): void {
  const g = JSON.stringify(got), w = JSON.stringify(want);
  if (g === w) { pass++; } else { fail++; console.log(`  ✗ ${name}\n      got  ${g}\n      want ${w}`); }
}

// ── ① ApplyPatch 折叠历史 JSON 转义 label（服务端 default 分支真实形态）──────────
{
  const foldedLabel = 'ApplyPatch: {"patch":"*** Begin Patch\\n*** Update File: /home/smith/mc-sky/docs/01-design.md\\n@@ -10,3 +10,7 @@\\n-old\\n+new';
  const paths = extractApplyPatchPaths(foldedLabel, '', '', '');
  eq('折叠 JSON 转义 label 抽出精确路径', paths, ['/home/smith/mc-sky/docs/01-design.md']);
  eq('extractToolFilePath 命中 ApplyPatch', extractToolFilePath('ApplyPatch', foldedLabel), '/home/smith/mc-sky/docs/01-design.md');
  const meta = getFileLangMeta('/home/smith/mc-sky/docs/01-design.md', 'light');
  ok('MD 徽标非空', meta !== null);
  eq('MD 徽标 tag', meta ? meta.tag : '', 'MD');
  eq('折叠 ApplyPatch 胶囊文案干净不裸露 JSON',
    formatApplyPatchPillLabel('ApplyPatch', foldedLabel),
    'ApplyPatch: 01-design.md');
}

// ── ② ApplyPatch 多文件 args.patch + Codex patch 行数统计 ────────────────────
{
  const patchText = [
    '*** Begin Patch',
    '*** Update File: /repo/entry/src/main/ets/pages/Index.ets',
    '@@ -1,3 +1,5 @@',
    ' line0',
    '-old1',
    '-old2',
    '+new1',
    '+new2',
    '+new3',
    '+new4',
    '*** Add File: /repo/docs/guide.md',
    '+hello',
    '+world',
    '*** End Patch',
  ].join('\n');
  const args = JSON.stringify({ patch: patchText });
  eq('多文件 patch 抽出全部路径',
    extractApplyPatchPaths('ApplyPatch', args),
    ['/repo/entry/src/main/ets/pages/Index.ets', '/repo/docs/guide.md']);
  eq('多文件胶囊展示主文件 + 其余数量',
    formatApplyPatchPillLabel('ApplyPatch', 'ApplyPatch', args),
    'ApplyPatch: Index.ets +1');
  const lang = getFileLangMeta(extractToolFilePath('ApplyPatch', 'ApplyPatch', args), 'dark');
  eq('首文件识别为 ETS 徽标', lang ? lang.tag : '', 'ETS');
  const stats = extractDiffStats('ApplyPatch', undefined, undefined, undefined, undefined, undefined, args);
  eq('Codex patch 自动统计 +6 -2', [stats.adds, stats.dels], [6, 2]);
}

// ── ③ ApplyPatch 后端预计算 diff_adds / diff_dels 优先（折叠历史无 args）────────
{
  const stats = extractDiffStats('ApplyPatch', '', '', '', 7, 3, '');
  eq('预计算 diff_adds/diff_dels 优先命中 +7 -3', [stats.adds, stats.dels], [7, 3]);
  const snakeStats = extractDiffStats('apply_patch', '', '', '', 12, 4, '');
  eq('snake_case apply_patch 同样支持 +12 -4', [snakeStats.adds, snakeStats.dels], [12, 4]);
}

// ── ④ ApplyPatch tool_hints 结构化 JSON & summary 回退 ───────────────────────
{
  const hints = JSON.stringify({ files: ['/a/b/server.go'], diff: '@@ -1,1 +1,2 @@\n-a\n+b\n+c\n' });
  eq('tool_hints JSON files 抽出路径', extractToolFilePath('ApplyPatch', 'ApplyPatch', '', '', hints), '/a/b/server.go');
  eq('GO 徽标', getFileLangMeta('/a/b/server.go', 'dark')?.tag, 'GO');
  eq('summary M/A/R 抽出路径',
    extractApplyPatchPaths('ApplyPatch', '', 'M /src/app.tsx\nR /src/old.py -> /src/new.py', ''),
    ['/src/app.tsx', '/src/new.py']);
  eq('TSX 徽标', getFileLangMeta('/src/app.tsx', 'dark')?.tag, 'TS');
}

// ── ⑤ 手机端深路径文件名精简 ────────────────────────────────────────────────
{
  eq('FileReplace 深路径精简为文件名', shortFileParamForPill('FileReplace', '/Users/bobli/src/napi_init.cpp'), 'napi_init.cpp');
  eq('Grep 含空格查询不被误裁', shortFileParamForPill('Grep', '"foo" in /a/b.cpp'), '"foo" in /a/b.cpp');
}

console.log(`  filelang_applypatch: ${pass} passed, ${fail} failed`);
process.exit(fail > 0 ? 1 : 0);

export {};
