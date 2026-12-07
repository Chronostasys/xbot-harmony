/** 验证新增历史跳转（around_id/after_id/outline）与侧边栏分页/搜索请求体契约对齐后端。 */
declare const process: { exit: (c: number) => void };

import {
  HistoryOutlineReq,
  HistoryReq,
  SessionsListCursorReq,
  SessionsListReq,
  SessionsSearchReq,
} from '../../entry/src/main/ets/core/reqbody';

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

const hBasic = new HistoryReq('web', 'c1', 100, 50);
eq('HistoryReq 常规分页不含可选跳转字段', Object.keys(hBasic).sort(), ['before_id', 'channel', 'chat_id', 'limit']);

const hAround = new HistoryReq('web', 'c1', 60, 0, 0, 900, 12);
eq('HistoryReq 随机跳转带 around_id & around_turn_id', hAround.around_id, 900);
eq('HistoryReq 随机跳转 around_turn_id', hAround.around_turn_id, 12);

const hAfter = new HistoryReq('web', 'c1', 60, 0, 950);
eq('HistoryReq 向下加载带 after_id', hAfter.after_id, 950);

const outline = new HistoryOutlineReq('web', 'c1', 300, 60);
eq('HistoryOutlineReq 字段对齐 /api/history/outline', Object.keys(outline).sort(), ['before_id', 'channel', 'chat_id', 'limit']);

const cursor = new SessionsListCursorReq(1700000000, 'c2', 'web');
const sList = new SessionsListReq(40, cursor, '', '', 'only');
eq('SessionsListReq 携带游标与归档筛选', sList.archived, 'only');
eq('SessionsListReq cursor.chat_id', sList.cursor?.chat_id, 'c2');

const sSearch = new SessionsSearchReq('monaco', 20, true, '', true);
eq('SessionsSearchReq 字段对齐 /api/sessions/search', { q: sSearch.query, deep: sSearch.deep, arch: sSearch.include_archived }, { q: 'monaco', deep: true, arch: true });

console.log(`  reqbody_history_sessions: ${pass} passed, ${fail} failed`);
process.exit(fail > 0 ? 1 : 0);
export {};
