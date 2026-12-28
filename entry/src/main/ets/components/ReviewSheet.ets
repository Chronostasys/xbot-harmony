/**
 * ReviewSheet.ets —— 鸿蒙端底部弹出式 Turn Diff Review 面板（web `MobileReviewSheet` + `ReviewPanel` 同构）。
 *
 * 性能与 ArkUI 纪律（见 `docs/ARKTS-GOTCHAS.md`）：
 *   1. 大数组/对象（`files` / `file` / `afterLines`）一律用普通成员（禁止 `@Prop` 深拷贝，防卡死）；
 *   2. 折叠区间由独立 `@Component ReviewGapBlock` 承载，直接维护 `@State topRows / bottomRows / remainCount`，
 *      `build()` 内零数组分配、零 `if/else` 整树拆建；
 *   3. 有界步长展开（`+10` / `+40`），杜绝一次性挂载上千节点阻塞主线程。
 */
import { Palette, paletteOf, surfacesOf } from '../core/theme';
import { withAlpha } from '../core/bubble';
import { FS_CAPTION, FS_META, R_LG, R_MD, R_XL, SP_1, SP_2, SP_3 } from '../core/tokens';
import { PRESS_OPACITY, STROKE_HAIRLINE, surfaceFillOf } from '../core/design';
import { animPhysicsSpring } from './anim';
import { DiffFile, DiffLine, parseUnifiedDiff } from '../core/diffparse';
import {
  ParsedHunk,
  TurnChangedFile,
  TurnFileContext,
  diffHasTruncationNotice,
  splitDiffIntoHunks,
} from '../core/turnreview';

const DISMISS_DRAG_VP: number = 96;
/** 单次点击「+N more lines」最多展开的行数上限，防止大文件一次性挂载过多节点卡死主线程。 */
const MAX_BATCH_EXPAND_LINES: number = 40;

class NumberedLine {
  lineNum: number;
  text: string;

  constructor(lineNum: number, text: string) {
    this.lineNum = lineNum;
    this.text = text;
  }
}

/**
 * 独立 `@Component` 承载单个折叠上下文区间：
 *   - `afterLines` 为普通成员（零 `@Prop` 深拷贝）；
 *   - `topRows` / `bottomRows` / `remainCount` 为纯 `@State`，仅在点击时增量追加；
 *   - 单一 `Column` 骨架（无 `if/else` 整树拆建），点击展开按钮零卡顿。
 */
@Component
struct ReviewGapBlock {
  startLine: number = 1;
  endLine: number = 0;
  afterLines: string[] = [];
  canDown: boolean = false;
  canUp: boolean = false;
  @Prop theme: string = 'dark';
  @StorageProp('appTheme') appTheme: string = '';

  @State topRows: NumberedLine[] = [];
  @State bottomRows: NumberedLine[] = [];
  @State remainCount: number = 0;

  private clampedEnd: number = 0;
  private topCursor: number = 0;
  private bottomCursor: number = 0;

  aboutToAppear(): void {
    const maxLen: number = this.afterLines.length;
    if (this.endLine < this.startLine || maxLen === 0) {
      this.remainCount = 0;
      return;
    }
    this.clampedEnd = this.endLine > maxLen ? maxLen : this.endLine;
    if (this.clampedEnd < this.startLine) {
      this.remainCount = 0;
      return;
    }
    this.topCursor = this.startLine;
    this.bottomCursor = this.clampedEnd;
    const total: number = this.clampedEnd - this.startLine + 1;
    if (total <= 3) {
      this.expandDown(total);
    } else {
      this.remainCount = total;
    }
  }

  private themeId(): string {
    return this.appTheme.length > 0 ? this.appTheme : this.theme;
  }

  private pal(): Palette {
    return paletteOf(this.themeId());
  }

  private expandDown(step: number): void {
    const rem: number = this.bottomCursor - this.topCursor + 1;
    if (rem <= 0) {
      this.remainCount = 0;
      return;
    }
    const count: number = step > rem ? rem : step;
    const nextTop: NumberedLine[] = this.topRows.slice();
    for (let i = 0; i < count; i++) {
      const ln: number = this.topCursor + i;
      nextTop.push(new NumberedLine(ln, this.afterLines[ln - 1]));
    }
    this.topCursor = this.topCursor + count;
    this.topRows = nextTop;
    const left: number = this.bottomCursor - this.topCursor + 1;
    this.remainCount = left > 0 ? left : 0;
  }

  private expandUp(step: number): void {
    const rem: number = this.bottomCursor - this.topCursor + 1;
    if (rem <= 0) {
      this.remainCount = 0;
      return;
    }
    const count: number = step > rem ? rem : step;
    const prepended: NumberedLine[] = [];
    const fromLine: number = this.bottomCursor - count + 1;
    for (let ln = fromLine; ln <= this.bottomCursor; ln++) {
      prepended.push(new NumberedLine(ln, this.afterLines[ln - 1]));
    }
    for (let i = 0; i < this.bottomRows.length; i++) {
      prepended.push(this.bottomRows[i]);
    }
    this.bottomCursor = this.bottomCursor - count;
    this.bottomRows = prepended;
    const left: number = this.bottomCursor - this.topCursor + 1;
    this.remainCount = left > 0 ? left : 0;
  }

  private expandBatch(): void {
    const rem: number = this.remainCount;
    if (rem <= 0) {
      return;
    }
    const step: number = rem <= MAX_BATCH_EXPAND_LINES ? rem : MAX_BATCH_EXPAND_LINES;
    if (this.canDown) {
      this.expandDown(step);
    } else {
      this.expandUp(step);
    }
  }

  @Builder
  ContextLineRow(item: NumberedLine) {
    Row({ space: 4 }) {
      Text(`${item.lineNum}`)
        .width(38)
        .fontSize(11)
        .fontFamily('monospace')
        .fontColor(this.pal().textMuted)
        .textAlign(TextAlign.End)
        .flexShrink(0)
      Text(' ')
        .width(12)
        .fontSize(11)
        .fontFamily('monospace')
        .flexShrink(0)
      Text(item.text.length > 0 ? item.text : ' ')
        .fontSize(11.5)
        .fontFamily('monospace')
        .fontColor(this.pal().textSecondary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Clip })
    }
    .constraintSize({ minWidth: '100%' })
    .padding({ left: 4, right: 12, top: 1, bottom: 1 })
    .alignItems(VerticalAlign.Center)
  }

  build() {
    Column() {
      if (this.topRows.length > 0) {
        ForEach(this.topRows, (item: NumberedLine) => {
          this.ContextLineRow(item)
        }, (item: NumberedLine) => `t-${item.lineNum}`)
      }

      if (this.remainCount > 0) {
        Row({ space: 8 }) {
          Button({ type: ButtonType.Normal }) {
            Text(
              this.remainCount > MAX_BATCH_EXPAND_LINES
                ? `+${this.remainCount} more lines (+${MAX_BATCH_EXPAND_LINES})`
                : `+${this.remainCount} more lines`,
            )
              .fontSize(11)
              .fontFamily('monospace')
              .fontColor(this.pal().textSecondary)
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          }
          .backgroundColor(surfaceFillOf(this.pal(), 'surface.base'))
          .borderRadius(6)
          .border({ width: 0.5, color: surfacesOf(this.pal()).hairline })
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
          .onClick(() => {
            this.expandBatch();
          })

          if (this.canDown) {
            Button({ type: ButtonType.Normal }) {
              Text('+10 ↓')
                .fontSize(10.5)
                .fontFamily('monospace')
                .fontColor(this.pal().textSecondary)
                .padding({ left: 6, right: 6, top: 3, bottom: 3 })
            }
            .backgroundColor(surfaceFillOf(this.pal(), 'surface.base'))
            .borderRadius(5)
            .border({ width: 0.5, color: surfacesOf(this.pal()).hairline })
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
            .onClick(() => {
              this.expandDown(10);
            })
          }

          if (this.canUp) {
            Button({ type: ButtonType.Normal }) {
              Text('+10 ↑')
                .fontSize(10.5)
                .fontFamily('monospace')
                .fontColor(this.pal().textSecondary)
                .padding({ left: 6, right: 6, top: 3, bottom: 3 })
            }
            .backgroundColor(surfaceFillOf(this.pal(), 'surface.base'))
            .borderRadius(5)
            .border({ width: 0.5, color: surfacesOf(this.pal()).hairline })
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
            .onClick(() => {
              this.expandUp(10);
            })
          }
        }
        .constraintSize({ minWidth: '100%' })
        .justifyContent(FlexAlign.Start)
        .padding({ left: 10, right: 10, top: 5, bottom: 5 })
        .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
        .border({ width: { top: 0.5, bottom: 0.5 }, color: surfacesOf(this.pal()).hairline })
      }

      if (this.bottomRows.length > 0) {
        ForEach(this.bottomRows, (item: NumberedLine) => {
          this.ContextLineRow(item)
        }, (item: NumberedLine) => `b-${item.lineNum}`)
      }
    }
    .alignItems(HorizontalAlign.Start)
    .constraintSize({ minWidth: '100%' })
  }
}

@Component
struct ReviewFileCard {
  file: TurnChangedFile = new TurnChangedFile('', '', '', '', 0, 0, '');
  turnID: number = 0;
  initialExpanded: boolean = true;
  @Prop theme: string = 'dark';
  @StorageProp('appTheme') appTheme: string = '';

  onFetchContext: (turnID: number, path: string) => Promise<TurnFileContext> =
    async (turnID: number, path: string): Promise<TurnFileContext> => {
      return { available: false };
    };
  onRevertFile: (turnID: number, path: string) => Promise<boolean> =
    async (): Promise<boolean> => false;

  @State expanded: boolean = true;
  @State ctxLoaded: boolean = false;
  @State hunks: ParsedHunk[] = [];
  @State afterReady: boolean = false;
  @State diffTruncated: boolean = false;
  @State ctxRetrying: boolean = false;
  @State ctxRetryExhausted: boolean = false;
  @State reverting: boolean = false;
  @State reverted: boolean = false;

  /** 普通成员存完整文件行，不走 @State/@Prop 深拷贝。 */
  private afterLines: string[] = [];

  aboutToAppear(): void {
    this.expanded = this.initialExpanded;
    this.parseHunksFrom(this.file.diff);
    this.fetchFullContext(false);
  }

  private themeId(): string {
    return this.appTheme.length > 0 ? this.appTheme : this.theme;
  }

  private pal(): Palette {
    return paletteOf(this.themeId());
  }

  private parseHunksFrom(src: string): void {
    if (src.length === 0) {
      return;
    }
    this.diffTruncated = diffHasTruncationNotice(src);
    const files: DiffFile[] = parseUnifiedDiff(src);
    if (files.length > 0) {
      this.hunks = splitDiffIntoHunks(files[0]);
    }
  }

  private fetchFullContext(isManualRetry: boolean): void {
    if (this.file.path.length === 0) {
      return;
    }
    if (isManualRetry) {
      this.ctxRetrying = true;
    }
    this.onFetchContext(this.turnID, this.file.path)
      .then((res: TurnFileContext) => {
        this.ctxLoaded = true;
        this.ctxRetrying = false;
        if (res.diff !== undefined && res.diff.length > 0) {
          this.parseHunksFrom(res.diff);
        }
        if (res.available === true && res.binary !== true && res.after !== undefined && res.after.length > 0) {
          this.afterLines = res.after.split('\n');
          this.afterReady = true;
          this.ctxRetryExhausted = false;
        } else if (isManualRetry) {
          this.ctxRetryExhausted = true;
        }
      })
      .catch(() => {
        this.ctxLoaded = true;
        this.ctxRetrying = false;
        if (isManualRetry) {
          this.ctxRetryExhausted = true;
        }
      });
  }

  @Builder
  HunkLineRow(dl: DiffLine) {
    Row({ space: 4 }) {
      Text(dl.kind === 'del' ? (dl.oldNum > 0 ? `${dl.oldNum}` : '') : (dl.newNum > 0 ? `${dl.newNum}` : ''))
        .width(38)
        .fontSize(11)
        .fontFamily('monospace')
        .fontColor(this.pal().textMuted)
        .textAlign(TextAlign.End)
        .flexShrink(0)
      Text(dl.kind === 'add' ? '+' : (dl.kind === 'del' ? '-' : ' '))
        .width(12)
        .fontSize(11)
        .fontFamily('monospace')
        .fontColor(dl.kind === 'add' ? this.pal().successText : (dl.kind === 'del' ? this.pal().dangerText : this.pal().textMuted))
        .textAlign(TextAlign.Center)
        .flexShrink(0)
      Text(dl.text.length > 0 ? dl.text : ' ')
        .fontSize(11.5)
        .fontFamily('monospace')
        .fontColor(this.pal().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Clip })
    }
    .constraintSize({ minWidth: '100%' })
    .padding({ left: 4, right: 12, top: 1, bottom: 1 })
    .backgroundColor(dl.kind === 'add'
      ? withAlpha(this.pal().successText, 0.14)
      : (dl.kind === 'del' ? withAlpha(this.pal().dangerText, 0.14) : Color.Transparent))
    .alignItems(VerticalAlign.Center)
  }

  build() {
    Column() {
      // 文件头
      Row({ space: 6 }) {
        SymbolGlyph(this.expanded ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
          .fontSize(12)
          .fontColor([this.pal().textMuted])
        Text(this.file.fileName)
          .fontSize(FS_CAPTION)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.pal().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.file.dirPath.length > 0) {
          Text(this.file.dirPath)
            .fontSize(11)
            .fontColor(this.pal().textMuted)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        } else {
          Blank().layoutWeight(1)
        }
        Text(`+${this.file.added}`)
          .fontSize(11)
          .fontFamily('monospace')
          .fontColor(this.pal().successText)
        Text(`-${this.file.removed}`)
          .fontSize(11)
          .fontFamily('monospace')
          .fontColor(this.pal().dangerText)
        if (this.turnID > 0 && !this.reverted) {
          Text(this.reverting ? '回滚中' : '回滚')
            .fontSize(11)
            .fontColor(this.pal().dangerText)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(6)
            .border({ width: 0.5, color: surfacesOf(this.pal()).hairline })
            .onClick(() => {
              if (this.reverting) {
                return;
              }
              this.reverting = true;
              this.onRevertFile(this.turnID, this.file.path)
                .then((ok: boolean) => {
                  this.reverting = false;
                  if (ok) {
                    this.reverted = true;
                  }
                })
                .catch(() => {
                  this.reverting = false;
                });
            })
        } else if (this.reverted) {
          Text('已回滚')
            .fontSize(11)
            .fontColor(this.pal().textMuted)
        }
      }
      .width('100%')
      .padding({ left: SP_3, right: SP_3, top: SP_2, bottom: SP_2 })
      .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
      .alignItems(VerticalAlign.Center)
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
      .onClick(() => {
        this.expanded = !this.expanded;
      })

      // Diff 正文
      if (this.expanded) {
        if (this.hunks.length === 0) {
          Text(this.ctxLoaded ? '无详细差异内容' : '正在加载改动详情…')
            .fontSize(FS_META)
            .fontColor(this.pal().textMuted)
            .padding(SP_3)
        } else {
          // 横向滚动容器：代码行永不硬折行（no hard wrap），长行丝滑横滚
          Scroll() {
            Column() {
              // 顶部未改动上下文
              if (this.afterReady && this.hunks[0].newStart > 1) {
                ReviewGapBlock({
                  startLine: 1,
                  endLine: this.hunks[0].newStart - 1,
                  afterLines: this.afterLines,
                  canDown: false,
                  canUp: true,
                  theme: this.themeId(),
                })
              }

              ForEach(this.hunks, (hunk: ParsedHunk, idx: number) => {
                Column() {
                  ForEach(hunk.lines, (dl: DiffLine, li: number) => {
                    this.HunkLineRow(dl)
                  }, (dl: DiffLine, li: number) => `h-${idx}-${li}`)

                  if (this.afterReady && idx + 1 < this.hunks.length) {
                    ReviewGapBlock({
                      startLine: hunk.newEnd + 1,
                      endLine: this.hunks[idx + 1].newStart - 1,
                      afterLines: this.afterLines,
                      canDown: true,
                      canUp: true,
                      theme: this.themeId(),
                    })
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .constraintSize({ minWidth: '100%' })
              }, (hunk: ParsedHunk, idx: number) => `hk-${idx}-${hunk.newStart}`)

              // 尾部未改动上下文（若工具 diff 被引擎 4000 字截断，已拿到完整文件时无缝衔接为可展开行）
              if (this.afterReady && this.hunks[this.hunks.length - 1].newEnd < this.afterLines.length) {
                ReviewGapBlock({
                  startLine: this.hunks[this.hunks.length - 1].newEnd + 1,
                  endLine: this.afterLines.length,
                  afterLines: this.afterLines,
                  canDown: true,
                  canUp: false,
                  theme: this.themeId(),
                })
              } else if (this.diffTruncated) {
                Row({ space: 8 }) {
                  if (this.ctxRetryExhausted) {
                    Text('已展示全部可用差异（原文件过大或不可读取）')
                      .fontSize(11)
                      .fontColor(this.pal().textMuted)
                  } else {
                    Button({ type: ButtonType.Normal }) {
                      Text(this.ctxRetrying ? '正在加载更多内容…' : '加载更多内容')
                        .fontSize(11)
                        .fontFamily('monospace')
                        .fontColor(this.pal().accentText)
                        .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                    }
                    .backgroundColor(surfaceFillOf(this.pal(), 'surface.base'))
                    .borderRadius(6)
                    .border({ width: 0.5, color: surfacesOf(this.pal()).hairline })
                    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
                    .onClick(() => {
                      if (!this.ctxRetrying) {
                        this.fetchFullContext(true);
                      }
                    })
                  }
                }
                .constraintSize({ minWidth: '100%' })
                .justifyContent(FlexAlign.Start)
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
                .border({ width: { top: 0.5 }, color: surfacesOf(this.pal()).hairline })
              }
            }
            .alignItems(HorizontalAlign.Start)
            .constraintSize({ minWidth: '100%' })
            .padding({ top: SP_1, bottom: SP_1 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Auto)
          .width('100%')
          .align(Alignment.TopStart)
          .clip(true)
          .border({ width: { top: 0.5 }, color: surfacesOf(this.pal()).hairline })
        }
      }
    }
    .width('100%')
    .backgroundColor(surfaceFillOf(this.pal(), 'surface.base'))
    .borderRadius(R_LG)
    .border({ width: 0.5, color: surfacesOf(this.pal()).hairline })
    .clip(true)
  }
}

@Component
export struct ReviewSheet {
  turnLabel: string = '';
  turnID: number = 0;
  files: TurnChangedFile[] = [];
  totalAdded: number = 0;
  totalRemoved: number = 0;
  focusPath: string = '';
  @Prop theme: string = 'dark';
  @StorageProp('appTheme') appTheme: string = '';

  onFetchContext: (turnID: number, path: string) => Promise<TurnFileContext> =
    async (turnID: number, path: string): Promise<TurnFileContext> => {
      return { available: false };
    };
  onRevertFile: (turnID: number, path: string) => Promise<boolean> =
    async (): Promise<boolean> => false;
  onAddCodeComment: (turnID: number, filePath: string, body: string) => Promise<void> =
    async (): Promise<void> => {};
  onSubmitCodeComments: (turnID: number) => Promise<void> =
    async (): Promise<void> => {};
  @Prop draftCommentCount: number = 0;
  onThresholdBuzz: () => void = () => {};
  onClose: () => void = () => {};

  @State sheetOffsetY: number = 640;
  @State backdropOpacity: number = 0;
  @State dragY: number = 0;
  @State commentDraft: string = '';
  @State commentStatus: string = '';
  private closing: boolean = false;
  private thresholdCrossed: boolean = false;

  aboutToAppear(): void {
    animateTo(animPhysicsSpring(0), () => {
      this.sheetOffsetY = 0;
      this.backdropOpacity = 1;
    });
  }

  private themeId(): string {
    return this.appTheme.length > 0 ? this.appTheme : this.theme;
  }

  private pal(): Palette {
    return paletteOf(this.themeId());
  }

  private triggerClose(velocity: number = 0): void {
    if (this.closing) {
      return;
    }
    this.closing = true;
    const p: AnimateParam = animPhysicsSpring(velocity);
    p.onFinish = () => {
      this.onClose();
    };
    animateTo(p, () => {
      this.sheetOffsetY = 760;
      this.dragY = 0;
      this.backdropOpacity = 0;
    });
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      // 半透明遮罩（点击一步关闭）
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(withAlpha(this.pal().appBg, 0.62))
        .opacity(this.backdropOpacity)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
        .onClick(() => {
          this.triggerClose();
        })

      // 从下向上弹出的圆角卡片
      Column() {
        // 顶部交互手柄 + 标题栏（支持 1:1 跟手下拉关闭）
        Column() {
          Row() {
            Row()
              .width(40)
              .height(4)
              .borderRadius(2)
              .backgroundColor(surfacesOf(this.pal()).hairline)
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding({ top: 10, bottom: 6 })

          Row({ space: SP_2 }) {
            SymbolGlyph($r('sys.symbol.doc_text'))
              .fontSize(16)
              .fontColor([this.pal().accent])
            Text('Review')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.pal().textPrimary)
              .layoutWeight(1)
            Button({ type: ButtonType.Normal }) {
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize(15)
                .fontColor([this.pal().textMuted])
            }
            .width(32)
            .height(32)
            .backgroundColor(Color.Transparent)
            .borderRadius(16)
            .accessibilityText('关闭审查面板')
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
            .onClick(() => {
              this.triggerClose();
            })
          }
          .width('100%')
          .padding({ left: SP_3, right: SP_2, bottom: SP_2 })
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
        .border({ width: { bottom: 0.5 }, color: surfacesOf(this.pal()).hairline })
        .gesture(
          PanGesture({ direction: PanDirection.Down, distance: 4 })
            .onActionStart(() => {
              this.thresholdCrossed = false;
            })
            .onActionUpdate((ev: GestureEvent) => {
              const dy: number = ev.offsetY > 0 ? ev.offsetY : 0;
              this.dragY = dy;
              this.backdropOpacity = Math.max(0.1, 1 - dy / 360);
              if (!this.thresholdCrossed && dy >= DISMISS_DRAG_VP) {
                this.thresholdCrossed = true;
                this.onThresholdBuzz();
              } else if (this.thresholdCrossed && dy < DISMISS_DRAG_VP - 12) {
                this.thresholdCrossed = false;
              }
            })
            .onActionEnd((ev: GestureEvent) => {
              if (this.dragY >= DISMISS_DRAG_VP || ev.velocityY > 500) {
                const v: number = ev.velocityY > 0 ? Math.min(10, ev.velocityY / 200) : 2;
                this.triggerClose(v);
              } else {
                animateTo(animPhysicsSpring(0), () => {
                  this.dragY = 0;
                  this.backdropOpacity = 1;
                });
              }
            }),
        )

        // 轮次上下文条：`For Turn <提问摘要>` + 统计
        Row({ space: SP_2 }) {
          Text('For Turn')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.pal().textSecondary)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
            .borderRadius(R_MD)
          Text(this.turnLabel.length > 0 ? this.turnLabel : `${this.files.length} files changed`)
            .fontSize(FS_META)
            .fontColor(this.pal().textPrimary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(`+${this.totalAdded}`)
            .fontSize(11)
            .fontFamily('monospace')
            .fontColor(this.pal().successText)
          Text(`-${this.totalRemoved}`)
            .fontSize(11)
            .fontFamily('monospace')
            .fontColor(this.pal().dangerText)
        }
        .width('100%')
        .padding({ left: SP_3, right: SP_3, top: SP_2, bottom: SP_2 })
        .border({ width: { bottom: 0.5 }, color: surfacesOf(this.pal()).hairline })
        .alignItems(VerticalAlign.Center)

        // 代码 Review 批注快捷输入条 + 批量发送按钮（与 Web ReviewPanel 同源）
        if (this.turnID > 0) {
          Row({ space: SP_2 }) {
            TextInput({ text: this.commentDraft, placeholder: '添加代码 Review 批注…' })
              .layoutWeight(1)
              .height(34)
              .fontSize(FS_CAPTION)
              .fontColor(this.pal().textPrimary)
              .placeholderColor(this.pal().textMuted)
              .backgroundColor(surfaceFillOf(this.pal(), 'surface.input'))
              .border({ width: STROKE_HAIRLINE, color: surfacesOf(this.pal()).hairline })
              .borderRadius(R_MD)
              .padding({ left: SP_2, right: SP_2 })
              .onChange((v: string) => {
                this.commentDraft = v;
              })
            Row() {
              Text('批注')
                .fontSize(FS_CAPTION)
                .fontColor(this.pal().accent)
            }
            .height(34)
            .padding({ left: SP_2, right: SP_2 })
            .borderRadius(R_MD)
            .border({ width: STROKE_HAIRLINE, color: this.pal().accent })
            .alignItems(VerticalAlign.Center)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .onClick(() => {
              const body: string = this.commentDraft.trim();
              if (body.length === 0) {
                return;
              }
              const targetPath: string = this.focusPath.length > 0
                ? this.focusPath
                : (this.files.length > 0 ? this.files[0].path : '');
              this.onAddCodeComment(this.turnID, targetPath, body)
                .then(() => {
                  this.commentDraft = '';
                  this.commentStatus = '已添加批注草稿';
                })
                .catch(() => {
                  this.commentStatus = '添加批注失败';
                });
            })
            if (this.draftCommentCount > 0) {
              Row() {
                Text(`发送 (${this.draftCommentCount})`)
                  .fontSize(FS_CAPTION)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.pal().successText)
              }
              .height(34)
              .padding({ left: SP_2, right: SP_2 })
              .borderRadius(R_MD)
              .border({ width: STROKE_HAIRLINE, color: this.pal().successText })
              .alignItems(VerticalAlign.Center)
              .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
              .onClick(() => {
                this.onSubmitCodeComments(this.turnID)
                  .then(() => {
                    this.commentStatus = '已发送全部 Review 批注';
                  })
                  .catch(() => {
                    this.commentStatus = '发送批注失败';
                  });
              })
            }
          }
          .width('100%')
          .padding({ left: SP_3, right: SP_3, top: SP_1, bottom: SP_1 })
          .border({ width: { bottom: 0.5 }, color: surfacesOf(this.pal()).hairline })
          .alignItems(VerticalAlign.Center)
        }
        if (this.commentStatus.length > 0) {
          Text(this.commentStatus)
            .fontSize(11)
            .fontColor(this.pal().accent)
            .width('100%')
            .padding({ left: SP_3, right: SP_3, top: 2, bottom: 2 })
        }

        // 可滚动的文件 Diff 列表
        Scroll() {
          Column({ space: SP_3 }) {
            ForEach(this.files, (file: TurnChangedFile) => {
              ReviewFileCard({
                file: file,
                turnID: this.turnID,
                initialExpanded: this.focusPath.length === 0 || this.focusPath === file.path,
                theme: this.themeId(),
                onFetchContext: this.onFetchContext,
                onRevertFile: this.onRevertFile,
              })
            }, (file: TurnChangedFile) => file.path)
          }
          .width('100%')
          .padding(SP_3)
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Auto)
      }
      .width('100%')
      .height('88%')
      .backgroundColor(surfaceFillOf(this.pal(), 'surface.base'))
      .borderRadius({ topLeft: R_XL, topRight: R_XL })
      .border({ width: { top: 0.5 }, color: surfacesOf(this.pal()).hairline })
      .geometryTransition(this.turnID > 0 ? `xbot-review-card-${this.turnID}` : '')
      .clip(true)
      .translate({ y: this.sheetOffsetY + this.dragY })
    }
    .width('100%')
    .height('100%')
  }
}
