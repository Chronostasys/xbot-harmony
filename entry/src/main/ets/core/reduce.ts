/**
 * **状态机转移表**（逐字移植自 xbot web `web/src/chat/reduce.ts`）。
 *
 * 这是用户要求的「逻辑一比一」的核心：原生端不另写一套近似实现，而是用与 web **同一份**
 * 转移规则（8 类事件 + 不变量 I1–I6：槽位唯一 / committed 可渲染 / 活动唯一 /
 * 迭代 append-only / seq 单调 / 无 null），从而渲染与状态行为与 web 一致。
 */
import { util } from '@kit.ArkTS';
/**
 * reduce.ts — 状态机转移表（全部业务规则集中于此，8 case 穷尽）。
 *
 * 纯函数：reduce : ChatState × DomainEvent → ChatState
 *   - 返回原引用 = 无变化（React 零渲染 —— 迟到/旧 turn 事件的统一语义）
 *   - immutable 替换 —— 永不原地修改（readonly 类型阻止）
 *
 * 不变量维护（每条标注在转移点，归纳证明见 design doc §5.4）：
 *   I1 槽位唯一   — turns: ReadonlyMap（Map key 语义）
 *   I2 committed 可渲染 — CommittedPayload 构造函数签名
 *   I3 活动唯一   — activeTurn 唯一指针；turn_started 收尸旧 active
 *   I4 迭代 append-only — iterations 仅 3 处写入（append/fold/commit union），只增
 *   I5 seq 单调（per-turn）— lastSeq 属于 activeTurn；turn_started 重置
 *   I6 无 null   — normalize 已保证（reducer 零格式防御）
 */

import type { GoalInfo, TodoItem, WebCompaction, WebIteration, WebSubAgentProgress, WebToolProgress } from './chattypes'
import {
  EMPTY_LIVE,
  commitViaFold,
  commitViaText,
  initialChatState,
  liveHasOutput,
  nonEmptyArr,
  nonEmptyStr,
  turnID,
  type ChatState,
  type DomainEvent,
  type EventSeq,
  type IterNum,
  type LiveSnapshot,
  type Turn,
  type TurnID,
} from './chat_types_full'
import { noteTurndrop } from './turndrop'
// ⛔ 从**纯 `.ts`** 导入（`core/` 下的 `.ts` 禁止 import `.ets` —— ArkTS 硬红 10605999；
//    `streammerge` 是 `.ets`）。实现只有一份（`toolmerge.ts`），`streammerge.ets` 也用它。
import { mergeActiveStatus } from './toolmerge'

// ─── 工具：迭代合并（I4 append-only + 权威覆盖语义） ──────────

/**
 * 已知的最大 turn id（0 = 尚无 turn）—— 命令行（turn-less）的**时间锚点**。
 *
 * 命令由后端并发执行：不分配 turn、不落库，渲染层没有任何 turn 归属可用。锚点记录
 * "它发生在哪个 turn 之后"，`sortTurnKey` 据此把它插回原位（旧行为一律沉底 ⇒ 后到的
 * turn 长在它们**上面** = 用户报告的「所有 !cmd 内容固定挂在会话底部」）。
 * O(T) —— 只在命令事件（极低频）上调用。
 */
function lastTurnIDOf(s: ChatState): number {
  let max = 0
  for (const id of s.turns.keys()) if (id > max) max = id
  return max
}

// 命令回复（`!cmd` / slash）渲染为 legacy 独立行 —— 单调序号保证 React key 唯一
// （同毫秒连续两条命令回复也必须区分，与 normalize.ts 的 echoSeq 同一模式）。
/**
 * 无 turn 的独立行（命令回复 `!cmd` / slash）的行 id。
 *
 * 生命周期：只在收到一条**显式命令回复**时生成一次；命令不落库，reload 后这些行由
 * DB 历史替换（`history_replaced` 会重建 standalone 段），因此它只需在**当前会话的
 * 生命周期内**唯一。
 *
 * 用 `util.generateRandomUUID()` 而不是模块级自增计数器：计数器是跨会话/跨刷新共享的
 * **隐式全局状态**（刷新后从 1 重新开始，会与其它会话/历史行的 id 撞车），违反
 * 「行 id 唯一」的契约（CR 2026-09-21 P2-1）。与 `useChatMessages.newMessageRequestID()`
 * 同一范式。
 */
function commandRowId(): string {
  const uuid = globalThis.crypto?.randomUUID?.()
  return uuid
    ? `cmd-${uuid.replaceAll('-', '').slice(0, 12)}`
    : `cmd-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`
}

/**
 * 会话级状态携带（todos + goal）：iteration/phase_done 事件在【任何】路径（早期
 * return / 主路径）都必须应用事件携带的会话级字段 —— 事件未携带（undefined）时保留
 * 现值（与 optTodos/optGoal 的"缺省=不覆盖"语义一致）。
 * goal 三态（xbotgh CR 🔴 清除链路）：GoalInfo = 状态更新；null = 显式清除（后端
 * ClearGoal 推 {objective:"",status:"cleared"} 标记——nil Goal 经 omitempty 字段消失与"未携带"
 * 不可区分，故用标记表达"目标已删除"，null 写入 s.goal）；undefined = 事件未携带。
 */
export function applySessionFields(
  s: ChatState,
  todos: readonly TodoItem[] | undefined,
  goal: GoalInfo | null | undefined,
): ChatState {
  let next = s
  if (todos !== undefined) next = { ...next, todos }
  if (goal !== undefined) {
    // ⛔ 墓碑是**线协议**的编码，绝不能漏进 state（否则 GoalBanner 渲染一个空目标）：
    //   机器发现（`state_fuzz` seed=32220 step=25，`session_fields`）—— 本函数是**唯一**
    //   把 goal 写进 state 的地方，所以折在这里就是"全事件类型一次修好"
    //   （iteration/stream/phase_done/session_fields/turn_started/history_replaced 全走它）。
    //   ⚠️ 判据必须带 `status === 'cleared'`：`{objective:'', status:'active'}` 是后端
    //   异常但不等于"已清除"，三态语义要求**保持原样**（`state_invariants.test` ★C 守着）。
    const tombstone: boolean = goal !== null && goal.status === 'cleared'
    next = { ...next, goal: tombstone ? null : goal }
  }
  return next
}


/** 「轻字段」迭代判定 —— 工具详情载荷（summary/args/detail/toolHints）已被后端
 *  `tools_folded` 省略，pill 轻字段仍完整。normalize 已把缺省归一成 false
 *  （`normalize.ts` 的 `toolsFolded: r.tools_folded === true`）⇒ `=== true` 判定可靠，
 *  不会因「有的迭代带该键、有的不带」抖动。 */
function isFolded(it: WebIteration): boolean {
  return it.toolsFolded === true
}

/**
 * union 迭代按 iteration# 排序。**同号合并四象限**（D3，方案 §3.3）：
 *
 * | incoming \ prev | prev 轻          | prev 完整        |
 * |-----------------|------------------|------------------|
 * | incoming 完整   | incoming 胜      | incoming 胜      |
 * | incoming 轻     | prev 胜（引用稳）| **prev 胜**（★） |
 *
 * - 「完整」= `toolsFolded` falsy（详情字段齐全；缺省即完整）；
 *   「轻」= `toolsFolded === true`。
 * - ★核心象限：**轻字段永不覆盖已加载的完整数据** —— reload / `active_progress`
 *   水合 / 区域段都带轻字段，正文式的 `incoming 胜` 会把浮层已 hydrate 的
 *   `summary/args/detail` 抹掉（用户点开过的详情再次点开要重拉 = 有感的倒退）。
 * - 轻 vs 轻 ⇒ prev 胜：引用稳定（幂等重放零渲染；`reuseIfSame` 纪律的输入前提）。
 * - 新迭代号（prev 不存在）无论轻重一律 append（I4 只增不减）。
 *
 * 引用稳定纪律：被覆盖/新增之外的元素必须是 **base 的原引用**（不重建），否则
 * 下游 `reuseIfSame` 判不出「无变化」⇒ 逐帧击穿 TurnBody 的迭代 memo。
 */
function mergeIterations(
  base: readonly WebIteration[],
  authoritative: readonly WebIteration[],
): readonly WebIteration[] {
  if (authoritative.length === 0) return base
  // 快路径：authoritative 与 base 逐元素同引用（幂等重放的最常见形态 —— 每帧
  // history_replaced 把同一份 DB 迭代再喂一次）⇒ 直接返回 base，免掉 Map 构建 +
  // 排序的分配（仍 O(N) 比较，但不分配）。
  if (authoritative.length === base.length) {
    let identical = true
    for (let i = 0; i < base.length; i++) {
      if (base[i] !== authoritative[i]) {
        identical = false
        break
      }
    }
    if (identical) return base
  }
  const byNum = new Map<number, WebIteration>()
  for (const it of base) byNum.set(it.iteration, it)
  for (const it of authoritative) {
    const prev = byNum.get(it.iteration)
    // 四象限：incoming 轻 ⇒ prev 胜（prev 轻=引用稳定；prev 完整=★不倒退）；
    // incoming 完整 ⇒ incoming 胜（浮层/区域段 hydrate 与既有权威方向一致）。
    // ⛔ 2026-10-21 同上：`isFolded` 只说明"详情被剥离"，**不等于"没有工具"**。
    //   纯工具迭代的真条目在旧后端一律 folded ⇒ 旧写法让**空壳**（未 folded）永久胜出
    //   ⇒ 工具消失。⇒ 仅当 incoming **确实没有 payload**（无正文/无思考/无工具）时才让 prev 胜。
    if (prev !== undefined && isFolded(it)
      && (it.content === undefined || it.content === '')
      && (it.reasoning === undefined || it.reasoning === '')
      && (it.tools === undefined || it.tools.length === 0)) continue
    // ⛔ **已渲染的工具绝不消失**（用户 2026-10-21 P0「两个迭代进入执行中然后消失了，
    //   重启后又出现」）：服务端提交某迭代时**可能不带它的工具**（工具的权威副本在
    //   `active_tools`/`completed_tools` 里，或提交帧只补了迭代壳），而客户端按
    //   「`iteration > maxCompletedIter` 才渲染在飞工具」把陈旧工具滤掉 ⇒ 该迭代的
    //   pill **两处都不画** ⇒ 整个迭代看起来消失了（重启后从 DB 重新水合才回来）。
    //   ⇒ 同号覆盖时**保留** prev 已有工具（并集去重）；其余字段仍按 incoming 权威。
    if (prev !== undefined) {
      const prevTools: WebToolProgress[] = prev.tools !== undefined ? prev.tools as WebToolProgress[] : []
      const nextTools: WebToolProgress[] = it.tools !== undefined ? it.tools as WebToolProgress[] : []
      if (prevTools.length > 0 && nextTools.length < prevTools.length) {
        const tools: WebToolProgress[] = mergeToolUnion(prevTools, nextTools)
        if (tools.length !== nextTools.length) {
          byNum.set(it.iteration, { ...it, tools, toolCount: tools.length } as WebIteration)
          continue
        }
      }
    }
    byNum.set(it.iteration, it)
  }
  const merged = [...byNum.values()].sort((a, b) => a.iteration - b.iteration)
  // 结果与 base 逐元素同引用（轻 incoming 全部被 prev 挡下 / 子集重放）⇒ 返回 base
  // —— 把引用稳定做进 mergeIterations 本身，调用方的 reuseIfSame 之外也成立。
  if (merged.length === base.length) {
    let identical = true
    for (let i = 0; i < base.length; i++) {
      if (merged[i] !== base[i]) {
        identical = false
        break
      }
    }
    if (identical) return base
  }
  return merged
}

/**
 * 把「客户端此刻已知、且属于刚提交迭代」的工具折进提交块（**只增不减**）。
 *
 * ⛔ 不变量（用户 2026-10-21 P0，两张截图对照）：**已渲染过的工具绝不允许消失**。
 *   服务端提交迭代时可能只带迭代壳（不带 tools）—— 工具的权威副本在 `active_tools` /
 *   `completed_tools` / `streaming_tools` 里，而渲染层对在飞工具按
 *   `iteration > maxCompletedIter` 过滤（防陈旧残留）⇒ 该迭代的工具**两处都不画**
 *   ⇒ 用户看到"迭代进入执行中后消失"，重启（DB 重新水合）才回来。
 *
 * 判据：只对**本次新提交**的迭代号补；只补该迭代自己的工具（`tool.iteration === 号`，
 *   缺 iteration 字段的旧协议条目按**当前**迭代号归属）；已有工具时走 `mergeTools`
 *   去重（成员以当帧为准、只增不减）。
 */
function foldKnownToolsIntoCommitted(
  merged: readonly WebIteration[],
  delta: readonly WebIteration[],
  prev: { activeTools: readonly WebToolProgress[]; streamingTools: readonly WebToolProgress[];
    completedTools?: readonly WebToolProgress[] },
): readonly WebIteration[] {
  const known: WebToolProgress[] = [
    ...prev.streamingTools, ...prev.activeTools,
    ...(prev.completedTools !== undefined ? prev.completedTools : []),
  ]
  if (known.length === 0) return merged
  let out: readonly WebIteration[] = merged
  for (const d of delta) {
    const num: number = d.iteration
    const have: WebToolProgress[] = d.tools !== undefined ? d.tools as WebToolProgress[] : []
    const mine: WebToolProgress[] = []
    for (const t of known) {
      const ti: number = t.iteration !== undefined ? t.iteration : num
      if (ti === num) mine.push(t)
    }
    if (mine.length === 0) continue
    const tools: WebToolProgress[] = mergeToolUnion(have, mine)
    if (tools.length === have.length) continue
    const idx: number = out.findIndex((it) => it.iteration === num)
    if (idx < 0) continue
    const patched: WebIteration[] = out.slice() as WebIteration[]
    patched[idx] = { ...out[idx], tools, toolCount: tools.length } as WebIteration
    out = patched
  }
  return out
}

/**
 * 已持有迭代窗口的最大迭代号（'' 前置条件：调用方已确认 `iterations.length > 0`）。
 * 跳变检测的「本地基准」——判「到达的迭代号是否接上了已持有的连续窗口」。
 */
/**
 * 工具数组的**并集**（同调用键以 `next` 为准、位置沿用 `prev`）—— **只增不减**。
 *
 * ⛔ 为什么本文件自带一份（而不是 import `core/streammerge.ets` 的 `mergeTools`）：
 *   `core/reduce.ts` 是**纯 TS 端口件**，ArkTS 硬禁 `.ts` import `.ets`
 *   （`10605999 Importing ArkTS files in JS and TS files is forbidden`，只有真编译能抓）。
 * 用途：迭代**提交边界**保留客户端已知的工具（`已渲染的工具绝不消失`，见
 * `foldKnownToolsIntoCommitted`）与同号覆盖时的并集。
 */
function mergeToolUnion(prev: readonly WebToolProgress[], next: readonly WebToolProgress[]): WebToolProgress[] {
  const key = (t: WebToolProgress): string => {
    const cid: string = t.callID !== undefined && t.callID.length > 0 ? t.callID : ''
    return cid.length > 0 ? cid : `${t.name}#${t.label !== undefined ? t.label : ''}`
  }
  const out: WebToolProgress[] = []
  const idx: Map<string, number> = new Map<string, number>()
  for (const t of prev) {
    const k: string = key(t)
    if (!idx.has(k)) { idx.set(k, out.length); out.push(t) }
  }
  for (const t of next) {
    const k: string = key(t)
    const at: number | undefined = idx.get(k)
    if (at === undefined) { idx.set(k, out.length); out.push(t) } else { out[at] = t }
  }
  return out
}

/**
 * 「推进帧回带的**刚提交迭代副本**」—— 精确判据（2026-10-21 审计后定稿）。
 *
 * 形态（转后台 100% 复现）：`advanced === true`（迭代号前进）+ `iterationsDelta` **为空**
 * （这条帧不携带任何新迭代数据）+ 帧上的正文/思考与**刚提交那一迭代**（`prev.iter`）逐字相同
 * ⇒ 它是服务端把上一迭代的文字**回带**了一遍，不属于新迭代 ⇒ 丢弃（否则在飞块会重复渲染）。
 *
 * ⛔ 三个必须条件缺一不可（否则误伤合法内容，实测会打红 `reduce.test.ts` 的
 *   「gap 修复 delta 携带旧迭代」与「AskUser cancel 收尾」两条 REPRO）：
 *   ① 有 delta 的帧绝不判副本（gap 修复/AskUser 收尾都靠 delta）；
 *   ② 必须**逐字相同**（不是仅等长）；
 *   ③ 只与刚提交那一迭代比（不是任意历史块）。
 */
function advanceCarriesCommittedCopy(advanced: boolean, deltaLen: number,
  incoming: string | undefined, committed: string | undefined): boolean {
  if (!advanced || deltaLen > 0 || incoming === undefined || incoming.length === 0) {
    return false
  }
  if (committed === undefined || committed.length !== incoming.length) {
    return false
  }
  return committed === incoming
}

/** 取 `iters` 中指定迭代号的字段（缺失返回 undefined）。 */
function iterFieldOf(iters: readonly WebIteration[], iter: number, wantReasoning: boolean): string | undefined {
  for (let i = 0; i < iters.length; i++) {
    if (iters[i].iteration === iter) {
      return wantReasoning ? iters[i].reasoning : iters[i].content
    }
  }
  return undefined
}

/**
 * todos 的**结构等价比**（长度 + 每项 text/status）—— 用于 `history_replaced` 的幂等短路。
 * ⛔ 快照每帧都 `.map(...)` 新建对象 ⇒ 引用比较恒不成立 ⇒ 会白重建整表（"每次 ack 抖一下"）。
 */
function sameTodos(a: readonly TodoItem[], b: readonly TodoItem[]): boolean {
  if (a === b) return true
  if (a.length !== b.length) return false
  for (let i = 0; i < a.length; i++) {
    if (a[i].text !== b[i].text || a[i].status !== b[i].status) return false
  }
  return true
}

/** goal 的结构等价比（objective/status；null/undefined 视为等价）。 */
function sameGoal(a: GoalInfo | null | undefined, b: GoalInfo | null | undefined): boolean {
  const an = a === null || a === undefined
  const bn = b === null || b === undefined
  if (an || bn) return an === bn
  return a.objective === b.objective && a.status === b.status
}

function maxHeldIteration(iterations: readonly WebIteration[]): number {
  let max = 0
  for (const it of iterations) if (it.iteration > max) max = it.iteration
  return max
}

/**
 * **SSE 增量路径的迭代丢失洞**（P0 2026-10-06，chat_AE903161C55A turn 445 实证）。
 *
 * iterationHistory 是增量 feed：某迭代的完成 delta 在链路上丢失后，**没有任何
 * 后续事件会回头补它**（快照只带「新」迭代）。渲染层 `continuousIterations` 在洞
 * 处截断 ⇒ 后续每个迭代的 commit「出现（live）即消失（done 后历史不显示）」、
 * view 永久停在洞前（用户实测：view 停在 1-40，后端已到 84）。
 *
 * 证据标准：迭代号在 turn 域内逐 +1 单调（引擎循环 iteration++），到达的迭代号
 * **没有接上已持有窗口**（`from > maxHeld + 1`）在数学上不可能是正常事件 ⇒ 中间
 * 洞 [maxHeld+1 .. from-1] 的 delta 全部丢失。与遮蔽解除（ev.iter > maxIter）同
 * 一个证据家族：后端绝不会对更早的迭代重发更大号。
 *
 * 处理：不拼合、不遮掩 —— 记洞签名；签名变化 ⇒ `gapReloadToken` 自增（面板
 * `markHistoryStale` + `reset` + 权威 reload ⇒ REST DB 窗口 union 补洞）。同一
 * 签名只自增一次（reload 在途时后续迭代的 commit 跳变不重复报 ⇒ 无重载风暴）。
 *
 * @param from 到达侧的最小迭代号（iteration case = delta 最小号；stream case =
 *             流式迭代号本身）。
 * @returns 新签名（'' = 无跳变，调用方不得改 state）。
 */
function lostIterGapSig(
  s: ChatState,
  turnID: TurnID,
  held: readonly WebIteration[],
  from: number,
): string {
  if (held.length === 0) return '' // 空窗口无「已持有」基准（reset 后回放帧）——reload 本就在途
  const maxHeld = maxHeldIteration(held)
  if (from <= maxHeld + 1) return '' // 接上了（含 restore 快照自带补洞 delta）⇒ 无洞
  // ⚠️ 签名只锚定**洞下界**（maxHeld+1），不含上界：stream 帧逐帧到达时 from 单调
  // 递增（81, 82, 83…），含上界（from-1）的签名每帧变化 ⇒ 去重失效 ⇒ 每帧自增
  // token = 重载风暴。下界由已持有窗口决定：同一轮丢失内恒定（maxHeld 不变）⇒
  // 同洞去重成立；洞被修复（maxHeld 前移）后再丢 ⇒ 新下界 ⇒ 重新触发。
  const sig = `${turnID}:gapFrom${maxHeld + 1}`
  return sig === s.lostIterGapSig ? '' : sig // 同洞去重：重复报 = 重载风暴
}

/**
 * 「**live 明显领先于已持有窗口**」容差（在飞迭代的正常语义：`iter === maxHeld + 1`，
 * 因为当前迭代尚未落进 `iterations` 数组 ⇒ 差 1 不算脱节；留到 2 覆盖边界抖动）。
 */
const LIVE_AHEAD_TOLERANCE = 2

/**
 * 「live 明显领先于已持有窗口」判据（P0 2026-10-15：切回多迭代会话后历史与最新迭代脱节；
 * 与 web `src/chat/reduce.ts` 的同名判据**逐字同源**）。
 *
 * 为什么 `lostIterGapSig` 抓不到本例：那条只在**事件**带着跳跃的迭代号到达时才可能判出；
 * 而本例的脱节是在**一次 hydration/合并内部**形成的（权威快照 + 本地窗口 union 之后，
 * turn 的迭代计数器已到 N、`iterations` 只到 M ≪ N）—— **没有任何事件会带出跳跃**
 * ⇒ 旧判据恒不触发 ⇒ 界面永久停在旧迭代：渲染层用 `lastIter` 合成在飞块 ⇒
 * "最新迭代渲染在旧迭代之后"；turn 一结束合成块消失 ⇒ "又只剩旧窗口"（用户实录）。
 *
 * ⛔ 与 `lostIterGapSig` 的**形态差别**：本函数**不做同形状去重**（与 `unreachableGapSig`
 *    同款）—— 总是返回当前形状（'' = 无脱节），去重由调用点与 `s.liveAheadGapSig`
 *    比较完成。若把去重塞进函数内（同形状返回 ''），调用点会把"已存签名"擦成空串 ⇒
 *    下一帧又被当成新形状 ⇒ **重载风暴**（web 侧曾因此红过一次 T2）。
 *
 * @returns 当前形状签名（'' = 无脱节）。
 */
function liveAheadGapSig(turnID: TurnID, live: LiveSnapshot): string {
  if (live.iterations.length === 0 || live.iter <= 0) return ''
  const maxHeld = maxHeldIteration(live.iterations)
  if (live.iter <= maxHeld + LIVE_AHEAD_TOLERANCE) return '' // 接上了（含正常在飞 +1）⇒ 无脱节
  // 签名锚定**洞下界**（maxHeld+1）：同一轮脱节内恒定 ⇒ 同形状只触发一次；
  // 洞被补上（maxHeld 前移）后再脱节 ⇒ 新下界 ⇒ 重新触发。
  return `${turnID}:liveAheadAt${maxHeld + 1}`
}

/**
 * 记录「live 领先」脱节（若有）：`gapReloadToken` 自增 ⇒ 面板 `markHistoryStale` + reset +
 * 权威 reload（用户定向："要么 catch up gap 要么直接清除 memo 重新拉 api 加载会话"）。
 * 与既有 gap 出口**同一条**（⛔ 不新造第二条重载通道）。
 */
function withLiveAhead(s: ChatState, turnID: TurnID, live: LiveSnapshot): ChatState {
  const sig = liveAheadGapSig(turnID, live)
  if (sig === '' || sig === s.liveAheadGapSig) return s
  return { ...s, gapReloadToken: s.gapReloadToken + 1, liveAheadGapSig: sig }
}

/**
 * **「无法追赶的 gap」判据**（用户 2026-09-21：「出现无法追赶的 gap 就重新加载 session」）。
 *
 * 本地窗口 ∪ 权威窗口之后**仍有洞**，且**洞有一部分落在权威窗口之外**（服务端历史按 turn
 * 尾部有界 ⇒ 那段不在响应里、也再取不回来）⇒ 本地视图与权威之间**永久断裂**（线性一致性
 * 被破坏）⇒ 不能拼合、不能遮掩，只能**重新加载该会话**（丢弃本地带洞窗口 + 权威重载）。
 *
 * 反之：洞完全落在权威窗口内 ⇒ 只是本地丢了一张 delta（可追赶）：既有的 union 补洞 +
 * 下一次 reload（DB 权威）即可修复 ⇒ **不**触发重载。
 *
 * 返回 `''` = 没有无法追赶的洞；否则返回缺口形状签名（供幂等判重，避免重载循环）。
 */
function unreachableGapSig(
  turn: TurnID,
  localIts: readonly WebIteration[],
  incomingIts: readonly WebIteration[],
  incomingRegionsBefore?: number,
): string {
  if (localIts.length === 0 || incomingIts.length === 0) return ''
  let incMin = Infinity
  let incMax = 0
  for (const it of incomingIts) {
    if (it.iteration < incMin) incMin = it.iteration
    if (it.iteration > incMax) incMax = it.iteration
  }
  const merged = mergeIterations(incomingIts, localIts)
  for (let i = 1; i < merged.length; i++) {
    const a = merged[i - 1].iteration
    const b = merged[i].iteration
    if (b <= a + 1) continue
    // 洞 = [a+1, b-1]：只要有一部分在权威窗口之外 ⇒ 追不回来。
    // ⚠️ 例外（2026-10-02 P0：熄屏恢复 × 折叠窗口）：洞**整段落在 incoming 窗口
    // 下方**且 incoming 带 regionsBefore>0（服务端显式声明「窗口之前还有未下发的
    // 展示区域」——该洞就在声明区域内，POST /api/regions 可完整取回）⇒ 这是
    // **可追赶**的洞，不是「追不回来」：本地熄屏前的低号迭代（[1..40]）与恢复
    // reload 的折叠窗口（[52..90]）之间必然产生这种洞，误报 reload 只会拿到同样
    // 的窗口（死循环）；追赶由 useRegionWindow 的洞检测自动 fetchRegions 完成。
    if (a + 1 < incMin && (incomingRegionsBefore ?? 0) > 0) continue
    if (a + 1 < incMin || b - 1 > incMax) return `${turn}:gap${a + 1}-${b - 1}`
  }
  return ''
}

/** 迭代列表的**结构等价**（O(N) 整数比较，⛔ 不做全文字符串比较）。
 *
 * 用途：权威重放（同一段 progress_history 再送一次）必须幂等 —— 返回原引用。
 * 判据只用离散元数据：迭代号、正文/思考长度、工具数、轻/完整形态。
 * 真实的等长内容修正会漏判，但那种修正必然伴随新 `seq`/新的迭代对象；
 * 本轮用户明确要求「禁止用字符串比较内容去重」⇒ 以整数结构为幂等锚点。
 */
function sameIterationShapes(a: readonly WebIteration[], b: readonly WebIteration[]): boolean {
  if (a.length !== b.length) return false
  for (let i = 0; i < a.length; i++) {
    const x = a[i]
    const y = b[i]
    if (x === y) continue
    if (x.iteration !== y.iteration) return false
    if ((x.content ?? '').length !== (y.content ?? '').length) return false
    if ((x.reasoning ?? '').length !== (y.reasoning ?? '').length) return false
    if ((x.tools !== undefined ? x.tools.length : 0) !== (y.tools !== undefined ? y.tools.length : 0)) return false
    if ((x.toolsFolded === true) !== (y.toolsFolded === true)) return false
  }
  return true
}

function joinSig(acc: string, sig: string): string {
  if (sig === '') return acc
  return acc === '' ? sig : `${acc},${sig}`
}

/** merged 与 existing 逐元素同引用（同长、同序、同对象）⇒ 返回 existing。
 *
 * 幂等重放（useChatMessages 的 store 每帧 notify → setMessages → historyMessages
 * 换引用 → history_replaced）必须保住渲染层已持有的 iterations 引用 —— 否则
 * TurnBody→CommittedTurn 的 memo 被逐帧击穿，流式帧代价重新变成 O(turn 迭代数)。
 * union 只增（I4）："无新增且无同号覆盖"是重放的常见形态。 */
function reuseIfSame<T>(merged: readonly T[], existing: readonly T[]): readonly T[] {
  if (merged.length !== existing.length) return merged
  for (let i = 0; i < merged.length; i++) if (merged[i] !== existing[i]) return merged
  return existing
}

/** filter 结果与输入逐元素恒等（未剔除任何元素）⇒ 返回输入（保住引用）。 */
function filterIfNeeded<T>(arr: readonly T[], pred: (x: T) => boolean): readonly T[] {
  for (const x of arr) if (!pred(x)) return arr.filter(pred)
  return arr
}

/** 两个数组逐元素同引用。 */
function sameItems<T>(a: readonly T[], b: readonly T[]): boolean {
  if (a === b) return true
  if (a.length !== b.length) return false
  for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return false
  return true
}

/** Turn Map 逐项同引用（键集合 + 每个 Turn 对象恒等）。 */
function sameTurnMap(a: ReadonlyMap<TurnID, Turn>, b: ReadonlyMap<TurnID, Turn>): boolean {
  if (a === b) return true
  if (a.size !== b.size) return false
  for (const [k, v] of b) if (a.get(k) !== v) return false
  return true
}

/** LiveSnapshot['streamStats'] 的字段级合并。
 *
 * 后端 stream_stats 帧在滑动窗口数据不足（帧间 <200ms / 增量 0）时会带
 * tokens_per_sec=0 / ttft_ms=0 —— 这是"无数据"而非"速度为 0"。整体覆盖
 * 会把上一帧的有效 tkps 清零（前端数字消失只剩 "streaming"）。
 *
 * 规则：
 *  - ttftMs：per-Run 不变（后端闭包 firstChunkAt - requestStartAt 固定），
 *    迭代前进也不重置 —— 逐字段合并（>0 才覆盖，0/undefined 保留 prev）。
 *  - tokensPerSec：迭代前进时重置为 0（新迭代从零开始）；非前进时逐字段
 *    合并（>0 才覆盖，0/undefined 保留 prev —— "没数据用本迭代之前的数据"）。
 *  - 其余字段（tpotMs/totalMs/chunks）：逐字段合并。
 */
function mergeStreamStats(
  prev: LiveSnapshot['streamStats'],
  next: LiveSnapshot['streamStats'] | undefined,
  advanced: boolean,
): LiveSnapshot['streamStats'] {
  // 无新数据帧：保留前一帧。
  if (!next) return prev ?? null
  if (!prev) return next // 首帧：next 即权威值（advanced 时也如此 —— prev 为 null 无需重置）
  // ttftMs：per-Run 不变 —— 永远逐字段合并（>0 才覆盖），迭代前进也不重置。
  // tokensPerSec：迭代前进时重置为 0（新迭代从零开始）；非前进时逐字段合并。
  const tokensPerSec = advanced ? 0 : (next.tokensPerSec > 0 ? next.tokensPerSec : prev.tokensPerSec)
  return {
    ttftMs: next.ttftMs > 0 ? next.ttftMs : prev.ttftMs,
    tpotMs: next.tpotMs > 0 ? next.tpotMs : prev.tpotMs,
    tokensPerSec,
    totalMs: next.totalMs > 0 ? next.totalMs : prev.totalMs,
    chunks: next.chunks > 0 ? next.chunks : prev.chunks,
  }
}

/** turn 是否有实质产出 —— **唯一判据**在 `chat_types_full.liveHasOutput`（本文件此前另有一份，
 *  与 derive/state_invariants 互相矛盾 ⇒ state-gate-10-1 确证「工具全完成但正文未产出」时
 *  权威 idle 会误删 turn ⇒ 工具整排消失）。这里只做转发，禁止再写第四份。 */
function hasOutput(live: LiveSnapshot): boolean {
  return liveHasOutput(live)
}

const withTurn = (s: ChatState, id: TurnID, patch: (t: Turn) => Turn): ChatState => {
  const turns = new Map(s.turns)
  const t = turns.get(id)
  if (!t) return s
  turns.set(id, patch(t))
  return { ...s, turns }
}

/**
 * lazyAdoptLive — 无 active turn 时把 turn 槽创建/升级为 live（打字机的
 * 宽容语义）。空壳占位（frozen 无输出，user-only 历史行组成）会被升级
 * —— 空壳没有可保数据，它只是"DB 有 user 行"的占位符。
 *
 * 场景（用户报告："切换或刷新后只显示 history，live progress 不显示"）：
 *   切回 → fetchHistory → turn 57 的 user 行组成 frozen 空壳 → active_progress
 *   恢复分支见 existing 存在就跳过 → activeTurn=null → stream 事件
 *   turns.get(57) 是 frozen 非 live → 丢弃 → 永远只显示 history。
 */
function lazyAdoptLive(s: ChatState, id: TurnID, snapshot?: LiveSnapshot): ChatState {
  const prev = s.turns.get(id)
  const turns = new Map(s.turns)
  turns.set(id, {
    id,
    user: prev?.user ?? null,
    phase: { kind: 'live', data: snapshot ? { ...snapshot } : { ...EMPTY_LIVE } },
    requestID: prev?.requestID ?? null,
  })
  return { ...s, turns, activeTurn: id, lastSeq: null }
}

/** frozen 空壳判定：无任何输出（占位符，非终态数据）。 */
function isHollowFrozen(t: Turn | undefined): boolean {
  return !!t && t.phase.kind === 'frozen' && !hasOutput(t.phase.data)
}

/** stream 事件携带实质载荷（活动证据）：内容/思考/genui/流式工具任一非空。 */
/**
 * 迭代边界保留：把仍在跑/生成/排队中的工具标记为「已完成」（视觉上 done，
 * 而不是误导性的 "仍在跑"）。
 *
 * ⛔ 线性一致性（用户 2026-09-18 P0，信息倒退）：「一个迭代的工具执行完成后会从
 * web 迭代历史里消失，直到收到下一个迭代的第一个新 SSE 才重新出现。」
 * 根因：迭代推进/commit 的边界事件常常**不带**该迭代的 `iteration_history`
 * （多为 phase:undefined 的流式 delta / 新迭代首个事件），而本状态机原先
 * `activeTools: ev.activeTools` 是**整表替换** ⇒ 上一迭代的工具被清空，直到下一个
 * 携带 `iterationsDelta` 的事件到达才回来。旧 store 早有同款守卫
 * （progressStore.ts "ALREADY-RENDERED CONTENT NEVER DISAPPEARS"）。
 */
function markToolsCompleted<T extends { status: string }>(tools: readonly T[]): readonly T[] {
  return tools.map((t) =>
    t.status === 'running' || t.status === 'generating' || t.status === 'pending'
      ? ({ ...t, status: 'done' } as T)
      : t,
  )
}

function hasStreamEvidence(ev: { content?: string; reasoning?: string; genui?: string; streamingTools?: readonly unknown[] }): boolean {
  return (
    (ev.content !== undefined && ev.content !== '') ||
    (ev.reasoning !== undefined && ev.reasoning !== '') ||
    (ev.genui !== undefined && ev.genui !== '') ||
    (ev.streamingTools !== undefined && ev.streamingTools.length > 0)
  )
}

/**
 * I5 重放判定 —— **seq ≤ 水位 且 无新迭代信息**，绝不能只看 seq。
 *
 * ⛔ 根因（用户 2026-09-20 报告）：「手机熄屏很久之后回来：新迭代 live 时**会渲染**、
 * **完成后立刻消失**，前端显示的历史永久卡死在熄屏前的进度。」
 *
 * `ProgressEvent.Seq` 是 **per-Run** 水位 —— 后端 `buildMainRunConfig` 每次 Run 新建
 * 一个 `atomic.Uint64`（`agent/engine_wire.go`），而**同一个 turn 的 Run 会被重启**：
 * 最典型的是服务端重启后的 resume（`resolveResumeTurnID` 复用被中断 turn 的 turn_id +
 * `IterationStart = K+1` 续接迭代号）——**同一 turn、迭代号连续，但新 Run 的 Seq 从 1
 * 重新计数**。客户端在熄屏/断线期间保留的是**旧 Run** 的水位（`ChatState.lastSeq`）⇒
 * 恢复后新 Run 的 structured 事件（seq 1..N ≤ 旧水位）被整批判成"重放"丢弃；而
 * `stream` 事件**没有** seq gate（累积全量推送）⇒ 打字机照常更新。于是：
 *   · live 帧看得到内容（stream 生效）；
 *   · 迭代推进时下一帧 stream 的 `advanced` 清空流式内容，而携带该迭代 delta 的
 *     structured 事件被吞 ⇒ 迭代**出现即消失**；
 *   · `iterations` 永不增长 ⇒ **历史卡死**（刷新从 DB 恢复才回来）。
 *
 * 判据（与遮蔽解除 `ev.iter > maxIter` 同一证据标准）：迭代号在 turn 域内单调，
 * 后端**绝不会**对更早的迭代重发更大号 ⇒ 携带更大迭代号 / 我们还没有的迭代 delta 的
 * 事件**不可能**是"已应用过的重放"，只能是新 Run 的事件（应用它并让水位切到新 Run）。
 * 真·重放（同号、delta 已持有）仍被丢弃 —— 该 gate 的原始目的不变。
 */
function isStaleSeq(
  lastSeq: EventSeq | null,
  seq: EventSeq | null,
  live: Pick<LiveSnapshot, 'iter' | 'iterations'>,
  extra: {
    iter?: IterNum | null
    iterationsDelta?: readonly WebIteration[]
    finalIteration?: WebIteration | null
  },
): boolean {
  if (lastSeq === null || seq === null || seq > lastSeq) return false
  const maxKnown = live.iterations.reduce((m, it) => Math.max(m, it.iteration), 0)
  // ⛔ 2026-10-21（state-gate-12-8 确证）：逃生舱必须与**已持有窗口**比较，不能只看 `live.iter`
  //   （进行中计数器）。`history_replaced` 的 live-wins union 只并 `iterations`、不动 `iter`，
  //   两者可背离 ⇒ 已应用过的旧帧会重新满足 `iter > live.iter` 被当新帧：清空 live 正文
  //   （advanced）、`streaming:true` 复活 busy、并把 todos 写回旧值。
  if (extra.iter !== undefined && extra.iter !== null && extra.iter > Math.max(maxKnown, live.iter)) return false
  if (extra.iterationsDelta?.some((it) => it.iteration > maxKnown)) return false
  // phase_done 的 finalIteration 是**进行中迭代**的收尾快照（可能 = live.iter）——
  // "是否新信息"看它是否已落进 iterations（`> maxKnown`），不看 live.iter。
  if (extra.finalIteration != null && extra.finalIteration.iteration > maxKnown) return false
  return true
}

/**
 * 不变量（用户 2026-09-19）：「输入框是 cancel（busy）⟹ 上面必须能看到进行中信号」。
 *
 * ⛔ 教训（我上一版的回归，用户二次报告「普通切换 session 就必现、更严重」）：
 * **绝不允许为了让不变量成立而"伪造 live turn"。** 上一版在 `history_replaced`
 *（每次切会话都会跑）里按"最新未 finalize 的 turn"提升，而判据 `via !== 'text'`
 * 对 DB 还原的 turn **恒成立** —— `integrate.ts` 对带迭代的历史 turn 用的是
 * `commitViaFold`，所以**已结束的 turn 被伪装成 live**：
 *   ① `busyFallback` / `progressSnapshot.streaming` 变 true ⇒ composer 显示 stop
 *      （幽灵 busy）；
 *   ② 占位符被 `liveShowsIndicator` 抑制，而伪造的 live 行往往不在可视尾部
 *   ⇒ 用户看到「cancel + 完全没有进行中信号」（不变量更严重地被破坏）。
 *
 * 分工（单一权威、**不造状态**）：
 *   · live-ness 只由真实信号决定：事件（`stream`/`iteration` 的遮蔽解除）+
 *     服务端权威快照（`history_replaced` 的 `ev.active`，仅当它指向该 turn 时恢复 live）。
 *   · `sessionRunning` 只作**闸门**：true ⇒ coarse idle **不得**冻结运行中的 turn
 *     （陈旧/误传信号）；false ⇒ live turn 定格（权威收尾，内容保留）。
 *   · **可视保障交给渲染层**：busy 而列表尾行没有"进行中"渲染时，必须渲染占位符
 *     （见 `MessageList` 的 `tailShowsIndicator`）。
 */

// ─── reduce：8 case 穷尽（never 检查由 TS 判别联合保证） ───────

/**
 * **兜底不变量**：会话**不 busy**（`sessionRunning === false`）时，**任何** user 行都不得
 * 仍带 `sending: true`。
 *
 * ⛔ 用户 2026-10-21 真机 P0（截图，且**只有那个会话**复现）：「都已空闲了，user 气泡还挂着
 *   发送中…」。根因是 `sending` 只在若干"已知路径"里被结算（turn_started / iteration /
 *   stream / text_final / idle / 历史快照），而**排队消息被出队**这条路径（`trigger=user` +
 *   `content` 携带文本，见 `agent/agent.go:4647-4668` 的注释）会留下一条 pending 行。
 *   ⇒ 与其逐条补路径（永远会漏），不如钉成**状态不变量**：idle 没有任何在飞证据
 *   ⇒ 不可能还有"正在发送"的行。放在 `reduce` 的唯一出口，任何未来路径都不会再漏。
 *
 * 代价：只在"确实有 sending 且已 idle"时重建对象；否则原样返回（零渲染）。
 */
function settleSendingInvariant(s: ChatState, ev: DomainEvent): ChatState {
  // ① **有迭代/有产出 ⇒ 该 user 行绝不允许还挂着「发送中」**（用户 2026-10-21 原话：
  //   「只要他有迭代了那就是不应该发送中啊」）。这是比"idle 才收敛"更强的判据，
  //   也是正确的语义：迭代 = 服务端已经受理并开始产出 = 消息一定送达了。
  const turns = new Map(s.turns);
  let touched: boolean = false;
  for (const [id, t] of s.turns) {
    if (t.user === null || !t.user.sending) {
      continue;
    }
    const hasOutput: boolean = t.phase.kind === 'committed'
      ? (t.phase.payload.iterations.length > 0 || t.phase.payload.content.length > 0)
      : t.phase.kind === 'frozen'
        ? (t.phase.data.iterations.length > 0 || t.phase.data.content.length > 0)
        : (t.phase.data.iterations.length > 0 || t.phase.data.content.length > 0
          || t.phase.data.reasoning.length > 0);
    if (hasOutput) {
      turns.set(id, { ...t, user: { ...t.user, sending: false } });
      touched = true;
    }
  }
  let pendingUsers = s.pendingUsers;
  // ② 会话 idle ⇒ 连 pending 行也不可能有"正在发送"的（没有任何在飞证据）。
  // ⛔ 审计确证（state-final-2 C1）：`user_sent` 落地时 `sessionRunning` 仍是 false（ack 才置
  //   running）⇒ 旧实现当帧就把刚入队那条的 `sending` 抹掉 ⇒ **空闲后发的第一条气泡不显示
  //   「发送中…」**（busy 中发的第二条却显示），连带 `hasSendingUser`/FIFO 兜底/唯一行绑定全失效。
  //   `user_sent` 正是「唯一允许 sending=true 的窗口」⇒ 本帧跳过该清理。
  // ⛔ 审计确证（state-gate-7-8 C1，★最严重）：判据必须是「**送达/回合收尾证据**」，不是
  //   「任何事件」。旧写法只要 `!sessionRunning` 就把所有 pending 的 `sending` 抹掉 —— 而
  //   `user_sent` 落地时 `sessionRunning` 必为 false ⇒ 紧接着**任何**一条迟到事件
  //   （idle/text_final/别的帧）都会把**仍在 POST 途中**的气泡标成"已发送"；若 POST 随后失败，
  //   `user_fail` 会整行删掉 ⇒ **消息静默消失**（用户以为已发出）。
  //   ⇒ 只允许回合生命周期事件作为"兜底收敛"的触发点（正常收敛仍由 ack/fail/回合收尾负责）。
  // ⛔ 审计确证（state-gate-8-2 C1）：粗粒度 idle 与 todos/goal **轻帧**对"这条 POST 是否送达"
  //   没有任何证明力 —— 把它们当证据，会让"空闲时发送、POST 在飞"的气泡提前显示"已发送"
  //   （随后 POST 失败 ⇒ `user_fail` 删行 ⇒ **消息凭空消失**）。
  //   ⇒ 证据集只保留回合生命周期与 ack：`turn_started` / `text_final` / `user_ack` /
  //   `session_running`（权威 busy 状态机信号）。卡住的 sending 由 store 的意图窗 + 超时兜。
  // ⛔ 2026-10-21（用户拍板）：「只要发送请求成功了、没报错，就应该认为发送成功了」
  //   ⇒ **POST 的 2xx 回执本身就是送达证据**（store 在 ack 处推 `user_ack`，按 requestID
  //     精确结算那一条）。这里只保留**回合生命周期**证据：`turn_started` / `text_final`。
  //   `session_running` 被移出：它**后端从不发**，全是客户端本地合成（PhaseDone 判定/
  //   探针/取消/乐观置位）⇒ 用它当"送达证据"等于让客户端自证（既可能提前显示已发送、也可能
  //   在 POST 在飞时误清 ⇒ 失败后 `user_fail` 删行 = 消息静默消失）。
  const sendingSettleEvidence: boolean = ev.type === 'turn_started' || ev.type === 'text_final'
    || ev.type === 'user_ack';
  if (!s.sessionRunning && sendingSettleEvidence) {
    let anyPendingSending: boolean = false;
    for (let i = 0; i < pendingUsers.length; i++) {
      if (pendingUsers[i].sending) { anyPendingSending = true; break; }
    }
    if (anyPendingSending) {
      pendingUsers = pendingUsers.map((u) => (u.sending ? { ...u, sending: false } : u));
      touched = true;
    }
  }
  if (!touched) {
    return s;
  }
  return { ...s, turns, pendingUsers };
}

/**
 * **陈旧判据只在 case 内**（web 权威：`web/src/chat/reduce.ts` 的 `stream` 根本不做 seq 门，
 * `iteration`/`phase_done` 用 `isStaleSeq(...)` 且带"迭代号前进 ⇒ 不是重放"的逃生舱）。
 *
 * ⛔ 2026-10-21 结构性回退（state-gate-11-9 / 11-8 确证）：我曾把陈旧判据提到 `reduce()`
 *   **入口**整帧丢弃，结果制造了两个真问题：
 *   ① 入口只看 `seq ≤ lastSeq`，使 case 内 `isStaleSeq` 的**逃生舱永不可达** ⇒ 同一 turn
 *      换 Run（熄屏恢复/服务端重启 resume，seq 重新计数）时新一轮帧被整批吞掉 ⇒
 *      新迭代不出现、live 不前进、历史卡死；
 *   ② 服务端"新内容旧水位"的帧（心跳/重连快照复用 `lastProgressSnapshot.Seq`，内容由
 *      `mergeStreamState` 更新）会被判陈旧丢弃 ⇒ 流式卡死，且心跳恰恰救不回来。
 *   ⇒ 回到 web 语义：**内容帧按迭代号判陈旧（有逃生舱）**，会话级字段各自带水位闸门
 *      （`phase_done` 的 `pdStale`、`session_fields` 的 `sfSeq`），水位只由 `advanceSeq` 推进。
 */

/** 状态机入口（web `reduce` 的逐字移植 + 出口不变量收敛，见 `settleSendingInvariant`）。 */
export function reduce(s: ChatState, ev: DomainEvent): ChatState {
  // ⛔ 审计确证（state-final-8 C1）：顺序必须**先补 running 再结算 sending** ——
  //   `settleSendingInvariant` 的第②条只看 `sessionRunning`；而 `stream` 帧只把 streaming 置回
  //   true、不碰 sessionRunning，后者要等出口的 `satisfyRunningInvariant` 才补。
  //   旧顺序 ⇒ 一次迟到 idle 之后的下一帧会把**所有**在飞 pending 的「发送中」清掉
  //   （B 还在 POST 途中就显示已发；失败后被 user_fail 整行删 ⇒ 消息静默消失）。
  const out: ChatState = settleSendingInvariant(satisfyRunningInvariant(reduceInner(s, ev), ev), ev);
  // ── R4（I1）`busy` 是 `sessionRunning` 的**派生出口**，不是第二个真源 ──────
  // ⛔ 2026-10-21 机器发现（`tools/tests/state_fuzz.test.ts`，seed=32220 step=10）：
  //   `text_final` 只清了 `sessionRunning`、没清 `busy` ⇒ 终态 `busy=true / run=false`
  //   （会话：`[1:committed]`）⇒ **回复已经显示完，输入框还挂着 cancel**。这正是
  //   "两处各写一半"的形状 —— 与其逐条 handler 补写（永远会漏下一个），不如在**唯一出口**
  //   把它们钉成同值：任何 handler 只写其中一个都不会分叉。
  //   判据：`state_invariants.ts` 的 I1 + fuzz 每步断言 + mutation（删本行必红）。
  return out.busy === out.sessionRunning ? out : { ...out, busy: out.sessionRunning };
}

/**
 * **running 自愈不变量**：`live` 且 `streaming === true` 的 turn ⇒ 会话必然在跑。
 *
 * ⛔ 判据依据（用户 2026-10-21 规则）：`busy → idle` 只允许「无 toolcall 迭代 / 后端 idle」两种
 *   证据；反过来，**只要还有在飞内容，busy 就必须是 true**。这条不变量把两类抖动都收敛掉：
 *   · 服务端**迟到的旧轮 idle**（`emitSessionIdleIfNoActiveRun` 的极窄竞争窗口）落到新一轮上
 *     ⇒ 下一帧 `stream`/`iteration`（会把 `streaming` 置回 true）**立刻**把 busy 拉回来；
 *   · 任何漏掉 `busy` 事件的路径。
 *   反向安全：`phase_done`/`text_final` 之后 turn 已 committed/frozen、`activeTurn` 为 null ⇒
 *   本不变量不会把已结束的回合重新标成 busy。
 */
function satisfyRunningInvariant(s: ChatState, ev: DomainEvent): ChatState {
  // ⛔ 只对**活动类**事件生效：`session*` 是 idle/busy 的权威信号，必须在它们之后保持原样
  //   （否则本不变量会把 sessionRunning 置 true，把关掉 busy 的唯一入口堵死）。
  if (ev.type === 'session' || ev.type === 'session_running') {
    return s
  }
  if (s.sessionRunning || s.activeTurn === null) {
    return s
  }
  const t = s.turns.get(s.activeTurn)
  if (t === undefined || t.phase.kind !== 'live' || t.phase.data.streaming !== true) {
    return s
  }
  return { ...s, sessionRunning: true, busy: true }
}

/**
 * **水位推进的唯一出口**（state-gate-10-8 确证）：旧实现三处直接 `lastSeq: ev.seq` ⇒
 *   ① `ev.seq === null` 时把水位**清空**（重放闸门失效，旧帧可被重新应用）；
 *   ② 乱序帧经"新迭代号逃生"放行后把水位**倒退**（后续帧被误判陈旧/新鲜）。
 * ⇒ 只进不退：null 保持原值，否则取 max。新增写入点必须走它。
 */
function advanceSeq(last: EventSeq | null, seq: number | null): EventSeq | null {
  if (seq === null) {
    return last
  }
  if (last === null) {
    return seq as EventSeq
  }
  return seq > last ? (seq as EventSeq) : last
}

function reduceInner(s: ChatState, ev: DomainEvent): ChatState {
  // 入参原引用：任何"整帧丢弃"的 return 都必须返回它（state-gate-6 C1：判陈旧的帧一个字段都不许写）。
  const s0: ChatState = s;
  switch (ev.type) {
    // ── turn_started：收尸旧 active + 新 turn 进 live + 绑定 user ──
    // ── 权威 idle（session(idle) / agent-idle）───────────────────────────────
    // busyFallback = activeTurn !== null。若没有任何权威 idle 清它，任何一次
    // turn 结束事件丢失（SSE gap / 面板当时未订阅 / 事件被合并）都会让 busy
    // **永久**卡住，直到整页刷新（用户 2026-09-18 P0：后端 idle、前端 busy）。
    // 清 activeTurn 的同时把活跃 turn 定格为 frozen —— **保留已渲染内容**
    // （与 cancel 的 freeze 同语义，绝不 wipe），并把 streaming 置 false。
    // ⛔ 2026-10-21 结构性删除：`session_idle` 是一个**零生产者**的事件类型
    //   （`tools/tests/protocol_coverage.test.ts` 的 C2 抓到）—— 全仓没有任何一条
    //   生产路径会发出它，后端的 `agent-idle` 经 `normalize` 走的是 `session(busy=false)`。
    //   语义上两者**完全重复**（同一规则写两遍 = 两份必然漂移的真相），而且它还违反
    //   现行契约：它无条件 `settlePendingSending(s, true)`，而第 7-8 轮已判定
    //   「粗粒度 idle 不是送达证据」⇒ 一旦有人把它接线，就会把 POST 途中的气泡
    //   标成"已发送"（POST 失败后 `user_fail` 删行 = 消息静默消失）。
    //   ⇒ 删除分支与类型（见 `chat_types_full.ts` 的 DomainEvent），唯一 idle 入口
    //   收敛到下面的 `session` case（`busy=false`）。

    // ── session_running：会话 running（服务端 reconcile 权威）─────────────
    // 唯一职责：让 turn 的 live-ness 服从它 —— running=true 且 store 里没有
    // live turn 时，把**最新未 finalize** 的 turn 提回 live（内容/迭代全保留、
    // streaming=true ⇒ 渲染出进行中信号）；running=false 时把 live turn 定格
    // （内容保留）。这是「输入框 = cancel ⇒ 内容不能像 idle」不变量的结构性保证。
    case 'session_running': {
      if (s.sessionRunning === ev.running) return s // 幂等（零渲染）
      const flagged: ChatState = { ...s, sessionRunning: ev.running }
      // ⛔ running=true 只更新**闸门**（stale idle 不得冻结运行中的 turn）——
      // **绝不伪造 live turn**（上一版在此提升"未 finalize"的 turn，而 DB 还原的
      // turn 走 `commitViaFold`（integrate.ts），判据恒成立 ⇒ 已结束的 turn 被
      // 伪装成 live ⇒ composer 幽灵 busy + 占位符被抑制 ⇒ 普通切换会话就必现
      // 「cancel + 看不到任何进行中信号」）。live-ness 只由真实信号决定。
      if (ev.running) return flagged
      // running=false：**权威"没在跑"**。但同样不能在**有产出**时转 frozen ——
      // frozen 会丢弃后续同迭代帧（见 session_idle 的同一论证）。
      // 只停 streaming；真正收尾由 text_final / 下一 turn_started 完成。
      if (s.activeTurn === null) return flagged
      const t = s.turns.get(s.activeTurn)
      if (!t || t.phase.kind !== 'live') return flagged
      if (!hasOutput(t.phase.data)) {
        const turns = new Map(s.turns)
        if (t.user !== null && t.user !== undefined) {
          turns.set(t.id, { ...t, phase: { kind: 'frozen', data: { ...t.phase.data, streaming: false } } })
        } else {
          turns.delete(t.id)
        }
        return { ...flagged, turns, activeTurn: null }
      }
      const liveData = t.phase.data
      if (!liveData.streaming) return flagged
      const next = withTurn(flagged, t.id, (tt) => ({
        ...tt,
        phase: { kind: 'live', data: { ...liveData, streaming: false } },
      }))
      return withLiveAhead(next, t.id, liveData)
    }

    case 'turn_started': {
      // ⛔ 审计确证（state-final-1 确证-2）：`turn_started` 是**唯一指定 turn 身份**的事件，
      //   却没有单调性闸门（它没有 seq 字段，I5 重放门禁对它不适用）⇒ 断线重连的**回放**里
      //   只要含上一回合的 `turn_started`，就会把正在跑的 live 回合 `foldPhase` 掉
      //   （用户看到"文字定格、思考中消失"），甚至先造出一个空白假 busy。
      //   回合号在状态机里是按单调量使用的 ⇒ 这里必须丢弃"比已知最大更旧"的 turn_started。
      if (ev.turnID < lastTurnIDOf(s)) {
        // ⛔ 审计确证（state-gate-6 C1）：**被判陈旧的帧一个字段都不许写** —— 返回**入参原引用**，
        //   而不是经由已应用过 `applySessionFields` 的 `s`（否则回放帧会把 todos/goal 打回旧值，
        //   而状态机自己却认为"已整帧丢弃"）。
        return s0
      }
      // 会话级字段：闸门之后才应用（缺省 = 不动）。
      s = applySessionFields(s, ev.todos, ev.goal)
      // ⚠️ notification / queued user 都是**服务端在上一回合收尾后**才 dequeue 的新 turn
      //（`drainAndProcessNotifications` 只在 idle/回合结束调用；运行中通知走 tool message）。
      // ⇒ 必须走正常 turn_started：收尸旧 live、物化新 turn 的 user 行、把 activeTurn 指到
      // 新 turn。⛔ 不要在这里 defer（旧实现会把通知冻成 user-only 空壳、丢掉它的 assistant
      // 输出，旧 turn 又留在 active 里显示假「思考中」——用户 2026-10-18 亲报）。
      // I5：seq 属于 per-run —— 新 turn 重置。
      let next: ChatState = { ...s, activeTurn: ev.turnID, lastSeq: null }

      // I3 维护：收尸旧 active（唯一 live 产生点 —— 新 live 之前旧 active 必须离场）。
      if (s.activeTurn !== null && s.activeTurn !== ev.turnID) {
        const old = s.turns.get(s.activeTurn)
        if (old && old.phase.kind === 'live') {
          // [TURNDROP] 诊断：turn_started(N+1) 到达时旧 turn 还是 live（mid-turn
          // 收尸）。正常时序 text_final(N) 先 commit（旧 turn 已 committed，这里
          // 不触发）。此路径会把旧 live 收尸（有产出 → committed/fold；无产出 →
          // frozen 空壳 → derive 跳过 → "整个 turn 的 assistant 消失"形态），
          // 且旧 turn 的后续事件因 kind!=='live' 被丢弃。降级为 debug（汇总见 noteTurndrop）。
          noteTurndrop('foldedLive', `folded-live:${old.id}>${ev.turnID}`, {
            chatID: s.chatID, oldTurn: old.id, newTurn: ev.turnID,
            oldHasOutput: hasOutput(old.phase.data), oldUser: old.user !== null,
            contentLen: old.phase.data.content.length,
            reasoningLen: old.phase.data.reasoning.length,
            iterations: old.phase.data.iterations.length, iter: old.phase.data.iter,
            trigger: ev.trigger, lastSeq: s.lastSeq,
          })
          const folded: Turn =
            hasOutput(old.phase.data) || old.user !== null
              ? { ...old, phase: foldPhase(old.phase.data) }
              : { ...old, phase: { kind: 'frozen', data: old.phase.data } } // 无产出：定格（derive 跳过空 assistant）
          const turns = new Map(next.turns)
          turns.set(old.id, folded)
          next = { ...next, turns }
        }
      }

      // 新 turn 槽（I1：Map set —— 槽位唯一）。
      // requestID 精确绑定（V2 语义）→ turnHint 绑定（user_echo 先于
      // turn_started 到达时，echo 行带 turn_id 提示）。失配留在 pending。
      let user = null as Turn['user']
      let pending = s.pendingUsers
      let idx = -1
      if (ev.requestID !== null) {
        idx = s.pendingUsers.findIndex((u) => u.requestID === ev.requestID)
      }
      if (idx < 0) {
        idx = s.pendingUsers.findIndex((u) => u.turnHint !== undefined && u.turnHint === ev.turnID)
      }
      // ⛔ REST ack 实际**可能永远不返回**，且 turn_started 有时不带 requestID/turnHint
      //（用户 2026-10-18 真机：第一迭代已跑、气泡永久「发送中」）。此时把**唯一一条
      // 未排队、仍在 sending 的 pending** 收编为当前 turn 的 user；turn_started 已是
      // 送达的权威证据，不能因为缺 requestID 就把它留在 pending 里。
      // ⛔ 审计确证（F9）：**内容匹配必须早于位置启发式** —— 旧顺序是
      //   requestID → turnHint → "最后一条 sending && !queued" → 内容，而真机常见
      //   `turn_started` **不带 requestID** ⇒ 位置启发式先命中（可能绑到**后发的那条**）
      //   ⇒ 两条在飞消息内容/顺序对调；被跳过的那条继续"发送中"。
      //   内容匹配也是「排队出队」形态（`trigger=user` + `content`）的唯一判据。
      if (idx < 0 && ev.trigger === 'user') {
        const content = nonEmptyStr(ev.content)
        if (content !== null) {
          for (let i = s.pendingUsers.length - 1; i >= 0; i--) {
            if (s.pendingUsers[i].content === content) {
              idx = i
              break
            }
          }
        }
      }
      // 最后兜底：唯一一条未排队、仍在 sending 的 pending（缺 requestID/turnHint/content 时）。
      if (idx < 0 && ev.trigger === 'user') {
        for (let i = s.pendingUsers.length - 1; i >= 0; i--) {
          const u = s.pendingUsers[i]
          if (u.sending && !u.queued) {
            idx = i
            break
          }
        }
      }
      if (idx >= 0) {
        // B1 修复：排队消息开始处理时清除 queued 标记（turn_started 是权威
        // "开始处理"信号 —— 排队中的 pendingUser 不再排队）。
        // ⛔ 同时必须清 `sending`：REST ack 可能**永远不到**（用户 2026-10-18 实证：
        //   第一个迭代已经在跑，气泡仍显示「发送中…」）。turn_started 本身就是消息
        //   已送达并开始处理的权威证据，不能在等 ack。
        const matched = s.pendingUsers[idx]
        user = {
          ...matched,
          queued: false,
          sending: false,
          ...(ev.notification !== undefined && matched.notification === undefined
            ? { isNotification: true, notification: ev.notification }
            : {}),
        }
        pending = s.pendingUsers.filter((_, i) => i !== idx)
      }
      // v3 staging-tray fallback: queued message was removed from pendingUsers
      // by user_ack(queued=true) — turn_started(trigger=user) is the authoritative
      // signal that the queued message is now being processed. Materialize the
      // user row from turn_start.content (same pattern as notification fallback
      // above, but isNotification=false unless structured notification is carried).
      if (user === null && ev.trigger === 'user') {
        const userContent = nonEmptyStr(ev.content)
        if (userContent !== null) {
          user = {
            id: `dequeue-${ev.turnID}`,
            content: userContent,
            timestamp: new Date().toISOString(),
            isNotification: ev.notification !== undefined,
            notification: ev.notification,
            queued: false,
            sending: false,
            requestID: ev.requestID,
            turnHint: undefined,
            dbID: undefined,
          }
        }
      }
      // notification trigger：turn_start.content 携带通知内容（后端
      // TurnStartInfo）。弱网下 inject_user WS 消息丢失时，turn_started 是
      // 通知内容的唯一载体 —— pending 未命中则用 content 构造通知 user 行
      //（isNotification → 🔔 badge + muted style），否则用户只看到"思考中"
      // 看不到 system notification 本身（用户报告）。通知无 REST 请求
      //（requestID=null），迟到 inject_user 走 useChatMessages →
      // history_replaced 过滤（dbID undefined），不会双行。
      // F#10：nonEmptyStr smart constructor 收窄为 NonEmptyS（原 `as never`
      // 绕过 branded 类型 —— no-as 规则）。
      const notifContent = ev.trigger === 'notification' ? nonEmptyStr(ev.content) : null
      if (user === null && (notifContent !== null || ev.notification !== undefined)) {
        const fallbackText =
          notifContent ??
          nonEmptyStr(ev.notification?.items[0]?.title ?? ev.notification?.items[0]?.message ?? '系统通知')
        if (fallbackText !== null) {
          user = {
            id: `notif-${ev.turnID}`,
            content: fallbackText,
            timestamp: new Date().toISOString(),
            isNotification: true,
            notification: ev.notification,
            queued: false,
            sending: false,
            requestID: null,
            turnHint: undefined,
            dbID: undefined,
          }
        }
      }
      // ⚠️ 已存在同 ID turn：live（lazy 采纳过）保留数据；frozen 空壳
      // （user-only 占位）升级为 live（turn_started 是权威开始信号）；committed
      // /有输出 frozen 嫁接 user 不动 phase（I3：指针只指 live，保持原值）。
      // 覆盖为空 live 会抹掉已渲染进度（性质测试 seed=1/42 抓出 T3 violated）。
      const existing = next.turns.get(ev.turnID)
      const turns = new Map(next.turns)
      if (existing) {
        const deliveredUser = existing.user !== null && existing.user.sending
          ? { ...existing.user, sending: false }
          : existing.user
        if (existing.phase.kind === 'live') {
          turns.set(ev.turnID, {
            id: ev.turnID,
            user: deliveredUser ?? user,
            phase: existing.phase,
            requestID: existing.requestID,
          })
          return { ...next, turns, pendingUsers: pending, activeTurn: ev.turnID }
        }
        if (existing.phase.kind === 'frozen' && !hasOutput(existing.phase.data)) {
          // 空壳占位 → 升级为 live（turn_started 是权威开始信号）。
          turns.set(ev.turnID, {
            id: ev.turnID,
            user: deliveredUser ?? user,
            phase: { kind: 'live', data: existing.phase.data },
            requestID: existing.requestID,
          })
          return { ...next, turns, pendingUsers: pending, activeTurn: ev.turnID }
        }
        // committed / 有输出 frozen：嫁接 user，不动 phase（I3：指针只指
        // live，保持原值 —— next 已被预改，须显式回滚 activeTurn/lastSeq）。
        turns.set(ev.turnID, existing.user ? { ...existing, user: deliveredUser ?? existing.user } : { ...existing, user: user ?? existing.user })
        return { ...next, turns, pendingUsers: pending, activeTurn: s.activeTurn, lastSeq: s.lastSeq }
      }
      turns.set(ev.turnID, {
        id: ev.turnID,
        user,
        phase: { kind: 'live', data: { ...EMPTY_LIVE } },
        requestID: ev.requestID,
      })
      return { ...next, turns, pendingUsers: pending }
    }

    // ── iteration：仅 active turn；迭代 append-only（I4） ──
    case 'iteration': {
      // ⛔ 会话级字段（todos/goal）必须先应用，**不能等 turn/迭代闸门**：
      //   后端的 `emitTodosProgress` 是 phase="" / iteration=0 的轻量 progress，
      //   若 activeTurn 已 committed/被收尸，后面的 replay 分支会直接 return s
      //   ⇒ TodoWrite 成功但 todo 列表永远不出现（用户 2026-10-20 P0）。
      // ⛔ 结构性规则（state-gate-6-2 C-2）：**陈旧/不可归属的帧一个字段都不该写** ——
      //   会话级 todos/goal 一律在本 case 的所有闸门**之后**才应用（见下方）。
      //   "只带会话级字段的轻帧"由 `normalize` 前置分流成 `session_fields`（见 §H 判据），
      //   所以这里不再需要"先写后赌不丢弃"的特例。
      // ⛔ `ev.iter === null` = 事件未携带迭代号（**不是迭代 1**）。保留 prev.iter，
      //   不触发 `advanced`、不参与 gap 判据、也**不解除** committed/frozen 遮蔽
      //   （后者需要"更大迭代号"作为活动证据）。
      const evIter: IterNum | null = ev.iter
      // turnID null（turn_id=0 缺失）→ 回退 activeTurn（与 stream 一致）。
      // todos 是会话级状态，不因 turn 缺失而丢弃。
      const target = ev.turnID !== null ? ev.turnID : s.activeTurn
      if (target === null) {
        // ⛔ 审计确证（state-gate-8-4）：这条早退此前**绕过**水位闸门 ⇒ 断线回放/迟到帧会把
        //   todo/goal 打回旧值（一次可见回跳）。与 `phase_done` 的那条早退同源处理。
        const itStale: boolean = ev.seq !== null && s.lastSeq !== null && ev.seq <= s.lastSeq
        return itStale ? s : applySessionFields(s, ev.todos, ev.goal)
      }
      if (target !== s.activeTurn) {
        const t0 = s.turns.get(target)
        // ⚠️ committed 遮蔽解除（用户报告："sse 不断收到新消息但前端渲染
        // 不变"，dump 铁证：turn-108-c committed 只含 iteration 1，SSE 还在
        // 发 iteration 22）：DB 增量持久化的中间迭代经 history merge 组成
        // committed turn，遮蔽仍在运行的 live。后端不会对已结束的 turn 发
        // 新迭代 —— 迭代事件是活动的权威证据：incoming 迭代号 > committed
        // 已有最大迭代 → 升级回 live（迭代 union 保留，content 用事件值）。
        if (t0 && t0.phase.kind === 'committed' && s.activeTurn === null) {
          const maxIter = t0.phase.payload.iterations.reduce((m, it) => Math.max(m, it.iteration), 0)
          // ⛔ 线性一致性红线（2026-09-18 用户报告回归，已回滚 c3cb2f02 的
          // 「ev.iter >= maxIter 且带在跑工具也放行」）：committed 的迭代前缀是
          // 持久化权威；「同号 + 在跑工具」无法区分【仍在跑】与【已结束 turn 的
          // 迟到重放】（重放事件在工具完成前捕获，天然带 running/generating 工具）
          // ⇒ 误升级成 live 后，live 行（以 iter=ev.iter 重建）与 committed 渲染
          // （含尾部截断的「更早 N 个迭代」路径）分叉 ⇒ 上下文视图缺迭代（刷新才
          // 恢复）。只有【新迭代】（ev.iter > maxIter —— 后端不会对已结束的 turn
          // 发新迭代）才能证明 turn 仍在运行并解除遮蔽。
          if (evIter !== null && evIter > maxIter) {
            const live: LiveSnapshot = {
              ...EMPTY_LIVE,
              iter: evIter,
              content: t0.phase.payload.content,
              iterations: t0.phase.payload.iterations,
              compactions: t0.phase.payload.compactions,
            }
            const turns = new Map(s.turns)
            turns.set(target, { ...t0, phase: { kind: "live", data: live } })
            s = { ...s, turns, activeTurn: target, lastSeq: null }
          } else {
            return s // 已含该迭代的 committed 快照 —— 重放，丢弃
          }
        } else if (t0 && t0.phase.kind === 'frozen' && s.activeTurn === null && !isHollowFrozen(t0)) {
          // ⛔ 线性一致性红线（2026-09-18 用户报告「切换 session 后 live iter 不断
          // 出现消失，刷新才恢复」）───────────────────────────────────────────
          // turn 结尾信号族（session(idle) / session_idle / 空 text_final）会把
          // live turn **冻结**并清 activeTurn；此后该 turn 的 iteration 事件因
          // kind !== 'live' 被**整批丢弃**，直到带 active 快照的 history_replaced
          // 把它复活 ⇒ 出现 ⇒ 再次冻结 ⇒ 消失……（P0 测试逐帧复现）。
          // 后端的顺序保证：turn 的迭代事件只出现在它的 idle 之前，之后绝不会再有
          // ⇒ 冻结后收到**更大迭代号**即证明该 idle 是陈旧/误传的
          //（restoreActiveProgress 竞态 / SSE 重放），必须解冻恢复 live ——
          // 与上面 committed 遮蔽解除**同一规则、同一证据标准**（ev.iter > maxIter）。
          // 保留 frozen 数据（已渲染的迭代/内容/工具一个不少），流式恢复更新。
          const maxIter = t0.phase.data.iterations.reduce((m, it) => Math.max(m, it.iteration), 0)
          if (evIter !== null && evIter > maxIter) {
            const live: LiveSnapshot = {
              ...t0.phase.data,
              iter: evIter,
              content: ev.content ?? t0.phase.data.content,
              reasoning: ev.reasoning ?? t0.phase.data.reasoning,
              streaming: true,
              iterations: t0.phase.data.iterations,
              compactions: t0.phase.data.compactions,
            }
            const turns = new Map(s.turns)
            turns.set(target, { ...t0, phase: { kind: 'live', data: live } })
            s = { ...s, turns, activeTurn: target, lastSeq: null }
          } else {
            return s // 冻结快照已含该迭代 —— 重放，丢弃
          }
        } else {
          if (s.activeTurn !== null && t0?.phase.kind !== 'live') return s
          if (s.activeTurn !== null && t0?.phase.kind === 'live' && s.activeTurn !== target) return s
          if (t0 && !isHollowFrozen(t0)) return s // committed/有输出 frozen —— 重放，丢弃
          // 无槽（或空壳占位）且无 active → lazy 采纳/升级（切回会话场景）。
          s = lazyAdoptLive(s, target)
        }
      }
      const t = s.turns.get(target)
      if (!t || t.phase.kind !== 'live') return s

      const prev = t.phase.data
      // ⛔ SSE 也可能**乱序**：当前 live 已经到 iter N+1，但一条 iter N 的迟到
      //   iteration/stream 帧仍可能到达。旧实现 `advanced=false` 会把它的
      //   content/reasoning 写进当前 (N+1) live 快照 ⇒ 上一迭代的「思考」被
      //   重复渲染到下一迭代，直到真正的 N+1 帧到达。绝不能用旧迭代覆盖新迭代。
      // ⛔ 审计（2026-10-21）：这条守卫原本无条件丢"迭代号落后"的帧 —— 但它同时丢掉了
      //   **gap 修复 delta**（前端缺 3、4，后端补发 iter=3 的迭代）⇒ 该迭代永远补不上。
      //   正确规则：**没有新迭代信息才丢**；带 `iterationsDelta` 的帧必须 union（append-only），
      //   只是**不允许**把它的正文/思考写进更靠前的 live 快照（见下方 `older`）。
      const olderIter: boolean = evIter !== null && evIter < prev.iter
      if (olderIter && ev.iterationsDelta.length === 0) return s
      // I5：重放丢弃（seq ≤ 水位 **且** 无新迭代信息 —— 见 isStaleSeq 的 Run 重启说明）。
      if (isStaleSeq(s.lastSeq, ev.seq, prev, { iter: ev.iter, iterationsDelta: ev.iterationsDelta })) return s
      // 闸门全过 ⇒ 这是一个**新鲜且可归属**的帧：此时才应用会话级字段。
      s = applySessionFields(s, ev.todos, ev.goal)
      // ⛔ `ev.iter === null` = 事件未携带迭代号（**不是迭代 1**）。此时保留 prev.iter，
      //   不触发 `advanced`，也不参与 gap 判据 —— 否则会把无号事件应用/覆盖到第 1 迭代。
      const advanced = evIter !== null && evIter > prev.iter
      // ── 迭代 commit（history append 且 iteration 未前进）──
      // 事件 A（snapshotCompletedIteration）：iterationsDelta append 了刚完成
      // 的迭代，但 ev.iter 还停在 N（前进事件后到）。live 的流式文本已随迭代
      // 进入 iterations（权威版本）——必须同步清空，否则同一 content/reasoning
      // 在 committed fold 和 live fold 各渲染一份，直到前进事件到达（用户报告：
      // "每次新的 iter 完成都要闪烁一下"）。防护：gap 修复 delta 可能携带旧迭代
      // 而 live 已在流式更新的迭代 —— 仅当 live 属于刚 commit 的迭代
      // （ev.iter <= appendedMax）才清。
      let merged = mergeIterations(prev.iterations, ev.iterationsDelta)
      // ⛔ P0（用户 2026-10-21，截图对比）：「迭代进入**执行中**然后**消失了**，重启后
      //   （从 DB 重新水合）才回来」。根因：服务端提交某迭代时**不带它的工具**（工具的
      //   权威副本此刻在 `active_tools`/`completed_tools` 里），而渲染层按
      //   「`iteration > maxCompletedIter` 才画在飞工具」把该迭代的工具滤掉 ⇒ 该迭代
      //   的 pill **两处都不画** ⇒ 整条迭代看起来消失（**数据还在状态机里，只是没人画**）。
      //   ⇒ 提交边界上把"客户端此刻已知的、属于该迭代的工具"**折进**提交块（若它没带）。
      //   这是 R1「已渲染的工具绝不消失」在**迭代提交边界**上的同一不变量。
      if (ev.iterationsDelta.length > 0) {
        merged = foldKnownToolsIntoCommitted(merged, ev.iterationsDelta, prev)
      }
      const appendedNew = merged.length > prev.iterations.length
      const appendedMax = ev.iterationsDelta.length > 0
        ? Math.max(...ev.iterationsDelta.map((it) => it.iteration))
        : 0
      // committedNow = "刚 commit 的迭代" 恰是 live 当前迭代（delta 补的恰好是
      // prev.iter 这一个）。用 appendedMax === prev.iter 判断 —— 若 delta 补的是
      // 更早的迭代（gap 修复，appendedMax < prev.iter），live 仍在流式更新当前
      // 迭代，绝不能清空其 content/reasoning（用户报告：缺迭代补上时当前流被
      // 重置）。旧实现 `ev.iter <= appendedMax` 在 gap 场景（ev.iter 落后）误判为
      // commit，清空 live 流式内容。
      const committedNow = !advanced && appendedNew && appendedMax === prev.iter
      const data: LiveSnapshot = {
        ...prev,
        // 任何被应用的结构化事件都是**活动证据** ⇒ 恢复 streaming（权威 idle 只会
        // 把它置 false；若之后还有事件到达，说明 idle 是陈旧/误传，必须重新显示
        // 进行中信号，而不是永久停在 idle 视觉）。
        streaming: true,
        // ⚠️ 迭代号**单调不回退**（gap 修复 delta 可能携带更早的迭代号 —— 后端
        // attachIterationDelta 附的是"前一个"迭代）：回退会让"进行中迭代"落到一个
        // 已渲染成历史块的迭代上 ⇒ LiveIteration / MessageList 的「思考中…」与上方
        // 已完成的「思考 N 字」同时出现（用户 2026-09-20 报告的矛盾画面）。
        iter: advanced ? evIter as IterNum : prev.iter,
        // progressPhase（后端 structuredProgress.Phase 透传——'compressing' 等）：
        // 事件携带时更新；undefined 保留 prev（同 LiveSnapshot 其他字段的覆盖
        // 语义——phase 缺失不回退初始值）。这是 web 端压缩提示（agent.compressing
        // 的 liveProgress?.phase === 'compressing'）的渲染数据源。
        progressPhase: ev.phase !== undefined ? ev.phase : prev.progressPhase,
        // 迭代边界：清空流式字段（新迭代从零开始）；commit 同样清空（已进
        // iterations 权威版本）；非前进非 commit 则替换。
        // ⛔ 前进事件自带的正文/思考可能是**刚提交那一迭代**的残留副本（转后台场景 100% 复现，
        //   见 isLeftoverText 的注释）⇒ 等长即丢弃，新迭代从空开始。
        content: olderIter ? prev.content
          : advanced
            ? (advanceCarriesCommittedCopy(true, ev.iterationsDelta.length, ev.content,
              iterFieldOf(merged, prev.iter, false)) ? '' : (ev.content ?? ''))
            : committedNow ? '' : (ev.content ?? prev.content),
        reasoning: olderIter ? prev.reasoning
          : advanced
            ? (advanceCarriesCommittedCopy(true, ev.iterationsDelta.length, ev.reasoning,
              iterFieldOf(merged, prev.iter, true)) ? '' : (ev.reasoning ?? ''))
            : committedNow ? '' : (ev.reasoning ?? prev.reasoning),
        // I4：append-only 合并（dedup by iteration#，同号权威覆盖）
        iterations: merged,
        compactions: mergeCompactions(prev.compactions, ev.compactions),
        // ⛔ 已渲染的工具绝不消失（线性一致性，用户 2026-09-18 P0）：
        // 边界事件（迭代推进/commit）常常不带上一迭代的 iteration_history 与
        // active_tools ⇒ 整表替换会让刚跑完的工具「消失到下一个带 iterationsDelta
        // 的事件到达」才回来。规则（与旧 store 同语义）：边界且事件不带工具时，
        // 保留 prev 的已渲染工具并把在跑中的标记为 done；事件自带列表时以其为权威
        // （新迭代的工具照常替换）。
        // ⛔ **同迭代内不得整表替换**（2026-10-12 用户亲报 P0：「running 绝不能变回
        //    pending」）：服务端整批先标 `pending`（`agent/engine_run_tools.go:49-64`）
        //    且这些条目**残留进后续帧** ⇒ 整表替换会把已 `running` 的同键工具**打回排队**
        //    （画面「正在执行的工具显示排队」，严重时「一个迭代所有 tool 都排队」）。
        //    ⇒ 走 `mergeActiveStatus`：成员仍以当帧为准，但**同键状态只升不降**
        //    （web `progressStore.dedupTools:339-364` 的 `rank` 语义，等价移植）。
        // ⛔ 审计确证（state-final-5 F1）：`toolsCarried === false` = 本帧**未携带**工具列表
        //   ⇒ 沿用上一帧（绝不能当成"权威空集合"把在飞/已完成工具清空）。
        activeTools: ev.toolsCarried === false
          ? prev.activeTools
          : (advanced || committedNow) && ev.activeTools.length === 0
            ? markToolsCompleted(prev.activeTools)
            : (advanced || committedNow)
              ? ev.activeTools
              : mergeActiveStatus(prev.activeTools, ev.activeTools) as WebToolProgress[],
        // 工具去重（旧前端 mergeProgressState 语义）：工具从 generating 转
        // running 时，stream 事件残留的同名 streamingTools 条目必须清除 ——
        // 否则同一工具渲染两个（一个 executing 带参数 + 一个 generating 无
        // 参数，用户报告 100% 复现）。规则：streamingTools ∩ activeTools = ∅。
        // 迭代前进或 commit 时全部清空（流式字段随迭代边界重置 —— 旧语义）。
        streamingTools: ev.toolsCarried === false
          ? prev.streamingTools
          : advanced || committedNow
            ? []
            : prev.streamingTools.filter(
                (t) => !ev.activeTools.some((a) => a.name === t.name),
              ),
        // 当前迭代**已完成**的工具（web `LiveIteration.toolDeriv` 的第三个数组）——
        // 服务端把完成的从 active_tools 移入 completed_tools；⛔ 不存/不渲染它 ⇒ 迭代内
        // 先完成的工具（如 FileReplace 之后还有 Shell）在提交前从 live 列表**消失**。
        // 同 activeTools：迭代边界/commit 以当帧为准，否则按 toolKey 合并（同键状态只升不降）。
        completedTools: ev.toolsCarried === false
          ? prev.completedTools
          : advanced || committedNow
            ? ev.completedTools
            : mergeActiveStatus(prev.completedTools, ev.completedTools) as WebToolProgress[],
        genui: advanced || committedNow ? '' : prev.genui,
        todos: ev.todos ?? prev.todos,
        subAgents: ev.subAgents ?? prev.subAgents,
        tokenUsage: ev.tokenUsage ?? prev.tokenUsage,
        streamStats: ev.streamStats ?? prev.streamStats,
        retry: ev.phase === 'retrying' ? (ev.retry ?? prev.retry ?? null) : (ev.retry ?? null),
      }
      // I5 基准推进：成功处理后 lastSeq = ev.seq（重放检测的比较基准）。
      // 会话级 todos：事件携带时同步 state.todos（turn 结束后存活）。
      const next = withTurn(s, target, (tt) => ({ ...tt, phase: { kind: 'live', data } }))
      // ── 迭代丢失洞（P0 2026-10-06 turn 445）────────────────────────────────
      // delta 没有接上已持有窗口（min(delta) > maxHeld+1）⇒ 中间迭代的完成 delta
      // 已在链路上丢失（增量 feed 无人回头补）⇒ 触发会话重载信号；restore 快照自带
      // 的补洞 delta（min = maxHeld+1，区间完整）天然不触发。同洞去重见 helper。
      // ── 诊断（用户 2026-10-21「漏迭代」）：实时 delta 到底带了什么 ──────────
      // Δiterations 每条的 (号:工具数) + 本帧工具数组长度 —— 若某个纯工具迭代的
      // delta 从未出现（或工具数为 0），这里立刻可见。
      console.info(`[ITER-APPLY] turn=${target} evIter=${ev.iter}`
        + ` delta=[${ev.iterationsDelta.map((it) => `${it.iteration}:${it.tools.map((x) => `${x.name}@${x.iteration !== undefined ? x.iteration : -1}`).join('+')}`).join(',')}]`
        + ` active=[${ev.activeTools.map((x) => `${x.name}@${x.iteration !== undefined ? x.iteration : -1}`).join('+')}]`
        + ` completed=[${ev.completedTools.map((x) => `${x.name}@${x.iteration !== undefined ? x.iteration : -1}`).join('+')}]`
        + ` carried=${ev.toolsCarried} activeN=${ev.activeTools.length} completedN=${ev.completedTools.length}`
        + ` heldMax=${prev.iterations.length > 0 ? prev.iterations[prev.iterations.length - 1].iteration : 0}`
        + ` seq=${ev.seq}`);
      const iterGapSig = lostIterGapSig(
        s,
        target,
        prev.iterations,
        ev.iterationsDelta.length > 0 ? Math.min(...ev.iterationsDelta.map((it) => it.iteration)) : 0,
      )
      return applySessionFields(
        {
          ...next,
          lastSeq: advanceSeq(s.lastSeq, ev.seq),
          ...(iterGapSig !== ''
            ? { gapReloadToken: s.gapReloadToken + 1, lostIterGapSig: iterGapSig }
            : {}),
        },
        ev.todos ?? s.todos,
        ev.goal,
      )
    }

    // ── stream：仅 active turn；全量替换（无追加/回退歧义） ──
    // ⚠️ 不做 seq gate：stream 是【累积全量推送】（delta_push 默认关闭），
    // 旧前端明确把 stream 字段处理放在 seq 检查【之前】（"stream deltas are
    // cumulative, not ordered by seq"）。seq gate 会按到达序误杀打字机帧。
    // ⚠️ turnID 缺失（后端 gap）回退 activeTurn —— 事件属于当前流。
    // ⚠️ lazy 采纳：切回会话（turn_started 已过、active_progress 未恢复/
    //   失败）时从 stream 事件重建 live turn —— 否则事件永远被丢弃
    //   （"切回来看不到任何新进度"）。
    case 'stream': {
      // ⛔ 会话级字段（todos/goal）必须在任何闸门之前应用 —— 流式帧也一样
      //   （用户 2026-10-21：todo_write 那个迭代就该更新，不能等 turn end）。
      const target = ev.turnID !== null ? ev.turnID : s.activeTurn
      if (target === null) return s
      if (s.turns.has(target)) {
        const t0 = s.turns.get(target)!
        if (t0.phase.kind !== 'live') {
          // ── 遮蔽解除（与 `iteration` case **同一规则、同一证据标准**）──────────
          // 用户 2026-09-19 P0（手机熄屏解锁后 busy 会话「live 进度消失且**永远
          // 不再更新**」）：非空壳 frozen turn 的 stream 事件此前被整批 `return s`
          // 丢弃 —— 而 LLM 生成期**只有** stream 事件（结构化事件只在迭代边界/
          // 工具状态变化时发）⇒ turn 一旦被迟到/误传的 idle 冻结，live 进度就再也
          // 回不来（`iteration` case 当时已做遮蔽解除，`stream` case 漏做 ——
          // AGENTS 的「对称性检查表：committed 与 frozen 的遮蔽解除规则必须成对
          // 存在」）。
          //
          // 证据标准：`ev.iteration > maxIter`。后端绝不会对已结束的 turn 发新迭代
          // （也绝不会发新流式），故「更大迭代号」即可证明该 turn 仍在跑；仅凭
          // 「带流式载荷」不足以证明活动 —— 重放事件同样带载荷（可能来自已结束的
          // turn），照旧规则升级会让**已结束**的 turn 复活成 live（busy 幽灵）。
          // 两个分支的既有状态分开取（TS 判别联合的安全取法）。
          const committedPayload = t0.phase.kind === 'committed' ? t0.phase.payload : null
          const frozenData = t0.phase.kind === 'frozen' ? t0.phase.data : null
          const its = committedPayload !== null
            ? committedPayload.iterations
            : (frozenData?.iterations ?? [])
          const maxIter = its.reduce((m, it) => Math.max(m, it.iteration), 0)
          const evIter = ev.iteration
          if (
            s.activeTurn === null &&
            evIter !== null &&
            evIter > maxIter &&
            hasStreamEvidence(ev)
          ) {
            const live: LiveSnapshot = {
              ...EMPTY_LIVE,
              // iter 必须落在**进行中的那个迭代**上：EMPTY_LIVE.iter=1 会让紧随其后的
              // 同迭代 stream 事件被判「迭代前进」⇒ 清空刚恢复的流式内容/正文。
              iter: evIter,
              content: committedPayload !== null ? committedPayload.content : (frozenData?.content ?? ''),
              reasoning: committedPayload !== null ? '' : (frozenData?.reasoning ?? ''),
              iterations: its,
              compactions: committedPayload !== null ? committedPayload.compactions : frozenData?.compactions,
            }
            const turns = new Map(s.turns)
            turns.set(target, { ...t0, phase: { kind: 'live', data: live } })
            s = { ...s, turns, activeTurn: target }
          } else if (isHollowFrozen(t0) && s.activeTurn === null) {
            // 空壳占位（user-only 历史行）→ 升级为 live（流式事件是活动的证据）。
            s = lazyAdoptLive(s, target)
          } else {
            return s
          }
        }
      } else {
        if (s.activeTurn !== null) return s // 已有别的活动 turn —— 事件属旧 turn，丢弃
        s = lazyAdoptLive(s, target)
      }
      const t = s.turns.get(target)
      if (!t || t.phase.kind !== 'live') return s
      const prev = t.phase.data
      // ⛔ 迟到的旧迭代 stream 绝不能覆盖当前迭代（同一乱序问题见 iteration case）。
      if (ev.iteration !== null && ev.iteration < prev.iter) return s
      // 闸门全过 ⇒ 新鲜且可归属：此时才应用会话级字段。
      s = applySessionFields(s, ev.todos, ev.goal)
      // 迭代前进（后端 stamp 的 iteration > 当前 iter）：清空流式字段 —— 否则
      // 迭代 N+1 的 stream 到达时，若 content 尚未产出，迭代 N 的旧 content
      // /reasoning 残留到新迭代（"老 content 到新迭代"竞态，用户报告）。
      const advanced = ev.iteration !== null && ev.iteration > prev.iter
      // ⛔ 审计确证（state-final-5 F3）：web 权威有 `freshFrame` 守卫
      //   （`web/src/chat/reduce.ts:1013-1016`：`seq===null || lastSeq===null || seq>lastSeq`）。
      //   缺它时 SSE 重连**重放**的旧 stream 帧也会把 `streaming` 拉回 true ⇒ 出口的
      //   `satisfyRunningInvariant` 把 busy 复活 ⇒ "回复已显示完、输入框又变 cancel + 思考中"。
      const freshFrame: boolean = ev.seq === null || s.lastSeq === null || ev.seq > s.lastSeq
      const data: LiveSnapshot = {
        ...prev,
        // 只有**新鲜**帧才是活动证据；重放帧只更新内容，不得复活 streaming（否则 busy 抽搐）。
        streaming: freshFrame ? true : prev.streaming,
        retry: freshFrame ? null : prev.retry,
        progressPhase: freshFrame && prev.progressPhase === 'retrying' ? 'thinking' : prev.progressPhase,
        iter: advanced ? ev.iteration : prev.iter,
        // ⛔ 2026-10-21（我自己的回归，已回退）：我曾把这里改成"只许变长"以防正文回跳，
        //   但长度不是新鲜度 —— hydration/重连后的流式内容**可以更短**
        //   （`reduce.test.ts` 的「history_replaced hydration」用例直接红）。
        //   ⇒ 恢复 web 的覆盖语义（新鲜度只能由 **seq** 判，而 seq 的可靠性要服务端保证
        //   「每帧新盖 seq」；见 docs/STATE-AUDIT.md 的"服务端 seq 契约"）。
        content: advanced ? (ev.content ?? '') : (ev.content !== undefined ? ev.content : prev.content),
        reasoning: advanced ? (ev.reasoning ?? '') : (ev.reasoning !== undefined ? ev.reasoning : prev.reasoning),
        // 工具去重（同名双渲染根治）：streamingTools 是流式检测中的工具
        // （generating，参数不全），activeTools 是结构化事件的执行中工具
        // （running，参数全）。同名共存 → 同一工具渲染两个（用户报告
        // 100% 复现）。规则：streamingTools ∩ activeTools = ∅（旧前端
        // mergeProgressState 同款过滤）。迭代前进时全部清空（流式字段随
        // 迭代边界重置）。
        streamingTools: advanced
          ? []
          : ev.streamingTools !== undefined
            ? ev.streamingTools.filter((t2) => !prev.activeTools.some((a) => a.name === t2.name))
            : prev.streamingTools,
        genui: ev.genui !== undefined ? ev.genui : prev.genui,
        // 实时流式时序（stream_stats）：每个 stream SSE 帧都携带 —— live
        // 据此实时更新 tkps（此前只在 iteration 事件解析，流式帧丢弃导致
        // "到达太晚 + 每迭代不变"）。
        // ⚠️ 字段级合并，不是整体覆盖：后端滑动窗口在帧间不足 200ms 或增量
        // 为 0 时会回传 tokensPerSec=0（"无数据"而非"速度为 0"）——整体覆盖
        // 会把上一帧的有效 tkps 清零 → 前端数字消失只剩 "streaming"。只有
        // 新帧提供了 >0 的字段才更新该字段，0/undefined 保留前一帧。
        // 迭代前进（advanced）时随流式字段一起重置（新迭代从零开始）。
        streamStats: mergeStreamStats(prev.streamStats, ev.streamStats, advanced),
      }
      // ── 迭代丢失洞（P0 2026-10-06，与 `iteration` case 同一证据标准）─────────
      // 流式迭代号没有接上已持有窗口（ev.iteration > maxHeld+1）⇒ 中间迭代的完成
      // delta 全部丢失（用户实测：本地 [1..40]，stream 帧直接带 iteration=81 ——
      // 41..80 的 commit 事件在断连窗口丢失，live 帧照常到达）。首帧触发后
      // prev.iter 已推进 ⇒ 同迭代后续帧不再判出；同洞去重在 helper。
      const streamGapSig =
        ev.iteration !== null ? lostIterGapSig(s, target, prev.iterations, ev.iteration) : ''
      if (streamGapSig === '') {
        return withTurn(s, target, (tt) => ({ ...tt, phase: { kind: 'live', data } }))
      }
      return withTurn(
        { ...s, gapReloadToken: s.gapReloadToken + 1, lostIterGapSig: streamGapSig },
        target,
        (tt) => ({ ...tt, phase: { kind: 'live', data } }),
      )
    }

    // ── phase_done：仅 active turn；fold 最后迭代（T3 根治点）+ 停流 ──
    case 'phase_done': {
      // turnID null（turn_id=0 缺失）→ 回退 activeTurn；todos 会话级不丢弃。
      const target = ev.turnID !== null ? ev.turnID : s.activeTurn
      // ⛔ 审计确证（state-gate-8-6 C1）：`phase_done` 的两条早退分支此前**不过水位闸门**就写
      //   会话级 todos/goal —— 与其它三条路径不同源 ⇒ 回放/乱序的旧收尾帧能把 todo/goal 写回旧值。
      const pdStale: boolean = ev.seq !== null && s.lastSeq !== null && ev.seq <= s.lastSeq
      if (target === null) return pdStale ? s : applySessionFields(s, ev.todos, ev.goal)
      if (target !== s.activeTurn) {
        // ── P0 同类修复（2026-09-16）──────────────────────────────────────
        // finalIteration 是"最后迭代"的另一个唯一权威载体（后端 recordFinalIteration）。
        // 旧代码在本分支直接丢弃它 ⇒ 切会话回来后（该 turn 已不是 activeTurn）最后
        // 迭代内容缺失。改为：目标 turn 已在本地时增量并入（同号权威覆盖、幂等）。
        const tt = s.turns.get(target)
        if (tt && ev.finalIteration) {
          const its = tt.phase.kind === 'committed'
            ? (tt.phase.payload.iterations ?? [])
            : (tt.phase.data.iterations ?? [])
          const mergedIts = mergeIterations(its, [ev.finalIteration])
          // ⛔ 引用判等 + 结构等价（整数，不做全文字符串比较）。
          if (mergedIts !== its && !sameIterationShapes(its, mergedIts)) {
            const turnsPatched = new Map(s.turns)
            if (tt.phase.kind === 'committed') {
              const payload = { ...tt.phase.payload, iterations: mergedIts } as typeof tt.phase.payload
              turnsPatched.set(target, { ...tt, phase: { kind: 'committed', payload } })
            } else {
              turnsPatched.set(target, {
                ...tt,
                phase: { ...tt.phase, data: { ...tt.phase.data, iterations: mergedIts } },
              })
            }
            return pdStale ? s : applySessionFields({ ...s, turns: turnsPatched }, ev.todos, ev.goal)
          }
        }
        return pdStale ? s : applySessionFields(s, ev.todos, ev.goal)
      }
      const t = s.turns.get(target)
      if (!t || t.phase.kind !== 'live') {
        // ⛔ 2026-10-21（state-gate-12-8 确证）：目标非 live 的收尾帧是**重放/无关帧** ⇒
        //   与同 case 的三个出口（`pdStale ? s : …`）同语义：陈旧则一个字段都不写。
        return pdStale ? s : applySessionFields(s, ev.todos, ev.goal)
      }
      const prev = t.phase.data
      // I5：重放丢弃（seq ≤ 水位 **且** 无新迭代信息 —— 见 isStaleSeq 的 Run 重启说明）。
      if (isStaleSeq(s.lastSeq, ev.seq, prev, { finalIteration: ev.finalIteration })) {
        // 陈旧 ⇒ 零写入（含会话级字段：回放帧的 todos 是旧值）。
        return s
      }
      // I4：finalIteration（后端 recordFinalIteration 补记的最后迭代）fold 进
      // iterations —— text 到达前它已在 committed 路径的数据里（不依赖 text 重建）。
      const data: LiveSnapshot = {
        ...prev,
        iterations: ev.finalIteration
          ? mergeIterations(prev.iterations, [ev.finalIteration])
          : prev.iterations,
        streaming: false,
        todos: ev.todos ?? prev.todos,
      }
      // I5 基准推进。会话级 todos：事件携带时同步（turn 结束后存活）。
      const next = withTurn(s, target, (tt) => ({ ...tt, phase: { kind: 'live', data } }))
      return applySessionFields({ ...next, lastSeq: advanceSeq(s.lastSeq, ev.seq) }, ev.todos ?? s.todos, ev.goal)
    }

    // ── text_final：权威 finalizer —— live/frozen → committed（I2 构造） ──
    case 'text_final': {
      // ⛔ 审计确证（state-check-2 F2）：`text_final` 的 `settlePendingSending(s, true)` 会清掉
      //   **所有** pending 的 sending ⇒ 回放/迟到的旧 turn `text_final` 会把"新发的、仍在途中的"
      //   消息显示成"已发送"（POST 失败后 `user_fail` 删行 = 消息静默消失）。
      //   ⛔ 但**整帧丢弃**是错的（2026-10-21 state-gate-10-9 对照 web 权威确证）：
      //   web `reduce.ts:1161-1306` 允许 `text_final` 修复**任何**回合（committed 并入
      //   progressHistory、frozen→committed），因为"迟到 idle 把老回合冻住"之后，这条修复帧
      //   是老回合唯一的收尾机会。整帧丢弃 ⇒ 老回合**永不提交**（assistant 行缺失），
      //   发下一条消息后上一回合的最后迭代/最后回复消失（= web 2026-09-16 P0 原形）。
      //   ⇒ 单调门**只作用于结算**（settle 是"用户回合终态"的副作用，必须新鲜），
      //     提交/并入逻辑逐字照 web，不设门。
      // ⛔ 2026-10-21（state-gate-11-8 确证）：结算门必须是**严格更新**（`>`）——
      //   回放/重放的**上一轮** `text_final`（turnID == 当前最大 turn）用 `>=` 会被判"新鲜"
      //   ⇒ `settlePendingSending` 把刚发出、仍在 POST 途中的气泡标成"已发送"
      //   （POST 失败后 `user_fail` 删行 = 消息静默消失）。`text_final` 无 seq，入口没有
      //   水位可依 ⇒ 这一条是它唯一的重放防线。
      const freshFinalizer: boolean = ev.turnID === null || ev.turnID > lastTurnIDOf(s)
      // ⛔ 2026-10-21（state-gate-9-5 确证）：结算必须放在**命令回复早退之后** ——
      //   `!cmd`/slash 的命令回复不是"用户回合收尾"（后端命令分发不分配 turn、
      //   与在途 POST 无关），旧顺序会在命令输出到达的瞬间把**仍在 POST 途中**的
      //   pending 标成"已发送"，POST 失败后 `user_fail` 删行 ⇒ 消息静默消失。
      //   结构性判据：`settlePendingSending` 只属于"用户回合的终态"，见下方调用点。
      // ⚠️ turnID 为 null 的 text_final = **命令回复**（`!cmd` bang / slash 命令）：
      // 后端命令分发（chatWorker 的 Concurrent 分支）按设计**不分配 turn**
      // （无 turn_started、无 turn_id），输出以独立消息形式 sendMessage 回来。
      // 它不属于任何 turn —— 绝不能绑 activeTurn（会污染正在进行的 turn），
      // 更不能丢弃：旧代码 `target === null → return s` 把命令输出整个吞掉
      // （用户报告 "我输入 !pwd 没有输出啊" —— 服务端日志证明命令已执行，且
      // `sendMessage directSend dispatch | send_channel=web` 已发到正确会话）。
      // 渲染为 **standalone** 独立行（不是 legacy：legacy 是 DB 历史前缀，derive
      // 排在 turns **之前**，会让命令输出出现在会话顶部 —— 用户仍会觉得"没输出"。
      // standalone 排 turns 之后 = 底部，即用户视角的最新消息）。
      //
      // ⚠️ **只有显式命令回复**（后端 `metadata.command_reply`）才走这里：其余
      // turnID 缺失的 text（后端 gap / 重启恢复会让普通 turn 的 text 丢 turn_id）
      // 必须按 master 语义提交进 `s.activeTurn` —— 否则会被误判成命令回复、排到
      // 底部 standalone 行并与 live 行重复渲染，且该 live turn 直到刷新都不收尾
      // （CR 2026-09-21 P1-1）。
      if (ev.turnID === null && ev.commandReply === true) {
        const content = ev.content ?? ''
        if (content === '') return s
        return {
          ...s,
          standalone: [...s.standalone, {
            id: commandRowId(),
            role: 'assistant',
            content,
            iterations: ev.progressHistory ?? [],
            timestamp: new Date().toISOString(),
            dbID: undefined,
            // ⚠️ **显式标记为「无 turn」** —— CI 真实 Chromium 抓到的尺寸缓存串味根因：
            // standalone 行是 assistant、若不加标记就与"缺 turn_id 的普通 assistant 行"
            // 无法区分，`bindTurnIDs` 会把它绑到**最近的前一个 turn**（= 正在跑的那个）
            // → 它的虚拟列表 key 与 live 行完全相同（`turn-N-assistant`）→ 尺寸缓存/
            // 高度记忆被两行共用 ⇒ 总高翻倍（实测 `wrapperHeight=17320px`＝8660×2）、
            // 命令输出被推到可视区之上（用户看到的仍然是"没有输出"）。
            // 标记后 turnID 保持 0 ⇒ 虚拟键回落到 `row.id`（`cmd-N`，天然唯一）。
            standalone: true,
            // 时间锚点：插回"命令发生的那一刻"（见 lastTurnIDOf 注释）。
            anchorTurnID: lastTurnIDOf(s),
          }],
        }
      }
      // 非命令回复：turnID 缺失时按 master 语义回落到 `s.activeTurn`
      //（后端 gap / 重启恢复丢 turn_id 的普通回复必须并入正在跑的 turn，而不是
      // 变成底部独立行 —— 见上方 P1-1 注释）。
      // ⇒ 到这里才是**用户回合的终态**：此时才允许把 pending 的「发送中」结算掉。
      //   但仍要求这条 finalizer 是**新鲜**的（迟到的旧轮 text_final 不能结算在途消息）。
      if (freshFinalizer) {
        s = settlePendingSending(s, true)
      }
      const target = ev.turnID !== null ? ev.turnID : s.activeTurn
      if (target === null) return s
      const t = s.turns.get(target)
      if (!t) {
        // ⛔ 审计确证（state-gate-8-2 C2）：`text_final` 是 turn 的**唯一权威 finalizer**，而
        //   "没有槽"此前被当成"与我无关的重放"整帧丢弃 ⇒ 若 `turn_started` 丢了（SSE 半开/
        //   重连回放从回合中途开始），这一轮回复**永远不显示**（DB 有、界面没有），要等用户
        //   再发一条消息才被 3s 的 ack-sync 补上。⇒ 有正文的收尾帧不允许静默丢弃：借既有的
        //   `gapReloadToken` 触发一次权威重载（唯一出口，不新造机制）。
        if (ev.content !== null && ev.content.length > 0) {
          return { ...s, gapReloadToken: s.gapReloadToken + 1 }
        }
        return s
      }

      // [TURNDROP] 诊断：text_final 到达时 target 已 frozen（session-idle mid-flight
      // 冻结 / turn_started 收尸后 text 迟到恢复的证据链 —— 与上面两条配对看）。
      if (t.phase.kind === 'frozen') {
        noteTurndrop('lateText', `late-text:${target}`, {
          chatID: s.chatID, turnID: target, cancelled: ev.cancelled,
          contentLen: ev.content?.length ?? 0,
        })
      }

      if (t.phase.kind === 'committed') {
        // ── P0 修复（2026-09-16 用户报告）────────────────────────────────
        // "一个会话从 busy 跑到 idle 后，从别的会话切回去**看不到最后一个迭代的
        //  内容**，刷新后才出现。"
        //
        // 机制：最后一个迭代的**唯一权威载体**是 text.progressHistory（后端
        // recordFinalIteration 补记 —— 它没有"下一迭代"事件可带动，只能靠 text）。
        // 而切会话时面板是 mounted 的（只切可见性），本地 turn 可能已按**过时快照**
        // committed（history_replaced / session(idle) 定格）；SSE 重连后用
        // last_event_id 回放的那条 text_final 一到就被这里**无条件 return** 丢弃
        // ⇒ 唯一载体丢失 ⇒ 最后迭代内容永久缺失，只有下一次完整 fetch（F5）才补回。
        //
        // 修复：把 incoming progressHistory **增量并入**已 committed 的 payload
        // （同号以权威覆盖、append-only）；同时若当前没有更新的 activeTurn 占位且
        // sessionRunning 仍残留 true，一并收口为 false（防已结束 turn 永久卡 busy）。
        const clearStuckBusy: boolean = s.sessionRunning && (s.activeTurn === null || s.activeTurn === target)
        const nextActiveAfterCommitted = s.activeTurn === target ? null : s.activeTurn
        const prevIts = t.phase.payload.iterations ?? []
        const mergedIts = mergeIterations(prevIts, ev.progressHistory ?? [])
        // ⛔ 引用判等（O(1)）+ 结构等价（O(N) 整数，不做全文字符串比较）：
        //   权威重放再送同一份 progress_history 时必须返回原引用（零渲染）。
        if (mergedIts === prevIts || sameIterationShapes(prevIts, mergedIts)) {
          if (!clearStuckBusy && nextActiveAfterCommitted === s.activeTurn) return s
          return { ...s, activeTurn: nextActiveAfterCommitted, sessionRunning: false, busy: false }
        }
        const payload = { ...t.phase.payload, iterations: mergedIts } as typeof t.phase.payload
        const turnsPatched = new Map(s.turns)
        turnsPatched.set(target, { ...t, phase: { kind: 'committed', payload } })
        return clearStuckBusy
          ? { ...s, turns: turnsPatched, activeTurn: nextActiveAfterCommitted, sessionRunning: false, busy: false }
          : { ...s, turns: turnsPatched, activeTurn: nextActiveAfterCommitted }
      }

      // live / frozen → committed。cancelled 时保留 cancel 定格内容作为 fold content。
      const live = t.phase.data
      // T3 + 权威：iterations = union(live.iterations, progressHistory)，
      // 同号 progressHistory 覆盖（后端权威），append-only。
      const iterations0 = mergeIterations(live.iterations, ev.progressHistory)
      // cancel：正在执行的工具（activeTools/streamingTools，从未完成 ——
      // progress_history 不含它们）折进最后迭代（标 error）—— "已渲染内容
      // 永不消失"（cancel 后正在执行的 tool 保留在最新迭代）。不折则丢失。
      // foldInFlightToIterations 与 foldPhase（turn_started 收尸路径）共用 ——
      // 两条 commit 路径的 in-flight 折叠语义永不分叉。append 传 ('','')：
      // finalText 覆盖逻辑（下方 inFlightIter map/追加）统一处理新迭代的
      // content 写入。
      const iterations = foldInFlightToIterations(live.activeTools, live.streamingTools, live.completedTools ?? [], iterations0, live.iter, '', '')
      // 最终回复文本：text 顶层 content（v55 唯一权威值）> cancel 定格 content。
      const finalText = ev.content !== null ? ev.content : nonEmptyStr(live.content)
      // v55 渲染层 hasIterations=true 时不渲染顶层 content —— 最终回复必须存在于
      // 迭代内（否则 'all' 折叠的 lastText 取最后迭代 reasoning，回复丢失，
      // notification turn 用户报告："Done processing notification" 不显示）。
      // ⚠️ finalText 属于【进行中的迭代】，不是简单的"最后一个已存在迭代"：
      //    进行中迭代号 = max(live.iter, progressHistory 最后迭代号) ——
      //    progressHistory 可能已补齐全（后端权威快照比前端 live 领先，如
      //    cancel 时后端已到 iter2 而前端只收到 iter1），此时 finalText
      //    （cancel 定格 content）属于 progressHistory 的最后一个迭代。
      //    - 该迭代已在 iterations 里 → 覆盖它（正常完成 / progressHistory 补齐）。
      //    - 未在且比最后一个大（AskUser cancel：AskUser 工具调用中取消，无
      //      in-flight 工具 → 不触发 foldInFlightToIterations 追加）→ 【追加】新迭代。
      //      旧代码无条件覆盖最后一个已存在迭代，把已完成迭代的 content 替换成
      //      当前迭代文本 —— 用户报告"askuser 取消后迭代渲染混乱顺序错乱"
      //      （iter2 内容变成 iter3 文本）。
      const iterListLast = iterations.length > 0 ? iterations[iterations.length - 1].iteration : 0
      const inFlightIter = Math.max(live.iter, iterListLast)
      // ⛔ 空 finalText（WaitingUser 的空 text 信封）不得擦已有内容：
      //    AskUser 弹窗瞬间 web 通道会发一条空 text（ask 面板事件之外），把它当
      //    权威 finalizer 提交时，`content: ''` 会擦掉最后迭代的正文/思考
      //    （用户 2026-09-17：「Thought 1848 chars 消失、content 还在、稍后自愈」
      //    —— 稍后对账 reload 又把内容带回来 = 闪烁）。
      //    ⚠️ reasoning 同理：进行中迭代的 reasoning 只存在于 live 快照（turn 暂停
      //    没跑 snapshotCompletedIteration，DB iteration_history 还没有它），覆盖/
      //    追加时必须把 live.reasoning 带上，否则提交行丢「Thought N chars」。
      const iterationsFinal = finalText !== null && finalText !== '' && iterations.length > 0
        ? (iterations.some((it) => it.iteration === inFlightIter)
            ? iterations.map((it) => it.iteration === inFlightIter
                ? { ...it, content: finalText, reasoning: it.reasoning || live.reasoning || '' }
                : it)
            : [...iterations, {
                iteration: inFlightIter,
                content: finalText,
                reasoning: live.reasoning ?? '',
                tools: [],
                toolCount: 0,
              }])
        : iterations
      // ⛔ WaitingUser 空 text 信封（finalText=''）：在飞迭代的 reasoning/content
      // 只存在于 live 快照（turn 暂停，后端没跑 snapshotCompletedIteration，DB
      // iteration_history 没有它；text 路径的 foldInFlightToIterations 只折工具、
      // append 传 ('','')）—— 它不在 iterations 里时必须从 live 补上，否则提交行
      // 丢「Thought N chars」（用户 2026-09-17：弹窗瞬间 CoT 消失、content 还在、
      // 稍后对账 reload 才恢复 = 闪烁）。
      const iterationsWithLive = (finalText === '' || finalText === null) && live.iter > 0
        && !iterationsFinal.some((it) => it.iteration === inFlightIter)
        && (nonEmptyStr(live.reasoning) !== null || nonEmptyStr(live.content) !== null)
        ? [...iterationsFinal, {
            iteration: inFlightIter,
            content: live.content ?? '',
            reasoning: live.reasoning ?? '',
            tools: [],
            toolCount: 0,
          }]
        : iterationsFinal

      let payload
      if (finalText !== null && finalText !== '') {
        payload = commitViaText(finalText, iterationsWithLive, live.compactions, live.regionsBefore)
      } else {
        // 空 finalText（WaitingUser 的空 text 信封）与 cancel（null）同语义：走
        // fold 提交 —— via:'text' 的不变式要求顶层 content 非空，空串提交会被
        // assertInvariants 拒绝；fold 提交只带迭代（含在飞折叠）。
        const nonEmptyIts = nonEmptyArr(iterationsWithLive)
        if (nonEmptyIts === null) {
          // 完全无产出（text 也空、iterations 也空）—— frozen 定格。
          // I2：不可构造空 committed。该 turn 渲染 user 行（若有）。
          // I3 修复：活动指针必须同步清空 —— text_final 是 turn 终态事件，
          // 即使无产出也要结束该 turn（性质测试 seed=777 抓出：activeTurn
          // 残留指向 frozen turn，后续 iteration 事件因 kind!=='live' 被静默
          // 丢弃，而 I3 断言失败）。
          const clearBusyFrozen: boolean = s.activeTurn === target || s.activeTurn === null
          if (t.phase.kind === 'frozen') {
            if (s.activeTurn !== target && !(clearBusyFrozen && s.sessionRunning)) return s
            return {
              ...s,
              activeTurn: s.activeTurn === target ? null : s.activeTurn,
              sessionRunning: clearBusyFrozen ? false : s.sessionRunning,
            }
          }
          const frozenTurns = new Map(s.turns)
          frozenTurns.set(target, { ...t, phase: { kind: 'frozen', data: live } })
          const activeTurn = s.activeTurn === target ? null : s.activeTurn
          // ⛔ 定格时刻复核「live 是否明显领先于已持有窗口」：落后窗口一旦定格，渲染层的
          //    在飞合成块消失（用户实录："turn 结束后又只剩旧窗口"）⇒ 此处必须触发权威
          //    重载，而不是把短窗口当最终形态。
          return withLiveAhead({
            ...s,
            turns: frozenTurns,
            activeTurn,
            sessionRunning: clearBusyFrozen ? false : s.sessionRunning,
          }, target, live)
        }
        payload = commitViaFold(nonEmptyIts, live.content, 0, live.compactions, live.regionsBefore)
      }

      const turns = new Map(s.turns)
      turns.set(target, { ...t, phase: { kind: 'committed', payload } })
      // commit 后：若这是 active turn，活动指针清空（turn 结束）。同时清 `sessionRunning`
      // —— text_final 是**权威 finalizer**，此时 turn 已结束；否则一条丢失的 session(idle)/
      // session_running(false) 会让 composer 永久卡 busy（用户 2026-10-18 截图）。
      const endedActive: boolean = s.activeTurn === target
      const activeTurn = endedActive ? null : s.activeTurn
      const clearBusyCommitted: boolean = endedActive || s.activeTurn === null
      // ⛔ 提交时刻复核同一判据（提交行的 iterations 就是这份窗口 —— 若它落后于计数器，
      //    界面会在 turn 结束后退回旧窗口，必须触发权威重载）。
      return withLiveAhead({
        ...s, turns, activeTurn,
        sessionRunning: clearBusyCommitted ? false : s.sessionRunning,
      }, target, live)
    }

    // ── session_fields：会话级字段的本地水合（get_goal RPC 兜底） ──
    // 只走 applySessionFields（与 iteration/phase_done 同一 helper）—— 不碰 turn
    // 状态，不推进 I5 基准。三态与 structured 事件一致（undefined = 不改）。
    case 'session_fields': {
      // ⛔ 审计确证（state-gate-7-1 C2）：会话级轻帧此前**没有水位闸门** —— 而服务端给它们盖的
      //   是与结构化帧同一个**每会话单调** `Seq`（`emitTodosProgress`/`ClearGoal`/`emitGoalProgress`）。
      //   丢掉它 ⇒ 断线回放/并发写者的旧轻帧会把 todo/goal 覆盖回旧值（保持到下一帧正确值到达）。
      //   ⇒ 与其它三条会话级写入路径同源：陈旧（seq ≤ 水位）**零写入**；新鲜则推进水位。
      const sfSeq = ev.seq !== undefined && ev.seq !== null ? ev.seq : null
      if (sfSeq !== null) {
        if (s.lastSeq !== null && sfSeq <= s.lastSeq) return s
        return applySessionFields({ ...s, lastSeq: advanceSeq(s.lastSeq, sfSeq) }, ev.todos, ev.goal)
      }
      return applySessionFields(s, ev.todos, ev.goal)
    }

    // ── session：busy/idle —— idle 是 live 的收尾兜底（幽灵行灭绝） ──
    case 'session': {
      // ⛔ 审计（2026-10-21）：「busy 变 IDLE 只能是**收到没有 toolcall 的迭代**或
      //   **后端明确 idle**」—— `session(idle)` 正是后者 ⇒ **必须**让 busy 复位。
      //   旧实现在 `sessionRunning` 为 true 时直接 return（当时是为了绕服务端"旧轮迟到
      //   idle"的 bug）⇒ 一旦服务端只发 coarse idle，busy 永不复位（幽灵 busy）。
      //   **服务端根因已在 `agent/session_idle_guard_test.go`（runGen）修掉**，客户端不再
      //   需要这层 hack。这里保留的只是**不破坏内容**：idle 只停 `streaming`，绝不删/冻有产出的
      //   live（下一帧 stream/iteration 会重新把 running/streaming 拉起来 ⇒ 自愈）。
      if (ev.busy) return s.sessionRunning ? s : { ...s, sessionRunning: true, busy: true }
      // ⛔ 结构性（唯一规则）：idle 只对**它指向的那一轮**生效。
      //   旧轮的迟到 idle（服务端 runGen 守卫之外，网络/重放仍可能延迟）落到新一轮上时，
      //   若照单全收就会把在跑的新轮降成 idle（"卡 busy"/"idle 抽搐"两个方向的共同根因）。
      //   `turnID` 缺省（旧发射点/会话级 idle）= 未指定 ⇒ 按当前轮处理。
      const idleTurn = ev.turnID !== undefined && ev.turnID !== null ? ev.turnID : null
      if (idleTurn !== null && s.activeTurn !== null && idleTurn !== s.activeTurn) {
        return s
      }
      if (s.activeTurn === null) {
        return s.sessionRunning ? { ...s, sessionRunning: false, busy: false } : s
      }
      const t = s.turns.get(s.activeTurn)
      if (!t || t.phase.kind !== 'live') {
        // 幂等（零渲染）：已经不在跑 ⇒ 返回原引用（重复 idle 不得重建对象）。
        return s.sessionRunning ? { ...s, sessionRunning: false, busy: false } : s
      }
      const live = t.phase.data
      if (hasOutput(live)) {
        // 幂等：已经停流 ⇒ 只清 running（不重建 turn；已 idle 时返回原引用）
        if (!live.streaming) {
          return s.sessionRunning ? { ...s, sessionRunning: false, busy: false } : s
        }
        // ⛔ 与 session_running(false) 同一新语义：**有产出时不转 frozen**
        //   （frozen 会丢弃后续同迭代帧 ⇒ 长迭代永久冻结）。只停 streaming，
        //   保持 live，等待 text_final / 下一 turn_started 收尾。
        const next = withTurn(s, t.id, (tt) => ({
          ...tt,
          phase: { kind: 'live', data: { ...live, streaming: false } },
        }))
        return { ...withLiveAhead(next, t.id, live), sessionRunning: false, busy: false }
      }
      // 无产出：**必须区分两种空壳**（P0#2，2026-09-16 用户报告：「切会话后两个 turn
      // 之间的 notification（user 形式）不渲染，两侧 assistant 消息粘连」）：
      //   · turn **有 user 行**（最典型：通知 turn —— `turn_started(trigger=notification)`
      //     只注入 user 行，agent 不产出 assistant）⇒ **必须保留该 turn**，冻成空壳：
      //     derive 只跳过 assistant 行（hollow frozen），user 行照常渲染。
      //     旧实现无条件 `turns.delete(t.id)` 把**通知行一起删掉** ⇒ 两个 turn 的
      //     assistant 在视觉上粘连（切会话若不重拉 history 就一直不回来，刷新才恢复）。
      //   · turn **无 user 行** ⇒ 真·空壳，删槽（"空壳行灭绝"，保持原语义）。
      if (t.user !== null && t.user !== undefined) {
        const hollowTurns = new Map(s.turns)
        hollowTurns.set(t.id, { ...t, phase: { kind: 'frozen', data: { ...live, streaming: false } } })
        return withLiveAhead({ ...s, turns: hollowTurns, activeTurn: null, sessionRunning: false, busy: false }, t.id, live)
      }
      // [TURNDROP] 诊断：mid-turn idle 删除无产出且无 user 行的 live（空壳行灭绝）。
      // reasoning-only streaming 若 reasoning 已被迭代边界清空（advanced 清流式字段后
      // 新内容未到）即命中此分支。
      noteTurndrop('idleDelete', `idle-delete:${t.id}`, {
        chatID: s.chatID, turnID: t.id, lastSeq: s.lastSeq,
        contentLen: live.content.length, reasoningLen: live.reasoning.length,
        iterations: live.iterations.length, iter: live.iter, streaming: live.streaming,
      })
      const turns = new Map(s.turns)
      turns.delete(t.id)
      return { ...s, turns, activeTurn: null, sessionRunning: false, busy: false }
    }

    // ── history_replaced：merge 语义（reload / hydration / rewind —— 同一转移） ──
    // ⚠️ 不能盲替换（用户报告两个 P0）：
    //  1) "发送 user msg 会导致上一个 turn 的 agent 消息消失" —— text_final 的
    //     committed turn 只存在于状态机（useChatMessages 的 messages 不再被
    //     appendAssistant 同步），盲替换会抹掉 DB 快照还没有的唯一数据源。
    //  2) "打字机没了" —— user_echo 触发 messages 变化 → history_replaced 若抹掉
    //     turn_started 刚建的 live turn（echo 与 turn_started 的 listener 时序可
    //     颠倒），activeTurn=null → 后续 stream 事件全被丢弃。
    // merge 规则：DB 权威覆盖它【有】的 turn（带 dbID）；状态机持有的
    //  in-flight（live）与 post-fetch commit（DB 快照缺失）保留；hydration
    //  的 ev.active 在无 live turn 时创建之（刷新恢复 live 此前也是坏的）。
    case 'history_replaced': {
      const turns = new Map<TurnID, Turn>()
      const incomingIds = new Set(ev.turns.map((t) => t.id))

      // 1. incoming（DB 权威）—— 同 turnID 状态机有 live（in-flight）时 live 胜
      //    （SSE 比快照新）；live 缺 user 时从 DB 行嫁接（拿 dbID，rewind 需要）。
      //    ⚠️ incoming 是【无输出空壳】（user-only 历史行组成的 frozen 空壳 ——
      //    DB 快照还没有 assistant 行）时不得覆盖状态机的 committed /
      //    frozen-with-output（集成测试 C 抓出：发 user msg 后上一 turn 的
      //    agent 消息消失 —— 空壳覆盖了唯一数据源）。
      //    ⚠️ committed/frozen-with-output：union 合并（I4 append-only）—— DB 快照
      //    可能【过时】（reload/replay_gap 在 turn 运行中拉过一次，DB 只有中间行；
      //    或最终行尚未持久化）。覆盖会丢最后迭代（用户报告："发新消息后上一
      //    turn 最后一条迭代消息直接消失"—— 发新消息必然触发 REST ack patchUser
      //    → messages 变化 → history_replaced，若 chat.messages 含 turn 的过时 DB
      //    行即复现）。迭代 union（incoming 同号权威覆盖 —— DB 是持久化权威，
      //    append-only 不减）；content 非空优先（状态机 SSE text 是权威 finalizer；
      //    DB 空 content 是 tool_summary 中间行）。
      // ⛔ 「无法追赶的 gap」检测（用户 2026-09-21：「出现无法追赶的 gap 就重新加载 session」）：
      // 逐 turn 比较「本地窗口」与「权威窗口」——合并后仍有洞、且洞在权威窗口之外（服务端
      // 历史按 turn 尾部有界，那段再也取不回来）⇒ 本地视图永久断裂 ⇒ 触发整会话重载。
      let gapSig = ''
      let incomingMaxTurn = 0
      for (const h of ev.turns) {
        if ((h.id as number) > incomingMaxTurn) {
          incomingMaxTurn = h.id as number
        }
      }
      for (const h of ev.turns) {
        const cur = s.turns.get(h.id)
        if (cur) {
          const curIts = cur.phase.kind === 'committed'
            ? cur.phase.payload.iterations
            : cur.phase.data.iterations
          const incIts = h.phase.kind === 'committed'
            ? h.phase.payload.iterations
            : h.phase.kind === 'frozen'
              ? h.phase.data.iterations
              : []
          // incoming 的窗口声明（可追赶洞的豁免判据 —— 见 unreachableGapSig 的例外注释）。
          const incRb = h.phase.kind === 'committed'
            ? h.phase.payload.regionsBefore
            : h.phase.kind === 'frozen'
              ? h.phase.data.regionsBefore
              : undefined
          gapSig = joinSig(gapSig, unreachableGapSig(h.id, curIts, incIts, incRb))
        }
        const liveOvertaken: boolean = ev.active === null && cur !== undefined
          && cur.phase.kind === 'live' && incomingMaxTurn > (cur.id as number)
        const liveAlreadyStopped: boolean = ev.active === null && cur !== undefined
          && cur.phase.kind === 'live' && !cur.phase.data.streaming && !s.sessionRunning
          && (h.phase.kind === 'committed' || (h.phase.kind === 'frozen' && hasOutput(h.phase.data)))
        if (cur && cur.phase.kind === 'live' && !liveOvertaken && !liveAlreadyStopped) {
          // live 胜（SSE 比 DB 快照新）—— 但 live 只含【增量】迭代（重启
          // resume 后 SSE 先到的 lazy 采纳只带 resume Run 的迭代 k+1..；DB
          // committed 携带全量 1..k）。不 union 会竞态性丢失 1..k（SSE 先到
          // + fetchHistory 后到 → "重启后 turn 的 iter 1..k 全消失"、"切换
          // 会话有时能看到迭代有时看不到"）。union：同号 live 权威（SSE 比
          // DB 新）——与 step 3.5 的 active 快照 union 同原则（I4 append-only）。
          const incomingIts = h.phase.kind === 'committed'
            ? h.phase.payload.iterations
            : h.phase.kind === 'frozen'
              ? h.phase.data.iterations
              : []
          if (incomingIts.length === 0) {
            turns.set(h.id, cur.user ? cur : { ...cur, user: h.user })
          } else {
            // 幂等重放（每帧 history_replaced）：union 未产生新迭代且 user 已就位
            // ⇒ 复用原 Turn 对象（零重建 —— 否则 derive 的行 memo + TurnBody 的
            // iterations memo 被逐帧击穿，代价 O(turn 迭代数)）。
            const mergedIts = reuseIfSame(
              mergeIterations(incomingIts, cur.phase.data.iterations),
              cur.phase.data.iterations,
            )
            // 2026-10-02 P0 修复（6641c9b3 重应用）：live-wins 分支必须传播 incoming
            // 的 regionsBefore。熄屏场景：本地 live [1..300] × incoming committed
            // 窗口 [659..758]+regionsBefore=658 ⇒ union 产生洞 [301..658]，但若不
            // 传播 ⇒ data.regionsBefore 保持 undefined ⇒ regionWindow.enabled=false
            // ⇒ auto-catch-up 永不触发 ⇒ 洞永不填 ⇒ contiguous 截断在 300 ⇒ 历史
            // 冻结在熄屏时刻 + 后续迭代落在截断区外「消失」（用户两轮报告「历史迭代
            // 完全不更新，新迭代一 commit 就消失」）。取 min（本地已加载过段 ⇒ 更小
            // = 更完整 —— 与 mergeTurnData / 3.5 分支同语义）。注：上方 `if (cur)` 块
            // 里虽有同源 incRb，但那是兄弟作用域 —— 此处须自行提取。
            const incRbLive = h.phase.kind === 'committed'
              ? h.phase.payload.regionsBefore
              : h.phase.kind === 'frozen'
                ? h.phase.data.regionsBefore
                : undefined
            const curRbLive = cur.phase.data.regionsBefore
            const mergedRbLive =
              curRbLive !== undefined && incRbLive !== undefined
                ? Math.min(curRbLive, incRbLive)
                : curRbLive ?? incRbLive
            const rbChanged = mergedRbLive !== curRbLive
            if (mergedIts === cur.phase.data.iterations && !rbChanged && (cur.user || !h.user)) {
              turns.set(h.id, cur)
            } else {
              turns.set(h.id, {
                ...cur,
                user: cur.user ?? h.user,
                phase: {
                  kind: 'live',
                  data: {
                    ...cur.phase.data,
                    iterations: mergedIts as WebIteration[],
                    ...(rbChanged ? { regionsBefore: mergedRbLive } : {}),
                  },
                },
              })
            }
          }
        } else if (
          cur &&
          cur.phase.kind !== 'live' &&
          h.phase.kind === 'frozen' &&
          !hasOutput(h.phase.data)
        ) {
          // 空壳不覆盖（状态机数据保全）—— 但 user 必须嫁接（DB 权威行）。
          // 2026-09-02 user 消失实录（tenant 167343 turn 26）：切走 app →
          // turn_started(26) 丢失（SSE 断连窗口）→ SSE replay 的 lazy iteration
          // + text_final 把错误回复 commit 成 user=null 的 turn → 切回 reload
          // 的 incoming 是空壳（DB 只有 user 行——错误回复不持久化）→ 本分支
          // `turns.set(h.id, cur)` 直接保留 user=null → DB user(1408796) 被丢弃
          // → 渲染 turn-24-c → turn-26-c 直接相邻，user 无处显示。
          // 对齐 live 胜分支（cur.user ? cur : { ...cur, user: h.user }）。
          turns.set(h.id, cur.user ? cur : { ...cur, user: h.user })
        } else if (cur && cur.phase.kind !== 'live') {
          turns.set(h.id, mergeTurnData(cur, h)) // union 合并（不丢任何一侧迭代）
        } else {
          turns.set(h.id, h)
        }
      }

      // 2. 状态机独有（DB 快照缺失）—— 有数据则保留（live / committed /
      //    frozen-with-output；空壳 frozen 舍弃）。
      for (const [id, t] of s.turns) {
        if (incomingIds.has(id)) continue
        if (t.phase.kind === 'live' && ev.active === null && incomingMaxTurn > (id as number)) {
          // 已有更新回合落库且服务端无 active ⇒ 这条本地 live 必然已被越过，折叠收尾以免永久卡 busy
          if (hasOutput(t.phase.data) || t.user !== null) {
            turns.set(id, { ...t, phase: foldPhase(t.phase.data) })
          }
          continue
        }
        const keep =
          t.phase.kind === 'live' ||
          t.phase.kind === 'committed' ||
          (t.phase.kind === 'frozen' && hasOutput(t.phase.data))
        if (keep) turns.set(id, t)
      }

      // 3. activeTurn：保留下来的 live 优先；否则 hydration 的 ev.active。
      // ⚠️ 空壳占位（user-only 历史行组成的 frozen 空壳）必须升级为 live ——
      // DB 权威快照声明该 turn 正在运行；不升级则 activeTurn=null → 后续
      // stream 事件全部被丢弃（用户报告："切换或刷新后只显示 history，
      // live progress 不显示"）。
      let activeTurn: TurnID | null = null
      if (s.activeTurn !== null) {
        const t = turns.get(s.activeTurn)
        if (t && t.phase.kind === 'live') activeTurn = s.activeTurn
      }
      if (activeTurn === null && ev.active !== null) {
        const tid = ev.active.turnID
        const existing = turns.get(tid)
        if (existing && existing.phase.kind === 'live') {
          activeTurn = tid
        } else if (!existing || isHollowFrozen(existing)) {
          turns.set(tid, {
            id: tid,
            user: existing?.user ?? null,
            phase: { kind: 'live', data: ev.active.snapshot },
            requestID: existing?.requestID ?? null,
          })
          activeTurn = tid
        } else {
          // ⚠️ P0（2026-09-18 用户报告「手机端 busy 会话熄屏再打开，loading 后状态
          // 不对：明明 busy 却看不到最新进度，且再也不更新」）────────────────────
          // DB 里已有该 turn 的中间行（增量持久化的 assistant/tool 行 + 已完成迭代的
          // iteration_history）⇒ historyToReplaced 把它折成 **committed**；而服务端
          // active_progress（同一次 fetchHistory 返回的一致快照；phase ∈ {done,frozen}
          // 时 historyToReplaced 根本不会构造 ev.active，turn 结束时后端也会删掉该
          // 快照）明确声明它 **仍在跑**。旧实现只升级「无 turn / 空壳 frozen」，
          // committed（"跑了一半"的**常态**）被原样保留 ⇒ activeTurn=null：
          //   · liveProgressFromState 返回 EMPTY ⇒ 看不到 live 进度
          //   · 后续 iteration/stream 事件先被「committed 遮蔽」拦下
          //     （ev.iter 不大于已落库 maxIter 时 return s）⇒ 界面永久冻结
          // ⇒ 按服务端的权威声明升级回 live；两侧迭代 union（DB 侧可能比快照更全 ——
          // 快照与 DB 历史现在都**完整**下发，不再有任何尾部截断），
          // 同号以**快照**权威（服务端 live 比 DB 增量行新——与 3.5 同向）。
          // 对照保护（本文件 P0 测试「没有 active 快照时 committed 不得被复活」）：
          // 只有在 ev.active 指向该 turn 时才升级，真结束的 turn 不受影响。
          const dbIters = existing.phase.kind === 'committed'
            ? existing.phase.payload.iterations
            : existing.phase.data.iterations
          const dbContent = existing.phase.kind === 'committed'
            ? existing.phase.payload.content
            : existing.phase.data.content
          const snap = ev.active.snapshot
          turns.set(tid, {
            ...existing,
            phase: {
              kind: 'live',
              data: {
                ...snap,
                content: nonEmptyStr(snap.content) ?? dbContent,
                iterations: mergeIterations(dbIters, snap.iterations),
              },
            },
          })
          activeTurn = tid
        }
      }

      // 3.5 ev.active 与已保留的 live turn 同 ID → 快照数据 union 进 live
      // （切换会话竞态修复）：切换后 SSE delta 先到（lazy 采纳，push 协议每事件
      // 只携带【新完成】的 0-1 个迭代），fetchHistory 的 active_progress 快照
      // 携带【完整】iterationHistory —— live 胜出时必须吸收快照迭代，否则
      // 最新 turn 只渲染切换后的最后一两个 live iter（用户报告："切换会话有
      // 概率最新 turn 只渲染最后一两个 live iter"）。
      // I4：mergeIterations union 只增（同号快照权威覆盖 —— 已完成迭代以
      // 服务端为权威）。流式字段 live 非空优先（SSE 比快照新）。
      if (ev.active !== null && activeTurn !== null && activeTurn === ev.active.turnID) {
        const t = turns.get(activeTurn)
        if (t && t.phase.kind === 'live') {
          const snap = ev.active.snapshot
          const d = t.phase.data
          // 工具相变不变量（streamingTools ∩ activeTools = ∅，与 reduce 的
          // stream/iteration case 同语义）：合并两侧数据新鲜度不同 —— 保留
          // live 的 stale streamingTools（切 tab 断连丢了清除它的结构化事件）
          // + 快照的 activeTools（running）→ 同一工具双渲染（用户实录：切 tab
          // 后 task_wait 一个 generating pill + 一个 running pill）。同名
          // generating 条目在 activeTools 声明 running 时即过期 —— 合并结果
          // 强制过滤；不同名条目各自独立（Read generating + Shell running 共存）。
          // ⛔ 同键状态**只升不降**（陈旧快照的 `pending` 不得把已 `running` 的打回排队）——
          // 与 `reduce` 的 stream/iteration case 同一判据（`mergeActiveStatus` 头注）。
          const mergedActiveTools = mergeActiveStatus(
            snap.activeTools,
            d.activeTools.length > 0 ? d.activeTools : snap.activeTools,
          ) as WebToolProgress[]
          const mergedStreamingTools = filterIfNeeded(
            d.streamingTools.length > 0 ? d.streamingTools : snap.streamingTools,
            (t2) => !mergedActiveTools.some((a) => a.name === t2.name),
          )
          // 幂等重放（每帧 history_replaced）：逐字段都无变化 ⇒ 不重建（保住
          // Turn / iterations / 工具数组引用 —— 渲染层 memo 依赖它们）。
          const mergedIterations = reuseIfSame(mergeIterations(d.iterations, snap.iterations), d.iterations)
          const mergedIter = d.iter > snap.iter ? d.iter : snap.iter
          const mergedContent = d.content !== '' ? d.content : snap.content
          const mergedReasoning = d.reasoning !== '' ? d.reasoning : snap.reasoning
          const mergedGenui = d.genui !== '' ? d.genui : snap.genui
          const mergedTodos = d.todos.length > 0 ? d.todos : snap.todos
          const mergedSubAgents = d.subAgents.length > 0 ? d.subAgents : snap.subAgents
          const mergedTokenUsage = d.tokenUsage ?? snap.tokenUsage
          // 区域窗口声明（2026-10-02 P0 复现实证的透传遗漏点）：快照的 regions_before
          // 是服务端对该 turn 折叠窗口的权威声明（熄屏恢复 resync 路径必带）；本地值
          // 可能来自更早的段加载（更小 = 更完整）。取 min（与 mergeTurnData 同语义）。
          const mergedRegionsBefore =
            d.regionsBefore !== undefined && snap.regionsBefore !== undefined
              ? Math.min(d.regionsBefore, snap.regionsBefore)
              : d.regionsBefore ?? snap.regionsBefore
          const unchanged =
            mergedIterations === d.iterations &&
            mergedActiveTools === d.activeTools &&
            mergedStreamingTools === d.streamingTools &&
            mergedIter === d.iter &&
            mergedContent === d.content &&
            mergedReasoning === d.reasoning &&
            mergedGenui === d.genui &&
            mergedTodos === d.todos &&
            mergedSubAgents === d.subAgents &&
            mergedTokenUsage === d.tokenUsage &&
            mergedRegionsBefore === d.regionsBefore
          if (!unchanged) {
            turns.set(activeTurn, {
              ...t,
              phase: {
                kind: 'live',
                data: {
                  ...d,
                  iter: mergedIter,
                  content: mergedContent,
                  reasoning: mergedReasoning,
                  iterations: mergedIterations as WebIteration[],
                  activeTools: mergedActiveTools as WebToolProgress[],
                  streamingTools: mergedStreamingTools as WebToolProgress[],
                  genui: mergedGenui,
                  todos: mergedTodos as TodoItem[],
                  subAgents: mergedSubAgents as WebSubAgentProgress[],
                  tokenUsage: mergedTokenUsage,
                  regionsBefore: mergedRegionsBefore,
                },
              },
            })
          }
        }
      }

      // 4. lastSeq：保留了 active turn 时维持 per-run seq 连续性（否则重放检测
      //    基准丢失）。无 active 时用事件携带值。
      const lastSeq = activeTurn !== null ? s.lastSeq : ev.lastSeq

      // 5. pendingUsers：已被合并 turns 绑定的（turnHint/requestID 命中）剔除。
      // ⛔ 用户 2026-10-21 真机 P0（截图）：回复已经渲染，user 气泡却永久挂着「发送中…」，
      //   而且**同一条消息出现两次**（DB 行 + 乐观行）。根因：乐观行（`pendingUsers`）
      //   只按 `requestID` / `turnHint` 退役，而**权威快照**里的 DB user 行这两个字段都没有
      //   ⇒ 快照到达后乐观行**永远留在 pending**（`sending:true` 不结算 + 渲染成重复气泡）。
      //   `history_replaced` 是**持久化权威**：快照里已经有**内容相同**的 user 消息 ⇒ 那条
      //   乐观行已经落地 ⇒ 必须退役（`sending` 随之消失，也不会重复渲染）。
      //   只处理 `!queued`（排队行本来就不在 DB 快照里，仍必须留在队列）；
      //   用**计数配对**（incoming 有多少条同内容就退役多少条），避免同文多条时误删。
      const incomingUserCount: Map<string, number> = new Map<string, number>()
      // ⛔ 审计确证（F7）：此前遍历的是**合并后**的 `turns`（含状态机里尚未落库的本地 live turn）
      //   ⇒ 连发两条同内容时，第二条 pending 会被"本地数据"当成"快照里已有"而退役 ⇒ 气泡消失。
      //   权威证据必须只来自**本次快照** `ev.turns`。
      for (const t of ev.turns) {
        if (t.user !== null && !t.user.isNotification) {
          const k: string = t.user.content
          incomingUserCount.set(k, (incomingUserCount.get(k) !== undefined ? incomingUserCount.get(k) as number : 0) + 1)
        }
      }
      for (const l of ev.legacy) {
        if (l.role === 'user') {
          const k: string = l.content
          incomingUserCount.set(k, (incomingUserCount.get(k) !== undefined ? incomingUserCount.get(k) as number : 0) + 1)
        }
      }
      // ⛔ 审计确证（state-gate-7-6 C4）：**内容相等不能当身份**。「继续」「好」「再试一次」
      //   这类短语会与会话里**已有**的 user 消息逐字相同 ⇒ 只按内容配对会把刚发出的气泡误退役
      //   （用户看到"消息闪一下又出现"）。⇒ 只有"快照里**最新那条** user 消息"与本次内容相同，
      //   才允许作为落地证据（我们刚发的消息必然是最新的那条）；身份主判据仍是 requestID/dbID。
      let newestUserContent: string = ''
      let hasNewestUser: boolean = false
      for (const t of ev.turns) {
        if (t.user !== null && !t.user.isNotification) {
          newestUserContent = t.user.content
          hasNewestUser = true
        }
      }
      for (const l of ev.legacy) {
        if (l.role === 'user') {
          newestUserContent = l.content
          hasNewestUser = true
        }
      }
      const pendingUsers = s.pendingUsers.filter((u) => {
        // ⛔ 身份优先（state-gate-12-8 机器抓到 I6）：**同一个 id** 已经在某个 turn 里绑定
        //   ⇒ 这条 pending 就是那只 user 行的旧副本（同一行只有一个家）⇒ 必须退役。
        //   这条是"按内容退役"（下面那条）之外的身份判据：内容相同 ≠ 同一行。
        for (const t of turns.values()) {
          if (t.user !== null && t.user.id === u.id) {
            return false
          }
        }
        if (u.turnHint !== undefined && turns.has(turnID(u.turnHint))) return false
        if (u.requestID !== null && [...turns.values()].some((t) => t.user?.requestID === u.requestID)) return false
        // 权威快照里已有同内容 user 消息 ⇒ 该乐观行已落地（计数配对）
        // ⛔ 2026-10-21：这里**允许**退役仍在 `sending` 的行 —— 权威快照里出现同内容 user
        //   行 = 服务端库里已有这条消息 = 送达证据（`send_state_settle` §E 的判据）。
        //   计数配对（`incomingUserCount`）保证退役条数不超过快照里实际存在的条数；
        //   同 id 的行由上面的**身份判据**优先退役（内容相同 ≠ 同一行）。
        if (!u.queued) {
          const n: number = incomingUserCount.get(u.content) !== undefined
            ? incomingUserCount.get(u.content) as number : 0
          if (n > 0 && hasNewestUser && u.content === newestUserContent) {
            incomingUserCount.set(u.content, n - 1)
            return false
          }
        }
        return true
      })

      // legacy 合并（不替换）：旧 legacy 消息不在新快照里也保留 —— tab 切换 →
      // SSE 重连 → reload → fetchHistory 可能返回更短的 legacy（分页窗口不含旧消息
      // / DB 压缩移除旧消息）。直接替换会丢失旧消息（用户报告 msg 消失）。
      // 同 id 消息以 incoming 为权威（DB 是持久化权威）。
      //
      // 乱序 + 脏行修复（xbotgh CR）：
      // 1. 脏行清理：旧行 dbID >= 新窗口最小 dbID 且不在 incoming 中 → 已被 DB
      //    删除（rewind/压缩——fetchHistory 窗口是"最新 N 条"，不会跳过中间消息，
      //    窗口内不存在的行唯一解释是被删）→ 剔除。dbID < minDb 的旧行保留
      //    （窗口外，分页缩短不是删除）。空窗口（ev.legacy=[]）不清理——
      //    空可能是 fetchHistory 异常/首开返回（非删除语义），保留旧行
      //    （"tab 缓存 msg 消失"的既有防线）。
      // 2. 乱序：Map.values() 按插入序返回（旧 state 行在前、新窗口消息 append
      //    尾部）—— 窗口扩大（回翻页/loadMore，含更旧消息）时新旧行错位，
      //    时间线错乱。合并后按 dbID 排序（DB 自增 id = 时间线顺序）。
      const legacyById = new Map(s.legacy.map((l) => [l.id, l]))
      if (ev.legacy.length > 0) {
        const minDb = Math.min(...ev.legacy.map((l) => l.dbID ?? Infinity))
        for (const [id, l] of legacyById) {
          if (l.dbID !== undefined && l.dbID >= minDb && !ev.legacy.some((e) => e.id === id)) {
            legacyById.delete(id)
          }
        }
      }
      for (const l of ev.legacy) legacyById.set(l.id, l)
      const legacy = [...legacyById.values()].sort((a, b) => (a.dbID ?? 0) - (b.dbID ?? 0))
      // ⛔ 用户 2026-10-21（「严格区分空值和无值」「不能有任何闪烁/频繁状态变化」）：
      //   两个方向都必须对，判据是**快照是否可能比本地旧**（不是"空/非空"）：
      //     · **有 live turn**（回合在跑）⇒ 本地 todos 一定比 DB 快照新（todo_write 刚落库，
      //       快照还是旧的）⇒ **保留本地**（否则面板会闪回旧列表，既有 REPRO 用例钉住这点）；
      //     · **无 live turn**（idle/刚打开会话）⇒ 快照即权威 ⇒ **明确携带就以它为准**
      //       （`[]` = 服务端清空，`todosAuthoritative !== false`）；**未携带**才保留本地。
      // ⛔ 确证-1：用"真在飞"（live && streaming），不是 `activeTurn === null`。
      // ⛔ 审计确证（state-final-5 F5）：这里必须用**本次合并后**的 `activeTurn`/`turns`
      //   （`ev.active` 可能在本帧新建一个 live turn），而不是旧的 `s` —— 否则"先订阅后拉历史"
      //   （`store.ets` 的顺序）会让**旧 HTTP 快照覆盖刚到的 SSE 新值**（切回运行中会话时
      //   goal/todos 闪一下旧值再跳回）。
      const mergedLive = activeTurn !== null ? turns.get(activeTurn) : undefined
      const mergedRunning: boolean = mergedLive !== undefined && mergedLive.phase.kind === 'live'
        && mergedLive.phase.data.streaming === true
      const snapshotIsAuthoritative: boolean = !mergedRunning && ev.todosAuthoritative !== false
      const todos = snapshotIsAuthoritative ? ev.todos : s.todos

      // 幂等回放短路：逐项恒等（turns 每个 Turn 对象 / legacy / pendingUsers 元素
      // 引用 + activeTurn/lastSeq/todos）⇒ 返回原 state。
      // 每帧 history_replaced（useChatMessages 的 store 每帧 notify → setMessages
      // → historyMessages 换引用 → 本 case）在历史未变时必须是**零通知零渲染**的
      // no-op —— 否则每次重放都重建全部 Turn，击穿 derive/MessageItem 的行 memo，
      // 流式帧代价变成 O(全会话迭代数)。判定只用引用比较（不做语义比较 ——
      // 漏判会吞掉真实更新）。
      // ⛔ 「live 明显领先于已持有窗口」（P0 2026-10-15 用户实录：切回多迭代会话 ⇒ 历史停在
      //    1000 而实际最新 2000；live 合成块显示在 1000 之后；turn 结束又只剩 1-1000）。
      //    本路径就是那个触发点 —— 脱节在**合并内部**形成（权威快照/本地窗口各带一段），
      //    **没有任何事件会带出迭代号跳跃** ⇒ 事件路径的 lostIterGapSig 恒不触发。
      let liveAhead = ''
      if (activeTurn !== null) {
        const at = turns.get(activeTurn)
        if (at && at.phase.kind === 'live') liveAhead = liveAheadGapSig(at.id, at.phase.data)
      }
      // ⛔ history_replaced 是权威快照：必须用它校准会话 running。
      //    旧实现 `sessionRunning: s.sessionRunning` 会把「重连前的幽灵 busy」原样
      //    保留 ⇒ 即使 resync 真的调用了 /api/history，消息行更新了，页面仍因
      //    sessionRunning=true 一直画「思考中」（用户 2026-10-20 截图）。
      //    只有快照带 active，或本地仍有真正 live turn，才算 running。
      // ⛔ 审计确证（state-final-3 Z1）：此处判据不含 `streaming`，而权威 idle **有意保留**
      //   `activeTurn`（只把 streaming 置 false）⇒ 权威 idle 已到、`text_final` 未到的窗口里，
      //   **任何一次历史重载**（send-ack-sync / 回前台 / 探针 / gap）都会把 running 重新打开
      //   ⇒ 输入框从「发送」变回 cancel +「思考中」，形成约 30s 周期的 busy 抽搐。
      //   必须与 `liveRunningIn()`/`store.hasLiveTurn()` 同源（live **且** streaming）。
      let hasLiveTurn: boolean = false;
      if (activeTurn !== null) {
        const at = turns.get(activeTurn)
        hasLiveTurn = at !== undefined && at.phase.kind === 'live'
          && at.phase.data.streaming === true;
      }
      // ⛔ 2026-10-21（state-gate-10-9 对照 web 权威确证）：历史快照**不得**在"回合进行中"
      //   降级 busy。`hasLiveTurn` 要求 `streaming === true`，而权威 idle **有意保留**
      //   `activeTurn` 只把 streaming 置 false ⇒ 那条窗口里任何一次重载（ack 对账/回前台/
      //   探针/gap）都会把 running 打成 false ⇒ 输入框「停止」→「发送」、占位符消失，
      //   下一帧又被活动事件拉回 ⇒ **busy 抽搐**（若 `text_final` 丢失则该回合永久半死：
      //   live + busy=false + 永不 commit）。
      //   web `reduce.ts:1729-1731` 的历史快照对 busy **零写入**；本仓需要"清幽灵 busy"这条
      //   能力，因此保留降级、只加硬条件：**只有"没有活动轮次"时才允许降级**。
      const authoritativeRunning: boolean =
        ev.active !== null || hasLiveTurn || (s.sessionRunning && activeTurn !== null);

      if (
        sameTurnMap(turns, s.turns) &&
        sameItems(legacy, s.legacy) &&
        sameItems(pendingUsers, s.pendingUsers) &&
        activeTurn === s.activeTurn &&
        lastSeq === s.lastSeq &&
        authoritativeRunning === s.sessionRunning &&
        sameTodos(todos, s.todos) &&
        // ⛔ 审计确证（C2）：短路漏比 `goal`/`standalone` ⇒ 目标更新/清除会被静默吞掉。
        //   且必须用**结构**等价比（快照每帧新建对象，引用比较恒不成立 ⇒ 白重建整表）。
        (ev.goal === undefined || sameGoal(ev.goal, s.goal))
        && sameItems(ev.standalone ?? s.standalone, s.standalone) &&
        // 「无法追赶的 gap」形状变化时必须返回新 state（否则 gapReloadToken 的自增被
        // 短路吞掉，面板拿不到"重载该会话"的信号）。
        gapSig === s.unreachableGapSig &&
        // 同一条纪律：live 领先形状变化时也必须返回新 state。
        liveAhead === s.liveAheadGapSig
      ) {
        return s
      }

      // ⛔ 这里【绝不】"提升 turn 为 live"（我上一版的回归）：DB 还原的 turn 走
      // `commitViaFold`（integrate.ts:94），"未 finalize"判据对它恒成立 ⇒ 每次切
      // 会话都会把**已结束**的 turn 伪装成 live（composer 幽灵 busy + 占位符被
      // 抑制 ⇒ 「cancel + 看不到进行中信号」）。live-ness 只由真实信号决定：
      // 服务端权威快照 `ev.active`（仅当它指向该 turn 时恢复 live，见上文 step 3）
      // + 事件路径（stream/iteration 的遮蔽解除）。切片时的可视保障由渲染层的
      // 占位符承担（MessageList 的 tailShowsIndicator）。
      return {
        chatID: s.chatID, turns, legacy, activeTurn, lastSeq,
        // ⛔ 审计确证（F6）：`busy` 与 `sessionRunning` 是**同一事实**的两个字段，旧实现
        //   在 `authoritativeRunning=false` 时把 busy 写 false、却把 sessionRunning 写成
        //   `s.sessionRunning || authoritativeRunning`（可能 true）⇒ 造出 `busy=false ∧ running=true`
        //   ⇒ 之后权威 busy 事件被幂等键（用 sessionRunning）吞掉。两者必须同值。
        // ⛔ 审计确证（state-gate-7-6 C1）：`busy` 与 `sessionRunning` 是**同一事实**，必须同值。
        //   旧实现这里是 `s.sessionRunning || authoritativeRunning`，而下方 `sessionRunning:
        //   authoritativeRunning` ⇒ 会造出 `busy=true ∧ sessionRunning=false`（自相矛盾，且正是
        //   "两个字段分叉"的病灶）。⇒ 两者都取**同一个**权威值。
        busy: authoritativeRunning,
        pendingUsers, queue: s.queue, todos,
        // goal 同一条"快照可能比本地旧"判据：无 live turn 时才采信快照的三态
        // （undefined = 未携带/保留；null = 显式清除；对象 = 覆盖）。
        goal: (!mergedRunning && ev.goal !== undefined) ? ev.goal : s.goal,
        // ⛔ 用户 2026-10-21 规则（原话）：「busy 变 IDLE 必须是**收到了一个没有 toolcall 的
        //   迭代**，或者**后端告诉你它 idle**；别的任何情况都不能让 busy 变 IDLE」。
        //   历史快照是"某一刻的 DB 视图"，**滞后**于 SSE（turn 正在跑时 DB 还没有 assistant 行）
        //   ⇒ 它只能**打开** running（快照里有 active turn），**绝不能**关掉（否则流式期
        //   每次 reload/重连都闪一下 idle，再被下一帧 SSE 拉回 busy ⇒ busy/idle 抽搐）。
        // ⛔ 审计确证（state-check-10 C1）：这里曾是**单调 OR**（`|| s.sessionRunning`）⇒
        //   数学上不可收敛（`true || x = true`）：一旦丢了 `text_final`/`session(idle)`，
        //   幽灵 busy 永远关不掉，而看门狗每 30s 重载一次也只会再走这条 OR ⇒ 永久「思考中」。
        //   快照是**本会话**的权威：没有 active 快照、且本地没有 live **且 streaming** 的 turn
        //   ⇒ 会话确实不在跑 ⇒ 必须允许**关闭**（`hasLiveTurn` 已要求 streaming，见 Z1）。
        sessionRunning: authoritativeRunning,
        // 命令行（`!cmd`）落库行：事件带 standalone 时**采纳**它（刷新后状态是空的，
        // DB 权威行必须进渲染）；事件未带（手写事件/旧路径）则保留现有。
        standalone: ev.standalone ?? s.standalone,
        // ⛔ 出现**无法追赶的 gap**（本地洞在权威窗口之外 ⇒ 永久断裂）⇒ 自增触发面板
        // **重新加载该会话**（丢弃带洞的本地窗口 + 权威重载 + loading 屏）。同一缺口形状
        // 只自增一次 ⇒ 不可能造成重载循环；形状消失后再出现会重新触发。
        // 「live 领先」脱节走**同一条出口**（用户定向："直接清除 memo 重新拉 api 加载会话"）。
        gapReloadToken:
          (gapSig !== '' && gapSig !== s.unreachableGapSig) ||
          (liveAhead !== '' && liveAhead !== s.liveAheadGapSig)
            ? s.gapReloadToken + 1
            : s.gapReloadToken,
        unreachableGapSig: gapSig,
        // 与 web 逐字同源：总是写回**当前形状**（'' = 已补齐 ⇒ 清空，允许日后再报）。
        liveAheadGapSig: liveAhead,
        // SSE 增量路径的丢失洞签名（iteration/stream case 写入）在权威窗口到达时
        // 随状态一起传播（未被 reset 打断的 reload 链路里保持去重语义）。
        lostIterGapSig: s.lostIterGapSig,
      }
    }

    // ── iterations_loaded：区域段 / 迭代详情到达 —— union 并入目标 turn ──
    // 两条端点共用（`POST /api/regions` 段 / `POST /api/iteration_detail` 详情）：
    //   · 区域段：轻字段形态的整段（段边界对齐展示区域 ⇒ 永不劈开工具组），
    //     `regionsBefore` = 仍剩更早区域数（权威覆盖）。
    //   · 详情：单个**完整**迭代（hydrate 浮层），`regionsBefore` 缺省 = 不动。
    //
    // ⛔ 与 `text_final` 的 committed 增量分支同族（reuseIfSame + 幂等短路），但
    // **绝不触碰** activeTurn / lastSeq / busy / gapReloadToken / unreachableGapSig /
    // sessionRunning —— 区域段是服务端**显式声明的可取回窗口**，不是 gap：它的到达
    // 只能让本地窗口更完整。碰这些字段 = 让一次上滚加载伪造出「turn 结束/live 切换/
    // 会话重载」的语义（用户会看到 loading 屏 / 打字机中断）。
    case 'iterations_loaded': {
      // turnID 缺失/0 ⇒ 回退 activeTurn（与 stream/iteration/phase_done 同规则）。
      const target = ev.turnID > 0 ? turnID(ev.turnID) : s.activeTurn
      if (target === null) return s
      const t = s.turns.get(target)
      // turn 不存在 ⇒ 静默丢弃（服务端权威下发段时 turn 必在 —— DB 里有该 turn 的
      // 行才会被请求；miss 说明是脏数据/跨会话串扰，不得凭空造 turn）。
      if (!t) return s
      // 三态 union：committed 读 payload.iterations，live/frozen 读 data.iterations。
      const existing = t.phase.kind === 'committed' ? t.phase.payload.iterations : t.phase.data.iterations
      const merged = reuseIfSame(mergeIterations(existing, ev.iterations), existing)
      // regionsBefore 三态（与 optTodos/optGoal 的「缺省=不覆盖」同语义）：
      // undefined = 事件未携带（详情端点）⇒ 保留现值；数字 = 权威覆盖。
      // regionsBefore 只存在于 committed payload（live/frozen 无该字段 —— 区域计数
      // 是**历史行**概念，live turn 的迭代不经区域窗口）。
      const rb = ev.regionsBefore
      const curRb = t.phase.kind === 'committed' ? t.phase.payload.regionsBefore : undefined
      if (merged === existing && (rb === undefined || rb === curRb)) return s // 幂等：原 state 引用
      const turns = new Map(s.turns)
      if (t.phase.kind === 'committed') {
        const payload = {
          ...t.phase.payload,
          iterations: merged,
          ...(rb !== undefined ? { regionsBefore: rb } : {}),
        } as typeof t.phase.payload
        turns.set(target, { ...t, phase: { kind: 'committed', payload } })
      } else {
        // live/frozen 分支：段到达后同样更新窗口声明（regionsBefore 显式携带时权威
        // 覆盖——服务端按 beforeIter 计算的「该点以上剩余区域数」比本地旧值准确）。
        turns.set(target, {
          ...t,
          phase: {
            ...t.phase,
            data: {
              ...t.phase.data,
              iterations: merged,
              ...(rb !== undefined ? { regionsBefore: rb } : {}),
            },
          },
        })
      }
      return { ...s, turns }
    }

    // ── user_sent：乐观行入 pending 队列 ──
    case 'user_sent': {
      return { ...s, pendingUsers: [...s.pendingUsers, ev.row] }
    }

    // ── user_echo：后端权威回显（带 turn_id）。已绑定同 request -> 幂等；
    //     turn 已存在但 user 空 -> 挂 user；否则入 pending（turnHint 绑定）。 ──
    // ⚠️ 核心修复（双 user 行 + 双思考中）：user_echo 是"同一条 user 消息的
    //    权威回显"，绝不产生【第二条】渲染行 —— 渲染源是状态机 pendingUsers
    //    （user_sent 直通）+ turns[].user（turn_started/echo 绑定）。当
    //    turn_started 已把乐观 user（requestID=R）绑定进 turn 后，迟到且同 R
    //    的 user_echo 若被追加进 pendingUsers，会与 turn.user 构成同消息两行
    //    （Bug：用户看到 user msg + 思考中 完整复制两份）。幂等规则：
    //      - 同 R 已在 turn.user       → 返回不变（权威回显，零副作用）
    //      - 同 R 已在 pendingUsers     → 就地用 echo 替换（清 sending、收敛），不新增（仍一行）
    case 'user_echo': {
      // ① 幂等：同 R 已在 turn.user（turn_started 已绑定乐观行）→ 权威回显，
      //    零副作用返回（绝不再产生第二行 —— 双 user+双思考中根治）。
      if (ev.row.requestID !== null) {
        for (const t of s.turns.values()) {
          if (t.user && t.user.requestID === ev.row.requestID) return s
        }
        // ② pending 已有同 R 行（乐观 user_sent / 更早 echo）：就地用 echo
        // 权威字段替换（清 sending、回填 turnHint/turn 归属），不新增行 ——
        // 仍保持单行（echo 取代乐观语义，历史的 append 副本在此收敛）。
        const existingIdx = s.pendingUsers.findIndex((u) => u.requestID === ev.row.requestID)
        if (existingIdx >= 0) {
          const pendingUsers = s.pendingUsers.slice()
          pendingUsers[existingIdx] = { ...pendingUsers[existingIdx], ...ev.row, id: pendingUsers[existingIdx].id }
          return { ...s, pendingUsers }
        }
      }
      // ③ hint 指向未绑定 turn → 直接挂 user。
      // ③b activeTurn 兜底（2026-09-02 cron user 消失实录，tenant 166286 turn
      // 1030/1031）：turn_started 丢失（tab 后台 SSE 节流——连接不断，无 resync/
      // reload）→ iteration lazy 采纳（activeTurn 的 user=null）→ inject_user echo
      // 到达（WSMessage 四字段无 turn_id → turnHint=undefined → ③ 不命中）→ ③.5
      // 内容幂等误杀（turns 里旧 turn 的同内容 notif user 匹配——cron 每分钟同
      // 内容通知，1029/1030 的 notif user 挡住 1031 的 echo）→ user 永缺（DOM：
      // turn-1030-c 与 turn-1031-c 相邻无 user 行，DB 铁证 user 行存在）。
      // 修复：echo 无 turnHint 时挂 active turn 的空 user 槽（lazy 采纳的
      // activeTurn 是权威归属——turn 进行中），在 ③.5 误杀之前恢复。
      const hint = ev.row.turnHint
      if (hint !== undefined) {
        const tid = turnID(hint)
        const t = s.turns.get(tid)
        if (t && t.user === null) {
          return withTurn(s, tid, (tt) => ({ ...tt, user: ev.row }))
        }
      } else if (s.activeTurn !== null) {
        const t = s.turns.get(s.activeTurn)
        if (t && t.user === null && !ev.row.isNotification) {
          return withTurn(s, s.activeTurn, (tt) => ({ ...tt, user: ev.row }))
        }
      }
      // ③.5 notification echo 内容幂等（同一通知双行根治）：turn_started(notification)
      //    已用 turn_start.content 构造 notif user 行后，后端 InjectUserMessage 的
      //    inject_user echo 后到 —— web.go 的 WSMessage 只有 Type/TS/ChatID/Content
      //    （无 request_id/turn_id/is_notification）→ ①②③ 全不命中 → ④ 无条件
      //    append → 同一通知渲染两行（turn.user 的 notif-${turnID} 行 + 沉底 echo 行）。
      //    幂等锚点在 turns/pending 侧的 isNotification 行（echo 侧无归属标记可匹配）：
      //    已存在 isNotification 且 content 相同的 user 行 → 同一逻辑消息，丢弃 echo。
      //    echo 自带 requestID/turnHint 的正常路径（①②③）不受影响。
      if (
        ev.row.isNotification ||
        [...s.turns.values()].some((t) => t.user?.isNotification === true && t.user.content === ev.row.content)
      ) {
        if (
          [...s.turns.values()].some((t) => t.user?.isNotification === true && t.user.content === ev.row.content) ||
          s.pendingUsers.some((u) => u.isNotification && u.content === ev.row.content)
        ) {
          return s
        }
      }
      // ④ 全新 user（无未绑定 pending）→ 入 pending（turnHint 后续绑定）。
      return { ...s, pendingUsers: [...s.pendingUsers, ev.row] }
    }

    // ── user_ack：REST 发送成功 —— 清 sending、回填服务端信息 ──
    // v3 staging-tray: queued=true → 从 pendingUsers 移除（排队消息不进主 view，
    // 只在 StagingTray 显示；turn_started 时从 content 构造 user 行）。
    case 'user_ack': {
      const dbID = ev.dbID > 0 ? ev.dbID : undefined
      const idx = s.pendingUsers.findIndex((u) => u.requestID === ev.requestID)
      if (idx >= 0) {
        // 命令（`!cmd`/slash；REST 响应的**显式** `command` 标记）**没有 turn 生命周期**：
        // 它永远等不到 turn_started，若留在 pendingUsers 就会固定沉底、且渲染在自己输出
        // **之后**（用户报告：「所有 !cmd 内容（包括输入和输出）固定挂在会话底部」）。
        // 移入 standalone 段并记录锚点（到达时已知的最大 turn id）——`sortTurnKey` 据此
        // 把它插回原位；turnID 保持 0 ⇒ 虚拟键回落 row.id（不与 turn 行撞键）。
        // 有 turn_id 的命令（有状态命令走串行队列）不受影响：正常绑定到它的 turn。
        if (ev.command === true && !ev.turnHint) {
          const row = s.pendingUsers[idx]
          return {
            ...s,
            pendingUsers: s.pendingUsers.filter((_, i) => i !== idx),
            standalone: [...s.standalone, {
              id: row.id,
              role: 'user',
              content: row.content,
              iterations: [],
              timestamp: row.timestamp,
              dbID,
              standalone: true,
              anchorTurnID: lastTurnIDOf(s),
            }],
          }
        }
        // queued → 撤出消息流（StagingTray 是唯一渲染面）。
        if (ev.queued === true) {
          const pendingUsers = s.pendingUsers.filter((_, i) => i !== idx)
          return { ...s, pendingUsers }
        }
        // 非 queued → 正常更新（清 sending、回填 dbID/turnHint）。
        const pendingUsers = s.pendingUsers.slice()
        const u = pendingUsers[idx]
        pendingUsers[idx] = {
          ...u,
          dbID: dbID ?? u.dbID,
          sending: false,
          queued: false,
          turnHint: u.turnHint ?? ev.turnHint,
        }
        return { ...s, pendingUsers }
      }
      // 已绑定进 turn 的 user（turn_started 先于 REST 完成的时序）。
      for (const t of s.turns.values()) {
        if (t.user?.requestID === ev.requestID) {
          return withTurn(s, t.id, (tt) =>
            tt.user
              ? { ...tt, user: { ...tt.user, dbID: dbID ?? tt.user.dbID, sending: false } }
              : tt,
          )
        }
      }
      // ⛔ ack 是**权威送达证据**；requestID 可能被 user_echo/turn_started 折叠丢失
      //   （旧实现这里直接 return s ⇒ 乐观行永久「发送中」，用户 2026-10-20 实测）。
      //   FIFO 选最早仍未发送的 pending（顺序发送语义），或清掉唯一无 requestID 的 turn user。
      const fallbackPending = s.pendingUsers.findIndex((u) => u.sending)
      if (fallbackPending >= 0) {
        const pendingUsers = s.pendingUsers.slice()
        pendingUsers[fallbackPending] = { ...pendingUsers[fallbackPending], sending: false }
        return { ...s, pendingUsers }
      }
      for (const t of s.turns.values()) {
        if (t.user !== null && t.user.sending) {
          return withTurn(s, t.id, (tt) =>
            tt.user ? { ...tt, user: { ...tt.user, sending: false } } : tt,
          )
        }
      }
      return s
    }

    // ── user_fail：REST 发送失败 —— 移除乐观行 ──
    case 'user_fail': {
      const pendingUsers = s.pendingUsers.filter((u) => u.requestID !== ev.requestID)
      if (pendingUsers.length === s.pendingUsers.length) return s
      return { ...s, pendingUsers }
    }

    // ── turn_compacted：turn 内实时压缩边界事件（live/frozen/committed） ──
    case 'turn_compacted': {
      const target = ev.turnID !== null ? ev.turnID : s.activeTurn
      if (target === null) return s
      if (!s.turns.has(target)) {
        if (s.activeTurn !== null) return s
        s = lazyAdoptLive(s, target)
      }
      const t = s.turns.get(target)
      if (!t) return s
      if (t.phase.kind === 'committed') {
        const merged = mergeCompactions(t.phase.payload.compactions, [ev.compaction])
        if (merged === t.phase.payload.compactions) return s
        const payload = { ...t.phase.payload, compactions: merged } as typeof t.phase.payload
        const turns = new Map(s.turns)
        turns.set(target, { ...t, phase: { kind: 'committed', payload } })
        return { ...s, turns }
      }
      const merged = mergeCompactions(t.phase.data.compactions, [ev.compaction])
      if (merged === t.phase.data.compactions) return s
      return withTurn(s, target, (tt) =>
        tt.phase.kind === 'committed'
          ? tt
          : { ...tt, phase: { kind: tt.phase.kind, data: { ...tt.phase.data, compactions: merged } } },
      )
    }

    case 'notification_injected': {
      return s
    }

    // ── queue_state：全量替换排队消息快照（Staging Tray 数据源） ──
    case 'queue_state': {
      return { ...s, queue: ev.queue }
    }
  }
}

function settlePendingSending(s: ChatState, atTurnEnd: boolean): ChatState {
  // 调用点只有两处（turn_started / text_final），都传 `true` ⇒ 下面的"回合结束"分支是**唯一**
  // 语义。（`atTurnEnd=false` 那条 FIFO 分支从未被调用 —— 死代码，已删；`sending` 的送达证据
  // 现在只剩「ack / fail / 回合收尾」三处，见 `docs/STATE-AUDIT.md §4.6`。）
  // 回合结束：不只清 active turn，清**所有** turn 的 user.sending —— turn_started 可能
  // 早于 sending 置位，或 activeTurn 已被 idle 清掉，只清 active 会漏掉那条永久发送中。
  if (atTurnEnd) {
    let changed = false
    const turns = new Map(s.turns)
    for (const [id, t] of turns) {
      if (t.user !== null && t.user.sending) {
        turns.set(id, { ...t, user: { ...t.user, sending: false } })
        changed = true
      }
    }
    if (changed) s = { ...s, turns }
  }
  // 先清 active turn 自己的 user：turn_started 可能早于 sending 被置位，或 user_echo
  // 已经把 pending 收编进 turn，但 sending 仍为 true（用户 2026-10-18：turn 结束了
  // 气泡还永久显示「发送中」）。任何 iteration/stream/text_final/idle 都是送达证据。
  if (s.activeTurn !== null) {
    const cur = s.turns.get(s.activeTurn)
    if (cur !== undefined && cur.user !== null && cur.user.sending) {
      const turns = new Map(s.turns)
      turns.set(cur.id, { ...cur, user: { ...cur.user, sending: false } })
      s = { ...s, turns }
    }
  }
  if (s.pendingUsers.length === 0) return s
  // 回合已结束：所有未排队 pending 不可能再等 ack 才能显示；清掉发送中。
  if (s.activeTurn === null) {
    if (!atTurnEnd) return s
    return { ...s, pendingUsers: s.pendingUsers.map((u) => (u.sending ? { ...u, sending: false } : u)) }
  }
  const t = s.turns.get(s.activeTurn)
  if (t === undefined) return s
  // ⛔ 审计确证（state-final-10 C3）：本函数**清**的是"第一条"（FIFO）、这里**收编**的却是
  //   "最后一条"（反向循环）—— 同一函数两个相反顺序 ⇒ 两条同发时会把**新**消息收编成本轮
  //   user、旧消息留在 pending（顺序错乱）。送达证据是 FIFO 的：刚开始的 turn 对应最早那条。
  let idx = -1
  for (let i = 0; i < s.pendingUsers.length; i++) {
    const u = s.pendingUsers[i]
    if (u.sending && !u.queued) { idx = i; break }
  }
  if (idx < 0) return s
  if (t.user === null) {
    // turn_started 丢了/没带 requestID：第一迭代就是送达证据 ⇒ 直接收编为 turn user。
    const turns = new Map(s.turns)
    turns.set(t.id, { ...t, user: { ...s.pendingUsers[idx], sending: false } })
    return { ...s, turns, pendingUsers: s.pendingUsers.filter((_, i) => i !== idx) }
  }
  // 已有 user：只清发送中（保留排队/异常 pending 行，避免丢消息）。
  return { ...s, pendingUsers: s.pendingUsers.map((u, i) => (i === idx ? { ...u, sending: false } : u)) }
}


/** in-flight 工具折叠（"已渲染内容永不消失"）—— foldPhase（turn_started 收尸）
 * 与 text_final（权威 finalizer）共用：running/generating/pending 工具从未完成
 * （iteration_history 不含），不折则从渲染消失。
 * 标 error 折进 lastIter 迭代：已有该迭代 → 合并 tools；无 → 追加新迭代
 * （appendContent/appendReasoning 写入新迭代 —— v55 渲染 hasIterations 时不渲染
 * 顶层 content，流式文本必须存在于迭代内；text_final 传 ('','')，finalText
 * 覆盖逻辑统一处理 content）。 */
function foldInFlightToIterations(
  activeTools: readonly WebToolProgress[],
  streamingTools: readonly WebToolProgress[],
  completedTools: readonly WebToolProgress[],
  iterations: readonly WebIteration[],
  lastIter: IterNum,
  appendContent: string,
  appendReasoning: string,
): readonly WebIteration[] {
  const inFlight = [...activeTools, ...streamingTools].filter((t) =>
    t.status === 'running' || t.status === 'generating' || t.status === 'pending')
  // ⛔ P0（2026-10-21 用户实机：「task_wait 完成后从历史消失」）+ 必要条件（该迭代只有 toolcall）：
  //   旧实现只折 active/streaming，**从不折 completedTools** ⇒ 工具已经 `done`（服务端已把它
  //   移入 `completed_tools`）但对应迭代的 `iterations_delta` 还没到（或那份 delta 是完成**前**
  //   拍的快照）时，提交（text_final / 收尸）会把这条工具**直接丢掉**：
  //     · 有正文/思考的迭代 → 块还在、少一个 pill；
  //     · **只有 toolcall 的迭代 → 整块变空 → 从界面消失**（用户原话）。
  //   ⇒ 结构性规则：提交时把 live 里**所有尚未落入 iterations 的工具**按**工具自己的
  //     `iteration`** 折进去（不是一律塞 lastIter —— 被吸收的工具属于它自己的迭代）。
  //     `completed` 保持原状态（done/error），在飞的标 error（"已渲染内容永不消失"）。
  const folds: WebToolProgress[] = []
  for (let i = 0; i < completedTools.length; i++) {
    folds.push(completedTools[i])
  }
  for (let i = 0; i < inFlight.length; i++) {
    folds.push({ ...inFlight[i], status: 'error' })
  }
  if (folds.length === 0) return iterations
  const arr = [...iterations]
  for (let i = 0; i < folds.length; i++) {
    const t = folds[i]
    const owner: number = typeof t.iteration === 'number' && t.iteration > 0 ? t.iteration : lastIter
    // ⛔ **盖号**（T5-c：块内工具号 == 块号）：服务端 `completed_tools` 的终态条目可缺
    //   `iteration`（`omitempty`）；不盖号时它落进块后仍是无号工具 ⇒ 渲染层"缺号 ⇒ 归属
    //   当前迭代"的判据只能靠**当前迭代号**兜（2026-10-21 用户真机：busy→idle 后最后一个
    //   工具画两次）。在**唯一的折叠入口**把归属固定成 `owner`，块内数据自此自洽。
    const stamped: WebToolProgress = { ...t, iteration: owner as IterNum }
    const idx = arr.findIndex((it) => it.iteration === owner)
    if (idx >= 0) {
      const has = arr[idx].tools.some((x) => sameToolKey(x, stamped))
      if (has) continue
      arr[idx] = {
        ...arr[idx],
        tools: [...arr[idx].tools, stamped],
        toolCount: (arr[idx].toolCount ?? 0) + 1,
      }
    } else {
      arr.push({
        iteration: owner,
        content: owner === lastIter ? appendContent : '',
        reasoning: owner === lastIter ? appendReasoning : '',
        tools: [stamped],
        toolCount: 1,
      })
    }
  }
  return arr
}

/** 两枚线格式工具是否同一条（callID 优先，缺失退化为 name#label）。 */
function sameToolKey(a: WebToolProgress, b: WebToolProgress): boolean {
  const ka = a.callID !== undefined && a.callID !== '' ? a.callID : `${a.name}#${a.label !== undefined ? a.label : ''}`
  const kb = b.callID !== undefined && b.callID !== '' ? b.callID : `${b.name}#${b.label !== undefined ? b.label : ''}`
  return ka === kb
}

// ─── foldPhase：live 数据 → committed/frozen（turn_started 收尸） ──

/**
 * history_replaced step1 的 union 合并：状态机 committed/frozen-with-output ×
 * incoming（DB）committed/frozen-with-output。迭代 append-only union（incoming
 * 同号权威覆盖 —— DB 是持久化权威），content 非空优先（状态机 SSE text 是权威
 * finalizer；DB 空 content 是 tool_summary 中间行）。user 嫁接（保留已有，补
 * DB 的 dbID 行）。进此函数的两侧都必有输出（空壳已在 step1 前分流），构造
 * committed 是渲染等价的安全形态。
 */
function mergeTurnData(cur: Turn, h: Turn): Turn {
  let curIts = cur.phase.kind === 'committed' ? cur.phase.payload.iterations : cur.phase.data.iterations
  // ⛔ **在飞工具折叠**（2026-10-16 用户 P0「正在执行的 tool 迭代切后台后彻底消失」）：
  //   非 committed 的 cur（live/frozen）带 `activeTools`/`streamingTools`（在飞），而 DB 侧 h
  //   **没有**它们（不在 `iteration_history`）⇒ 下面构造 committed phase 前若不把它们折进
  //   `iterations`，就**永久丢**（committed 渲染只读 iterations，不看 activeTools）。
  //   与 `foldPhase`（turn_started 收尸）**共用同一 `foldInFlightToIterations`** ⇒ 两条收尸路同语义。
  if (cur.phase.kind !== 'committed') {
    curIts = foldInFlightToIterations(
      cur.phase.data.activeTools, cur.phase.data.streamingTools, cur.phase.data.completedTools ?? [],
      curIts, cur.phase.data.iter, cur.phase.data.content, cur.phase.data.reasoning)
  }
  const incIts = h.phase.kind === 'committed' ? h.phase.payload.iterations : h.phase.data.iterations
  const curContent = cur.phase.kind === 'committed' ? cur.phase.payload.content : cur.phase.data.content
  const incContent = h.phase.kind === 'committed' ? h.phase.payload.content : h.phase.data.content
  // turn 内压缩点（迭代之间内联渲染）：DB 侧是持久化权威，本地 live→committed 的 turn
  // 没有它 ⇒ **必须吸收**，否则「压缩点到达」被并合吞掉、内联分隔永不出现（压缩触发的
  // reload 正是这条路径：本地 committed（无 compactions）× incoming committed（有））。
  // 内容相同则复用当前引用 —— 否则每帧 history_replaced 都会因新数组引用而重建整个 Turn，
  // 击穿 derive/MessageBody 的行 memo（幂等重放必须零重建）。
  const curComps = cur.phase.kind === 'committed' ? cur.phase.payload.compactions : cur.phase.data.compactions
  const incComps = h.phase.kind === 'committed' ? h.phase.payload.compactions : h.phase.data.compactions
  let compactions = curComps
  if (incComps && incComps.length > 0 && !sameCompactions(incComps, curComps)) {
    compactions = incComps
  }
  const iterations = reuseIfSame(mergeIterations(curIts, incIts), curIts)
  const content = curContent !== '' ? curContent : incContent
  // 区域窗口声明（live 闭环）：union 后本地窗口 ⊇ 服务端 reload 窗口（本地加载过的
  // 段让 regionsBefore 已被段响应更新得更小）⇒ 取 **min** 反映真实剩余；单侧有值取
  // 该侧（undefined 不压过数字）。frozen-with-output 定格的 data.regionsBefore 同源。
  const curRb = cur.phase.kind === 'committed' ? cur.phase.payload.regionsBefore : cur.phase.data.regionsBefore
  const incRb = h.phase.kind === 'committed' ? h.phase.payload.regionsBefore : h.phase.data.regionsBefore
  const regionsBefore = curRb !== undefined && incRb !== undefined ? Math.min(curRb, incRb) : curRb ?? incRb
  // 幂等重放（每帧 history_replaced）：committed 侧逐项未变 ⇒ 复用原对象。
  // （frozen→committed 是真实相变，不走此短路。）
  if (
    cur.phase.kind === 'committed' &&
    iterations === curIts &&
    content === curContent &&
    compactions === curComps &&
    (cur.user !== null || h.user === null) &&
    (cur.requestID !== null || h.requestID === null)
  ) {
    return cur
  }
  const text = nonEmptyStr(content)
  const its = nonEmptyArr(iterations)
  const phase: Turn['phase'] =
    text !== null
      ? { kind: 'committed', payload: commitViaText(text, iterations as WebIteration[], compactions, regionsBefore) }
      : its !== null
        ? { kind: 'committed', payload: commitViaFold(its, content, 0, compactions, regionsBefore) }
        : { kind: 'frozen', data: cur.phase.kind === 'frozen' ? cur.phase.data : h.phase.kind === 'frozen' ? h.phase.data : { ...EMPTY_LIVE } }
  return { id: h.id, user: cur.user ?? h.user, phase, requestID: cur.requestID ?? h.requestID }
}

function compactionTimestampSec(ts: string | undefined): number | null {
  if (!ts) return null
  const ms = Date.parse(ts)
  return Number.isFinite(ms) ? Math.floor(ms / 1000) : null
}

function sameCompaction(a: WebCompaction, b: WebCompaction): boolean {
  if (a.afterIteration !== b.afterIteration) return false
  if ((a.content ?? '') !== (b.content ?? '')) return false
  if ((a.timestamp ?? '') === (b.timestamp ?? '')) return true
  const secA = compactionTimestampSec(a.timestamp)
  const secB = compactionTimestampSec(b.timestamp)
  if (secA !== null && secB !== null) return Math.abs(secA - secB) <= 2
  return !a.timestamp || !b.timestamp
}

function mergeCompactions(
  base: readonly WebCompaction[] | undefined,
  incoming: readonly WebCompaction[] | undefined,
): readonly WebCompaction[] | undefined {
  if (!incoming || incoming.length === 0) return base
  if (!base || base.length === 0) {
    if (incoming.length <= 1) return incoming
    const deduped: WebCompaction[] = []
    for (const inc of incoming) {
      if (!deduped.some((c) => sameCompaction(c, inc))) deduped.push(inc)
    }
    return deduped.length === incoming.length ? incoming : deduped
  }
  let changed = false
  const out = [...base]
  for (const inc of incoming) {
    const exists = out.some((c) => sameCompaction(c, inc))
    if (!exists) {
      out.push(inc)
      changed = true
    }
  }
  if (!changed) return base
  out.sort((a, b) => a.afterIteration - b.afterIteration)
  return out
}

/** 压缩点内容相等（幂等重放用 —— ⛔ 不做全文字符串比较）。
 *
 * 判据只用**离散元数据**：数组长度 + 每个压缩点的 `afterIteration` + 正文长度。
 * 正文逐字比较是 O(总字数) 且违反"禁止用字符串比较内容去重"；`afterIteration`
 * 在同一 turn 内单调且每个压缩点唯一，配合长度足以判"同一份快照"。
 * 引用恒等快路径保留（同一份解析结果重放时零成本）。
 */
function sameCompactions(a?: readonly WebCompaction[], b?: readonly WebCompaction[]): boolean {
  if (a === b) return true
  const A = a ?? []
  const B = b ?? []
  if (A.length !== B.length) return false
  for (let i = 0; i < A.length; i++) {
    if (A[i].afterIteration !== B[i].afterIteration) return false
    if ((A[i].content ?? '').length !== (B[i].content ?? '').length) return false
  }
  return true
}

function foldPhase(data: LiveSnapshot): Turn['phase'] {
  // F2（Loop2）：in-flight 工具折叠 —— 与 text_final 同语义
  // （foldInFlightToIterations 共用）。收尸时 text 可能永不到达（用户发新
  // 消息触发 turn_started 收尸旧 turn），正在执行的工具（activeTools/
  // streamingTools，从未完成，不在 iteration_history）若不折进 committed 的
  // 迭代就从渲染消失。追加新迭代时 content/reasoning 写进迭代（v55 渲染
  // hasIterations 时不渲染顶层 content —— 流式文本必须存在于迭代内）。
  const iterations = foldInFlightToIterations(data.activeTools, data.streamingTools, data.completedTools ?? [], data.iterations, data.iter, data.content, data.reasoning)
  const its = nonEmptyArr(iterations)
  if (its !== null) return { kind: 'committed', payload: commitViaFold(its, data.content, 0, data.compactions, data.regionsBefore) }
  const text = nonEmptyStr(data.content)
  if (text !== null) return { kind: 'committed', payload: commitViaText(text, [], data.compactions, data.regionsBefore) }
  // 无任何产出：frozen 定格（derive 跳过空 assistant 行；user 行保留）。
  return { kind: 'frozen', data }
}

export { initialChatState }
