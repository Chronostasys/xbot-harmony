/**
 * ReviewSheet.ets —— 鸿蒙端底部弹出式 Turn Diff Review 面板（web `MobileReviewSheet` + `ReviewPanel` 同构）。
 *
 * - 从底部平滑滑入（`translate y` + 背景渐显），支持顶部手柄 1:1 跟手下拉关闭，点 `×` 或遮罩 1 步直退回对话。
 * - 按需调用 `onFetchContext(turnID, path)`（`GET /api/turn-diff`）补全完整文件上下文；
 * - 未改动区间由独立 `@Component ReviewGapBlock` 承载（避免带参 `@Builder` 首帧快照不刷新），
 *   并按有界步长（+10 / +50）分批展开，彻底杜绝大文件一次性挂载上千行导致主线程卡死。
 */
import { Palette, paletteOf, surfacesOf } from '../core/theme';
import { FS_CAPTION, FS_META, R_LG, R_MD, R_XL, SP_1, SP_2, SP_3 } from '../core/tokens';
import { PRESS_OPACITY, surfaceFillOf } from '../core/design';
import { DiffFile, DiffLine, parseUnifiedDiff } from '../core/diffparse';
import {
  ParsedHunk,
  TurnChangedFile,
  TurnFileContext,
  splitDiffIntoHunks,
} from '../core/turnreview';

const COLOR_ADD: string = '#10B981';
const COLOR_DEL: string = '#F43F5E';
const BG_ADD: string = '#1F10B981';
const BG_DEL: string = '#1FF43F5E';
const DISMISS_DRAG_VP: number = 96;
/** 单次点击「+N more lines」最多展开的行数上限，防止千行文件一次性挂载上千节点卡死主线程。 */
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
 * 独立 `@Component` 承载单个折叠上下文区间（避免带参 `@Builder` 首帧快照问题）。
 * 状态完全内聚在 `@State topShown / bottomShown`，点击即刻增量渲染，且有界步长防主线程卡死。
 */
@Component
struct ReviewGapBlock {
  @Prop startLine: number = 1;
  @Prop endLine: number = 0;
  @Prop afterLines: string[] = [];
  @Prop canDown: boolean = false;
  @Prop canUp: boolean = false;
  @Prop theme: string = 'dark';
  @StorageProp('appTheme') appTheme: string = '';

  @State topShown: number = 0;
  @State bottomShown: number = 0;

  private themeId(): string {
    return this.appTheme.length > 0 ? this.appTheme : this.theme;
  }

  private pal(): Palette {
    return paletteOf(this.themeId());
  }

  private totalLines(): number {
    if (this.endLine < this.startLine || this.afterLines.length === 0) {
      return 0;
    }
    const clampedEnd: number = this.endLine > this.afterLines.length ? this.afterLines.length : this.endLine;
    return clampedEnd >= this.startLine ? clampedEnd - this.startLine + 1 : 0;
  }

  private remaining(): number {
    const total: number = this.totalLines();
    const shown: number = this.topShown + this.bottomShown;
    return total > shown ? total - shown : 0;
  }

  private sliceLines(fromLine: number, toLine: number): NumberedLine[] {
    const out: NumberedLine[] = [];
    if (toLine < fromLine) {
      return out;
    }
    const maxLen: number = this.afterLines.length;
    for (let ln = fromLine; ln <= toLine; ln++) {
      if (ln >= 1 && ln <= maxLen) {
        out.push(new NumberedLine(ln, this.afterLines[ln - 1]));
      }
    }
    return out;
  }

  private expandDown(step: number): void {
    const rem: number = this.remaining();
    if (rem <= 0) {
      return;
    }
    const add: number = step > rem ? rem : step;
    this.topShown = this.topShown + add;
  }

  private expandUp(step: number): void {
    const rem: number = this.remaining();
    if (rem <= 0) {
      return;
    }
    const add: number = step > rem ? rem : step;
    this.bottomShown = this.bottomShown + add;
  }

  private expandBatch(): void {
    const rem: number = this.remaining();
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
      Text(' ')
        .width(12)
        .fontSize(11)
        .fontFamily('monospace')
      Text(item.text)
        .fontSize(11.5)
        .fontFamily('monospace')
        .fontColor(this.pal().textSecondary)
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 4, right: 8, top: 1, bottom: 1 })
    .alignItems(VerticalAlign.Top)
  }

  build() {
    if (this.totalLines() > 0) {
      if (this.totalLines() <= 3 || this.remaining() === 0) {
        Column() {
          ForEach(
            this.sliceLines(this.startLine, this.startLine + this.totalLines() - 1),
            (item: NumberedLine) => {
              this.ContextLineRow(item)
            },
            (item: NumberedLine) => `all-${item.lineNum}`,
          )
        }
        .width('100%')
      } else {
        Column() {
          if (this.topShown > 0) {
            ForEach(
              this.sliceLines(this.startLine, this.startLine + this.topShown - 1),
              (item: NumberedLine) => {
                this.ContextLineRow(item)
              },
              (item: NumberedLine) => `t-${item.lineNum}`,
            )
          }

          Row({ space: 8 }) {
            Button({ type: ButtonType.Normal }) {
              Text(
                this.remaining() > MAX_BATCH_EXPAND_LINES
                  ? `+${this.remaining()} more lines (+${MAX_BATCH_EXPAND_LINES})`
                  : `+${this.remaining()} more lines`,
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
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding({ top: 5, bottom: 5 })
          .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
          .border({ width: { top: 0.5, bottom: 0.5 }, color: surfacesOf(this.pal()).hairline })

          if (this.bottomShown > 0) {
            ForEach(
              this.sliceLines(
                this.startLine + this.totalLines() - this.bottomShown,
                this.startLine + this.totalLines() - 1,
              ),
              (item: NumberedLine) => {
                this.ContextLineRow(item)
              },
              (item: NumberedLine) => `b-${item.lineNum}`,
            )
          }
        }
        .width('100%')
      }
    }
  }
}

@Component
struct ReviewFileCard {
  @Prop file: TurnChangedFile = new TurnChangedFile('', '', '', '', 0, 0, '');
  @Prop turnID: number = 0;
  @Prop initialExpanded: boolean = true;
  @Prop theme: string = 'dark';
  @StorageProp('appTheme') appTheme: string = '';

  onFetchContext: (turnID: number, path: string) => Promise<TurnFileContext> =
    async (turnID: number, path: string): Promise<TurnFileContext> => {
      return { available: false };
    };

  @State expanded: boolean = true;
  @State ctxLoaded: boolean = false;
  @State hunks: ParsedHunk[] = [];
  @State afterLines: string[] = [];

  aboutToAppear(): void {
    this.expanded = this.initialExpanded;
    this.parseHunksFrom(this.file.diff);
    this.fetchFullContext();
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
    const files: DiffFile[] = parseUnifiedDiff(src);
    if (files.length > 0) {
      this.hunks = splitDiffIntoHunks(files[0]);
    }
  }

  private fetchFullContext(): void {
    if (this.file.path.length === 0) {
      return;
    }
    this.onFetchContext(this.turnID, this.file.path)
      .then((res: TurnFileContext) => {
        this.ctxLoaded = true;
        if (res.diff !== undefined && res.diff.length > 0) {
          this.parseHunksFrom(res.diff);
        }
        if (res.available === true && res.binary !== true && res.after !== undefined && res.after.length > 0) {
          this.afterLines = res.after.split('\n');
        }
      })
      .catch(() => {
        this.ctxLoaded = true;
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
      Text(dl.kind === 'add' ? '+' : (dl.kind === 'del' ? '-' : ' '))
        .width(12)
        .fontSize(11)
        .fontFamily('monospace')
        .fontColor(dl.kind === 'add' ? COLOR_ADD : (dl.kind === 'del' ? COLOR_DEL : this.pal().textMuted))
        .textAlign(TextAlign.Center)
      Text(dl.text)
        .fontSize(11.5)
        .fontFamily('monospace')
        .fontColor(this.pal().textPrimary)
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 4, right: 8, top: 1, bottom: 1 })
    .backgroundColor(dl.kind === 'add' ? BG_ADD : (dl.kind === 'del' ? BG_DEL : Color.Transparent))
    .alignItems(VerticalAlign.Top)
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
          .fontColor(COLOR_ADD)
        Text(`-${this.file.removed}`)
          .fontSize(11)
          .fontFamily('monospace')
          .fontColor(COLOR_DEL)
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
          Column() {
            // 顶部未改动上下文
            if (this.afterLines.length > 0 && this.hunks[0].newStart > 1) {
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

                if (this.afterLines.length > 0 && idx + 1 < this.hunks.length) {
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
              .width('100%')
            }, (hunk: ParsedHunk, idx: number) => `hk-${idx}-${hunk.newStart}`)

            // 尾部未改动上下文
            if (this.afterLines.length > 0 && this.hunks[this.hunks.length - 1].newEnd < this.afterLines.length) {
              ReviewGapBlock({
                startLine: this.hunks[this.hunks.length - 1].newEnd + 1,
                endLine: this.afterLines.length,
                afterLines: this.afterLines,
                canDown: true,
                canUp: false,
                theme: this.themeId(),
              })
            }
          }
          .width('100%')
          .padding({ top: SP_1, bottom: SP_1 })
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
  @Prop turnLabel: string = '';
  @Prop turnID: number = 0;
  @Prop files: TurnChangedFile[] = [];
  @Prop totalAdded: number = 0;
  @Prop totalRemoved: number = 0;
  @Prop focusPath: string = '';
  @Prop theme: string = 'dark';
  @StorageProp('appTheme') appTheme: string = '';

  onFetchContext: (turnID: number, path: string) => Promise<TurnFileContext> =
    async (turnID: number, path: string): Promise<TurnFileContext> => {
      return { available: false };
    };
  onClose: () => void = () => {};

  @State sheetOffsetY: number = 640;
  @State backdropOpacity: number = 0;
  @State dragY: number = 0;
  private closing: boolean = false;

  aboutToAppear(): void {
    animateTo({ duration: 240, curve: Curve.EaseOut }, () => {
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

  private triggerClose(): void {
    if (this.closing) {
      return;
    }
    this.closing = true;
    animateTo({
      duration: 200,
      curve: Curve.EaseIn,
      onFinish: () => {
        this.onClose();
      },
    }, () => {
      this.sheetOffsetY = 720;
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
        .backgroundColor('#80000000')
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
        .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
        .border({ width: { bottom: 0.5 }, color: surfacesOf(this.pal()).hairline })
        .gesture(
          PanGesture({ direction: PanDirection.Down, distance: 4 })
            .onActionUpdate((ev: GestureEvent) => {
              const dy: number = ev.offsetY > 0 ? ev.offsetY : 0;
              this.dragY = dy;
              this.backdropOpacity = Math.max(0.1, 1 - dy / 360);
            })
            .onActionEnd((ev: GestureEvent) => {
              if (this.dragY >= DISMISS_DRAG_VP || ev.velocityY > 500) {
                this.triggerClose();
              } else {
                animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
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
            .fontColor(COLOR_ADD)
          Text(`-${this.totalRemoved}`)
            .fontSize(11)
            .fontFamily('monospace')
            .fontColor(COLOR_DEL)
        }
        .width('100%')
        .padding({ left: SP_3, right: SP_3, top: SP_2, bottom: SP_2 })
        .border({ width: { bottom: 0.5 }, color: surfacesOf(this.pal()).hairline })
        .alignItems(VerticalAlign.Center)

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
      .clip(true)
      .translate({ y: this.sheetOffsetY + this.dragY })
    }
    .width('100%')
    .height('100%')
  }
}
