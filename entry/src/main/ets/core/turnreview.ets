/**
 * turnreview.ets —— 每轮改动汇总、全上下文 diff 解析与相对时间（纯逻辑，可脱机单测）。
 *
 * 与 web `web/src/components/agent/turnDiffSummary.ts` 及 `ReviewPanel.tsx` 同构：
 *   1. `aggregateTurnDiffs`：从每轮 `iterations[].tools[]` 提取 unified diff，
 *      折叠历史 turn（`tool_hints` 为空）自动回落到后端 `changed_files` 轻量摘要；
 *   2. `splitDiffIntoHunks`：将 unified diff 拆分为带 1-based 行号的 hunk，供
 *      `ReviewSheet` 渲染可折叠的 `+N more lines / +10 ↓ / +10 ↑` 完整上下文；
 *   3. `formatRelativeTime`：底部操作栏相对时间（刚刚 / 4m ago / 2h ago / 3d ago）。
 *
 * ⛔ 本文件属 `core/` ⇒ 纯 TS 编译，禁止引用 ArkUI / `@ohos.*`。
 */
import { ChangedFileStat, HistoryIteration, ToolProgress } from './types';
import { DiffFile, DiffLine, extractDiffSource, parseUnifiedDiff } from './diffparse';

export class TurnChangedFile {
  path: string;
  displayPath: string;
  fileName: string;
  dirPath: string;
  added: number;
  removed: number;
  diff: string;

  constructor(
    path: string,
    displayPath: string,
    fileName: string,
    dirPath: string,
    added: number,
    removed: number,
    diff: string,
  ) {
    this.path = path;
    this.displayPath = displayPath;
    this.fileName = fileName;
    this.dirPath = dirPath;
    this.added = added;
    this.removed = removed;
    this.diff = diff;
  }
}

export class TurnDiffSummary {
  files: TurnChangedFile[];
  totalAdded: number;
  totalRemoved: number;

  constructor(files: TurnChangedFile[], totalAdded: number, totalRemoved: number) {
    this.files = files;
    this.totalAdded = totalAdded;
    this.totalRemoved = totalRemoved;
  }
}

/** `/api/turn-diff` 响应数据体（XbotHttp.getAs 已解包 `{ok,data,error}`）。 */
export interface TurnFileContext {
  available?: boolean;
  source?: string;
  path?: string;
  before?: string;
  after?: string;
  diff?: string;
  truncated?: boolean;
  binary?: boolean;
}

export class ParsedHunk {
  newStart: number;
  newEnd: number;
  lines: DiffLine[];

  constructor(newStart: number, newEnd: number, lines: DiffLine[]) {
    this.newStart = newStart;
    this.newEnd = newEnd;
    this.lines = lines;
  }
}

class FileAccum {
  path: string;
  added: number;
  removed: number;
  chunks: string[];

  constructor(path: string, added: number, removed: number, chunks: string[]) {
    this.path = path;
    this.added = added;
    this.removed = removed;
    this.chunks = chunks;
  }
}

function stripCwd(rawPath: string, cwd: string): string {
  if (cwd.length === 0) {
    return rawPath;
  }
  let normCwd: string = cwd;
  while (normCwd.length > 1 && normCwd.charAt(normCwd.length - 1) === '/') {
    normCwd = normCwd.slice(0, normCwd.length - 1);
  }
  if (normCwd.length === 0 || normCwd === '/') {
    return rawPath;
  }
  const prefix: string = `${normCwd}/`;
  if (rawPath.indexOf(prefix) === 0) {
    return rawPath.slice(prefix.length);
  }
  return rawPath;
}

function splitFileNameAndDir(displayPath: string): string[] {
  let cleaned: string = displayPath.split('\\').join('/');
  while (cleaned.length > 1 && cleaned.charAt(cleaned.length - 1) === '/') {
    cleaned = cleaned.slice(0, cleaned.length - 1);
  }
  const idx: number = cleaned.lastIndexOf('/');
  if (idx < 0) {
    return [cleaned.length > 0 ? cleaned : 'untitled', ''];
  }
  const name: string = cleaned.slice(idx + 1);
  const dir: string = cleaned.slice(0, idx);
  return [name.length > 0 ? name : cleaned, dir];
}

function rebuildFileDiffText(file: DiffFile): string {
  const lines: string[] = [];
  const p: string = file.path.length > 0 ? file.path : 'file';
  lines.push(`--- a/${p}`);
  lines.push(`+++ b/${p}`);
  for (let i = 0; i < file.lines.length; i++) {
    const dl: DiffLine = file.lines[i];
    if (dl.kind === 'hunk') {
      lines.push(dl.text);
    } else if (dl.kind === 'add') {
      lines.push(`+${dl.text}`);
    } else if (dl.kind === 'del') {
      lines.push(`-${dl.text}`);
    } else if (dl.kind === 'ctx') {
      lines.push(` ${dl.text}`);
    } else {
      lines.push(dl.text);
    }
  }
  return lines.join('\n');
}

function trimTrailingNewlines(s: string): string {
  let end: number = s.length;
  while (end > 0 && (s.charAt(end - 1) === '\n' || s.charAt(end - 1) === '\r')) {
    end--;
  }
  return s.slice(0, end);
}

function extractDiffFilesFromTool(tool: ToolProgress): DiffFile[] {
  const hints: string = tool.tool_hints !== undefined ? tool.tool_hints : '';
  if (hints.length > 0) {
    const src: string = trimTrailingNewlines(extractDiffSource(hints));
    if (src.length > 0) {
      return parseUnifiedDiff(src);
    }
  }
  const detail: string = tool.detail !== undefined ? tool.detail : '';
  if (detail.length > 0) {
    const src: string = trimTrailingNewlines(extractDiffSource(detail));
    if (src.length > 0) {
      return parseUnifiedDiff(src);
    }
  }
  return [];
}

/**
 * 聚合一轮次中所有工具产生的文件改动（按路径去重累加）。
 * 若历史迭代已折叠（`tool_hints` 为空），回落到后端随历史下发的 `changed_files` 摘要。
 */
export function aggregateTurnDiffs(
  iterations: HistoryIteration[],
  cwd: string,
  fallbackChangedFiles?: ChangedFileStat[],
): TurnDiffSummary {
  const order: string[] = [];
  const byPath: Map<string, FileAccum> = new Map<string, FileAccum>();

  for (let i = 0; i < iterations.length; i++) {
    const tools: ToolProgress[] | undefined = iterations[i].tools;
    if (tools === undefined) {
      continue;
    }
    for (let j = 0; j < tools.length; j++) {
      const parsed: DiffFile[] = extractDiffFilesFromTool(tools[j]);
      for (let k = 0; k < parsed.length; k++) {
        const df: DiffFile = parsed[k];
        const key: string = df.path.trim();
        if (key.length === 0) {
          continue;
        }
        if (df.adds === 0 && df.dels === 0 && df.lines.length === 0) {
          continue;
        }
        const chunk: string = rebuildFileDiffText(df);
        const existing: FileAccum | undefined = byPath.get(key);
        if (existing !== undefined) {
          existing.added += df.adds;
          existing.removed += df.dels;
          existing.chunks.push(chunk);
        } else {
          byPath.set(key, new FileAccum(key, df.adds, df.dels, [chunk]));
          order.push(key);
        }
      }
    }
  }

  if (order.length === 0 && fallbackChangedFiles !== undefined && fallbackChangedFiles.length > 0) {
    for (let i = 0; i < fallbackChangedFiles.length; i++) {
      const f: ChangedFileStat = fallbackChangedFiles[i];
      const key: string = f.path.trim();
      if (key.length === 0) {
        continue;
      }
      if (!byPath.has(key)) {
        byPath.set(key, new FileAccum(key, f.added, f.removed, []));
        order.push(key);
      }
    }
  }

  const files: TurnChangedFile[] = [];
  let totalAdded: number = 0;
  let totalRemoved: number = 0;
  for (let i = 0; i < order.length; i++) {
    const entry: FileAccum | undefined = byPath.get(order[i]);
    if (entry === undefined) {
      continue;
    }
    const displayPath: string = stripCwd(entry.path, cwd);
    const parts: string[] = splitFileNameAndDir(displayPath);
    files.push(
      new TurnChangedFile(
        entry.path,
        displayPath,
        parts[0],
        parts[1],
        entry.added,
        entry.removed,
        entry.chunks.join('\n'),
      ),
    );
    totalAdded += entry.added;
    totalRemoved += entry.removed;
  }

  return new TurnDiffSummary(files, totalAdded, totalRemoved);
}

/** 解析 hunk 头部 `@@ -a,b +c,d @@` 中的新文件起始行号 `c`。 */
function parseHunkNewStart(header: string): number {
  const plusIdx: number = header.indexOf('+');
  if (plusIdx < 0) {
    return 1;
  }
  let numStr: string = '';
  for (let i = plusIdx + 1; i < header.length; i++) {
    const ch: string = header.charAt(i);
    if (ch >= '0' && ch <= '9') {
      numStr += ch;
    } else {
      break;
    }
  }
  const n: number = Number(numStr);
  return Number.isFinite(n) && n > 0 ? n : 1;
}

/** 把 DiffFile 拆成带精确新文件行号区间的 Hunk 列表，供折叠上下文渲染。 */
/** 判断一行文本是否为引擎/工具输出截断占位符（如 `... (truncated)` / `... [truncated: ...]`）。 */
export function isDiffTruncationNotice(text: string): boolean {
  const t: string = text.trim().toLowerCase();
  if (t.length === 0) {
    return false;
  }
  return t === '... (truncated)'
    || t === '… (truncated)'
    || t === '(truncated)'
    || (t.startsWith('...') && t.includes('truncated'))
    || (t.startsWith('…') && t.includes('truncated'));
}

/** 检测原始 diff 文本末尾/内部是否包含引擎输出截断标记。 */
export function diffHasTruncationNotice(rawDiff: string): boolean {
  if (rawDiff.length === 0) {
    return false;
  }
  const lines: string[] = rawDiff.split('\n');
  const start: number = lines.length > 6 ? lines.length - 6 : 0;
  for (let i = start; i < lines.length; i++) {
    if (isDiffTruncationNotice(lines[i])) {
      return true;
    }
  }
  return false;
}

export function splitDiffIntoHunks(file: DiffFile): ParsedHunk[] {
  const hunks: ParsedHunk[] = [];
  let current: ParsedHunk | null = null;
  for (let i = 0; i < file.lines.length; i++) {
    const dl: DiffLine = file.lines[i];
    if (dl.kind === 'hunk') {
      if (current !== null && current.lines.length > 0) {
        hunks.push(current);
      }
      const ns: number = parseHunkNewStart(dl.text);
      current = new ParsedHunk(ns, ns - 1, []);
      continue;
    }
    if (current === null) {
      const start: number = dl.newNum > 0 ? dl.newNum : 1;
      current = new ParsedHunk(start, start - 1, []);
    }
    if (dl.kind === 'plain' && (dl.text.length === 0 || isDiffTruncationNotice(dl.text))) {
      continue;
    }
    current.lines.push(dl);
    if (dl.newNum > 0) {
      if (current.newEnd < current.newStart) {
        current.newStart = dl.newNum;
      }
      if (dl.newNum > current.newEnd) {
        current.newEnd = dl.newNum;
      }
    }
  }
  if (current !== null && current.lines.length > 0) {
    hunks.push(current);
  }
  return hunks;
}

/** 格式化相对时间（刚刚 / 4m ago / 2h ago / 3d ago）。 */
export function formatRelativeTime(iso: string, nowMs: number): string {
  if (iso.length === 0) {
    return '';
  }
  const parsed: number = Date.parse(iso);
  if (!Number.isFinite(parsed)) {
    return '';
  }
  const diffSec: number = Math.max(0, Math.floor((nowMs - parsed) / 1000));
  if (diffSec < 45) {
    return '刚刚';
  }
  const diffMin: number = Math.floor(diffSec / 60);
  if (diffMin < 60) {
    return `${diffMin}m ago`;
  }
  const diffHr: number = Math.floor(diffMin / 60);
  if (diffHr < 24) {
    return `${diffHr}h ago`;
  }
  const diffDay: number = Math.floor(diffHr / 24);
  if (diffDay < 30) {
    return `${diffDay}d ago`;
  }
  const d: Date = new Date(parsed);
  return `${d.getMonth() + 1}/${d.getDate()}`;
}

/** `/api/turn-diff/revert` 请求体（单文件或单块回滚）。 */
export class TurnRevertRequest {
  channel: string;
  chat_id: string;
  turn_id: number;
  path: string;

  constructor(channel: string, chatId: string, turnId: number, path: string) {
    this.channel = channel;
    this.chat_id = chatId;
    this.turn_id = turnId;
    this.path = path;
  }
}
