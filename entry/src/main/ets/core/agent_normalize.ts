// 逐字移植自 xbot web `web/src/components/agent/normalize.ts`（逻辑一比一）
/**
 * Normalizers turning raw backend shapes (history rows, WS progress payloads,
 * iteration-history JSON) into the clean Agent domain types (Spec 3/4).
 *
 * Shared by useChatMessages (history hydration) and useProgressStream (live
 * events) so the two paths never diverge on how a tool/iteration is parsed.
 */
import { diag } from './diag'
import {
  normalizeWebSubAgents,
  normalizeWebTool,
  normalizeWebTools,
} from './progress_types'
import type { HistProgress } from './progress_types'
import { normalizeNotificationEnvelopes } from './notification'
import type { WebCompaction, WebIteration, WebToolProgress, ProgressSnapshot, TodoItem, GoalInfo } from './chattypes'
import { EMPTY_PROGRESS_SNAPSHOT } from './chattypes'
import type { IterationSnapshot, IterationTool, ToolProgress } from './progress_types'

// ── WebIteration normalizers (Spec 3 shared types) ─────────────────────────

/** Coerce a raw iteration-history entry into WebIteration.
 *  Reads `tools` (from `detail` JSON) and falls back to `completed_tools`
 *  (the slim histIterSnapshot shape from GET /api/history active_progress). */
export function normalizeWebIteration(raw: unknown): WebIteration | null {
  if (!raw || typeof raw !== 'object') return null
  const r = raw as Record<string, unknown>
  // ⛔ 2026-10-21 P0（用户两条实机结论反向修正）：
  //   · 「只有 toolcall 的迭代消失」⇒ `tools` 为**空数组**时不能挡住 `completed_tools`（空 ≠ 有值）；
  //   · 「set_goal_complete 被算了两次」⇒ 也不能**并集**（同一工具在两个数组里各一份、又没有
  //     `call_id` 时去重失效 ⇒ 算两遍）。
  //   ⇒ 唯一规则：**`tools` 非空就用它**（它是对该迭代的记录快照），**否则**退回 `completed_tools`。
  const toolsArr: unknown[] = Array.isArray(r.tools) ? (r.tools as unknown[]) : []
  const doneArr: unknown[] = Array.isArray(r.completed_tools) ? (r.completed_tools as unknown[]) : []
  const rawTools: unknown[] = toolsArr.length > 0 ? toolsArr : doneArr
  const tools = rawTools.map(normalizeWebTool).filter(Boolean) as WebToolProgress[]
  // ── 诊断（用户 2026-10-21 亲报「漏迭代」；只打计数，不含正文，低频）──────────
  // 目的：区分"条目到客户端时就空了"与"到了但渲染被判空"。
  //   hasToolsField=true 且 toolsFieldLen=0 ⇒ 线上给了**空数组**（会把 completed_tools 回退吞掉）。
  //   toolsField 缺字段 ⇒ 走 completed_tools 回退（正常路径）。
  diag('iter', `iter=${typeof r.iteration === 'number' ? r.iteration : -1}`
    + ` src=history hasToolsField=${Array.isArray(r.tools)}`
    + ` toolsFieldLen=${Array.isArray(r.tools) ? (r.tools as unknown[]).length : -1}`
    + ` completedLen=${Array.isArray(r.completed_tools) ? (r.completed_tools as unknown[]).length : -1}`
    + ` activeLen=${Array.isArray(r.active_tools) ? (r.active_tools as unknown[]).length : -1}`
    + ` outTools=${tools.length}`
    + ` contentLen=${typeof r.content === 'string' ? r.content.length : 0}`
    + ` reasonLen=${typeof r.reasoning === 'string' ? r.reasoning.length : 0}`)
  // Per-iteration LLM metrics. Two sources:
  //  - stream_stats (live progress event): { ttft_ms, tokens_per_sec, total_ms }
  //  - tokens (DB persisted iteration record): per-iteration completion tokens
  const stats = (r.stream_stats ?? r.stats) as Record<string, unknown> | undefined
  const ttftMs = stats != null && typeof stats.ttft_ms === 'number' ? stats.ttft_ms as number : undefined
  const tokensPerSec = stats != null && typeof stats.tokens_per_sec === 'number' ? stats.tokens_per_sec as number : undefined
  const tokens = typeof r.tokens === 'number' ? r.tokens as number : undefined
  // Tool wall-time = sum of the iteration's tool elapsedMs.
  const toolMs = tools.reduce((sum, t) => sum + (t.elapsedMs || 0), 0)
  return {
    iteration: typeof r.iteration === 'number' ? r.iteration : 0,
    // 文本输出以 "content" 为准（后端 HistoryIteration.Content = 迭代文本输出，
    // 最终回复 = 最终 iter 的 content）。旧快照可能用 "thinking" —— 兼容 fallback。
    content: typeof r.content === 'string' && r.content !== ''
      ? r.content
      : typeof r.thinking === 'string' ? r.thinking : '',
    reasoning: typeof r.reasoning === 'string' ? r.reasoning : '',
    tools,
    toolCount: tools.length,
    tokens,
    ttftMs,
    tokensPerSec,
    toolMs,
    // 该迭代 spawn 的 SubAgent 树（后台 SubAgent 的进度归属原迭代）。
    subAgents: normalizeWebSubAgents(Array.isArray(r.sub_agents) ? r.sub_agents : undefined),
    // 该迭代边界注入的系统通知（bg_task / subagent / cron / interrupt / cancel 等）。
    notifications: normalizeNotificationEnvelopes(r.notifications),
    // 工具详情（summary/args/detail/tool_hints）未随历史载荷下发（后端
    // `tools_folded`，缺省 false = 完整）。缺省统一归一成 false（而非 undefined）：
    // 归一化产物形状稳定 ⇒ 幂等比较/引用复用不会因「有的迭代带该键、有的不带」抖动。
    toolsFolded: r.tools_folded === true,
  }
}

/** Coerce raw history/progress compactions into WebCompaction[]（逐字对齐 web `agent/normalize.ts`）. */
export function normalizeWebCompactions(raw: unknown): WebCompaction[] {
  if (!Array.isArray(raw)) return []
  const out: WebCompaction[] = []
  for (const item of raw) {
    if (!item || typeof item !== 'object') continue
    const c = item as Record<string, unknown>
    if (typeof c.after_iteration !== 'number' || !Number.isFinite(c.after_iteration)) continue
    let ts: string | undefined = undefined
    if (typeof c.timestamp === 'string' && c.timestamp.length > 0) {
      ts = c.timestamp
    } else if (typeof c.timestamp === 'number' && Number.isFinite(c.timestamp) && c.timestamp > 0) {
      ts = new Date(c.timestamp < 1e12 ? c.timestamp * 1000 : c.timestamp).toISOString()
    }
    out.push({
      afterIteration: c.after_iteration,
      content: typeof c.content === 'string' ? c.content : undefined,
      timestamp: ts,
    })
  }
  return out
}

/** Parse a `detail`/`progress_history` JSON string into WebIteration[]. */
export function parseWebIterations(json: string | undefined | null): WebIteration[] {
  if (!json) return []
  try {
    const parsed = JSON.parse(json)
    if (!Array.isArray(parsed)) return []
    return parsed.map(normalizeWebIteration).filter(Boolean) as WebIteration[]
  } catch {
    return []
  }
}

// ── Legacy normalizers (kept for backward compat with components using IterationSnapshot) ──

/** Coerce a raw iteration-history entry (from `detail` JSON) into IterationSnapshot.
 *  @deprecated use normalizeWebIteration instead */
export function normalizeIteration(raw: unknown): IterationSnapshot | null {
  if (!raw || typeof raw !== 'object') return null
  const r = raw as Record<string, unknown>
  const rawTools = Array.isArray(r.tools) ? r.tools : Array.isArray(r.completed_tools) ? r.completed_tools : []
  return {
    iteration: typeof r.iteration === 'number' ? r.iteration : 0,
    content: typeof r.content === 'string' && r.content !== ''
      ? r.content
      : typeof r.thinking === 'string' ? r.thinking : undefined,
    reasoning: typeof r.reasoning === 'string' ? r.reasoning : undefined,
    elapsedMs: typeof r.elapsed_wall === 'number' ? r.elapsed_wall : undefined,
    tools: rawTools.map(normalizeIterationTool).filter(Boolean) as IterationTool[],
  }
}

export function normalizeIterationTool(raw: unknown): IterationTool | null {
  if (!raw || typeof raw !== 'object') return null
  const t = raw as Record<string, unknown>
  return {
    name: typeof t.name === 'string' ? t.name : '',
    label: typeof t.label === 'string' ? t.label : undefined,
    status: typeof t.status === 'string' ? t.status : 'done',
    elapsedMs: typeof t.elapsed_ms === 'number' ? t.elapsed_ms : undefined,
    summary: typeof t.summary === 'string' ? t.summary : undefined,
  }
}

/** Coerce a raw tool_calls/active_tools entry (from a progress event) into ToolProgress.
 *  @deprecated use normalizeWebTool from progressStore instead */
export function normalizeTool(raw: unknown): ToolProgress | null {
  if (!raw || typeof raw !== 'object') return null
  const r = raw as Record<string, unknown>
  return {
    name: typeof r.name === 'string' ? r.name : undefined,
    label: typeof r.label === 'string' ? r.label : undefined,
    status: typeof r.status === 'string' ? r.status : undefined,
    elapsedMs: typeof r.elapsed_ms === 'number' ? r.elapsed_ms : undefined,
    iteration: typeof r.iteration === 'number' ? r.iteration : undefined,
    summary: typeof r.summary === 'string' ? r.summary : undefined,
    detail: typeof r.detail === 'string' ? r.detail : undefined,
    args: typeof r.args === 'string' ? r.args : undefined,
  }
}

/** Parse a `detail`/`progress_history` JSON string into IterationSnapshot[].
 *  @deprecated use parseWebIterations instead */
export function parseIterations(json: string | undefined | null): IterationSnapshot[] {
  if (!json) return []
  try {
    const parsed = JSON.parse(json)
    if (!Array.isArray(parsed)) return []
    return parsed.map(normalizeIteration).filter(Boolean) as IterationSnapshot[]
  } catch {
    return []
  }
}

// ── History hydration (Spec 3 §2.4) ─────────────────────────────────────────

/**
 * Normalize a history `active_progress` snapshot into a ProgressSnapshot
 * suitable for store.replace(). A busy session (phase != done) resumed after
 * a page refresh can hydrate the ProgressStore so the progress panel resumes
 * instead of showing an empty stream.
 */
export function historyProgressToLive(p: HistProgress | null): ProgressSnapshot {
  if (!p || !p.phase || p.phase === 'done') {
    // Even for done/idle sessions, restore todos so they survive session switch.
    const todos = (p?.todos ?? []) as TodoItem[]
    const goal = (p?.goal ?? null) as GoalInfo | null
    const compactions = normalizeWebCompactions(p?.compactions)
    return { ...EMPTY_PROGRESS_SNAPSHOT, todos, goal, compactions }
  }
  const active = normalizeWebTools(p.active_tools)
  let completed = normalizeWebTools(p.completed_tools)
  const iterHistory = (p.iteration_history ?? [])
    .map(normalizeWebIteration)
    .filter(Boolean) as WebIteration[]

  // ── Iteration boundary guard ──
  // When GetActiveProgress is called after snapshotCompletedIteration but
  // before prepareForIteration, the snapshot carries the PREVIOUS iteration's
  // Content and CompletedTools (not yet cleared). If activeTools is empty but
  // completedTools is non-empty, the snapshot is at this boundary.
  //
  // Without this guard, LiveIteration renders the stale Content and
  // CompletedTools as if they belong to the current (in-flight) iteration,
  // duplicating them alongside the iterationHistory entry.
  //
  // Fix: clear content and completedTools from the live snapshot. Do NOT add
  // a synthetic entry to iterationHistory — it would be appended at the END
  // of the array (which is the BEGINNING if the store is empty), causing the
  // content to appear BEFORE earlier iterations' tools. The delta protocol
  // will deliver the correct data in order when the next iteration starts.
  let content = p.content ?? ''
  if (active.length === 0 && completed.length > 0) {
    // ⛔ 2026-10-21 P0（用户更正：scp / cd 是**独立迭代**，各自只有工具）：
    //   旧实现在这里 `completed = []` —— 假设"迭代必有正文"，把纯工具迭代刚完成时的
    //   已完成工具**整批丢掉**（形态正好是 active=[] && completed=[t]）⇒ 该迭代变空块 ⇒
    //   渲染层丢弃 ⇒ 界面上"这个只有工具的迭代消失了"（重启读 DB 才回来）。
    //   ⇒ 正确语义：**工具归属它自己的 `iteration`**。能对上历史块就并回那一块；
    //     对不上（尚未记录）就留在 live 快照里，交给 live 渲染，绝不丢。
    content = ''
    const kept: WebToolProgress[] = []
    for (let ci = 0; ci < completed.length; ci++) {
      const t: WebToolProgress = completed[ci]
      const tn: number | undefined = t.iteration
      let merged: boolean = false
      if (tn !== undefined && tn > 0) {
        for (let bi = 0; bi < iterHistory.length; bi++) {
          const b: WebIteration = iterHistory[bi]
          if (b.iteration !== tn) {
            continue
          }
          const key: string = `${t.name}#${t.label !== undefined ? t.label : ''}#${t.callID !== undefined ? t.callID : ''}`
          let has: boolean = false
          for (let ti = 0; ti < b.tools.length; ti++) {
            const bt = b.tools[ti]
            const bk: string = `${bt.name}#${bt.label !== undefined ? bt.label : ''}#${bt.callID !== undefined ? bt.callID : ''}`
            if (bk === key) { has = true; break }
          }
          if (!has) {
            const tools = b.tools.slice()
            tools.push(t)
            iterHistory[bi] = {
              iteration: b.iteration, content: b.content, reasoning: b.reasoning,
              tools, toolCount: tools.length, tokens: b.tokens, ttftMs: b.ttftMs,
              tokensPerSec: b.tokensPerSec, toolMs: b.toolMs, subAgents: b.subAgents,
              toolsFolded: b.toolsFolded,
            }
          }
          merged = true
          break
        }
      }
      if (!merged) {
        kept.push(t)
      }
    }
    completed = kept
  }

  return {
    eventSeq: typeof p.seq === 'number' ? p.seq : 0,
    phase: p.phase,
    iteration: typeof p.iteration === 'number' ? p.iteration : 0,
    streamContent: p.stream_content ?? '',
    content,
    reasoningStreamContent: p.reasoning_stream_content ?? '',
    // ⛔ 审计确证（state-gate-7-2 A3）：此前**无条件** `streaming: true` —— 而 `history_replaced`
    //   会用这个快照把本地**已 committed** 的 turn 升级回 live（那是"熄屏回来恢复 live"的刻意
    //   修复）⇒ 一张**已结束**的快照也能复活它，且此后 `hasLiveTurn()` 恒 true ⇒ busy 关不掉。
    //   修：只有"服务端声明它**正在跑**"的快照才算在流式（`turn_started`/空相位都不算）。
    streaming: String(p.phase) === 'running',
    activeTools: active,
    completedTools: completed,
    iterationHistory: iterHistory,
    compactions: normalizeWebCompactions(p.compactions),
    streamingTools: [],
    genuiContent: '',
    lastIter: 0, // 0 = uninitialized; iterations are 1-based
    lastReasoning: p.reasoning ?? '',
    todos: (p.todos ?? []) as TodoItem[],
    goal: (p.goal ?? null) as GoalInfo | null,
    subAgents: normalizeWebSubAgents(p.sub_agents),
    tokenUsage: null,
    turnID: typeof p.turn_id === 'number' && p.turn_id > 0 ? p.turn_id : 0,
    // P1 折叠视图：busy 快照的区域窗口声明（>0 才给，0/缺省不造键 —— 与
    // HistoryMessage.regions_before 的「>0 才透传」三处一致纪律同源）。
    iterationRegionsBefore:
      typeof p.iteration_regions_before === 'number' && p.iteration_regions_before > 0
        ? p.iteration_regions_before
        : undefined,
  }
}
