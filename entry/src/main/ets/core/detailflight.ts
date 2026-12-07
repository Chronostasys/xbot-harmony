/**
 * 迭代详情拉取的并发合并闸门（in-flight Promise 共享，而非 Set 跳过）。
 *
 * 根因修复（2026-12-07 用户反馈「点击工具之后有时候不显示详情，要再点一次才显示」）：
 *   `IterBlocksView.toggleToolPop` 会先调 `onToggleTool()` 再紧接着调
 *   `onEnsureToolDetailAsync()`。旧实现用 `Set<string>` 做 in-flight 去重：
 *   `toggleTool` 同步把 key 放进 Set 后发 HTTP 请求，`ensureToolDetails` 看到
 *   `has(key) === true` 直接 `continue` 0ms 返回 ⇒ `bindPopup` 在数据回来前就打开
 *   ⇒ 第一次空白、第二次（数据已落库）才显示。
 *
 * 改用 `Map<string, Promise<void>>`：同一 `(turnID:iter)` 并发调用共享并 `await`
 * 同一个在飞 Promise，确保 `onEnsureToolDetailAsync` 真正等到 `/api/iteration_detail`
 * 落盘并同步 `rebuildRows()` 后才 resolve。
 */
export class DetailFlightGate {
  private readonly inflight: Map<string, Promise<void>> = new Map<string, Promise<void>>();

  /** 当前是否有在飞请求（诊断/测试用）。 */
  has(key: string): boolean {
    return this.inflight.has(key);
  }

  /**
   * 对同一 `key` 合并并发请求：若已有在飞 Promise，直接返回并共享等待它；
   * 否则启动 `fetcher()` 并在结束（成功或失败）后自动清理登记。
   */
  run(key: string, fetcher: () => Promise<void>): Promise<void> {
    const existing: Promise<void> | undefined = this.inflight.get(key);
    if (existing !== undefined) {
      return existing;
    }
    const p: Promise<void> = fetcher().finally((): void => {
      if (this.inflight.get(key) === p) {
        this.inflight.delete(key);
      }
    });
    this.inflight.set(key, p);
    return p;
  }
}
