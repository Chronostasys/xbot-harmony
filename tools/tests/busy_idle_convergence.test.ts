/**
 * busy_idle_convergence.test.ts —— 全场景 busy/idle 权威收敛回归测试（防永久卡 busy）。
 *
 * 复现真机 P0 截图（`karte-os`）：
 *   1. 最后一轮以 `reqerr` 失败/46m 前已结束，服务端已 idle，但前端残留：
 *      顶栏 `● 运行中…` + `215t/s · 2.2s` + 列表 `◌ 思考中…` + 输入框 `处理中 — 消息将排队…`。
 *   2. 根因组合：
 *      - `history_replaced` 对已停流/被越过的僵尸 `live` turn 永不退场（`activeTurn` 和 `streamStats` 永不清空）；
 *      - `/api/history` 返回的纯内存权威标志 `processing: false` 被客户端丢弃；
 *      - `probeActiveStall` 拿 `lastEventAtMs`（被 `history_replaced` 不断重置）判静默，且有残留 `activeTools` 时降级非权威被 `hasLiveTurn()` 永久拒绝；
 *      - `activeSnapshotCached` 把网络错误和“服务端明确 idle”混为同一个 `null`；
 *      - `computeIterStatsBadge` 未检查 `st.busy`；`checkLiveSignalStall` 在 `!hasLiveRow` 时被 legacy `liveHasContent` 屏蔽。
 */
declare const require: (m: string) => any;
declare const process: { cwd: () => string; exit: (c: number) => void };

import { probePhaseActive } from '../../entry/src/main/ets/core/liveprobe';
import { historyToReplaced, liveProgressFromState } from '../../entry/src/main/ets/core/integrate';
import { reduce } from '../../entry/src/main/ets/core/reduce';
import { invariantViolations } from '../../entry/src/main/ets/core/state_invariants';
import {
  ChatState,
  DomainEvent,
  commitViaText,
  eventSeq,
  initialChatState,
  iterNum,
  nonEmptyStr,
  turnID,
} from '../../entry/src/main/ets/core/chat_types_full';
import { ChatStore } from '../../entry/src/main/ets/core/store';
import type { ChatMessage } from '../../entry/src/main/ets/core/chattypes';

const fs = require('fs');
const path = require('path');

let pass = 0, fail = 0;
function ok(name: string, cond: boolean): void {
  if (cond) { pass++; console.log(`  ✓ ${name}`); }
  else { fail++; console.log(`  ✗ ${name}`); }
}

async function main(): Promise<void> {
  console.log('\n▶ §1 终态 phase 统一判别（liveprobe + integrate）');
  for (const ph of ['done', 'idle', 'frozen', 'error', 'failed', 'cancelled', 'canceled']) {
    ok(`probePhaseActive(${ph}) === false`, probePhaseActive(ph) === false);
    const rep = historyToReplaced([], { turn_id: 9, phase: ph, iteration: 2 });
    ok(`historyToReplaced(phase=${ph}) active === null`,
      rep.type === 'history_replaced' && rep.active === null);
  }
  ok('probePhaseActive(thinking) === true', probePhaseActive('thinking') === true);
  ok('probePhaseActive(tool_exec) === true', probePhaseActive('tool_exec') === true);
  ok('probePhaseActive(undefined) === true', probePhaseActive(undefined) === true);

  console.log('\n▶ §2 reduce.history_replaced 僵尸 live 退场与不变量');
  {
    // 2a: 本地 live turn=1 被 DB 更新回合 turn=2 越过 + active=null ⇒ 必须退场
    let s: ChatState = reduce(initialChatState('c1'), {
      type: 'turn_started', turnID: turnID(1), requestID: null, trigger: 'user', content: 'hi',
    } as unknown as DomainEvent);
    s = reduce(s, {
      type: 'stream', turnID: turnID(1), seq: eventSeq(2), iteration: iterNum(1),
      content: 'partial', reasoning: '', streamingTools: undefined, genui: undefined,
      streamStats: { ttftMs: 2200, tpotMs: 4, tokensPerSec: 215, totalMs: 3000, chunks: 10 },
    } as unknown as DomainEvent);
    const dbT1 = {
      id: turnID(1), user: null, requestID: null,
      phase: { kind: 'committed' as const, payload: commitViaText(nonEmptyStr('done1')!, []) },
    };
    const dbT2 = {
      id: turnID(2), user: null, requestID: null,
      phase: { kind: 'committed' as const, payload: commitViaText(nonEmptyStr('done2')!, []) },
    };
    const afterOvertake = reduce(s, {
      type: 'history_replaced', legacy: [], turns: [dbT1, dbT2], active: null, lastSeq: null, todos: [],
    } as unknown as DomainEvent);
    ok('被更新回合越过的僵尸 live 退场：activeTurn === null', afterOvertake.activeTurn === null);
    ok('被更新回合越过的僵尸 live 退场：sessionRunning === false', afterOvertake.sessionRunning === false);
    ok('被更新回合越过的僵尸 live 退场：busy === false', afterOvertake.busy === false);
    ok('被更新回合越过的僵尸 live 退场：streamStats 清空', liveProgressFromState(afterOvertake).streamStats === null);
    ok('被更新回合越过的僵尸 live 退场：零不变量违反', invariantViolations(afterOvertake).length === 0);

    // 2b: 已停流的 live turn（session_running=false 后）遇 DB committed 同回合 + active=null ⇒ 必须归并退场
    const stopped = reduce(s, { type: 'session_running', running: false } as unknown as DomainEvent);
    ok('前置：session_running(false) 后 sessionRunning=false', stopped.sessionRunning === false);
    const retired = reduce(stopped, {
      type: 'history_replaced', legacy: [], turns: [dbT1], active: null, lastSeq: null, todos: [],
    } as unknown as DomainEvent);
    ok('已停流 live 遇 DB committed ⇒ activeTurn 清空', retired.activeTurn === null);
    ok('已停流 live 遇 DB committed ⇒ streamStats 清空（不再残留 215t/s）',
      liveProgressFromState(retired).streamStats === null);
    ok('已停流 live 遇 DB committed ⇒ 零不变量违反', invariantViolations(retired).length === 0);

    // 2c: 进行中的 live turn 遇空 DB 快照（turns: [], active: null）不得提前关 busy（保护流式与分页）
    const stillLive = reduce(s, {
      type: 'history_replaced', legacy: [], turns: [], active: null, lastSeq: null, todos: [],
    } as unknown as DomainEvent);
    ok('进行中 live 遇空 DB 快照 ⇒ 保持 sessionRunning=true', stillLive.sessionRunning === true);
    ok('进行中 live 遇空 DB 快照 ⇒ 保持 activeTurn=1', stillLive.activeTurn === turnID(1));
  }

  console.log('\n▶ §3 ChatStore 端到端复现（karte-os 截图场景）');
  {
    // 3a: loadHistory 收到服务端权威 processing=false + phase=done + reqerr 终态 ⇒ 立刻清僵尸 busy 和 215t/s
    const store = new ChatStore('http://127.0.0.1:9');
    store.currentChatId = 'karte-os';
    const priv = store as unknown as {
      pushEvent: (ev: DomainEvent) => void;
      lastLiveEventAtMs: number;
    };
    priv.pushEvent({
      type: 'turn_started', turnID: turnID(9), requestID: null, trigger: 'user', content: '跑测试',
    } as unknown as DomainEvent);
    priv.pushEvent({
      type: 'iteration', turnID: turnID(9), iter: iterNum(3), seq: eventSeq(12), phase: 'tool_exec',
      content: '准备推送', reasoning: '',
      activeTools: [{ name: 'Shell', label: 'Shell', status: 'running', iteration: 3 }],
      completedTools: [], iterationsDelta: [],
      streamStats: { ttftMs: 2200, tpotMs: 4, tokensPerSec: 215, totalMs: 2500, chunks: 20 },
    } as unknown as DomainEvent);
    // 模拟 46 分钟前（> 2s 静默）
    priv.lastLiveEventAtMs = Date.now() - 60_000;
    ok('前置：僵尸状态 busy=true 且带 215t/s',
      store.busy === true && store.liveProgress().streamStats !== null);

    const httpAny = store.http as unknown as {
      postAs: (p: string, b: object) => Promise<object>;
    };
    httpAny.postAs = (p: string, _b: object): Promise<object> => {
      if (p === '/api/history') {
        return Promise.resolve({
          chat_id: 'karte-os',
          channel: 'web',
          processing: false,
          active_progress: { phase: 'done', todos: [{ id: 1, text: 't1', status: 'done' }] },
          has_more: false,
          oldest_id: 100,
          messages: [
            { id: 100, role: 'user', content: '跑测试', turn_id: 9, timestamp: '2026-12-25T16:48:00Z' },
            {
              id: 101, role: 'assistant', content: '失败', turn_id: 9, timestamp: '2026-12-25T16:49:00Z',
              iterations: [
                {
                  iteration: 3, content: '准备推送', reasoning: '',
                  tools: [{ name: 'reqerr', label: 'reqerr', status: 'error' }],
                },
              ],
            },
          ],
        });
      }
      return Promise.resolve({ turns: [], total: 0, has_more: false });
    };

    await store.loadHistory();
    ok('history(processing=false) 后 busy === false', store.busy === false);
    ok('history(processing=false) 后 serverRunning === false', store.serverRunning === false);
    ok('history(processing=false) 后 hasLiveTurn() === false', store.hasLiveTurn() === false);
    ok('history(processing=false) 后 streamStats === null（顶栏不再显示 215t/s）',
      store.liveProgress().streamStats === null);
    store.dispose();
  }

  {
    // 3b: probeActiveStall：即使本地有残留 activeTools 且刚跑过 history_replaced（lastEventAtMs 很新），
    //     只要真实活动流已静默 ≥3s 且 get_active_progress 返回 phase='done'，必须立刻收口 busy！
    const store = new ChatStore('http://127.0.0.1:9');
    store.currentChatId = 'karte-os-probe';
    const priv = store as unknown as {
      pushEvent: (ev: DomainEvent) => void;
      lastLiveEventAtMs: number;
    };
    priv.pushEvent({
      type: 'turn_started', turnID: turnID(12), requestID: null, trigger: 'user', content: 'hello',
    } as unknown as DomainEvent);
    priv.pushEvent({
      type: 'iteration', turnID: turnID(12), iter: iterNum(1), seq: eventSeq(5), phase: 'tool_exec',
      content: 'running', reasoning: '',
      activeTools: [{ name: 'Shell', label: 'Shell', status: 'running', iteration: 1 }],
      completedTools: [], iterationsDelta: [],
    } as unknown as DomainEvent);
    // 模拟真实活动流已静默 10s，但刚刚触发过一次 history_replaced 刷亮了 lastEventAtMs
    priv.lastLiveEventAtMs = Date.now() - 10_000;
    store.lastEventAtMs = Date.now();
    ok('前置：含残留 activeTools 的僵尸 busy=true',
      store.busy === true && store.liveProgress().activeTools.length === 1);

    const httpAny = store.http as unknown as {
      post: (p: string, b: object) => Promise<string>;
      postAs: (p: string, b: object) => Promise<object>;
    };
    httpAny.post = (p: string, _b: object): Promise<string> => {
      if (p === '/api/rpc') {
        return Promise.resolve(JSON.stringify({ phase: 'done', todos: [] }));
      }
      return Promise.resolve(JSON.stringify({ ok: true }));
    };
    httpAny.postAs = (p: string, _b: object): Promise<object> => {
      if (p === '/api/rpc') {
        return Promise.resolve({ phase: 'done', todos: [] });
      }
      if (p === '/api/history') {
        return Promise.resolve({
          chat_id: 'karte-os-probe', channel: 'web', processing: false,
          active_progress: { phase: 'done', todos: [] }, messages: [], has_more: false, oldest_id: 0,
        });
      }
      return Promise.resolve({ sessions: [], has_more: false });
    };

    await store.probeActiveStall('busy-watchdog');
    ok('探针收到 phase=done（即使有残留 activeTools 且 lastEventAtMs 新）⇒ 立刻 busy=false',
      store.busy === false);
    ok('探针收到 phase=done ⇒ serverRunning=false', store.serverRunning === false);
    store.dispose();
  }

  {
    // 3c: get_active_progress RPC 失败（断网/弱网）绝不能误判为 idle！
    const store = new ChatStore('http://127.0.0.1:9');
    store.currentChatId = 'karte-os-offline';
    const priv = store as unknown as {
      pushEvent: (ev: DomainEvent) => void;
      lastLiveEventAtMs: number;
    };
    priv.pushEvent({
      type: 'turn_started', turnID: turnID(15), requestID: null, trigger: 'user', content: 'hello',
    } as unknown as DomainEvent);
    priv.lastLiveEventAtMs = Date.now() - 10_000;
    const httpAny = store.http as unknown as {
      post: (p: string, b: object) => Promise<string>;
      postAs: (p: string, b: object) => Promise<object>;
    };
    httpAny.post = (_p: string, _b: object): Promise<string> => {
      return Promise.reject(new Error('network timeout'));
    };
    httpAny.postAs = (_p: string, _b: object): Promise<object> => {
      return Promise.reject(new Error('network timeout'));
    };
    await store.probeActiveStall('busy-watchdog');
    ok('探针网络失败（snapCacheOk=false）⇒ 保持 busy=true（不误关）', store.busy === true);
    store.dispose();
  }

  console.log('\n▶ §4 页面接线检查（Index.ets）');
  {
    const page = fs.readFileSync(path.join(process.cwd(), 'entry/src/main/ets/pages/Index.ets'), 'utf8') as string;
    ok('computeIterStatsBadge 在 !st.busy 时返回空串',
      /private computeIterStatsBadge\(st: ChatStore \| null\): string \{\s*\n\s*if \(st === null \|\| !st\.busy/.test(page));
    ok('checkLiveSignalStall 在 !hasLiveRow 时不被 legacy liveHasContent 屏蔽',
      /const hasLiveSignal: boolean = sig\.tailShowsIndicator \|\| \(this\.hasLiveRow && sig\.liveHasContent\);/.test(page));
  }

  console.log(`\n  busy_idle_convergence: ${pass} passed, ${fail} failed`);
  process.exit(fail > 0 ? 1 : 0);
}

main().catch((e: Error) => {
  console.log(`  busy_idle_convergence: 异常 ${e.message}`);
  process.exit(1);
});

export {};
