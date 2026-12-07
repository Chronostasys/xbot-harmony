/** 回归测试：工具身份隔离（防连续同名/跨 turn 串内容）、跨迭代去重、失败状态不误判为成功。 */
declare const process: { exit: (c: number) => void };

import { detailKey, rememberToolDetail, ToolDetailLike, withToolDetail } from '../../entry/src/main/ets/core/toollayer';
import { mergeToolOnlyIterations } from '../../entry/src/main/ets/core/pillmerge';
import { ST_DONE, ST_ERROR, ST_KILLED, toolStatusKind } from '../../entry/src/main/ets/core/toolstatus';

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

// 1. 同一迭代两个连续同名工具（无真实 call_id 或合成 call_id）不得串内容
const k1 = detailKey({ name: 'ApplyPatch', label: 'ApplyPatch', iteration: 2, turn_id: 10, tool_index: 0, call_id: '2#0' });
const k2 = detailKey({ name: 'ApplyPatch', label: 'ApplyPatch', iteration: 2, turn_id: 10, tool_index: 1, call_id: '2#1' });
eq('同迭代连续两次同名调用 key 必须不同', k1 !== k2, true);

// 不同 turn 的同迭代同索引也不得串内容
const kTurn1 = detailKey({ name: 'Shell', label: 'Shell: ls', iteration: 1, turn_id: 1, tool_index: 0, call_id: '1#0' });
const kTurn2 = detailKey({ name: 'Shell', label: 'Shell: ls', iteration: 1, turn_id: 2, tool_index: 0, call_id: '1#0' });
eq('不同 turn 同迭代同索引 key 必须不同', kTurn1 !== kTurn2, true);

// 覆盖层记住失败状态与 exit_code 后合并不得丢失
rememberToolDetail({
  name: 'Shell',
  label: 'Shell: make test',
  iteration: 3,
  turn_id: 99,
  tool_index: 0,
  call_id: 'call_err_99',
  status: 'error',
  exit_code: 2,
  detail: 'FAIL pkg/foo',
});
const hydrated = withToolDetail<ToolDetailLike>({
  name: 'Shell',
  label: 'Shell: make test',
  iteration: 3,
  turn_id: 99,
  tool_index: 0,
  call_id: 'call_err_99',
  status: 'done',
});
eq('withToolDetail 保留失败状态', hydrated.status, 'error');
eq('withToolDetail 保留非零 exit_code', hydrated.exit_code, 2);

// 2. 跨迭代同工具（一侧带真实 call_id、一侧 DB 回填无 call_id）不重复渲染
const merged = mergeToolOnlyIterations([
  { iteration: 4, tools: [{ name: 'Shell', label: 'Shell: git status', iteration: 4, call_id: 'call_live_1' } as never] },
  { iteration: 5, tools: [{ name: 'Shell', label: 'Shell: git status', iteration: 4 } as never] },
]);
const totalTools = merged.reduce((sum, b) => sum + (b.tools ? b.tools.length : 0), 0);
eq('跨迭代 live+DB 同工具不重复渲染', totalTools, 1);

// 3. 失败状态全覆盖
eq('status=error ⇒ ST_ERROR', toolStatusKind('error', undefined), ST_ERROR);
eq('status=failed ⇒ ST_ERROR', toolStatusKind('failed', undefined), ST_ERROR);
eq('status=err ⇒ ST_ERROR', toolStatusKind('err', undefined), ST_ERROR);
eq('status=timeout ⇒ ST_ERROR', toolStatusKind('timeout', undefined), ST_ERROR);
eq('status=done + exit_code=1 ⇒ ST_ERROR', toolStatusKind('done', 1), ST_ERROR);
eq('status=killed + exit_code=130 ⇒ ST_KILLED', toolStatusKind('killed', 130), ST_KILLED);
eq('status=done + exit_code=0 ⇒ ST_DONE', toolStatusKind('done', 0), ST_DONE);

console.log(`  tool_identity_status: ${pass} passed, ${fail} failed`);
process.exit(fail > 0 ? 1 : 0);
export {};
