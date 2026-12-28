/**
 * interactions.ets —— 鸿蒙端统一 v6 交互层 + 长期记忆 + 旁白分支数据模型与纯逻辑归约器
 * （纯 TS/ArkTS，零 `@ohos.*` 依赖，可脱机单测）。
 *
 * 所有线协议与服务端 Go 代码逐字节对齐：
 *   - `GET  /api/asks`                   → `{ ok, items: AskCard[], global_pending }`
 *   - `POST /api/asks/{id}/respond`      → `{ ok, ask, dispatched, dispatch_error }`
 *   - `GET  /api/artifacts`              → `{ ok, items: SessionArtifact[] }`
 *   - `GET  /api/artifacts/{id}/content` → raw UTF-8 text body
 *   - `POST /api/artifacts/{id}/proceed` → `{ ok, artifact, dispatched }`
 *   - `GET  /api/review-comments`        → `{ ok, items: ReviewComment[] }`
 *   - `POST /api/review-comments`        → `{ ok, comment }`
 *   - `POST /api/review-comments/submit` → `{ ok, batch_id, submitted, dispatched }`
 *   - `POST /api/chats/lineage`          → `{ root_id, nodes: LineageNode[], side_sessions: LineageNode[] }`
 *   - `POST /api/chats/switch-branch`    → `{ ok }`
 *   - `POST /api/chats/fork`             → `{ chat_id, channel, mode }` (mode="side" for /btw)
 *   - `POST /api/chats/promote`          → `{ ok, channel, chat_id }`
 *   - `GET  /api/memory?type=all&limit=100` → `{ ok, items: MemoryItem[], total }`
 *   - `POST /api/memory/update`          → `{ ok }`
 *   - `POST /api/memory/delete`          → `{ ok }`
 *   - `GET/POST /api/session/mode`       → `{ channel, chat_id, mode }`
 *   - SSE `ask_updated`                  → `{ type, channel, chat_id, ask_card: AskCard }`
 *   - SSE `artifact_updated`             → `{ type, channel, chat_id, artifact?: SessionArtifact, artifact_deleted_id?: string }`
 */

// ── Wire Interfaces ──────────────────────────────────────────────────────────

export interface V6AskOptionWire {
  id?: string;
  label?: string;
  description?: string;
  recommended?: boolean;
}

export interface V6AskAnswerWire {
  selected_ids?: string[];
  free_text?: string;
  action?: string;
}

export interface V6AskCardWire {
  id?: string;
  channel?: string;
  chat_id?: string;
  title?: string;
  prompt?: string;
  mode?: string;
  severity?: string;
  options?: V6AskOptionWire[];
  artifact_id?: string;
  status?: string;
  answer?: V6AskAnswerWire;
  origin_agent?: string;
  created_at_ns?: number;
}

export interface V6AskListEnvelopeWire {
  ok?: boolean;
  items?: V6AskCardWire[];
  global_pending?: number;
}

export interface V6AskSseEnvelopeWire {
  type?: string;
  channel?: string;
  chat_id?: string;
  ask_card?: V6AskCardWire;
  // fallback if bare AskCard
  id?: string;
}

export interface V6AskRespondWire {
  ok?: boolean;
  ask?: V6AskCardWire;
  dispatched?: boolean;
  dispatch_error?: string;
}

export interface V6ArtifactWire {
  id?: string;
  channel?: string;
  chat_id?: string;
  slug?: string;
  title?: string;
  summary?: string;
  file_name?: string;
  mime_type?: string;
  kind?: string;
  size_bytes?: number;
  version?: number;
  request_feedback?: boolean;
  review_status?: string;
  draft_comment_count?: number;
  origin_agent?: string;
  updated_at_ns?: number;
  content?: string;
}

export interface V6ArtifactListEnvelopeWire {
  ok?: boolean;
  items?: V6ArtifactWire[];
}

export interface V6ArtifactSseEnvelopeWire extends V6ArtifactWire {
  type?: string;
  artifact?: V6ArtifactWire;
  artifact_deleted_id?: string;
}

export interface V6ReviewCommentAnchorWire {
  line_start?: number;
  line_end?: number;
  side?: string;
  snippet?: string;
}

export interface V6ReviewCommentWire {
  id?: string;
  channel?: string;
  chat_id?: string;
  target_type?: string;
  target_id?: string;
  file_path?: string;
  body?: string;
  status?: string;
  anchor?: V6ReviewCommentAnchorWire;
  created_at_ns?: number;
}

export interface V6ReviewCommentListEnvelopeWire {
  ok?: boolean;
  items?: V6ReviewCommentWire[];
}

export interface V6LineageNodeWire {
  tenant_id?: number;
  channel?: string;
  chat_id?: string;
  label?: string;
  custom_label?: string;
  fork_kind?: string;
  fork_turn_id?: number;
  is_current?: boolean;
  active?: boolean;
  own_turn_count?: number;
  message_count?: number;
  preview?: string;
  first_user_text?: string;
  running?: boolean;
  deleted?: boolean;
}

export interface V6SessionLineageWire {
  root_id?: number;
  root_tenant_id?: number;
  active_tenant_id?: number;
  nodes?: V6LineageNodeWire[];
  branches?: V6LineageNodeWire[];
  side_sessions?: V6LineageNodeWire[];
}

export interface V6MemoryItemWire {
  id?: number;
  type?: string;
  content?: string;
  keywords?: string;
  tags?: string;
  importance?: number;
  scope?: string;
  created_at?: string;
}

export interface V6MemoryListEnvelopeWire {
  ok?: boolean;
  items?: V6MemoryItemWire[];
  total?: number;
}

export interface V6SideForkResponseWire {
  chat_id?: string;
  channel?: string;
  mode?: string;
}

// ── Normalized Classes (strict ArkTS, zero untyped object literals) ──────────

function safeStr(v: string | undefined): string {
  return v !== undefined && v !== null ? v : '';
}

function safeNum(v: number | undefined): number {
  return v !== undefined && v !== null && isFinite(v) ? v : 0;
}

export class V6AskOption {
  id: string = '';
  label: string = '';
  description: string = '';
  recommended: boolean = false;
}

export class V6AskCard {
  id: string = '';
  channel: string = '';
  chatId: string = '';
  title: string = '';
  prompt: string = '';
  mode: string = 'single';
  severity: string = 'normal';
  options: V6AskOption[] = [];
  artifactId: string = '';
  status: string = 'pending';
  originAgent: string = '';
  createdAtNs: number = 0;
}

export class V6AskRespondBody {
  action: string;
  selected_ids: string[];
  free_text: string;

  constructor(action: string, selectedIds: string[], freeText: string) {
    this.action = action;
    this.selected_ids = selectedIds;
    this.free_text = freeText;
  }
}

export class V6AskRespondResult {
  ask: V6AskCard | null = null;
  dispatched: boolean = false;
  dispatchError: string = '';
}

export class V6Artifact {
  id: string = '';
  channel: string = '';
  chatId: string = '';
  slug: string = '';
  title: string = '';
  summary: string = '';
  fileName: string = '';
  mimeType: string = '';
  kind: string = 'markdown';
  sizeBytes: number = 0;
  version: number = 1;
  requestFeedback: boolean = false;
  reviewStatus: string = 'none';
  draftCommentCount: number = 0;
  originAgent: string = '';
  updatedAtNs: number = 0;
  content: string = '';
}

export class V6ReviewComment {
  id: string = '';
  channel: string = '';
  chatId: string = '';
  targetType: string = '';
  targetId: string = '';
  filePath: string = '';
  lineStart: number = 0;
  lineEnd: number = 0;
  body: string = '';
  status: string = 'draft';
  createdAtNs: number = 0;
}

export class V6LineageBranch {
  tenantId: number = 0;
  channel: string = 'web';
  chatId: string = '';
  label: string = '';
  forkKind: string = '';
  forkTurnId: number = 0;
  active: boolean = false;
  messageCount: number = 0;
  preview: string = '';
  running: boolean = false;
}

export class V6SessionLineage {
  rootTenantId: number = 0;
  activeTenantId: number = 0;
  branches: V6LineageBranch[] = [];
  sideSessions: V6LineageBranch[] = [];
}

export class V6MemoryItem {
  id: number = 0;
  type: string = 'fact';
  content: string = '';
  keywords: string = '';
  tags: string = '';
  importance: number = 0.5;
  scope: string = 'global';
  createdAt: string = '';
}

export class V6SessionSelectorBody {
  channel: string;
  chat_id: string;

  constructor(channel: string, chatId: string) {
    this.channel = channel;
    this.chat_id = chatId;
  }
}

export class V6ModeRequest {
  channel: string;
  chat_id: string;
  mode: string;

  constructor(channel: string, chatId: string, mode: string) {
    this.channel = channel;
    this.chat_id = chatId;
    this.mode = mode;
  }
}

export class V6SwitchBranchRequest {
  channel: string;
  chat_id: string;
  target_tenant_id: number;

  constructor(channel: string, chatId: string, targetTenantId: number) {
    this.channel = channel;
    this.chat_id = chatId;
    this.target_tenant_id = targetTenantId;
  }
}

export class V6SideForkRequest {
  source_channel: string;
  source_chat_id: string;
  label: string;
  mode: string;

  constructor(sourceChannel: string, sourceChatId: string, label: string) {
    this.source_channel = sourceChannel;
    this.source_chat_id = sourceChatId;
    this.label = label;
    this.mode = 'side';
  }
}

export class V6PromoteBranchRequest {
  channel: string;
  chat_id: string;
  label: string;

  constructor(channel: string, chatId: string, label: string) {
    this.channel = channel;
    this.chat_id = chatId;
    this.label = label;
  }
}

export class V6CreateCommentAnchor {
  line_start: number;
  line_end: number;
  side: string;

  constructor(lineStart: number, lineEnd: number, side: string) {
    this.line_start = lineStart;
    this.line_end = lineEnd;
    this.side = side;
  }
}

export class V6CreateCommentRequest {
  channel: string;
  chat_id: string;
  target_type: string;
  target_id: string;
  target_version: number;
  file_path: string;
  anchor_type: string;
  body: string;
  anchor: V6CreateCommentAnchor;

  constructor(
    channel: string,
    chatId: string,
    targetType: string,
    targetId: string,
    filePath: string,
    lineStart: number,
    lineEnd: number,
    body: string,
    targetVersion: number = 0,
  ) {
    this.channel = channel;
    this.chat_id = chatId;
    this.target_type = targetType;
    this.target_id = targetId;
    this.target_version = targetVersion;
    this.file_path = filePath;
    this.anchor_type = lineStart > 0 ? 'line_range' : 'general';
    this.body = body;
    this.anchor = new V6CreateCommentAnchor(lineStart, lineEnd, 'new');
  }
}

export class V6SubmitCommentsRequest {
  channel: string;
  chat_id: string;
  target_type: string;
  target_id: string;

  constructor(channel: string, chatId: string, targetType: string, targetId: string) {
    this.channel = channel;
    this.chat_id = chatId;
    this.target_type = targetType;
    this.target_id = targetId;
  }
}

export class V6MemoryUpdateRequest {
  channel: string;
  chat_id: string;
  id: number;
  content: string;
  keywords: string;
  tags: string;
  importance: number;

  constructor(
    channel: string,
    chatId: string,
    id: number,
    content: string,
    keywords: string,
    tags: string,
    importance: number,
  ) {
    this.channel = channel;
    this.chat_id = chatId;
    this.id = id;
    this.content = content;
    this.keywords = keywords;
    this.tags = tags;
    this.importance = importance;
  }
}

export class V6MemoryDeleteRequest {
  channel: string;
  chat_id: string;
  id: number;

  constructor(channel: string, chatId: string, id: number) {
    this.channel = channel;
    this.chat_id = chatId;
    this.id = id;
  }
}

// ── Parsers & Reducers ───────────────────────────────────────────────────────

export function parseAskCard(raw: V6AskCardWire | undefined | null): V6AskCard {
  const c: V6AskCard = new V6AskCard();
  if (raw === undefined || raw === null) {
    return c;
  }
  c.id = safeStr(raw.id);
  c.channel = safeStr(raw.channel);
  c.chatId = safeStr(raw.chat_id);
  c.title = safeStr(raw.title);
  c.prompt = safeStr(raw.prompt);
  c.mode = safeStr(raw.mode).length > 0 ? safeStr(raw.mode) : 'single';
  c.severity = safeStr(raw.severity).length > 0 ? safeStr(raw.severity) : 'normal';
  c.artifactId = safeStr(raw.artifact_id);
  c.status = safeStr(raw.status).length > 0 ? safeStr(raw.status) : 'pending';
  c.originAgent = safeStr(raw.origin_agent);
  c.createdAtNs = safeNum(raw.created_at_ns);
  const opts: V6AskOptionWire[] = raw.options !== undefined && raw.options !== null ? raw.options : [];
  for (let i = 0; i < opts.length; i++) {
    const o: V6AskOption = new V6AskOption();
    o.id = safeStr(opts[i].id);
    o.label = safeStr(opts[i].label);
    o.description = safeStr(opts[i].description);
    o.recommended = opts[i].recommended === true;
    c.options.push(o);
  }
  return c;
}

export function parseAskList(raw: V6AskCardWire[] | undefined | null): V6AskCard[] {
  const out: V6AskCard[] = [];
  if (raw === undefined || raw === null) {
    return out;
  }
  for (let i = 0; i < raw.length; i++) {
    const item: V6AskCard = parseAskCard(raw[i]);
    if (item.id.length > 0) {
      out.push(item);
    }
  }
  return out;
}

/** 解包 `GET /api/asks` 的 `{ ok, items, global_pending }` 响应信封。 */
export function parseAskListEnvelope(env: V6AskListEnvelopeWire | undefined | null): V6AskCard[] {
  if (env === undefined || env === null) {
    return [];
  }
  return parseAskList(env.items);
}

/** 解包 SSE `ask_updated` 的 `{ type, ask_card }`（同时兼容裸 AskCard）。 */
export function parseAskSseEnvelope(env: V6AskSseEnvelopeWire | undefined | null): V6AskCard {
  if (env === undefined || env === null) {
    return new V6AskCard();
  }
  if (env.ask_card !== undefined && env.ask_card !== null) {
    return parseAskCard(env.ask_card);
  }
  return parseAskCard(env as V6AskCardWire);
}

export function upsertAskCard(list: V6AskCard[], updated: V6AskCard): V6AskCard[] {
  if (updated.id.length === 0) {
    return list;
  }
  const out: V6AskCard[] = [];
  let found: boolean = false;
  for (let i = 0; i < list.length; i++) {
    if (list[i].id === updated.id) {
      out.push(updated);
      found = true;
    } else {
      out.push(list[i]);
    }
  }
  if (!found) {
    out.unshift(updated);
  }
  return out;
}

export function pendingAsksForSession(list: V6AskCard[], chatId: string): V6AskCard[] {
  const out: V6AskCard[] = [];
  for (let i = 0; i < list.length; i++) {
    const a: V6AskCard = list[i];
    if (a.status !== 'pending') {
      continue;
    }
    if (chatId.length === 0 || a.chatId === chatId) {
      out.push(a);
    }
  }
  return out;
}

export function canSubmitAsk(ask: V6AskCard, selectedIds: string[], freeText: string): boolean {
  if (ask.mode === 'confirm') {
    return true;
  }
  if (selectedIds.length > 0) {
    return true;
  }
  return freeText.trim().length > 0;
}

export function parseArtifact(raw: V6ArtifactWire | undefined | null): V6Artifact {
  const a: V6Artifact = new V6Artifact();
  if (raw === undefined || raw === null) {
    return a;
  }
  a.id = safeStr(raw.id);
  a.channel = safeStr(raw.channel);
  a.chatId = safeStr(raw.chat_id);
  a.slug = safeStr(raw.slug);
  a.title = safeStr(raw.title);
  a.summary = safeStr(raw.summary);
  a.fileName = safeStr(raw.file_name);
  a.mimeType = safeStr(raw.mime_type);
  a.kind = safeStr(raw.kind).length > 0 ? safeStr(raw.kind) : 'markdown';
  a.sizeBytes = safeNum(raw.size_bytes);
  a.version = safeNum(raw.version) > 0 ? safeNum(raw.version) : 1;
  a.requestFeedback = raw.request_feedback === true;
  const rs: string = safeStr(raw.review_status);
  a.reviewStatus = rs.length > 0 ? rs : (a.requestFeedback ? 'waiting' : 'none');
  a.draftCommentCount = safeNum(raw.draft_comment_count);
  a.originAgent = safeStr(raw.origin_agent);
  a.updatedAtNs = safeNum(raw.updated_at_ns);
  a.content = safeStr(raw.content);
  return a;
}

export function parseArtifactList(raw: V6ArtifactWire[] | undefined | null): V6Artifact[] {
  const out: V6Artifact[] = [];
  if (raw === undefined || raw === null) {
    return out;
  }
  for (let i = 0; i < raw.length; i++) {
    const item: V6Artifact = parseArtifact(raw[i]);
    if (item.id.length > 0) {
      out.push(item);
    }
  }
  return out;
}

/** 解包 `GET /api/artifacts` 的 `{ ok, items }` 信封。 */
export function parseArtifactListEnvelope(env: V6ArtifactListEnvelopeWire | undefined | null): V6Artifact[] {
  if (env === undefined || env === null) {
    return [];
  }
  return parseArtifactList(env.items);
}

export function upsertArtifact(list: V6Artifact[], updated: V6Artifact): V6Artifact[] {
  if (updated.id.length === 0) {
    return list;
  }
  const out: V6Artifact[] = [];
  let found: boolean = false;
  for (let i = 0; i < list.length; i++) {
    if (list[i].id === updated.id) {
      // Preserve previously fetched raw content if metadata-only SSE update arrives with same version.
      if (updated.content.length === 0 && list[i].content.length > 0 && list[i].version === updated.version) {
        updated.content = list[i].content;
      }
      out.push(updated);
      found = true;
    } else {
      out.push(list[i]);
    }
  }
  if (!found) {
    out.unshift(updated);
  }
  return out;
}

export function removeArtifactById(list: V6Artifact[], deletedId: string): V6Artifact[] {
  if (deletedId.length === 0) {
    return list;
  }
  const out: V6Artifact[] = [];
  for (let i = 0; i < list.length; i++) {
    if (list[i].id !== deletedId) {
      out.push(list[i]);
    }
  }
  return out;
}

export function artifactKindLabel(kind: string): string {
  if (kind === 'markdown') {
    return 'MD';
  }
  if (kind === 'code') {
    return 'CODE';
  }
  if (kind === 'html') {
    return 'HTML';
  }
  if (kind === 'image') {
    return 'IMG';
  }
  if (kind === 'csv') {
    return 'CSV';
  }
  return kind.length > 0 ? kind.toUpperCase() : 'FILE';
}

export function parseReviewComment(raw: V6ReviewCommentWire | undefined | null): V6ReviewComment {
  const c: V6ReviewComment = new V6ReviewComment();
  if (raw === undefined || raw === null) {
    return c;
  }
  c.id = safeStr(raw.id);
  c.channel = safeStr(raw.channel);
  c.chatId = safeStr(raw.chat_id);
  c.targetType = safeStr(raw.target_type);
  c.targetId = safeStr(raw.target_id);
  c.filePath = safeStr(raw.file_path);
  c.body = safeStr(raw.body);
  c.status = safeStr(raw.status).length > 0 ? safeStr(raw.status) : 'draft';
  c.createdAtNs = safeNum(raw.created_at_ns);
  if (raw.anchor !== undefined && raw.anchor !== null) {
    c.lineStart = safeNum(raw.anchor.line_start);
    c.lineEnd = safeNum(raw.anchor.line_end);
  }
  return c;
}

export function parseReviewCommentList(raw: V6ReviewCommentWire[] | undefined | null): V6ReviewComment[] {
  const out: V6ReviewComment[] = [];
  if (raw === undefined || raw === null) {
    return out;
  }
  for (let i = 0; i < raw.length; i++) {
    const item: V6ReviewComment = parseReviewComment(raw[i]);
    if (item.id.length > 0) {
      out.push(item);
    }
  }
  return out;
}

/** 解包 `GET /api/review-comments` 的 `{ ok, items }` 信封。 */
export function parseReviewCommentListEnvelope(env: V6ReviewCommentListEnvelopeWire | undefined | null): V6ReviewComment[] {
  if (env === undefined || env === null) {
    return [];
  }
  return parseReviewCommentList(env.items);
}

export function draftCommentsForTarget(list: V6ReviewComment[], targetId: string): V6ReviewComment[] {
  const out: V6ReviewComment[] = [];
  for (let i = 0; i < list.length; i++) {
    if (list[i].status === 'draft' && (targetId.length === 0 || list[i].targetId === targetId)) {
      out.push(list[i]);
    }
  }
  return out;
}

function parseLineageNode(w: V6LineageNodeWire): V6LineageBranch {
  const b: V6LineageBranch = new V6LineageBranch();
  b.tenantId = safeNum(w.tenant_id);
  b.channel = safeStr(w.channel).length > 0 ? safeStr(w.channel) : 'web';
  b.chatId = safeStr(w.chat_id);
  const custom: string = safeStr(w.custom_label);
  const lbl: string = safeStr(w.label);
  const firstU: string = safeStr(w.first_user_text);
  b.label = custom.length > 0 ? custom : (lbl.length > 0 ? lbl : firstU);
  b.forkKind = safeStr(w.fork_kind);
  b.forkTurnId = safeNum(w.fork_turn_id);
  b.active = w.is_current === true || w.active === true;
  const turns: number = safeNum(w.own_turn_count);
  b.messageCount = turns > 0 ? turns : safeNum(w.message_count);
  b.preview = safeStr(w.preview);
  b.running = w.running === true;
  return b;
}

export function parseSessionLineage(raw: V6SessionLineageWire | undefined | null): V6SessionLineage {
  const lin: V6SessionLineage = new V6SessionLineage();
  if (raw === undefined || raw === null) {
    return lin;
  }
  lin.rootTenantId = safeNum(raw.root_id) > 0 ? safeNum(raw.root_id) : safeNum(raw.root_tenant_id);
  lin.activeTenantId = safeNum(raw.active_tenant_id);
  const brs: V6LineageNodeWire[] = raw.nodes !== undefined && raw.nodes !== null
    ? raw.nodes
    : (raw.branches !== undefined && raw.branches !== null ? raw.branches : []);
  for (let i = 0; i < brs.length; i++) {
    if (brs[i].deleted === true) {
      continue;
    }
    const b: V6LineageBranch = parseLineageNode(brs[i]);
    if (b.active && lin.activeTenantId === 0) {
      lin.activeTenantId = b.tenantId;
    }
    lin.branches.push(b);
  }
  const sides: V6LineageNodeWire[] = raw.side_sessions !== undefined && raw.side_sessions !== null
    ? raw.side_sessions : [];
  for (let i = 0; i < sides.length; i++) {
    if (sides[i].deleted === true) {
      continue;
    }
    lin.sideSessions.push(parseLineageNode(sides[i]));
  }
  return lin;
}

export function parseMemoryListEnvelope(env: V6MemoryListEnvelopeWire | undefined | null): V6MemoryItem[] {
  const out: V6MemoryItem[] = [];
  if (env === undefined || env === null || env.items === undefined || env.items === null) {
    return out;
  }
  for (let i = 0; i < env.items.length; i++) {
    const w: V6MemoryItemWire = env.items[i];
    const m: V6MemoryItem = new V6MemoryItem();
    m.id = safeNum(w.id);
    m.type = safeStr(w.type).length > 0 ? safeStr(w.type) : 'fact';
    m.content = safeStr(w.content);
    m.keywords = safeStr(w.keywords);
    m.tags = safeStr(w.tags);
    m.importance = safeNum(w.importance);
    m.scope = safeStr(w.scope).length > 0 ? safeStr(w.scope) : 'global';
    m.createdAt = safeStr(w.created_at);
    if (m.id > 0) {
      out.push(m);
    }
  }
  return out;
}

export function filterMemoryItems(items: V6MemoryItem[], typeFilter: string, query: string): V6MemoryItem[] {
  const q: string = query.trim().toLowerCase();
  const out: V6MemoryItem[] = [];
  for (let i = 0; i < items.length; i++) {
    const m: V6MemoryItem = items[i];
    if (typeFilter.length > 0 && typeFilter !== 'all' && m.type !== typeFilter) {
      continue;
    }
    if (q.length > 0) {
      const hay: string = `${m.content} ${m.keywords} ${m.tags} ${m.type}`.toLowerCase();
      if (hay.indexOf(q) < 0) {
        continue;
      }
    }
    out.push(m);
  }
  return out;
}

export function normalizeSessionMode(raw: string | undefined | null): string {
  if (raw === undefined || raw === null) {
    return 'normal';
  }
  const s: string = raw.trim().toLowerCase();
  if (s === 'plan' || s === 'autonomous') {
    return s;
  }
  return 'normal';
}
