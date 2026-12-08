/**
 * 触觉反馈门禁（E4）—— **"既有约定"钉成判据**（⛔ 不许到处加）。
 *
 * ── 结论（取证，2026-10-11）──────────────────────────────────────────────────────
 *   · **web 权威无任何触觉**：`/Users/bobli/src/xbot/web` 全仓 `vibrate|Vibrat|haptic` **0 命中**
 *     ⇒ 按 parity 与"别到处加"，**不引入新触觉点、不引入新 API**。
 *   · native **已有既有约定**：`pages/Index.ets` 的**单一 helper** `private buzz()`
 *     —— `vibrator.startVibration({ type:'time', duration: HAPTIC_TAP_MS }, …)`，**静默失败**
 *     （`try/catch` + `.catch(()=>{})`；无马达/无权限也绝不打断流程），由 **6 处**交互复用
 *     （发送/停止 · 主题切换 · `/` 命令选中 · `@` 文件选中 · 星标会话 · 回退重发成功）。
 *     ⛔ **本文件不写行号**：`Index.ets` 常被并行修改 ⇒ 行号必漂（原头注释的 `:4489-4500` /
 *     `:2327/...` 已全部失效）。**只钉形态与计数** —— 与 `docs/WEB-ALIGNMENT.md §19` 一致。
 *
 * ── 本判据守什么 ────────────────────────────────────────────────────────────────
 *   ① **唯一入口**：全仓 `startVibration(` 调用点**恰好 1 处**且只在 `pages/Index.ets`
 *      ⇒ 任何人想加触觉**必须**走 `buzz()`（或显式改本台账并说明理由）。
 *   ② **组件层零触觉**：`components/**` 不得出现 `vibrator`（触觉属页面级交互，组件别自己震）。
 *   ③ **静默失败契约**：承载文件必须同时有 `try` / `catch` / `.catch(`（触觉失败 ⛔ 不得中断任何流程）。
 *   ④ **入口确实在用**：`this.buzz()` ≥ 1（防"文档里有、代码里没"）。
 *
 * ⛔ 判据纪律：读**真实源码**、**剥注释**（本仓 GOTCHA）、**零扫描判红**。
 * mutation 自证：往任意 `components/**` 里加一行 `vibrator.startVibration(...)` ⇒ ① 与 ② 必红。
 *
 * ⚠️ 有 `export {}`（⇒ TS 模块），避免与"无 import 的全局脚本"测试在聚合编译里撞名。
 */
declare const process: { exit: (c: number) => void };
declare const require: (m: string) => any;
declare const __dirname: string;
const path = require('path');
const fs = require('fs');
export {};

let pass = 0, fail = 0;
function ok(name: string, cond: boolean, extra?: string): void {
  if (cond) { pass++; } else { fail++; console.log(`  ✗ ${name}${extra !== undefined ? `\n      ${extra}` : ''}`); }
}
function eq(name: string, got: unknown, want: unknown): void {
  const g = JSON.stringify(got), w = JSON.stringify(want);
  if (g === w) { pass++; } else { fail++; console.log(`  ✗ ${name}\n      got  ${g}\n      want ${w}`); }
}
function stripComments(src: string): string {
  let out = '';
  let i = 0;
  while (i < src.length) {
    const c = src.charAt(i);
    const n = i + 1 < src.length ? src.charAt(i + 1) : '';
    if (c === '/' && n === '/') {
      while (i < src.length && src.charAt(i) !== '\n') { i++; }
      if (i < src.length) { out += '\n'; i++; }
    } else if (c === '/' && n === '*') {
      i += 2;
      while (i < src.length && !(src.charAt(i) === '*' && i + 1 < src.length && src.charAt(i + 1) === '/')) {
        if (src.charAt(i) === '\n') { out += '\n'; }
        i++;
      }
      i += 2;
    } else { out += c; i++; }
  }
  return out;
}
function findRoot(): string {
  for (const up of ['../..', '../../..', '../../../..']) {
    const p: string = path.resolve(__dirname, up);
    if (fs.existsSync(path.join(p, 'entry/src/main/ets/pages/Index.ets'))) { return p; }
  }
  return '';
}
function walk(dir: string, out: string[]): void {
  let ents: any[] = [];
  try { ents = fs.readdirSync(dir, { withFileTypes: true }); } catch (e) { return; }
  for (const e of ents) {
    const full = path.join(dir, e.name);
    if (e.isDirectory()) { walk(full, out); }
    else if (e.name.endsWith('.ets')) { out.push(full); }
  }
}

/** 允许出现 `startVibration(` 的文件（**台账**：新增条目必须写理由 —— 也就是"决定加触觉点"本身要留痕）。 */
const VIBRATION_ALLOWLIST: Map<string, string> = new Map<string, string>([
  ['pages/Index.ets', '唯一入口 `buzz()`：发送/停止等 6 处复用；12ms 短震 + 静默失败'],
]);

const root: string = findRoot();
ok('探测到仓库根', root.length > 0);
const ETS: string = path.join(root, 'entry/src/main/ets');
const files: string[] = [];
walk(ETS, files);
ok(`扫到 .ets 文件 > 0（实得 ${files.length}）—— 零扫描判红`, files.length > 0);

const vibFiles: string[] = [];
let vibSites = 0;
let compVib = 0;             // 组件层触觉（应为 0）
let indexSrc = '';
let indexBuzzCalls = 0;
const ledger: string[] = [];

for (const f of files) {
  const rel: string = path.relative(ETS, f).split(path.sep).join('/');
  const src: string = stripComments(fs.readFileSync(f, 'utf8'));
  if (rel === 'pages/Index.ets') { indexSrc = src; }
  const n: number = (src.match(/startVibration\(/g) || []).length;
  if (n > 0) {
    vibFiles.push(rel);
    vibSites += n;
    ledger.push(`${rel}: startVibration ×${n}`);
    if (rel.indexOf('components/') === 0) { compVib += n; }
  }
  if (rel === 'pages/Index.ets') { indexBuzzCalls = (src.match(/this\.buzz\(/g) || []).length; }
}

console.log(`▶ 触觉扫描：${files.length} 个 .ets，startVibration 调用点 ${vibSites} 处`);
for (const l of ledger) { console.log(`    · ${l}`); }
console.log(`    · 唯一入口复用：this.buzz(...) ×${indexBuzzCalls}`);

// ① 唯一入口
eq('① 全仓 `startVibration(` 恰好 1 处（唯一入口）', vibSites, 1);
eq('① 且落在 allowlist 内', vibFiles.filter((r: string) => VIBRATION_ALLOWLIST.has(r)).length, vibFiles.length);
ok('① 落在 `pages/Index.ets`（页面级交互，非组件）', vibFiles.length === 1 && vibFiles[0] === 'pages/Index.ets',
  `实得：${vibFiles.join(', ')}`);
// ② 组件层零触觉
eq('② `components/**` 零 `startVibration`（组件别自己震）', compVib, 0);
// ③ 静默失败契约
ok('③ 承载文件有静默失败契约（try + catch + .catch）',
  indexSrc.indexOf('try {') >= 0 && indexSrc.indexOf('catch (e)') >= 0 && indexSrc.indexOf('.catch(') >= 0);
// ④ 入口确实在用
ok(`④ 唯一入口确实被复用（this.buzz(...) ≥ 1，实得 ${indexBuzzCalls}）`, indexBuzzCalls >= 1);

// ── ⑤ `buzz()` 的**源码形态**（E4 落地件 1/2）──────────────────────────────────────
//   ① **死代码已删**：函数体内**不得**再出现 `settingOf(`（原实现读 `KEY_CODE_WRAP`=「代码换行」开关，
//      分支体只有注释 ⇒ 死 if + 误导"受开关控制"）；
//   ② **时长走具名常量** `HAPTIC_TAP_MS`（`core/haptics.ets`）—— ⛔ 不再裸写 `duration: 12`；
//      且该常量**必须有真消费者**（就是这里），否则会撞 B4 的 `orphan_core_module`。
{
  const idxRaw: string = fs.readFileSync(path.join(root, 'entry/src/main/ets/pages/Index.ets'), 'utf8');
  const idxCode: string = stripComments(idxRaw);
  // 定位 `private buzz(<事件>): void { … }` 的函数体（括号配对；⛔ 不用"下一行"猜）。
  // 阶段 2 起签名带事件参数 ⇒ 只按 `private buzz(` 前缀定位（⛔ 不写死参数表，防漂）。
  const sig: number = idxCode.indexOf('private buzz(');
  let body: string = '';
  if (sig >= 0) {
    const open: number = idxCode.indexOf('{', sig);
    let depth = 0;
    for (let i: number = open; i < idxCode.length; i++) {
      const ch: string = idxCode.charAt(i);
      if (ch === '{') { depth++; }
      else if (ch === '}') { depth--; if (depth === 0) { body = idxCode.substring(open, i + 1); break; } }
    }
  }
  ok('⑤ 定位到 `buzz()` 函数体（⛔ 零扫描判红）', body.length > 0);
  ok('⑤ ① 函数体内**无** `settingOf(`（死 if 已删）', body.indexOf('settingOf(') < 0);
  // 阶段 2：档位**不再裸写**，一律由纯映射 `hapticFor(event)` 决定（真源在 core/haptics.ets）。
  ok('⑤ ② 时长走纯映射 `hapticFor(event)`（具名真源，⛔ 非裸数字）', body.indexOf('hapticFor(event)') >= 0);
  ok('⑤ ② ⛔ 不再有裸时长 `duration: <数字>`', !/duration:\s*\d/.test(body));
  ok('⑤ ② 未登记事件 ⇒ 不动（`HAPTIC_NONE_MS` 早退，安全默认）', body.indexOf('HAPTIC_NONE_MS') >= 0);
  ok('⑤ ② 常量真源存在且被 Index 消费（无孤儿）',
    fs.existsSync(path.join(root, 'entry/src/main/ets/core/haptics.ets'))
    && idxCode.indexOf("from '../core/haptics'") >= 0
    && idxCode.indexOf('hapticFor') >= 0);
  ok('⑤ ③ 「恒开」语义写进注释（读**原文**，非剥注释版）', idxRaw.indexOf('恒开') >= 0);
  ok('⑤ ⛔ 全文不再出现「代码换行」键被误用于触觉（`KEY_CODE_WRAP` 不在 buzz 体附近）',
    body.indexOf('KEY_CODE_WRAP') < 0);
}

// ── ⑥ 5 个落点各自传入事件名（阶段 2 接线形态）──────────────────────────────────
//   ① 全仓唯一入口的调用点**恰好 5 处**，且**都带事件参数**（⛔ 无空参 `this.buzz()`）；
//   ② **逐一钉住事件名（计数，非"存在"——防漏接 / 换错）**：
//      send ×1（发送）· stop ×1（打断；与 send 共入口，由 `interrupt` 判别 ⇒ 同一条 arg 含两者）·
//      select ×2（`/` 命令 + `@` 文件）· toggle ×1（星标会话）· confirm ×1（回退重发成功）；
//      ⚠️ 2026-10-13 从 6 → 5、toggle 2 → 1：**切主题**那个落点随第二套主题（应用主题 5 套）删除
//      （用户拍板「只有一种主题设置」）—— 主题改由 md 主题派生，切换走 `onSetSetting` 路径。
//   ③ 零扫描判红：一处都扫不到即红（读的是 `indexSrc`，已在遍历时剥注释）。
{
  const args: string[] = [];
  const re: RegExp = /this\.buzz\(([^)]*)\)/g;
  let m: RegExpExecArray | null = re.exec(indexSrc);
  while (m !== null) { args.push(m[1].trim()); m = re.exec(indexSrc); }
  ok(`⑥ 扫到 this.buzz(...) 调用点 > 0（实得 ${args.length}）—— 零扫描判红`, args.length > 0);
  eq('⑥ 恰好 9 个落点（唯一入口的 9 个复用点）', args.length, 9);
  eq('⑥ 9 个落点**全部**传了事件名（⛔ 无空参 this.buzz()）',
    args.filter((a: string) => a.length > 0).length, 9);
  const countOf = (name: string): number => args.filter((a: string) => a.indexOf(name) >= 0).length;
  eq('⑥ send ×1（发送）', countOf('HAPTIC_EVENT_SEND'), 1);
  eq('⑥ stop ×1（打断；与 send 共入口，由 interrupt 判别 ⇒ 同一条 arg 含两者）',
    countOf('HAPTIC_EVENT_STOP'), 1);
  eq('⑥ select ×4（/ 命令 + @ 文件 + 刷新上下文 + 打开 Review）', countOf('HAPTIC_EVENT_SELECT'), 4);
  eq('⑥ toggle ×2（星标会话 + 点赞/点踩）', countOf('HAPTIC_EVENT_TOGGLE'), 2);
  eq('⑥ confirm ×2（回退并重发成功 + ReviewSheet 下拉过阈）', countOf('HAPTIC_EVENT_CONFIRM'), 2);
}

if (fail > 0) { console.log(`  haptics: ${pass} passed, ${fail} failed`); process.exit(1); }
console.log(`  haptics: ${pass} passed, 0 failed`);
process.exit(0);
