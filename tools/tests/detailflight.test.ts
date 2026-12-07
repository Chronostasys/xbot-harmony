/** DetailFlightGate 单测：验证并发同 key 调用共享并真正 await 同一在飞 Promise。 */
declare const process: { exit: (c: number) => void };

import { DetailFlightGate } from '../../entry/src/main/ets/core/detailflight';

let pass = 0;
let fail = 0;
function eq(name: string, got: unknown, want: unknown): void {
  const g = JSON.stringify(got);
  const w = JSON.stringify(want);
  if (g === w) {
    pass++;
  } else {
    fail++;
    console.log(`  ✗ ${name}: got=${g} want=${w}`);
  }
}

async function main(): Promise<void> {
  const gate = new DetailFlightGate();
  let calls = 0;
  let resolved = false;
  let release!: () => void;

  const p1 = gate.run('42:3', async () => {
    calls++;
    await new Promise<void>((r) => {
      release = r;
    });
    resolved = true;
  });

  // 第二个调用紧接而来（模拟 toggleToolPop 先 onToggleTool 后 onEnsureToolDetailAsync）
  let secondDoneEarly = false;
  const p2 = gate.run('42:3', async () => {
    calls++;
  }).then(() => {
    if (!resolved) {
      secondDoneEarly = true;
    }
  });

  // 让微任务队列排空：旧 Set 模式下 p2 会在这里提前结束
  await Promise.resolve();
  await Promise.resolve();
  eq('同 key 只发一次请求', calls, 1);
  eq('在飞期间第二调用不得提前 resolve', secondDoneEarly, false);
  eq('在飞期间 has() 为 true', gate.has('42:3'), true);

  release();
  await Promise.all([p1, p2]);
  eq('释放后第二调用在数据落盘后才完成', secondDoneEarly, false);
  eq('完成后自动清理登记', gate.has('42:3'), false);

  // 失败后自动清理，允许重试
  let failErr = false;
  try {
    await gate.run('42:4', async () => {
      throw new Error('net');
    });
  } catch {
    failErr = true;
  }
  eq('失败错误正常透出', failErr, true);
  eq('失败后登记已清理', gate.has('42:4'), false);

  let retried = false;
  await gate.run('42:4', async () => {
    retried = true;
  });
  eq('失败后可重新发起', retried, true);

  console.log(`  detailflight: ${pass} passed, ${fail} failed`);
  process.exit(fail > 0 ? 1 : 0);
}

main();
export {};
