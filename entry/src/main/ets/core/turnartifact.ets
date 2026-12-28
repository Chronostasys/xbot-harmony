/**
 * turnartifact.ets —— 从助手轮次提取并去重 `WriteArtifact` 产物卡片（逐字对齐 Web `turnArtifactSummary.ts`）。
 *
 * 两路数据源 + 实时状态水合：
 *   1. 在飞/未折叠轮次：直接解析 `iterations[].tools` 中的已完成 `WriteArtifact` 调用
 *      （`summary` 正则 + `args` JSON + `label` 兜底）；
 *   2. 折叠历史轮次（工具 `summary/args` 已剥离）：回落到后端随历史下发的 `row.artifacts`（`TurnArtifactRef[]`）；
 *   3. 用当前会话的实时 `V6Artifact[]`（`GET /api/artifacts` + SSE `artifact_updated`）补齐最新版本、
 *      H1 标题、`review_status`（待确认/已确认）、批注草稿数、字节数与已删除检测。
 *
 * ⛔ 本文件属 `core/`（纯 TS，供脱机单测与 UI 共用）：禁止 import ArkUI / `@ohos.*`。
 */
import { HistoryIteration, ToolProgress, TurnArtifactRef } from './types';
import { V6Artifact, V6ReviewComment } from './interactions';

/** `AppStorage` 键：实时产物快照版本代际（供 `TurnFooterView` / `ArtifactReaderSheet` 零重拷贝响应 `artifact_updated`）。 */
export const V6_ARTIFACTS_REV_KEY: string = 'xbotV6ArtifactsRev';
/** `AppStorage` 键：实时批注快照版本代际（供 `ArtifactReaderSheet` 实时响应新增/删除/发送批注）。 */
export const V6_COMMENTS_REV_KEY: string = 'xbotV6CommentsRev';

const WRITE_ARTIFACT_SUMMARY_RE: RegExp =
  /Artifact published \(id=([^,\s)]+),\s*slug=([^,\s)]+),\s*file=(.+?),\s*kind=([^,\s)]+),\s*version=v(\d+),\s*request_feedback=(true|false)\)/;

export class ResolvedTurnArtifact {
  key: string = '';
  id: string = '';
  slug: string = '';
  title: string = '';
  summary: string = '';
  fileName: string = '';
  kind: string = 'file';
  turnVersion: number = 0;
  latestVersion: number = 0;
  requestFeedback: boolean = false;
  reviewStatus: string = 'none';
  draftCommentCount: number = 0;
  sizeBytes: number = 0;
  deleted: boolean = false;
}

// ── 模块级实时产物 / 批注快照（避免通过 @Prop 深拷贝大数组到每一条 LazyForEach 消息行或子浮层）──
let liveArtifactsChatKey: string = '';
let liveArtifactsCache: V6Artifact[] = [];
let liveArtifactsLoadedFlag: boolean = false;
let liveCommentsChatKey: string = '';
let liveCommentsCache: V6ReviewComment[] = [];

export function setLiveArtifactsSnapshot(chatKey: string, items: V6Artifact[], loaded: boolean): void {
  liveArtifactsChatKey = chatKey;
  liveArtifactsCache = items;
  liveArtifactsLoadedFlag = loaded;
}

export function getLiveArtifactsSnapshot(): V6Artifact[] {
  return liveArtifactsCache;
}

export function isLiveArtifactsLoaded(): boolean {
  return liveArtifactsLoadedFlag;
}

export function getLiveArtifactsChatKey(): string {
  return liveArtifactsChatKey;
}

export function setLiveCommentsSnapshot(chatKey: string, items: V6ReviewComment[]): void {
  liveCommentsChatKey = chatKey;
  liveCommentsCache = items;
}

export function getLiveCommentsSnapshot(): V6ReviewComment[] {
  return liveCommentsCache;
}

export function getLiveCommentsChatKey(): string {
  return liveCommentsChatKey;
}

function inferKindFromFileName(fileName: string | undefined): string {
  if (fileName === undefined || fileName.length === 0) {
    return 'file';
  }
  const dot: number = fileName.lastIndexOf('.');
  if (dot < 0 || dot === fileName.length - 1) {
    return 'file';
  }
  const ext: string = fileName.substring(dot + 1).toLowerCase();
  if (ext === 'md' || ext === 'markdown' || ext === 'mdx') {
    return 'markdown';
  }
  if (ext === 'png' || ext === 'jpg' || ext === 'jpeg' || ext === 'gif'
    || ext === 'webp' || ext === 'bmp' || ext === 'avif') {
    return 'image';
  }
  if (ext === 'html' || ext === 'htm') {
    return 'html';
  }
  if (ext === 'svg') {
    return 'svg';
  }
  if (ext === 'csv' || ext === 'tsv') {
    return 'csv';
  }
  if (ext === 'pdf') {
    return 'pdf';
  }
  if (ext === 'mp3' || ext === 'wav' || ext === 'ogg' || ext === 'm4a' || ext === 'flac') {
    return 'audio';
  }
  if (ext === 'mp4' || ext === 'webm' || ext === 'mov') {
    return 'video';
  }
  if (ext === 'ts' || ext === 'tsx' || ext === 'js' || ext === 'jsx' || ext === 'go'
    || ext === 'py' || ext === 'rs' || ext === 'json' || ext === 'yaml' || ext === 'yml'
    || ext === 'toml' || ext === 'sh' || ext === 'sql' || ext === 'css' || ext === 'c'
    || ext === 'cpp' || ext === 'cu' || ext === 'h' || ext === 'java' || ext === 'ets') {
    return 'code';
  }
  return 'file';
}

function parseArgsRecord(raw: string | undefined): Record<string, Object> | null {
  if (raw === undefined || raw.length === 0) {
    return null;
  }
  const trimmed: string = raw.trim();
  if (!trimmed.startsWith('{')) {
    return null;
  }
  try {
    const parsed: Object = JSON.parse(trimmed) as Object;
    if (parsed !== null && typeof parsed === 'object' && !Array.isArray(parsed)) {
      return parsed as Record<string, Object>;
    }
    return null;
  } catch (_e) {
    return null;
  }
}

function strField(obj: Record<string, Object> | null, key: string): string {
  if (obj === null) {
    return '';
  }
  const v: Object | undefined = obj[key];
  return typeof v === 'string' ? v.trim() : '';
}

function boolField(obj: Record<string, Object> | null, key: string): boolean {
  if (obj === null) {
    return false;
  }
  return obj[key] === true;
}

/**
 * 解析单次 `WriteArtifact` 工具调用（对齐 Web `parseWriteArtifactTool`）。
 * 失败/取消或无任何身份信息时返回 null。
 */
export function parseWriteArtifactTool(tool: ToolProgress): TurnArtifactRef | null {
  if (tool.name !== 'WriteArtifact') {
    return null;
  }
  const st: string = (tool.status !== undefined ? tool.status : '').toLowerCase();
  if (st === 'error' || st === 'killed' || st === 'aborted' || st === 'cancelled') {
    return null;
  }

  const ref: TurnArtifactRef = {};
  const summary: string = tool.summary !== undefined ? tool.summary : '';
  const m: RegExpExecArray | null = WRITE_ARTIFACT_SUMMARY_RE.exec(summary);
  if (m !== null) {
    ref.id = m[1].trim();
    ref.slug = m[2].trim();
    ref.file_name = m[3].trim();
    ref.kind = m[4].trim();
    const v: number = parseInt(m[5], 10);
    if (!Number.isNaN(v) && v > 0) {
      ref.version = v;
    }
    ref.request_feedback = m[6] === 'true';
  }

  const args: Record<string, Object> | null = parseArgsRecord(tool.args);
  if (args !== null) {
    if (ref.slug === undefined || ref.slug.length === 0) {
      const slugV: string = strField(args, 'slug');
      if (slugV.length > 0) {
        ref.slug = slugV;
      }
    }
    if (ref.file_name === undefined || ref.file_name.length === 0) {
      const fnV: string = strField(args, 'file_name');
      if (fnV.length > 0) {
        ref.file_name = fnV;
      }
    }
    const titleV: string = strField(args, 'title');
    if (titleV.length > 0) {
      ref.title = titleV;
    }
    const descV: string = strField(args, 'summary');
    if (descV.length > 0) {
      ref.summary = descV;
    }
    if (ref.request_feedback !== true && boolField(args, 'request_feedback')) {
      ref.request_feedback = true;
    }
  }

  if ((ref.title === undefined || ref.title.length === 0) && tool.label !== undefined && tool.label.length > 0) {
    const sep: number = tool.label.indexOf(': ');
    if (sep >= 0) {
      const cand: string = tool.label.substring(sep + 2).trim();
      if (cand.length > 0 && !cand.startsWith('{')) {
        ref.title = cand;
      }
    }
  }

  const hasId: boolean = ref.id !== undefined && ref.id.length > 0;
  const hasSlug: boolean = ref.slug !== undefined && ref.slug.length > 0;
  const hasFile: boolean = ref.file_name !== undefined && ref.file_name.length > 0;
  const hasTitle: boolean = ref.title !== undefined && ref.title.length > 0;
  if (!hasId && !hasSlug && !hasFile && !hasTitle) {
    return null;
  }
  if (!hasTitle) {
    ref.title = hasFile ? ref.file_name : ref.slug;
  }
  return ref;
}

/** 供工具 pill 使用的干净标题（不暴露原始 JSON）。 */
export function formatWriteArtifactPillParam(tool: ToolProgress): string {
  const parsed: TurnArtifactRef | null = parseWriteArtifactTool(tool);
  if (parsed === null) {
    return '';
  }
  const label: string = (parsed.title !== undefined && parsed.title.length > 0)
    ? parsed.title
    : ((parsed.file_name !== undefined && parsed.file_name.length > 0)
      ? parsed.file_name
      : (parsed.slug !== undefined ? parsed.slug : ''));
  if (label.length === 0) {
    return '';
  }
  return parsed.version !== undefined && parsed.version > 0
    ? `${label} · v${parsed.version}`
    : label;
}

/** 判断某轮次是否携带原始产物引用（快速短路，避免无关轮次分配）。 */
export function turnHasRawArtifacts(
  iterations: HistoryIteration[] | undefined,
  fallbackArtifacts: TurnArtifactRef[] | undefined,
): boolean {
  if (fallbackArtifacts !== undefined && fallbackArtifacts.length > 0) {
    return true;
  }
  if (iterations === undefined || iterations.length === 0) {
    return false;
  }
  for (let i = 0; i < iterations.length; i++) {
    const tools: ToolProgress[] | undefined = iterations[i].tools;
    if (tools === undefined) {
      continue;
    }
    for (let j = 0; j < tools.length; j++) {
      if (tools[j].name === 'WriteArtifact') {
        return true;
      }
    }
  }
  return false;
}

function copyRef(r: TurnArtifactRef): TurnArtifactRef {
  return {
    id: r.id,
    slug: r.slug,
    title: r.title,
    summary: r.summary,
    file_name: r.file_name,
    kind: r.kind,
    version: r.version,
    request_feedback: r.request_feedback,
  };
}

/**
 * 聚合本轮所有已发布产物，并与会话实时 `V6Artifact` 列表合并状态（对齐 Web `aggregateTurnArtifacts`）。
 */
export function aggregateTurnArtifacts(
  iterations: HistoryIteration[] | undefined,
  fallbackArtifacts: TurnArtifactRef[] | undefined,
  liveArtifacts: V6Artifact[] | undefined,
  liveLoaded: boolean = false,
): ResolvedTurnArtifact[] {
  const rawRefs: TurnArtifactRef[] = [];

  if (iterations !== undefined && iterations.length > 0) {
    for (let i = 0; i < iterations.length; i++) {
      const tools: ToolProgress[] | undefined = iterations[i].tools;
      if (tools === undefined) {
        continue;
      }
      for (let j = 0; j < tools.length; j++) {
        const tool: ToolProgress = tools[j];
        if (tool.name !== 'WriteArtifact') {
          continue;
        }
        const st: string = (tool.status !== undefined ? tool.status : '').toLowerCase();
        if (st === 'running' || st === 'executing' || st === 'pending' || st === 'generating') {
          continue;
        }
        const parsed: TurnArtifactRef | null = parseWriteArtifactTool(tool);
        if (parsed !== null && (
          (parsed.id !== undefined && parsed.id.length > 0)
          || (parsed.slug !== undefined && parsed.slug.length > 0)
          || (parsed.file_name !== undefined && parsed.file_name.length > 0)
          || (parsed.title !== undefined && parsed.title.length > 0)
        )) {
          rawRefs.push(parsed);
        }
      }
    }
  }

  let rawHasIdentity: boolean = false;
  for (let i = 0; i < rawRefs.length; i++) {
    const r: TurnArtifactRef = rawRefs[i];
    if ((r.id !== undefined && r.id.length > 0) || (r.slug !== undefined && r.slug.length > 0)) {
      rawHasIdentity = true;
      break;
    }
  }

  let sourceRefs: TurnArtifactRef[] = [];
  if (rawRefs.length > 0 && rawHasIdentity) {
    sourceRefs = rawRefs;
  } else if (fallbackArtifacts !== undefined && fallbackArtifacts.length > 0) {
    sourceRefs = fallbackArtifacts.slice();
  } else {
    sourceRefs = rawRefs;
  }

  if (sourceRefs.length === 0) {
    return [];
  }

  const order: string[] = [];
  const byKey: Map<string, TurnArtifactRef> = new Map<string, TurnArtifactRef>();
  for (let i = 0; i < sourceRefs.length; i++) {
    const r: TurnArtifactRef = sourceRefs[i];
    const key: string = (r.id !== undefined && r.id.length > 0)
      ? `id:${r.id}`
      : ((r.slug !== undefined && r.slug.length > 0)
        ? `slug:${r.slug}`
        : ((r.file_name !== undefined && r.file_name.length > 0)
          ? `file:${r.file_name}`
          : `title:${r.title !== undefined ? r.title : ''}`));
    const existing: TurnArtifactRef | undefined = byKey.get(key);
    if (existing !== undefined) {
      if (r.id !== undefined && r.id.length > 0) { existing.id = r.id; }
      if (r.slug !== undefined && r.slug.length > 0) { existing.slug = r.slug; }
      if (r.title !== undefined && r.title.length > 0) { existing.title = r.title; }
      if (r.summary !== undefined && r.summary.length > 0) { existing.summary = r.summary; }
      if (r.file_name !== undefined && r.file_name.length > 0) { existing.file_name = r.file_name; }
      if (r.kind !== undefined && r.kind.length > 0) { existing.kind = r.kind; }
      const rv: number = r.version !== undefined ? r.version : 0;
      const ev: number = existing.version !== undefined ? existing.version : 0;
      if (rv > ev) { existing.version = rv; }
      existing.request_feedback = r.request_feedback === true;
    } else {
      byKey.set(key, copyRef(r));
      order.push(key);
    }
  }

  const liveById: Map<string, V6Artifact> = new Map<string, V6Artifact>();
  const liveBySlug: Map<string, V6Artifact> = new Map<string, V6Artifact>();
  const liveByTitle: Map<string, V6Artifact> = new Map<string, V6Artifact>();
  if (liveArtifacts !== undefined) {
    for (let i = 0; i < liveArtifacts.length; i++) {
      const a: V6Artifact = liveArtifacts[i];
      if (a.id.length > 0) { liveById.set(a.id, a); }
      if (a.slug.length > 0) { liveBySlug.set(a.slug, a); }
      if (a.title.length > 0) { liveByTitle.set(a.title, a); }
    }
  }

  const out: ResolvedTurnArtifact[] = [];
  for (let i = 0; i < order.length; i++) {
    const key: string = order[i];
    const ref: TurnArtifactRef | undefined = byKey.get(key);
    if (ref === undefined) {
      continue;
    }
    let live: V6Artifact | undefined = undefined;
    if (ref.id !== undefined && ref.id.length > 0) {
      live = liveById.get(ref.id);
    }
    if (live === undefined && ref.slug !== undefined && ref.slug.length > 0) {
      live = liveBySlug.get(ref.slug);
    }
    if (live === undefined && ref.title !== undefined && ref.title.length > 0) {
      live = liveByTitle.get(ref.title);
    }

    const item: ResolvedTurnArtifact = new ResolvedTurnArtifact();
    item.id = live !== undefined && live.id.length > 0 ? live.id : (ref.id !== undefined ? ref.id : '');
    item.slug = live !== undefined && live.slug.length > 0 ? live.slug : (ref.slug !== undefined ? ref.slug : '');
    item.fileName = live !== undefined && live.fileName.length > 0
      ? live.fileName : (ref.file_name !== undefined ? ref.file_name : '');
    item.title = live !== undefined && live.title.length > 0
      ? live.title
      : (ref.title !== undefined && ref.title.length > 0
        ? ref.title
        : (item.fileName.length > 0 ? item.fileName : (item.slug.length > 0 ? item.slug : 'Artifact')));
    item.summary = ref.summary !== undefined && ref.summary.length > 0
      ? ref.summary : (live !== undefined ? live.summary : '');
    item.kind = live !== undefined && live.kind.length > 0
      ? live.kind
      : (ref.kind !== undefined && ref.kind.length > 0 ? ref.kind : inferKindFromFileName(item.fileName));
    item.turnVersion = ref.version !== undefined ? ref.version : 0;
    item.latestVersion = live !== undefined && live.version > 0 ? live.version : item.turnVersion;
    item.requestFeedback = live !== undefined ? live.requestFeedback : (ref.request_feedback === true);
    item.reviewStatus = live !== undefined && live.reviewStatus.length > 0
      ? live.reviewStatus : (item.requestFeedback ? 'waiting' : 'none');
    item.draftCommentCount = live !== undefined ? live.draftCommentCount : 0;
    item.sizeBytes = live !== undefined ? live.sizeBytes : 0;
    const refHasIdOrSlug: boolean = (ref.id !== undefined && ref.id.length > 0)
      || (ref.slug !== undefined && ref.slug.length > 0);
    item.deleted = liveLoaded && live === undefined && refHasIdOrSlug;
    item.key = item.id.length > 0 ? item.id : key;
    out.push(item);
  }
  return out;
}

export function formatCompactArtifactBytes(bytes: number): string {
  if (!(bytes > 0)) {
    return '';
  }
  if (bytes < 1024) {
    return `${bytes} B`;
  }
  if (bytes < 1024 * 1024) {
    return `${(bytes / 1024).toFixed(1)} KB`;
  }
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}
