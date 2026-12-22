/**
 * compaction.ets —— 「上下文压缩点」（compaction）的**纯逻辑**：摘要拆分 + 迭代锚定。
 *
 * 权威基准（web）：
 *   · 组件形态/文案：`web/src/components/agent/CompactionDivider.tsx`
 *        - `:20-27`  splitMarker(content) → { title, body }（正文可展开）
 *        - `:26`     title 兜底恒为 `'[Compacted context]'`
 *        - `:50`     胶囊文案 `t('agent.compacted')`
 *        - `web/src/i18n/zh-CN.ts:236`  compacted: '上下文已压缩'
 *   · 出现位置（锚定）：`web/src/components/agent/TurnBody.tsx:986-1013`（compactionByIter）
 *        - anchor = 「已渲染迭代号中 ≤ afterIteration 的**最大者**」；0 = 第一个迭代之前
 *        - `:996-1003` 窗口外挂起：afterIteration 落在已加载窗口**之前** ⇒ 不渲染
 *          （否则 anchor 会 fallback 到 0、冒充 turn 开头的压缩 —— 时间线错乱）
 *
 * ⛔ 本文件属 `core/`：`tools/tests/run.sh` 把它当**纯 TS** 编译 ⇒
 *    **禁止** import 任何 ArkUI / `@ohos.*` 全局类型（会 TS2307）。同时 ArkTS 禁
 *    「无类型对象字面量」⇒ 返回值一律用 `class`（不得用 `{...}` 字面量作类型）。
 */
import type { WebCompaction } from './chattypes';
import type { HistoryCompaction } from './types';

/** 胶囊文案（web `i18n/zh-CN.ts:236` 的 `agent.compacted`）。原生端文案硬编码为中文。 */
export const COMPACTED_LABEL: string = '上下文已压缩';

/** 摘要标题兜底（web `CompactionDivider.tsx:26`）。 */
export const DEFAULT_MARKER_TITLE: string = '[Compacted context]';

/**
 * 因果坐标短标（对齐 web `CompactionDivider.tsx:50-51`）：
 *   `afterIteration > 0` ⇒ `ITER #22`；否则 ⇒ `TURN HEAD`。
 */
export function compactionCoordBadge(afterIteration: number): string {
  return afterIteration > 0 ? `ITER #${afterIteration}` : 'TURN HEAD';
}

/**
 * 展开后的 Memory Crystal 标题（对齐 web `CompactionDivider.tsx:116-119`）：
 *   `CAUSAL ANCHOR · AFTER ITER #22` / `CAUSAL ANCHOR · TURN HEAD`。
 */
export function compactionAnchorTitle(afterIteration: number): string {
  return afterIteration > 0
    ? `CAUSAL ANCHOR · AFTER ITER #${afterIteration}`
    : 'CAUSAL ANCHOR · TURN HEAD';
}

/**
 * 压缩摘要规模遥测（对齐 web `CompactionDivider.tsx:37-41`）：
 *   ≤0 ⇒ 空串；≥1000 ⇒ `Σ 6.2k`；其余 ⇒ `Σ 420c`。
 */
export function formatCompactionDensity(chars: number): string {
  if (chars <= 0) {
    return '';
  }
  if (chars >= 1000) {
    return `Σ ${(chars / 1000).toFixed(1)}k`;
  }
  return `Σ ${chars}c`;
}

function pad2(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

/**
 * 压缩点 24h 时间戳（对齐 web `CompactionDivider.tsx:25-35`：`HH:mm:ss`）。
 * 无效/空字符串返回空串（不渲染）。
 */
export function formatCompactionTime(ts?: string): string {
  if (ts === undefined || ts === null || ts.length === 0) {
    return '';
  }
  const d: Date = new Date(ts);
  const ms: number = d.getTime();
  if (Number.isNaN(ms)) {
    return '';
  }
  return `${pad2(d.getHours())}:${pad2(d.getMinutes())}:${pad2(d.getSeconds())}`;
}

/** 压缩标记的拆分结果（title + body）。ArkTS 禁无类型对象字面量 ⇒ class。 */
export class CompactMarker {
  /** 首行标题（空 ⇒ 兜底 `DEFAULT_MARKER_TITLE`）。 */
  title: string = DEFAULT_MARKER_TITLE;
  /** 其余行 = 可展开的摘要正文（空串 = 无正文 ⇒ 胶囊不可展开、不显示箭头）。 */
  body: string = '';
}

/**
 * 把 `"[Compacted context]\n\n<summary>"` 拆成 标题 + 正文 —— **逐字对齐** web
 * `CompactionDivider.tsx:20-27` 的 `splitMarker`（含"首行取标题、其余为正文"）。
 */
export function splitMarker(content: string | undefined): CompactMarker {
  const out: CompactMarker = new CompactMarker();
  const c: string = content !== undefined ? content : '';
  const trimmed: string = c.trimStart();
  const firstLineEnd: number = trimmed.indexOf('\n');
  const rawTitle: string = firstLineEnd === -1 ? trimmed : trimmed.slice(0, firstLineEnd).trim();
  const body: string = firstLineEnd === -1 ? '' : trimmed.slice(firstLineEnd + 1).trim();
  out.title = rawTitle.length > 0 ? rawTitle : DEFAULT_MARKER_TITLE;
  out.body = body;
  return out;
}

/**
 * 迭代号 → 该迭代块**之后**要渲染的压缩点列表（对齐 web `TurnBody.compactionByIter`）。
 *
 * 关键点（逐条对齐 web `TurnBody.tsx:992-1013`）：
 *   ① anchor 只取**已渲染（merged）迭代号** —— 工具 only 迭代被折叠后迭代号会跳号，
 *      用 anchor 扫描可保证压缩点**不丢失**（落到"最近的更早块"之后）；找不到任何块
 *      ⇒ anchor=0（= 第一个迭代之前，即 turn 顶部）。
 *   ② 窗口外挂起：`afterIteration > 0` 且它落在**全部已渲染块之前** ⇒ 跳过（不渲染）。
 *      `afterIteration === 0`（真·turn 开头压缩）语义上就属于窗口顶，**不跳过**。
 *
 * @param iterNums   已渲染迭代号，**升序**（= `mergeToolRuns` 之后的块迭代号）。
 * @param compactions 该 turn 的压缩点（缺省 = 无 ⇒ 空 Map，调用方可据此零渲染）。
 * @returns anchor 迭代号 → 压缩点数组（anchor 0 = turn 顶部）。
 */
export function compactionAnchors(
  iterNums: number[],
  compactions: WebCompaction[] | undefined,
): Map<number, WebCompaction[]> {
  const map: Map<number, WebCompaction[]> = new Map();
  if (compactions === undefined || compactions.length === 0) {
    return map;
  }
  for (let i = 0; i < compactions.length; i++) {
    const c: WebCompaction = compactions[i];
    const after: number = c.afterIteration;
    // ② 窗口外挂起（web :1003）：压缩点属于未加载内容之间的分隔 ⇒ 不渲染。
    if (after > 0 && iterNums.length > 0 && iterNums[0] > after) {
      continue;
    }
    // ③ **越界挂起**（2026-10-14 用户报障：cancel 后「上下文已压缩」跑到**最下方**）——
    //    `afterIteration` 超出本 turn **现有**最后一条迭代号 ⇒ 这个压缩点指的是**比本 turn
    //    已提交内容更靠后**的位置（典型来源：cancel/中断让该 turn 重提交，迭代列表比压缩记录
    //    生成时更短；或折叠视图下 `after` 落在未下发区间）。此时 ① 的锚定扫描会把 anchor 落到
    //    **末迭代** ⇒ 横线画在 turn 的**末尾**（用户看到的"出现在最下方"）。
    //    ⛔ 判据与 ② 同源（本仓铁律「不连续零容忍」）：**绝不在不存在的两个迭代之间画分隔** ——
    //    宁可这一帧不渲染（该 turn 一旦补齐迭代，锚定自然恢复），也不要画在错误位置。
    //    权威：web `TurnBody.tsx:997-1003` 的窗口守卫 + `derive.ts:333-344` 的「要么完整时间线、
    //    要么什么都不渲染」；`afterIteration === 0`（真·turn 开头压缩）**不受本条约束**（它是
    //    合法下界，由上方 ②/`windowCompactions` 管）。
    if (after > 0 && iterNums.length > 0) {
      const lastIter: number = iterNums[iterNums.length - 1];
      // ⛔ 用户 2026-11-20（真机 `[CPT] render iters=1,4,5,8,9 comps=10 anchors= kept=0/1`）：
      //   压缩点 `afterIteration = 10` 而该 turn 的可见块只到 **9** ⇒ 旧守卫（`last < after` ⇒ 丢弃）
      //   把它误杀，界面永远没有胶囊。
      //   语义纠正：`after === last + 1` 表示「压缩紧跟本 turn 最后一个迭代之后」⇒ 锚到 `last`
      //   （turn 末尾）**就是唯一正确的显示位置**，必须渲染。
      //   ⛔ 仍然挂起的是 `after > last + 1`（远超末尾）：那是 cancel/重提交让迭代列表变短的
      //     形态（2026-10-14 报障「压缩跑到最下方」），此时锚定会落在末迭代 ⇒ 画在错误位置 ⇒
      //     与 ② 同源（「要么完整时间线、要么什么都不画」）。
      if (after > lastIter + 1) {
        continue;
      }
      if (after === lastIter + 1) {
        // 紧跟末尾之后 ⇒ 锚到末迭代（不走下方 max{ n ≤ after } 扫描，语义等价且更明确）。
        const arrTail: WebCompaction[] | undefined = map.get(lastIter);
        if (arrTail !== undefined) {
          arrTail.push(c);
        } else {
          map.set(lastIter, [c]);
        }
        continue;
      }
    }

    // ① anchor = max{ n ∈ iterNums | n ≤ after }（0 为下界兜底）。
    let anchor: number = 0;
    for (let j = 0; j < iterNums.length; j++) {
      const n: number = iterNums[j];
      if (n <= after && n > anchor) {
        anchor = n;
      }
    }
    const arr: WebCompaction[] | undefined = map.get(anchor);
    if (arr !== undefined) {
      arr.push(c);
    } else {
      map.set(anchor, [c]);
    }
  }
  return map;
}

/** 共享空数组（无压缩 ⇒ 渲染层零分配、零节点）。调用方**只读**，不得 push。 */
export const NO_COMPACTIONS: WebCompaction[] = [];

/** 某 anchor 的压缩点；缺省 = 共享空数组（**零渲染**：调用方只需判 `length > 0`）。 */
export function anchorsAt(
  anchors: Map<number, WebCompaction[]>,
  anchor: number,
): WebCompaction[] {
  const arr: WebCompaction[] | undefined = anchors.get(anchor);
  return arr !== undefined ? arr : NO_COMPACTIONS;
}

/**
 * 该压缩点是否有可展开的正文（决定胶囊是否显示展开箭头 / 可点）。
 * 对齐 web `CompactionDivider.tsx:51-53`（`body && <ChevronDown/>`）与 `:57-61`。
 */
export function hasExpandableBody(c: WebCompaction | undefined): boolean {
  if (c === undefined) {
    return false;
  }
  return splitMarker(c.content).body.length > 0;
}

/**
 * `/api/history` 的 `messages[].compactions`（`protocol/events.go:317 HistoryCompaction`）
 * → `WebCompaction[]` —— 接线在 `core/store.ets:toChatMessages`。
 *
 * ⛔ **此前 0 消费方**（本仓血债「死消费」的又一例：后端早在该批就下发了结构化压缩点，
 *    本仓 `HistoryMessage` **没有这个字段** ⇒ JSON 直接被丢弃 ⇒ 历史 turn 的
 *    「上下文已压缩」横线**从来不会内联出现**（只能靠 legacy standalone 标记行兜底、
 *    且位置是列表尾部而非迭代之间）。web 同源消费点：`hooks/useChatMessages.ts:250`
 *    （`Array.isArray(m.compactions) ? m.compactions : undefined`）。
 *
 * ⚠️ 外来 JSON：字段可能缺省 / 为 JSON `null`（Go nil → null）⇒ **显式三态**收窄；
 *    `after_iteration` 缺失 ⇒ 0（= 该 turn 第一条迭代之前，与后端语义一致）。
 * 无压缩 ⇒ **空数组**（渲染层据此零渲染，不留空行）。
 */
export function toHistoryCompactions(raw: HistoryCompaction[] | null | undefined): WebCompaction[] {
  const out: WebCompaction[] = [];
  if (raw === null || raw === undefined) {
    return out;
  }
  for (let i = 0; i < raw.length; i++) {
    const c: HistoryCompaction | null | undefined = raw[i];
    if (c === null || c === undefined) {
      continue;
    }
    const item: WebCompaction = {
      afterIteration: c.after_iteration !== undefined && c.after_iteration !== null
        ? c.after_iteration : 0,
    };
    if (c.content !== undefined && c.content !== null) {
      item.content = c.content;
    }
    if (c.timestamp !== undefined && c.timestamp !== null) {
      item.timestamp = c.timestamp;
    }
    out.push(item);
  }
  return out;
}

// ── Compaction v3 `# Session Handoff` 结构化解析器（纯 TS/ArkTS，零 @ohos 依赖）────

export const HANDOFF_SHEET_OPEN_KEY: string = 'handoffSheetOpen';
export const HANDOFF_SHEET_BODY_KEY: string = 'handoffSheetBody';
export const HANDOFF_SHEET_ITER_KEY: string = 'handoffSheetIter';
export const HANDOFF_SHEET_TS_KEY: string = 'handoffSheetTs';

export const HANDOFF_KIND_GOAL: string = 'goal';
export const HANDOFF_KIND_CONSTRAINTS: string = 'constraints';
export const HANDOFF_KIND_PROGRESS: string = 'progress';
export const HANDOFF_KIND_FILES: string = 'files';
export const HANDOFF_KIND_NEXT: string = 'next';
export const HANDOFF_KIND_RUNTIME: string = 'runtime';
export const HANDOFF_KIND_OTHER: string = 'other';

const KNOWN_HANDOFF_TAGS: string[] = [
  'done/verified',
  'done/unverified',
  'in-progress',
  'blocked',
  'paused',
  'pending',
  'modified',
  'read',
  'searched',
];

export class HandoffBullet {
  tag: string = '';
  text: string = '';
  indent: number = 0;
}

export class HandoffSection {
  id: string = '';
  heading: string = '';
  kind: string = HANDOFF_KIND_OTHER;
  body: string = '';
  items: HandoffBullet[] = [];
}

export class ParsedHandoff {
  isHandoff: boolean = false;
  rawBody: string = '';
  filePath: string = '';
  fileName: string = '';
  sessionId: string = '';
  createdAt: string = '';
  selfContained: boolean = false;
  sections: HandoffSection[] = [];
  verifiedCount: number = 0;
  unverifiedCount: number = 0;
  inProgressCount: number = 0;
  blockedCount: number = 0;
  modifiedCount: number = 0;
  offloadCount: number = 0;
}

function classifyHandoffSectionKind(heading: string): string {
  const lower: string = heading.trim().toLowerCase();
  if (lower.indexOf('goal') >= 0 && lower.indexOf('request') >= 0) {
    return HANDOFF_KIND_GOAL;
  }
  if (lower.indexOf('constraint') >= 0 || lower.indexOf('decision') >= 0) {
    return HANDOFF_KIND_CONSTRAINTS;
  }
  if (lower.indexOf('progress') >= 0 || lower.indexOf('status') >= 0) {
    return HANDOFF_KIND_PROGRESS;
  }
  if (lower.indexOf('file') >= 0 || lower.indexOf('codebase') >= 0) {
    return HANDOFF_KIND_FILES;
  }
  if (lower.indexOf('next action') >= 0 || lower.indexOf('next step') >= 0) {
    return HANDOFF_KIND_NEXT;
  }
  if (lower.indexOf('live runtime state') >= 0 || lower.indexOf('host-verified') >= 0) {
    return HANDOFF_KIND_RUNTIME;
  }
  return HANDOFF_KIND_OTHER;
}

function extractHandoffBaseName(filePath: string): string {
  const trimmed: string = filePath.trim();
  if (trimmed.length === 0) {
    return '';
  }
  const slash: number = Math.max(trimmed.lastIndexOf('/'), trimmed.lastIndexOf('\\'));
  return slash >= 0 ? trimmed.substring(slash + 1) : trimmed;
}

function isKnownHandoffTag(tag: string): boolean {
  for (let i = 0; i < KNOWN_HANDOFF_TAGS.length; i++) {
    if (KNOWN_HANDOFF_TAGS[i] === tag) {
      return true;
    }
  }
  return false;
}

function parseHandoffBullet(rawLine: string, indent: number): HandoffBullet | null {
  let text: string = rawLine.trim();
  if (text.length === 0 || text === '(none)') {
    return null;
  }
  // 去掉可选包裹反引号 `` `[done/verified]` ``
  if (text.startsWith('`[')) {
    const endTick: number = text.indexOf(']`');
    if (endTick > 2) {
      text = `[${text.substring(2, endTick)}] ${text.substring(endTick + 2).trim()}`;
    }
  }
  const item: HandoffBullet = new HandoffBullet();
  item.indent = indent;
  if (text.startsWith('[')) {
    const closeIdx: number = text.indexOf(']');
    if (closeIdx > 1) {
      const cand: string = text.substring(1, closeIdx).trim().toLowerCase();
      if (isKnownHandoffTag(cand)) {
        item.tag = cand;
        item.text = text.substring(closeIdx + 1).trim();
        return item;
      }
    }
  }
  item.text = text;
  return item;
}

function countDistinctOffloads(text: string): number {
  const seen: Set<string> = new Set();
  const re: RegExp = /offload:(ol_[a-f0-9]+)/g;
  let m: RegExpExecArray | null = re.exec(text);
  while (m !== null) {
    if (m.length > 1 && m[1].length > 0) {
      seen.add(m[1]);
    }
    m = re.exec(text);
  }
  return seen.size;
}

function parseHandoffSectionItems(body: string): HandoffBullet[] {
  const lines: string[] = body.split('\n');
  const items: HandoffBullet[] = [];
  for (let i = 0; i < lines.length; i++) {
    const line: string = lines[i];
    const trimmed: string = line.trim();
    if (trimmed.length === 0) {
      continue;
    }
    let leadSpaces: number = 0;
    while (leadSpaces < line.length && line.charAt(leadSpaces) === ' ') {
      leadSpaces++;
    }
    let rest: string = trimmed;
    let isBullet: boolean = false;
    if (trimmed.startsWith('- ') || trimmed.startsWith('* ') || trimmed.startsWith('+ ')) {
      isBullet = true;
      rest = trimmed.substring(2);
    } else {
      // 有序列表 `1. xxx`
      let d: number = 0;
      while (d < trimmed.length && trimmed.charAt(d) >= '0' && trimmed.charAt(d) <= '9') {
        d++;
      }
      if (d > 0 && d + 1 < trimmed.length && trimmed.charAt(d) === '.' && trimmed.charAt(d + 1) === ' ') {
        isBullet = true;
        rest = trimmed.substring(d + 2);
      }
    }
    if (isBullet) {
      const indent: number = Math.min(2, Math.floor(leadSpaces / 2));
      const parsed: HandoffBullet | null = parseHandoffBullet(rest, indent);
      if (parsed !== null) {
        items.push(parsed);
      }
    } else if (items.length > 0 && leadSpaces >= 2) {
      const prev: HandoffBullet = items[items.length - 1];
      prev.text = `${prev.text}\n${trimmed}`;
    } else if (trimmed !== '(none)') {
      const plain: HandoffBullet = new HandoffBullet();
      plain.text = trimmed;
      items.push(plain);
    }
  }
  return items;
}

/**
 * 解析 Compaction v3 `# Session Handoff` 文档（兼容带/不带 `[Compacted context]` 首行，
 * 以及旧版非 Handoff 摘要）。
 */
export function parseHandoffDocument(content: string | undefined): ParsedHandoff {
  const out: ParsedHandoff = new ParsedHandoff();
  const c: string = content !== undefined && content !== null ? content : '';
  const trimmed: string = c.trimStart();
  let rawBody: string = trimmed;
  if (trimmed.startsWith('[Compacted context]')) {
    const nl: number = trimmed.indexOf('\n');
    rawBody = nl === -1 ? '' : trimmed.substring(nl + 1).trim();
  }
  out.rawBody = rawBody;
  if (rawBody.length === 0) {
    return out;
  }

  const lines: string[] = rawBody.split('\n');
  let hasTitle: boolean = false;
  let inCodeFence: boolean = false;
  let currentHeading: string = '';
  let currentLines: string[] = [];

  const flush = (): void => {
    if (currentHeading.length === 0) {
      return;
    }
    const sec: HandoffSection = new HandoffSection();
    sec.id = `sec_${out.sections.length}`;
    sec.heading = currentHeading;
    sec.kind = classifyHandoffSectionKind(currentHeading);
    sec.body = currentLines.join('\n').trim();
    sec.items = parseHandoffSectionItems(sec.body);
    out.sections.push(sec);
    currentHeading = '';
    currentLines = [];
  };

  for (let i = 0; i < lines.length; i++) {
    const line: string = lines[i];
    const t: string = line.trim();
    if (t.startsWith('```')) {
      inCodeFence = !inCodeFence;
    }
    if (!inCodeFence && currentHeading.length === 0) {
      if (t === '# Session Handoff' || t.startsWith('# Session Handoff ')) {
        hasTitle = true;
        continue;
      }
      if (t.startsWith('>')) {
        const meta: string = t.substring(1).trim();
        if (meta.startsWith('Handoff file:')) {
          out.filePath = meta.substring('Handoff file:'.length).trim();
          out.fileName = extractHandoffBaseName(out.filePath);
          continue;
        }
        if (meta.startsWith('Session:')) {
          out.sessionId = meta.substring('Session:'.length).trim();
          continue;
        }
        if (meta.startsWith('Created:')) {
          out.createdAt = meta.substring('Created:'.length).trim();
          continue;
        }
        if (meta.toLowerCase().startsWith('self-contained:')) {
          out.selfContained = true;
          continue;
        }
      }
    }
    if (!inCodeFence && t.startsWith('## ')) {
      flush();
      currentHeading = t.substring(3).trim();
      continue;
    }
    if (currentHeading.length > 0) {
      currentLines.push(line);
    }
  }
  flush();

  out.isHandoff = hasTitle && out.sections.length > 0;
  out.offloadCount = countDistinctOffloads(rawBody);
  for (let i = 0; i < out.sections.length; i++) {
    const items: HandoffBullet[] = out.sections[i].items;
    for (let j = 0; j < items.length; j++) {
      const tag: string = items[j].tag;
      if (tag === 'done/verified') {
        out.verifiedCount++;
      } else if (tag === 'done/unverified') {
        out.unverifiedCount++;
      } else if (tag === 'in-progress') {
        out.inProgressCount++;
      } else if (tag === 'blocked') {
        out.blockedCount++;
      } else if (tag === 'modified') {
        out.modifiedCount++;
      }
    }
  }
  return out;
}

/** 胶囊上精炼展示的 Handoff 状态短标（如 `✓3 · ✕1`）。 */
export function handoffCapsuleStats(doc: ParsedHandoff): string {
  if (!doc.isHandoff) {
    return '';
  }
  const parts: string[] = [];
  if (doc.verifiedCount > 0) {
    parts.push(`✓${doc.verifiedCount}`);
  }
  if (doc.blockedCount > 0) {
    parts.push(`✕${doc.blockedCount}`);
  }
  if (parts.length === 0 && doc.sections.length > 0) {
    parts.push(`${doc.sections.length}段`);
  }
  return parts.join(' ');
}

/** 认知/代码库标签短文案。 */
export function handoffTagDisplay(tag: string): string {
  if (tag === 'done/verified') {
    return 'verified';
  }
  if (tag === 'done/unverified') {
    return 'unverified';
  }
  return tag;
}
