/**
 * Unified diff 解析 —— **逐字移植** web `src/components/agent/DiffView.tsx` 的
 * `extractDiffSource()` + `parseUnifiedDiff()`（本工程自己的代码，属"对齐"而非重造）。
 *
 * web 的语义（必须保持一致，否则同一份 diff 在两端行号/增删统计会不一致）：
 *  · 文件头：`+++ b/path` 开一个新文件段（路径取这里，去掉 `b/` 前缀）；`--- a/…`/`diff `/`index ` 跳过。
 *  · 块头：`@@ -旧起,数 +新起,数 @@` —— 记录旧/新**起始行号**（后续 ctx/add/del 逐行自增）。
 *  · `+` ⇒ add（吃新行号）；`-` ⇒ del（吃旧行号）；` ` 或空 ⇒ ctx（两个都吃）；其它 ⇒ plain。
 *  · 段内无行的文件段被丢弃（`filter(f => f.lines.length > 0)`）。
 *
 * 纯函数 ⇒ 可脱机单测（`tools/tests/diffparse.test.ts`）。
 */

export const DIFF_ADD: string = 'add';
export const DIFF_DEL: string = 'del';
export const DIFF_CTX: string = 'ctx';
export const DIFF_HUNK: string = 'hunk';
export const DIFF_META: string = 'meta';
export const DIFF_PLAIN: string = 'plain';

export class DiffLine {
  kind: string = DIFF_PLAIN;
  /** 行内容（**不含**前导 +/-/空格 标记）。 */
  text: string = '';
  /** 1-based 旧文件行号（del / ctx 行有）。0 = 无。 */
  oldNum: number = 0;
  /** 1-based 新文件行号（add / ctx 行有）。0 = 无。 */
  newNum: number = 0;
}

export class DiffFile {
  /** 头部展示的路径（来自 `+++` 行）。 */
  path: string = '';
  lines: DiffLine[] = [];
  adds: number = 0;
  dels: number = 0;
}

interface StructuredDiffHintJson {
  kind?: string;
  diff?: string;
  files?: string[];
}

export class StructuredDiffHints {
  diff: string = '';
  files: string[] = [];
}

/** 解析结构化 JSON diff hints (`{"kind":"diff","diff":"...","files":[...]}`)。 */
export function parseStructuredDiffHints(hints: string): StructuredDiffHints | null {
  const trimmed: string = hints.trim();
  if (!startsWith(trimmed, '{')) { return null; }
  try {
    const parsed: StructuredDiffHintJson = JSON.parse(trimmed) as StructuredDiffHintJson;
    if (parsed.kind === 'diff' && typeof parsed.diff === 'string') {
      const out: StructuredDiffHints = new StructuredDiffHints();
      out.diff = parsed.diff;
      if (Array.isArray(parsed.files)) {
        for (let i = 0; i < parsed.files.length; i++) {
          const item: string = parsed.files[i];
          if (typeof item === 'string' && item.trim().length > 0) {
            out.files.push(item.trim());
          }
        }
      }
      return out;
    }
  } catch {
    // 非 JSON，走旧版 Markdown 围栏解析
  }
  return null;
}

/**
 * 从 ToolHints 里抽出 diff 源。
 * 优先解析结构化 JSON (`{"kind":"diff","diff":"...","files":[...]}`)，
 * 兼容旧版 `"```diff\n<diff>\n```"`（取最外层闭合围栏，防止 Markdown 内部代码块截断）。
 */
export function extractDiffSource(hints: string): string {
  const structured: StructuredDiffHints | null = parseStructuredDiffHints(hints);
  if (structured !== null) {
    return structured.diff;
  }
  const openTag: string = '```diff\n';
  const openIdx: number = hints.indexOf(openTag);
  if (openIdx >= 0) {
    const start: number = openIdx + openTag.length;
    const trimmedEnd: string = hints.trimEnd();
    if (trimmedEnd.length >= start + 3 && trimmedEnd.substring(trimmedEnd.length - 3) === '```') {
      return trimmedEnd.substring(start, trimmedEnd.length - 3);
    }
    return hints.substring(start);
  }
  return hints;
}

/** diff 里是否"看起来有内容"（用于决定要不要渲染 diff 卡）。 */
export function hasDiffBody(hints: string): boolean {
  if (hints.length === 0) { return false; }
  const src: string = extractDiffSource(hints);
  return src.indexOf('@@') >= 0 || src.indexOf('\n+') >= 0 || src.indexOf('\n-') >= 0
    || src.startsWith('+') || src.startsWith('-');
}

function startsWith(s: string, p: string): boolean {
  return s.length >= p.length && s.substring(0, p.length) === p;
}

const UNIX_ROOT_PREFIX_RE: RegExp = /^(?:home|Users|etc|opt|var|tmp|usr|root|srv|nvme|mnt|data)\//;

function stripLeadingSlashes(s: string): string {
  let i: number = 0;
  while (i < s.length && s.charAt(i) === '/') { i++; }
  return s.substring(i);
}

/** 还原后端 `computeUnifiedDiff` 去掉的前导 `/`（`b/home/...` → `/home/...`）。 */
export function normalizeDiffPath(rawPath: string, knownPaths?: string[]): string {
  let p: string = rawPath.trim();
  if (startsWith(p, 'b/')) { p = p.substring(2); }
  if (p.length === 0 || startsWith(p, '/')) { return p; }
  if (knownPaths !== undefined) {
    for (let i = 0; i < knownPaths.length; i++) {
      const kp: string = knownPaths[i];
      if (startsWith(kp, '/') && stripLeadingSlashes(kp) === p) {
        return kp;
      }
    }
  }
  if (UNIX_ROOT_PREFIX_RE.test(p)) { return '/' + p; }
  return p;
}

/** 解析 unified diff ⇒ 逐文件分组。 */
export function parseUnifiedDiff(diff: string, knownPaths?: string[]): DiffFile[] {
  const files: DiffFile[] = [];
  let current: DiffFile | null = null;
  let oldLine: number = 0;
  let newLine: number = 0;

  const pushLine = (ln: DiffLine): void => {
    if (current === null) {
      current = new DiffFile();
      files.push(current);
    }
    const f: DiffFile = current as DiffFile;
    f.lines.push(ln);
    if (ln.kind === DIFF_ADD) { f.adds++; }
    if (ln.kind === DIFF_DEL) { f.dels++; }
  };

  const raw: string[] = diff.split('\n');
  for (let i = 0; i < raw.length; i++) {
    const line: string = raw[i];

    if (startsWith(line, '+++ ')) {
      // 新文件段开始 —— 路径取 `+++ b/path` 去掉 `b/` 并还原绝对路径前导 `/`
      const p: string = normalizeDiffPath(line.substring(4), knownPaths);
      current = new DiffFile();
      current.path = p;
      files.push(current);
      continue;
    }
    if (startsWith(line, '--- ') || startsWith(line, 'diff ') || startsWith(line, 'index ')) {
      continue;
    }
    if (startsWith(line, '@@')) {
      const m: RegExpExecArray | null = /@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@/.exec(line);
      if (m !== null) {
        oldLine = parseInt(m[1], 10);
        newLine = parseInt(m[2], 10);
      }
      const ln: DiffLine = new DiffLine();
      ln.kind = DIFF_HUNK;
      ln.text = line;
      pushLine(ln);
      continue;
    }
    if (startsWith(line, '+')) {
      const ln: DiffLine = new DiffLine();
      ln.kind = DIFF_ADD;
      ln.text = line.substring(1);
      ln.newNum = newLine;
      newLine++;
      pushLine(ln);
      continue;
    }
    if (startsWith(line, '-')) {
      const ln: DiffLine = new DiffLine();
      ln.kind = DIFF_DEL;
      ln.text = line.substring(1);
      ln.oldNum = oldLine;
      oldLine++;
      pushLine(ln);
      continue;
    }
    if (startsWith(line, ' ') || line.length === 0) {
      if (line.length === 0 && current === null) { continue; }
      const ln: DiffLine = new DiffLine();
      ln.kind = DIFF_CTX;
      ln.text = line.length > 0 ? line.substring(1) : '';
      ln.oldNum = oldLine;
      ln.newNum = newLine;
      oldLine++;
      newLine++;
      pushLine(ln);
      continue;
    }
    const ln: DiffLine = new DiffLine();
    ln.kind = DIFF_PLAIN;
    ln.text = line;
    pushLine(ln);
  }

  const out: DiffFile[] = [];
  for (let i = 0; i < files.length; i++) {
    if (files[i].lines.length > 0) { out.push(files[i]); }
  }
  return out;
}

/** 块头拆分：`@@ -a,b +c,d @@` 与尾随的上下文说明（web `DiffLineRow` 把尾注用 muted 显示）。 */
export class HunkParts {
  /** `@@ … @@` 本体（含两个 @@）。 */
  marker: string = '';
  /** `@@` 之后的尾注（web 用 muted 显示；空则不显示）。 */
  rest: string = '';
}

export function splitHunk(text: string): HunkParts {
  const p: HunkParts = new HunkParts();
  const idx: number = text.indexOf('@@', 2);
  if (idx < 0) {
    p.marker = text;
    return p;
  }
  p.marker = text.substring(0, idx + 2);
  p.rest = text.substring(idx + 2).trim();
  return p;
}

/** Diff 增删行数统计（供工具胶囊尾部展示 `+N -M` 紧凑统计）。 */
export class DiffStats {
  adds: number = 0;
  dels: number = 0;
}

/** 是否为文件编辑/补丁类工具（展示 `+N -M` 统计的白名单）。 */
export function isDiffEditTool(toolName: string): boolean {
  const n: string = toolName.trim();
  return n === 'ApplyPatch' || n === 'apply_patch' || n === 'Edit' || n === 'MultiEdit'
    || n === 'FileReplace' || n === 'FileCreate' || n === 'Write';
}

function countRawLines(s: string): number {
  if (s.length === 0) {
    return 0;
  }
  let n: number = 1;
  for (let i = 0; i < s.length; i++) {
    if (s.charAt(i) === '\n') {
      n++;
    }
  }
  if (s.charAt(s.length - 1) === '\n') {
    n--;
  }
  return n;
}

function countCodexPatchLines(src: string, out: DiffStats): void {
  const normalized: string = src.replace(/\\r\\n/g, '\n').replace(/\\n/g, '\n').replace(/\\r/g, '\n');
  const lines: string[] = normalized.split('\n');
  let inFile: boolean = false;
  for (let i = 0; i < lines.length; i++) {
    const line: string = lines[i];
    if (line.startsWith('*** Add File:') || line.startsWith('*** Update File:') || line.startsWith('*** Delete File:')) {
      inFile = true;
      continue;
    }
    if (line.startsWith('*** End Patch') || line.startsWith('*** Move to:') || line.startsWith('@@')) {
      continue;
    }
    if (!inFile) {
      continue;
    }
    if (line.startsWith('+') && !line.startsWith('+++')) {
      out.adds++;
    } else if (line.startsWith('-') && !line.startsWith('---')) {
      out.dels++;
    }
  }
}

/**
 * 从编辑/补丁工具提取 `+added / -removed` 行数（对齐 web `FoldedToolGroup.tsx:extractToolDiffStats`）：
 *   1. 优先采用后端预计算 `diff_adds / diff_dels`（折叠历史回合仍完整保留）；
 *   2. 回退解析 `tool_hints` / `detail` 中的 unified diff；
 *   3. 回退解析 `args`（Codex patch、`FileCreate.content`、`old_string/new_string`）；
 *   4. 最后匹配 `summary` / `detail` 中的 `+N -M` 片段。
 */
export function extractDiffStats(
  toolName: string,
  hints?: string,
  detail?: string,
  summary?: string,
  diffAdds?: number,
  diffDels?: number,
  args?: string,
): DiffStats {
  const out: DiffStats = new DiffStats();
  if (!isDiffEditTool(toolName)) {
    return out;
  }
  const preAdds: number = diffAdds !== undefined && diffAdds > 0 ? diffAdds : 0;
  const preDels: number = diffDels !== undefined && diffDels > 0 ? diffDels : 0;
  if (preAdds > 0 || preDels > 0) {
    out.adds = preAdds;
    out.dels = preDels;
    return out;
  }
  const srcCandidate: string = (hints !== undefined && hints.length > 0)
    ? hints
    : ((detail !== undefined && detail.length > 0) ? detail : '');
  if (srcCandidate.length > 0 && hasDiffBody(srcCandidate)) {
    const src: string = extractDiffSource(srcCandidate);
    const files: DiffFile[] = parseUnifiedDiff(src);
    for (let i = 0; i < files.length; i++) {
      out.adds += files[i].adds;
      out.dels += files[i].dels;
    }
    if (out.adds > 0 || out.dels > 0) {
      return out;
    }
  }
  if (args !== undefined && args.length > 0) {
    try {
      const parsed: Record<string, Object> = JSON.parse(args) as Record<string, Object>;
      if (parsed !== null && typeof parsed === 'object') {
        const patchVal: Object = parsed['patch'];
        if (typeof patchVal === 'string' && patchVal.length > 0) {
          countCodexPatchLines(patchVal, out);
          if (out.adds > 0 || out.dels > 0) {
            return out;
          }
        }
        const inputVal: Object = parsed['input'];
        if (typeof inputVal === 'string' && inputVal.indexOf('*** Begin Patch') >= 0) {
          countCodexPatchLines(inputVal, out);
          if (out.adds > 0 || out.dels > 0) {
            return out;
          }
        }
        if (toolName.trim() === 'FileCreate') {
          const contentVal: Object = parsed['content'];
          if (typeof contentVal === 'string' && contentVal.length > 0) {
            out.adds = countRawLines(contentVal);
            return out;
          }
        }
        const oldVal: Object = parsed['old_string'];
        const newVal: Object = parsed['new_string'];
        if (typeof oldVal === 'string' || typeof newVal === 'string') {
          const a: number = typeof newVal === 'string' ? countRawLines(newVal) : 0;
          const d: number = typeof oldVal === 'string' ? countRawLines(oldVal) : 0;
          if (a > 0 || d > 0) {
            out.adds = a;
            out.dels = d;
            return out;
          }
        }
      }
    } catch (_e) {
      if (args.indexOf('*** Begin Patch') >= 0) {
        countCodexPatchLines(args, out);
        if (out.adds > 0 || out.dels > 0) {
          return out;
        }
      }
    }
  }
  const fallback: string = (summary !== undefined && summary.length > 0)
    ? summary
    : (detail !== undefined ? detail : '');
  if (fallback.length > 0) {
    const m: RegExpExecArray | null = /(?:^|[\s(,])(\+\d+)\s*[/,\s]\s*(-\d+)(?:$|[\s),])/.exec(fallback);
    if (m !== null) {
      out.adds = parseInt(m[1].substring(1), 10);
      out.dels = parseInt(m[2].substring(1), 10);
    }
  }
  return out;
}
