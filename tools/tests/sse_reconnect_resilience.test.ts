/**
 * sse_reconnect_resilience.test.ts —— 根治「永远卡在重连态」回归门禁。
 *
 * 覆盖 6 条真机死点：
 *   1. 旧 req1 销毁后迟到的 CURLcode 28 / abort 回调绝不能杀死已建好的健康 req2（自杀重连死循环）；
 *   2. requestInStream 结束且 err=null（如 502/503/429 或无 dataEnd 的 EOF）必须立刻触发重连；
 *   3. 系统 Freeze 丢掉退避定时器 + 看门狗定时器后，resumeFromForeground 立刻重建看门狗并拉起连接；
 *   4. retryNow() 支持从 reconnecting / connecting / failed 全部状态立刻重试（不再被 forceReconnect 静默忽略）；
 *   5. cookieProvider 在重连时注入最新轮换后的 session cookie；
 *   6. 页面抽屉冻结指纹包含 connState，且 store 心跳不再误触发 15s silence-gap 风暴。
 */
declare const require: (m: string) => any;
declare const process: { cwd: () => string; exit: (c: number) => void };

import {
  SSE_STATE_FAILED,
  SseClient,
} from '../../entry/src/main/ets/core/sse';

const nodeHttp = require('http');
const fs = require('fs');
const path = require('path');

let pass = 0, fail = 0;
function ok(name: string, cond: boolean, extra?: string): void {
  if (cond) { pass++; console.log(`  ✓ ${name}`); }
  else { fail++; console.log(`  ✗ ${name}${extra !== undefined ? ` (${extra})` : ''}`); }
}

function withTimeout(p: Promise<boolean>, ms: number): Promise<boolean> {
  return new Promise<boolean>((resolve) => {
    let done = false;
    const t = setTimeout(() => { if (!done) { done = true; resolve(false); } }, ms);
    p.then((v: boolean) => { if (!done) { done = true; clearTimeout(t); resolve(v); } });
  });
}

async function main(): Promise<void> {
  console.log('\n▶ §1 旧 req 迟到回调绝不误杀新连接 + 动态 cookie 刷新');
  {
    const seenCookies: string[] = [];
    let reqNum = 0;
    const server = nodeHttp.createServer((req: any, res: any) => {
      reqNum++;
      seenCookies.push(String(req.headers['cookie'] || ''));
      res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache' });
      res.write(`id: ${reqNum}\nevent: heartbeat\ndata: {}\n\n`);
    });
    const port: number = await new Promise<number>((resolve) => {
      server.listen(0, '127.0.0.1', () => resolve(server.address().port));
    });

    let curCookie = 'xbot_session=OLD';
    const sse = new SseClient(`http://127.0.0.1:${port}`);
    sse.cookieProvider = (): string => curCookie;
    let openWaiter: (() => void) | null = null;
    const waitOpen = (): Promise<boolean> => new Promise<boolean>((r) => { openWaiter = () => r(true); });
    sse.onState = (st: string): void => {
      if (st === 'open' && openWaiter !== null) { const fn = openWaiter; openWaiter = null; fn(); }
    };
    const p1 = waitOpen();
    sse.connect('c1', 'web', curCookie, () => {});
    ok('首次连接成功进入 open', await withTimeout(p1, 3000) && sse.state === 'open', sse.state);

    // 轮换 cookie 后强制立刻重连
    curCookie = 'xbot_session=NEW_ROTATED';
    const priv = sse as unknown as { req: any };
    const oldReq = priv.req;
    const secondReady = waitOpen();
    ok('retryNow() 触发立刻重连', sse.retryNow() === true);
    ok('第二次连接成功进入 open', await withTimeout(secondReady, 3000) && sse.state === 'open', sse.state);
    ok('重连携带轮换后的最新 cookie', seenCookies.length >= 2 && seenCookies[1] === 'xbot_session=NEW_ROTATED',
      JSON.stringify(seenCookies));
    ok('底层 req 已更换为新实例', priv.req !== null && priv.req !== oldReq);

    // 模拟旧连接销毁后迟到触发 dataEnd（不应影响新连接）
    if (oldReq && typeof oldReq.destroy === 'function') {
      oldReq.destroy();
    }
    await new Promise<void>((r) => setTimeout(r, 80));
    ok('旧 req 销毁/迟到回调不把健康新连接打回 reconnecting', sse.state === 'open', sse.state);

    sse.close();
    server.close();
  }

  console.log('\n▶ §2 后台 Freeze 丢掉退避定时器与看门狗定时器 ⇒ resumeFromForeground 立刻自愈');
  {
    let reqCount = 0;
    const server = nodeHttp.createServer((_req: any, res: any) => {
      reqCount++;
      res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache' });
      res.write(`id: ${reqCount}\nevent: heartbeat\ndata: {}\n\n`);
    });
    const port: number = await new Promise<number>((resolve) => {
      server.listen(0, '127.0.0.1', () => resolve(server.address().port));
    });

    const sse = new SseClient(`http://127.0.0.1:${port}`);
    let openWaiter: (() => void) | null = null;
    const waitOpen = (): Promise<boolean> => new Promise<boolean>((r) => { openWaiter = () => r(true); });
    sse.onState = (st: string): void => {
      if (st === 'open' && openWaiter !== null) { const fn = openWaiter; openWaiter = null; fn(); }
    };
    const p1 = waitOpen();
    sse.connect('c-freeze', 'web', '', () => {});
    ok('前置：连接建立', await withTimeout(p1, 3000) && sse.state === 'open');

    // 模拟：进入 15s 退避重连态，且系统 Freeze 静默丢掉了 reconnectTimer 和 watchdogTimer
    const priv = sse as unknown as {
      scheduleReconnect: () => void;
      reconnectTimer: number;
      reconnectDueAt: number;
      watchdogTimer: number;
      watchdogDueAt: number;
      retry: number;
    };
    priv.retry = 5; // 15s 退避
    priv.scheduleReconnect();
    ok('前置：已进入 reconnecting 态', sse.state === 'reconnecting');
    // 清除真实 JS 定时器但保留句柄值（完全还原 HarmonyOS Freeze 丢回调且标志仍 >=0 的现场！）
    clearTimeout(priv.reconnectTimer);
    clearTimeout(priv.watchdogTimer);
    priv.reconnectDueAt = Date.now() + 14000; // 还没到 15s 逾期点，旧 probeNow 会判 IDLE 并永久卡死！

    const pOpen = waitOpen();
    ok('resumeFromForeground() 立刻接管并返回 true', sse.resumeFromForeground(Date.now()) === true);
    ok('后台恢复后立刻重连成功回到 open（不等 15s 退避，也不永久卡死）',
      await withTimeout(pOpen, 3000) && sse.state === 'open', sse.state);
    ok('看门狗定时器已被重建', priv.watchdogTimer >= 0 && priv.watchdogDueAt > 0);

    sse.close();
    server.close();
  }

  console.log('\n▶ §3 retryNow() 可从 SSE_STATE_FAILED 恢复');
  {
    let hit = 0;
    const server = nodeHttp.createServer((_req: any, res: any) => {
      hit++;
      res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache' });
      res.write('id: 1\nevent: heartbeat\ndata: {}\n\n');
    });
    const port: number = await new Promise<number>((resolve) => {
      server.listen(0, '127.0.0.1', () => resolve(server.address().port));
    });

    const sse = new SseClient(`http://127.0.0.1:${port}`);
    let openWaiter: (() => void) | null = null;
    sse.onState = (st: string): void => {
      if (st === 'open' && openWaiter !== null) { const fn = openWaiter; openWaiter = null; fn(); }
    };
    sse.connect('c-fail', 'web', '', () => {});
    // 人为模拟 404 终态（stopped=true, state=failed）
    const priv = sse as unknown as { stopped: boolean; setState: (s: string) => void };
    priv.stopped = true;
    priv.setState(SSE_STATE_FAILED);
    ok('前置：处于 failed 终态', sse.state === SSE_STATE_FAILED);
    const pRec = new Promise<boolean>((r) => { openWaiter = () => r(true); });
    ok('retryNow() 从 failed 拉起新流', sse.retryNow() === true);
    ok('重试后恢复为 open', await withTimeout(pRec, 3000) && sse.state === 'open' && hit >= 1, sse.state);

    sse.close();
    server.close();
  }

  console.log('\n▶ §4 源码接线门禁（sse.ets / store.ets / Index.ets）');
  {
    const sseSrc = fs.readFileSync(path.join(process.cwd(), 'entry/src/main/ets/core/sse.ets'), 'utf8') as string;
    const storeSrc = fs.readFileSync(path.join(process.cwd(), 'entry/src/main/ets/core/store.ets'), 'utf8') as string;
    const idxSrc = fs.readFileSync(path.join(process.cwd(), 'entry/src/main/ets/pages/Index.ets'), 'utf8') as string;

    const reqGuardCount = (sseSrc.match(/if \(this\.stopped \|\| this\.req !== req\) \{/g) || []).length;
    ok(`sse.ets 全部流回调带 req 身份守卫（实测 ${reqGuardCount} ≥ 3）`, reqGuardCount >= 3);
    ok('sse.ets requestInStream 回调对非终态一律重连（不再漏 err=null 的 5xx/EOF）',
      !/if \(err !== undefined && err !== null && err\.code !== 0\) \{\s*\n\s*this\.scheduleReconnect\(\);/.test(sseSrc));
    ok('store.ets SSE_GAP_RESUME_MS ≥ 25000（大于 15s 心跳，避免误判风暴）',
      /SSE_GAP_RESUME_MS: number = 25000;/.test(storeSrc));
    ok('store.ets 心跳前刷新 lastSseFrameAtMs',
      /this\.lastSseFrameAtMs = gapNow;[\s\S]{0,400}if \(event === SseEventType\.heartbeat\)/.test(storeSrc));
    ok('store.ets 轮询链独立驱动 sse.probeNow',
      /this\.sse\.probeNow\(Date\.now\(\)\);/.test(storeSrc));
    ok('Index.ets 回前台调用 resumeFromForeground（2 处：onAppResumed + onPageShow）',
      (idxSrc.match(/store\.sse\.resumeFromForeground\(Date\.now\(\)\);/g) || []).length >= 2);
    ok('Index.ets 重连/失败横幅均绑定 st.sse.retryNow()',
      (idxSrc.match(/st\.sse\.retryNow\(\);/g) || []).length >= 2);
    ok('Index.ets drawerChatFpOf 包含 connState',
      /drawerChatFpOf[\s\S]{0,300}\$\{s\.connState\}/.test(idxSrc));
    ok('Index.ets mirrorSessions 同步 connState',
      /private mirrorSessions\(store: ChatStore\): void \{[\s\S]{0,160}this\.connState = store\.connState;/.test(idxSrc));
  }

  console.log(`\n  sse_reconnect_resilience: ${pass} passed, ${fail} failed`);
  process.exit(fail > 0 ? 1 : 0);
}

main().catch((e: Error) => {
  console.log(`  sse_reconnect_resilience: 异常 ${e.message}`);
  process.exit(1);
});

export {};
