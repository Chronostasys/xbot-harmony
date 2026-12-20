/**
 * filelang.ets —— 文件类型语言徽标元数据与路径抽取（纯逻辑，可脱机单测）。
 *
 * 对齐最新 web `web/src/components/agent/FileLangLogo.tsx`（commit `0d49ffc0`）：
 *   · 文件类工具胶囊在完成态左侧展示 Antigravity 风格语言微徽标（PY / RS / GO / TS / JS / ETS / MD / {} 等），
 *     并在胶囊尾部补一枚紧凑绿勾 `✓`；
 *   · 全部语言色板收敛在 `core/`（不在 `components/` 中写任何 `#RRGGBB` 字面量，严守 color-literals 门禁）。
 */
import { withAlpha } from './bubble';
import { isLightPalette, paletteOf } from './theme';

export class FileLangMeta {
  id: string = '';
  tag: string = '';
  fg: string = '';
  bg: string = '';
  solid: boolean = false;

  constructor(id: string, tag: string, fg: string, bg: string, solid: boolean = false) {
    this.id = id;
    this.tag = tag;
    this.fg = fg;
    this.bg = bg;
    this.solid = solid;
  }
}

class LangSpec {
  id: string;
  tag: string;
  hex: string;
  solid: boolean;
  solidFg: string;

  constructor(id: string, tag: string, hex: string, solid: boolean = false, solidFg: string = '#FFFFFF') {
    this.id = id;
    this.tag = tag;
    this.hex = hex;
    this.solid = solid;
    this.solidFg = solidFg;
  }
}

const FILE_EXT_SPECS: Record<string, LangSpec> = {
  'py': new LangSpec('python', 'PY', '#3776AB'),
  'pyi': new LangSpec('python', 'PY', '#3776AB'),
  'rs': new LangSpec('rust', 'RS', '#C87A4B'),
  'go': new LangSpec('go', 'GO', '#00ADD8'),
  'ts': new LangSpec('ts', 'TS', '#3178C6', true, '#FFFFFF'),
  'tsx': new LangSpec('tsx', 'TS', '#3178C6', true, '#FFFFFF'),
  'js': new LangSpec('js', 'JS', '#F7DF1E', true, '#1A1A1A'),
  'jsx': new LangSpec('jsx', 'JS', '#F7DF1E', true, '#1A1A1A'),
  'mjs': new LangSpec('js', 'JS', '#F7DF1E', true, '#1A1A1A'),
  'cjs': new LangSpec('js', 'JS', '#F7DF1E', true, '#1A1A1A'),
  'ets': new LangSpec('arkts', 'ETS', '#0A59F7'),
  'cu': new LangSpec('cuda', 'CU', '#76B900'),
  'cuh': new LangSpec('cuda', 'CU', '#76B900'),
  'cpp': new LangSpec('cpp', 'C++', '#00599C'),
  'cc': new LangSpec('cpp', 'C++', '#00599C'),
  'cxx': new LangSpec('cpp', 'C++', '#00599C'),
  'hpp': new LangSpec('cpp', 'C++', '#00599C'),
  'c': new LangSpec('c', 'C', '#64748B'),
  'h': new LangSpec('c', 'H', '#64748B'),
  'sh': new LangSpec('shell', 'SH', '#4EAA25'),
  'bash': new LangSpec('shell', 'SH', '#4EAA25'),
  'zsh': new LangSpec('shell', 'SH', '#4EAA25'),
  'json': new LangSpec('json', '{}', '#D97706'),
  'jsonl': new LangSpec('json', '{}', '#D97706'),
  'json5': new LangSpec('json', '{}', '#D97706'),
  'md': new LangSpec('markdown', 'MD', '#64748B'),
  'mdx': new LangSpec('markdown', 'MD', '#64748B'),
  'yml': new LangSpec('yaml', 'YML', '#CB171E'),
  'yaml': new LangSpec('yaml', 'YML', '#CB171E'),
  'toml': new LangSpec('toml', 'TML', '#9C4121'),
  'sql': new LangSpec('sql', 'SQL', '#D97706'),
  'css': new LangSpec('css', 'CSS', '#264DE4'),
  'scss': new LangSpec('css', 'CSS', '#CC6699'),
  'html': new LangSpec('html', 'HTM', '#E34F26'),
  'htm': new LangSpec('html', 'HTM', '#E34F26'),
  'java': new LangSpec('java', 'JV', '#D97706'),
  'kt': new LangSpec('kotlin', 'KT', '#7F52FF'),
  'swift': new LangSpec('swift', 'SW', '#F05138'),
  'proto': new LangSpec('proto', 'PB', '#0891B2'),
  'xml': new LangSpec('xml', 'XML', '#D97706'),
  'txt': new LangSpec('text', 'TXT', '#64748B'),
};

const DOCKER_SPEC: LangSpec = new LangSpec('docker', 'DK', '#2496ED');
const MAKE_SPEC: LangSpec = new LangSpec('make', 'MK', '#64748B');

function buildMeta(spec: LangSpec, light: boolean): FileLangMeta {
  if (spec.solid) {
    return new FileLangMeta(spec.id, spec.tag, spec.solidFg, spec.hex, true);
  }
  const bgAlpha: number = light ? 0.14 : 0.22;
  // 深色下中性灰（MD/C/MK）提亮一档保证可读性
  let fg: string = spec.hex;
  if (!light && spec.hex === '#64748B') {
    fg = '#94A3B8';
  } else if (!light && spec.hex === '#00599C') {
    fg = '#60A5FA';
  } else if (!light && spec.hex === '#D97706') {
    fg = '#F59E0B';
  }
  return new FileLangMeta(spec.id, spec.tag, fg, withAlpha(fg, bgAlpha), false);
}

/** 是否为 ApplyPatch 工具（兼容 PascalCase 与 snake_case）。 */
export function isApplyPatchTool(toolName: string): boolean {
  const n: string = toolName.trim();
  return n === 'ApplyPatch' || n === 'apply_patch';
}

/** 是否为文件操作/检索类工具（允许展示文件语言徽标）。 */
export function isFilePathTool(toolName: string): boolean {
  const n: string = toolName.trim();
  return n === 'Read' || n === 'FileReplace' || n === 'FileCreate' || n === 'ApplyPatch'
    || n === 'apply_patch' || n === 'Edit' || n === 'MultiEdit' || n === 'Write' || n === 'ViewImage'
    || n === 'view_image' || n === 'FileRead' || n === 'Grep' || n === 'Glob';
}

/** 清理路径首尾引号、查询串与行号后缀（如 `Index.ets:120-160`）。 */
function cleanFileCandidate(raw: string): string {
  let s: string = raw.trim();
  while (s.length > 0 && (s.charAt(0) === '"' || s.charAt(0) === '\'' || s.charAt(0) === '`' || s.charAt(0) === '(')) {
    s = s.substring(1);
  }
  while (s.length > 0) {
    const ch: string = s.charAt(s.length - 1);
    if (ch === '"' || ch === '\'' || ch === '`' || ch === ')' || ch === ',' || ch === ';') {
      s = s.substring(0, s.length - 1);
    } else {
      break;
    }
  }
  const qIdx: number = s.indexOf('?');
  if (qIdx >= 0) {
    s = s.substring(0, qIdx);
  }
  const hIdx: number = s.indexOf('#');
  if (hIdx >= 0) {
    s = s.substring(0, hIdx);
  }
  // 去掉 `:123` / `:123-456` 行号后缀
  s = s.replace(/:\d+(?:-\d+)?$/, '');
  return s;
}

/** 从文件路径解析语言徽标元数据（按主题明暗自适应底纹对比度）。 */
export function getFileLangMeta(filePath: string, theme: string = 'dark'): FileLangMeta | null {
  if (filePath.length === 0) {
    return null;
  }
  const clean: string = cleanFileCandidate(filePath);
  if (clean.length === 0) {
    return null;
  }
  const slashIdx: number = Math.max(clean.lastIndexOf('/'), clean.lastIndexOf('\\'));
  const base: string = slashIdx >= 0 ? clean.substring(slashIdx + 1) : clean;
  if (base.length === 0) {
    return null;
  }
  const lower: string = base.toLowerCase();
  const light: boolean = isLightPalette(paletteOf(theme));
  if (lower === 'dockerfile' || lower.startsWith('dockerfile.')) {
    return buildMeta(DOCKER_SPEC, light);
  }
  if (lower === 'makefile') {
    return buildMeta(MAKE_SPEC, light);
  }
  const dot: number = lower.lastIndexOf('.');
  if (dot <= 0 || dot >= lower.length - 1) {
    return null;
  }
  const ext: string = lower.substring(dot + 1);
  const spec: LangSpec | undefined = FILE_EXT_SPECS[ext];
  if (spec === undefined) {
    return null;
  }
  return buildMeta(spec, light);
}

/** 从文本片段中抽取第一个命中已知文件扩展名的路径 token。 */
function findFileTokenInText(text: string): string {
  const parts: string[] = text.trim().split(/\s+/);
  for (let i = 0; i < parts.length; i++) {
    const tok: string = parts[i];
    if (tok.length === 0) {
      continue;
    }
    if (getFileLangMeta(tok) !== null) {
      return tok;
    }
  }
  return '';
}

/** 从可能包含字面量 `\\n` / `\\r` 转义的 Codex patch 片段中抽取所有目标文件路径。 */
function collectCodexPatchPaths(src: string, out: string[], seen: Set<string>): void {
  if (src.length === 0) {
    return;
  }
  const normalized: string = src.replace(/\\r\\n/g, '\n').replace(/\\n/g, '\n').replace(/\\r/g, '\n');
  const lines: string[] = normalized.split('\n');
  const push = (raw: string): void => {
    const clean: string = cleanFileCandidate(raw);
    if (clean.length > 0 && !seen.has(clean)) {
      seen.add(clean);
      out.push(clean);
    }
  };
  for (let i = 0; i < lines.length; i++) {
    const line: string = lines[i].trim();
    const m: RegExpExecArray | null = /\*\*\* (?:Add|Update|Delete) File:\s*([^\r\n"]+)/.exec(line);
    if (m !== null && m[1] !== undefined) {
      push(m[1]);
      continue;
    }
    const mv: RegExpExecArray | null = /\*\*\* Move to:\s*([^\r\n"]+)/.exec(line);
    if (mv !== null && mv[1] !== undefined) {
      push(mv[1]);
    }
  }
}

/**
 * 抽取 ApplyPatch 的全部目标文件路径（对齐 web `ToolRender.tsx:extractApplyPatchPaths` + 兼容折叠历史 JSON label）：
 *   1. `tool_hints` 结构化 JSON `files` 或 unified diff `+++ b/...`；
 *   2. `args` JSON（`patch` / `input`）或原始 Codex patch；
 *   3. `summary`（`M/A/D/R path`）；
 *   4. `label`（支持 `ApplyPatch: /path/foo.md` 与后端 default 分支产出的 `ApplyPatch: {"patch":"*** Begin Patch\\n*** Update File: ...`）。
 */
export function extractApplyPatchPaths(
  label?: string,
  args?: string,
  summary?: string,
  toolHints?: string,
): string[] {
  const out: string[] = [];
  const seen: Set<string> = new Set<string>();
  const push = (raw: string): void => {
    const clean: string = cleanFileCandidate(raw);
    if (clean.length > 0 && !seen.has(clean)) {
      seen.add(clean);
      out.push(clean);
    }
  };
  // 1. tool_hints（结构化 JSON files 或 unified diff +++ 头）
  if (toolHints !== undefined && toolHints.length > 0) {
    const trimmedH: string = toolHints.trim();
    if (trimmedH.charAt(0) === '{') {
      try {
        const obj: Record<string, Object> = JSON.parse(trimmedH) as Record<string, Object>;
        const filesVal: Object = obj['files'];
        if (Array.isArray(filesVal)) {
          const arr: Object[] = filesVal as Object[];
          for (let i = 0; i < arr.length; i++) {
            if (typeof arr[i] === 'string') {
              push(arr[i] as string);
            }
          }
        }
      } catch (_e) {
        // 非 JSON hints，走 unified diff 扫描
      }
    }
    if (out.length === 0) {
      const hLines: string[] = toolHints.split('\n');
      for (let i = 0; i < hLines.length; i++) {
        const l: string = hLines[i].trim();
        if (l.startsWith('+++ ')) {
          let p: string = l.substring(4).trim();
          if (p.startsWith('b/')) {
            p = p.substring(2);
          }
          if (p !== '/dev/null') {
            push(p);
          }
        }
      }
    }
  }
  // 2. args（JSON patch/input 或原始 Codex patch）
  if (args !== undefined && args.length > 0) {
    let extracted: boolean = false;
    try {
      const parsed: Record<string, Object> = JSON.parse(args) as Record<string, Object>;
      if (parsed !== null && typeof parsed === 'object') {
        const patchVal: Object = parsed['patch'] !== undefined ? parsed['patch'] : parsed['input'];
        if (typeof patchVal === 'string' && patchVal.length > 0) {
          collectCodexPatchPaths(patchVal, out, seen);
          extracted = true;
        }
      }
    } catch (_e) {
      // 流式截断 JSON 或裸 patch 文本
    }
    if (!extracted) {
      collectCodexPatchPaths(args, out, seen);
    }
  }
  // 3. summary（`M/A/D/R path`）
  if (out.length === 0 && summary !== undefined && summary.length > 0) {
    const sLines: string[] = summary.split('\n');
    for (let i = 0; i < sLines.length; i++) {
      const l: string = sLines[i].trim();
      const rm: RegExpExecArray | null = /^R\s+.+?\s*->\s*(.+)$/.exec(l);
      if (rm !== null && rm[1] !== undefined) {
        push(rm[1]);
        continue;
      }
      const m: RegExpExecArray | null = /^[AMD]\s+(.+)$/.exec(l);
      if (m !== null && m[1] !== undefined) {
        push(m[1]);
      }
    }
  }
  // 4. label（兼容折叠历史下仅剩 label 的场景：含 Codex patch 转义文本或直接路径）
  if (out.length === 0 && label !== undefined && label.length > 0) {
    collectCodexPatchPaths(label, out, seen);
    if (out.length === 0) {
      const colonIdx: number = label.indexOf(': ');
      const rest: string = colonIdx >= 0 ? label.substring(colonIdx + 2).trim() : label.trim();
      if (rest.length > 0 && rest.charAt(0) !== '{') {
        const hit: string = findFileTokenInText(rest);
        if (hit.length > 0) {
          push(hit);
        }
      }
    }
  }
  return out;
}

/**
 * 为 ApplyPatch 胶囊生成干净紧凑的展示文案（对齐 web `FoldedToolGroup.tsx:toolParam`）：
 *   · 单文件 → `ApplyPatch: 01-design.md`（不再裸露 `{"patch":"*** Begin Patch...`）；
 *   · 多文件 → `ApplyPatch: 01-design.md +2`；
 *   · 非 ApplyPatch 或无路径信息时原样返回 `fallbackLabel`。
 */
export function formatApplyPatchPillLabel(
  toolName: string,
  fallbackLabel: string,
  args?: string,
  summary?: string,
  toolHints?: string,
): string {
  if (!isApplyPatchTool(toolName)) {
    return fallbackLabel;
  }
  const paths: string[] = extractApplyPatchPaths(fallbackLabel, args, summary, toolHints);
  if (paths.length === 0) {
    return fallbackLabel;
  }
  const first: string = paths[0];
  const slashIdx: number = Math.max(first.lastIndexOf('/'), first.lastIndexOf('\\'));
  const base: string = slashIdx >= 0 && slashIdx < first.length - 1 ? first.substring(slashIdx + 1) : first;
  const displayName: string = toolName.trim().length > 0 ? toolName.trim() : 'ApplyPatch';
  const param: string = paths.length > 1 ? `${base} +${paths.length - 1}` : base;
  return `${displayName}: ${param}`;
}

/** 从工具调用的 `name` / `label` / `args` / `summary` / `toolHints` 中抽取目标文件路径（对齐 web `extractToolFilePath`）。 */
export function extractToolFilePath(
  toolName: string,
  label?: string,
  args?: string,
  summary?: string,
  toolHints?: string,
): string {
  if (!isFilePathTool(toolName)) {
    return '';
  }
  // 0. ApplyPatch 专用抽取（覆盖折叠历史 JSON 转义 label / args.patch / tool_hints / summary）
  if (isApplyPatchTool(toolName)) {
    const patchPaths: string[] = extractApplyPatchPaths(label, args, summary, toolHints);
    for (let i = 0; i < patchPaths.length; i++) {
      if (getFileLangMeta(patchPaths[i]) !== null) {
        return patchPaths[i];
      }
    }
    return patchPaths.length > 0 ? patchPaths[0] : '';
  }
  // 1. JSON args（最可靠：不受 label 截断影响）
  if (args !== undefined && args.length > 0) {
    try {
      const parsed: Record<string, Object> = JSON.parse(args) as Record<string, Object>;
      if (parsed !== null && typeof parsed === 'object') {
        const keys: string[] = ['path', 'file_path', 'target_file', 'filename', 'file'];
        for (let i = 0; i < keys.length; i++) {
          const val: Object = parsed[keys[i]];
          if (typeof val === 'string' && getFileLangMeta(val) !== null) {
            return val;
          }
        }
        const patchVal: Object = parsed['patch'] !== undefined ? parsed['patch'] : parsed['input'];
        if (typeof patchVal === 'string') {
          const m: RegExpExecArray | null = /\*\*\* (?:Add|Update|Delete) File:\s*([^\r\n]+)/.exec(patchVal);
          if (m !== null && m[1] !== undefined && getFileLangMeta(m[1].trim()) !== null) {
            return m[1].trim();
          }
        }
      }
    } catch (_e) {
      const m: RegExpExecArray | null = /\*\*\* (?:Add|Update|Delete) File:\s*([^\r\n]+)/.exec(args);
      if (m !== null && m[1] !== undefined && getFileLangMeta(m[1].trim()) !== null) {
        return m[1].trim();
      }
    }
  }
  // 2. label（兼容 `Read: foo/bar.ets`、`FileReplace  /path/status.md`、`Grep "x" in /a/b.cpp`）
  if (label !== undefined && label.length > 0) {
    const colonIdx: number = label.indexOf(': ');
    if (colonIdx >= 0) {
      const afterColon: string = label.substring(colonIdx + 2);
      const hit: string = findFileTokenInText(afterColon);
      if (hit.length > 0) {
        return hit;
      }
    }
    const trimmed: string = label.trim();
    const rest: string = trimmed.startsWith(toolName)
      ? trimmed.substring(toolName.length).trim()
      : trimmed;
    const hit2: string = findFileTokenInText(rest);
    if (hit2.length > 0) {
      return hit2;
    }
  }
  return '';
}

/**
 * 移动端窄胶囊路径精简：文件类工具参数若是深层路径（如 `/Users/.../napi_init.cpp`），
 * 仅展示文件名（`napi_init.cpp`），避免在半宽胶囊里被 `+N -M ✓` 挤成无意义的 `/...`。
 */
export function shortFileParamForPill(toolName: string, param: string): string {
  if (!isFilePathTool(toolName) || param.length === 0) {
    return param;
  }
  const trimmed: string = param.trim();
  // 含空格说明不是纯路径（如 Grep `"pattern" in /path/file.cpp`），保持原样
  if (trimmed.indexOf(' ') >= 0 || trimmed.indexOf('\t') >= 0) {
    return param;
  }
  const slashIdx: number = Math.max(trimmed.lastIndexOf('/'), trimmed.lastIndexOf('\\'));
  if (slashIdx < 0 || slashIdx >= trimmed.length - 1) {
    return param;
  }
  const base: string = trimmed.substring(slashIdx + 1);
  return base.length > 0 ? base : param;
}
