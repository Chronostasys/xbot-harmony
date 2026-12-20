/**
 * 状态栏的**纯格式化逻辑**（可脱机单测）。
 *
 * 为什么单独抽出：这些文案要在极窄的一行里并排显示（模型 / token 用量 / todos / goal），
 * 数字与百分比算错会直接误导用户（例如把 12.3k 的 prompt 当成上下文占用）。纯函数便于钉死。
 *
 * ── 2026-10-11 波7：修 todo 状态词汇 bug + 新增 goal 展示纯逻辑 ────────────────────
 * ⛔ **原 bug**：本文件旧版用 `status === 'completed'` / `'in_progress'` 判 todo 状态，
 *    而**服务端权威词汇是 `"pending" | "doing" | "done"`**
 *    （`xbot/tools/todo.go:15`、`xbot/protocol/events.go:19`；web 侧同 `done`/`doing`，
 *    `web/src/hooks/useTodos.ts:37-41`）⇒ 状态栏「todos N/M」**恒为 `0/N`**、
 *    `currentTodo()` **恒返回空串**（永远不显示"进行中"的那条）。
 *    修法：统一走 `core/todos.ets:todoStatusKind()`（单一口径，别再抄第二份判定）。
 * ⛔ 另有一处**跨文件**缺陷（本波只报告、未修）：`core/types.ets:369` 的 `GoalInfo` 是
 *    `{text?, status?}`，而真实数据来自 `core/chattypes.ts:9` 的 `{objective, status, summary}`
 *    （`core/normalize.ts:83-94 optGoal` 产出的就是 objective 形状）⇒ 本文件的
 *    `goalText(g)` 读 `g.text` **永远 undefined**，且 `core/store.ets:126` 的
 *    `goal` 字段**从未被赋值**（全仓 grep 无赋值点）⇒ 原生 goal 现状**完全不显示**。
 *    为绕开这个「两个同名 GoalInfo 命名碰撞」，goal 的新逻辑一律**只吃原始字符串**
 *    （`objective` / `status`），由接线方从数据源直接取串。
 */
import { GoalInfo, TodoItem, TokenUsage } from './types';
import { todoState, todoStatusKind, TODO_DONE } from './todos';
import { ctxPercentText, ctxTokensAsK } from './ctxring';

/**
 * 大数缩写 —— **委托 `core/ctxring.ets:ctxTokensAsK`**（web `ContextRing.tsx:12-16`
 * `formatTokensAsK` 的唯一移植件）。
 *
 * ⛔ 2026-10-11（WEB-PARITY §12-L）**统一口径**：本函数不再自带"第二套"格式化 ——
 *    旧实现是小写 `k` + `1.2M` 档，而 web **只有大写 `K`**（`formatTokensAsK(1234567)==='1234.6K'`、
 *    `(999)==='1K'`、`(0)==='0K'`）⇒ 同一个 token 数在环里显示 `50K`、在状态栏显示 `50.0k` 的
 *    双重口径被消除（"同一数字只留一套格式化"）。
 */
export function humanTokens(n: number): string {
  return ctxTokensAsK(n);
}

/**
 * token 用量一行：`12.3k/1.0M 1%`。
 * 拿不到真实 usage（available=false 或没有 max）时返回空串 —— **绝不估算**（项目铁律）。
 */
export function usageText(u: TokenUsage | undefined): string {
  if (u === undefined || u.available !== true) {
    return '';
  }
  const max: number = u.max_context_tokens !== undefined ? u.max_context_tokens : 0;
  const used: number = u.prompt_tokens !== undefined ? u.prompt_tokens : 0;
  if (max <= 0) {
    return '';
  }
  const pct: number = u.usage_percent !== undefined
    ? u.usage_percent
    : used * 100 / max;
  // ⛔ 2026-10-11（§12-M）：百分比**复用环的同一取整函数** `ctxPercentText`
  //    （web `ContextRing.tsx:18-20` `formatUsagePercent` 的移植件）—— 旧实现自带 1 位取整
  //    ⇒ 同一个百分比在环里 `80.444`、在状态栏 `80.4` 的两套口径被消除。
  return `${humanTokens(used)}/${humanTokens(max)} ${ctxPercentText(pct)}%`;
}

/**
 * 紧凑状态条专用用量文案（最多 1 位小数，如 `295.2K/1000K · 29.5%`），
 * 避免 `29.524%` 三位小数在窄屏状态条挤掉工作目录名。
 */
export function compactUsageText(u: TokenUsage | undefined): string {
  if (u === undefined || u.available !== true) {
    return '';
  }
  const max: number = u.max_context_tokens !== undefined ? u.max_context_tokens : 0;
  const used: number = u.prompt_tokens !== undefined ? u.prompt_tokens : 0;
  if (max <= 0) {
    return '';
  }
  const pct: number = u.usage_percent !== undefined ? u.usage_percent : used * 100 / max;
  const rounded: number = Math.round(pct * 10) / 10;
  return `${humanTokens(used)}/${humanTokens(max)} (${rounded}%)`;
}

/** 路径紧凑展示：只保留末尾项目目录名（或两级路径），避免 `/Users/bobli/...` 被截断成 `/...`。 */
export function shortCwdText(cwd: string): string {
  const raw: string = cwd.trim();
  if (raw.length === 0) {
    return '';
  }
  const clean: string = raw.length > 1 && raw.endsWith('/') ? raw.slice(0, raw.length - 1) : raw;
  const parts: string[] = clean.split('/');
  if (parts.length <= 2) {
    return clean;
  }
  const last: string = parts[parts.length - 1];
  return last.length > 0 ? last : clean;
}

/**
 * todos 进度：`3/7`（无 todo 返回空串）。
 * ⛔ 判据**只认 `done`**（服务端词汇，`tools/todo.go:15`）—— 走 `todoStatusKind` 单一口径。
 *    绝不用 truthy 判 status（web `useTodos.ts:37-39` 的 in-flight P0：`'pending'` 也是 truthy）。
 */
export function todoProgress(todos: TodoItem[] | undefined): string {
  if (todos === undefined || todos.length === 0) {
    return '';
  }
  let done: number = 0;
  for (let i = 0; i < todos.length; i++) {
    if (todoStatusKind(todos[i].status) === TODO_DONE) {
      done++;
    }
  }
  return `${done}/${todos.length}`;
}

/**
 * 当前任务的 todo 文本（无则返回空串）—— **与 Todo 面板同源**。
 *
 * ⛔ **单点判据**：直接复用 `core/todos.ets:todoState().currentText`（= 第一条**非 done**，
 *    **含 pending**）—— 这是 web 权威口径（`useTodos.ts:41` `find(t => t.status !== 'done')`）。
 *    ⚠️ 历史缺陷（H9）：旧版本函数**只认 `doing`**，而面板的 `todoState().currentText` 取
 *    "第一条非 done" ⇒ **同一会话两处显示不同**（`[pending A, doing B]` ⇒ 状态栏 'B'、面板 'A'，
 *    web 两处都是 'A'）。现统一到面板同源，两处恒等。
 *
 * 波7 修的是**词汇**：旧版判 `'in_progress'`（服务端从不发）⇒ **恒返回空串**；
 * 服务端权威词汇是 `'doing'`（`xbot/tools/todo.go:15`）—— 归一交给 `todoStatusKind`（单一口径）。
 */
export function currentTodo(todos: TodoItem[] | undefined): string {
  return todoState(todos).currentText;
}

/** goal 一行（纯文字状态前缀，无 emoji —— 设计系统 §2.8；无 goal 返回空串）。 */
export function goalText(g: GoalInfo | undefined): string {
  if (g === undefined || g.text === undefined || g.text.length === 0) {
    return '';
  }
  // ⛔ goal 完成口径**单点**：只认服务端权威值 `'completed'`（`core/chattypes.ts:11`
  //    `status: "active" | "completed"`；web `GoalBanner.tsx:37` 同）—— 与 `goalDisplay`
  //    一致。旧版把 `'done'` 也算完成 ⇒ **幽灵值**（服务端从不发）造成同文件两份口径（H6）。
  const done: boolean = g.status === 'completed';
  return `${done ? '已完成：' : '目标：'}${g.text}`;
}

// ─── Goal 横幅（web `components/agent/GoalBanner.tsx`）──────────────────────────
//
// ⛔ 只吃**原始字符串**（objective / status），**不**吃 `GoalInfo`：`core/types.ets` 与
//    `core/chattypes.ts` 各有一个同名但字段不同的 `GoalInfo`（`text` vs `objective`，
//    见文件头说明），而 ArkTS 禁结构化类型 ⇒ 用一个类型就会在另一个数据源上编译失败。
//    接线方从数据源直接取串即可绕开（`progress.goal.objective` / `.status`）。

/** goal 状态徽标：进行中（web i18n `agent.goal.inProgress`，`i18n/zh-CN.ts:299`）。 */
export const GOAL_BADGE_ACTIVE: string = '进行中';
/** goal 状态徽标：已完成（web i18n `agent.goal.completed`，`i18n/zh-CN.ts:298`）。 */
export const GOAL_BADGE_DONE: string = '已完成';

/** Goal 横幅的展示模型（web `GoalBanner.tsx` 的形态判定）。 */
export class GoalDisplay {
  /** 目标原文（**单行截断由组件做**，web `:122-128`）。 */
  objective: string = '';
  /** 已完成（web `:37` `goal.status === 'completed'`）。 */
  completed: boolean = false;
  /** 进行中（有目标且未完成 ⇒ 显示编辑入口 + 呼吸点，web `:78-85,145`）。 */
  active: boolean = false;
  /** 状态徽标文案（web `:141`）。 */
  badge: string = '';
  /** 是否应渲染整个横幅（无 objective ⇒ **零节点**）。 */
  visible: boolean = false;
}

/**
 * goal 展示模型 —— 逐条对齐 web `GoalBanner.tsx`：
 *   · `completed = status === 'completed'`（`:37`；web 只认这一个值）
 *   · 文案为空 ⇒ **不渲染**（组件据此短路，web 由父级条件挂载）
 *   · 徽标：completed ? 已完成 : 进行中（`:141`）
 */
export function goalDisplay(objective: string | undefined, status: string | undefined): GoalDisplay {
  const out: GoalDisplay = new GoalDisplay();
  const obj: string = objective !== undefined ? objective : '';
  if (obj.length === 0) {
    return out;   // visible=false
  }
  const st: string = status !== undefined ? status : '';
  out.objective = obj;
  out.completed = st === 'completed';
  out.active = !out.completed;
  out.badge = out.completed ? GOAL_BADGE_DONE : GOAL_BADGE_ACTIVE;
  out.visible = true;
  return out;
}

/**
 * goal 就地编辑的**提交判据**（web `GoalBanner.tsx:52-58`）：
 * trim 后**非空且与原值不同** ⇒ 返回新值；否则返回 `null`（= 不提交，**保留原目标**）。
 * ⛔ 空串必须拒绝：清空会让 goal 静默消失（web 用 `if (trimmed && trimmed !== objective)` 同一守卫）。
 */
export function goalEditCommit(draft: string, original: string): string | null {
  const trimmed: string = draft.trim();
  if (trimmed.length === 0 || trimmed === original) {
    return null;
  }
  return trimmed;
}

/** 已完成的目标**不可点进编辑**（web `:120` `onClick={() => !completed && setEditing(true)}`）。 */
export function goalEditable(completed: boolean): boolean {
  return !completed;
}

/** 状态栏的模型名（拿不到返回空串）。 */
export function modelText(u: TokenUsage | undefined): string {
  if (u === undefined || u.model === undefined || u.model.length === 0) {
    return '';
  }
  return u.model;
}
