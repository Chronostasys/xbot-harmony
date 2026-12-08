/**
 * ReviewSheet.ets —— 鸿蒙端底部弹出式 Turn Diff Review 面板（web `MobileReviewSheet` + `ReviewPanel` 同构）。
 *
 * - 从底部平滑滑入（`translate y` + 背景渐显），支持顶部手柄 1:1 跟手下拉关闭，点 `×` 或遮罩 1 步直退回对话。
 * - 按需调用 `onFetchContext(turnID, path)`（`GET /api/turn-diff`）补全完整文件上下文；
 * - 未改动区间自动折叠为 `[ +N more lines ]  [ +10 ↓ ]  [ +10 ↑ ]`，随时按需展开阅读上下文。
 */
import { Palette, paletteOf, surfacesOf } from '../core/theme';
import { FS_CAPTION, FS_META, R_LG, R_MD, R_XL, SP_1, SP_2, SP_3 } from '../core/tokens';
import { PRESS_OPACITY, RADIUS_CHIP, surfaceFillOf } from '../core/design';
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

class GapExpandState {
  top: number;
  bottom: number;
  all: boolean;

  constructor(top: number, bottom: number, all: boolean) {
    this.top = top;
    this.bottom = bottom;
    this.all = all;
  }
}

class NumberedLine {
  lineNum: number;
  text: string;

  constructor(lineNum: number, text: string) {
    this.lineNum = lineNum;
    this.text = text;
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
  @State ctxDiff: string = '';
  @State afterLines: string[] = [];
  @State gapVersion: number = 0;

  private gapStates: Map<string, GapExpandState> = new Map<string, GapExpandState>();

  aboutToAppear(): void {
    this.expanded = this.initialExpanded;
    this.fetchFullContext();
  }

  private themeId(): string {
    return this.appTheme.length > 0 ? this.appTheme : this.theme;
  }

  private pal(): Palette {
    return paletteOf(this.themeId());
  }

  private fetchFullContext(): void {
    if (this.file.path.length === 0) {
      return;
    }
    this.onFetchContext(this.turnID, this.file.path)
      .then((res: TurnFileContext) => {
        this.ctxLoaded = true;
        if (res.diff !== undefined && res.diff.length > 0) {
          this.ctxDiff = res.diff;
        }
        if (res.available === true && res.binary !== true && res.after !== undefined && res.after.length > 0) {
          this.afterLines = res.after.split('\n');
        }
      })
      .catch(() => {
        this.ctxLoaded = true;
      });
  }

  private effectiveDiff(): string {
    return this.ctxDiff.length > 0 ? this.ctxDiff : this.file.diff;
  }

  private parsedHunks(): ParsedHunk[] {
    const src: string = this.effectiveDiff();
    if (src.length === 0) {
      return [];
    }
    const files: DiffFile[] = parseUnifiedDiff(src);
    if (files.length === 0) {
      return [];
    }
    return splitDiffIntoHunks(files[0]);
  }

  private getGapState(key: string): GapExpandState {
    const existing: GapExpandState | undefined = this.gapStates.get(key);
    return existing !== undefined ? existing : new GapExpandState(0, 0, false);
  }

  private expandGap(key: string, mode: string): void {
    const cur: GapExpandState = this.getGapState(key);
    if (mode === 'all') {
      this.gapStates.set(key, new GapExpandState(cur.top, cur.bottom, true));
    } else if (mode === 'down') {
      this.gapStates.set(key, new GapExpandState(cur.top + 10, cur.bottom, cur.all));
    } else {
      this.gapStates.set(key, new GapExpandState(cur.top, cur.bottom + 10, cur.all));
    }
    this.gapVersion = this.gapVersion + 1;
  }

  private sliceLines(startLine: number, endLine: number): NumberedLine[] {
    const out: NumberedLine[] = [];
    for (let ln = startLine; ln <= endLine; ln++) {
      if (ln >= 1 && ln <= this.afterLines.length) {
        out.push(new NumberedLine(ln, this.afterLines[ln - 1]));
      }
    }
    return out;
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

  @Builder
  GapBlock(gapKey: string, startLine: number, endLine: number, canDown: boolean, canUp: boolean, _ver: number) {
    if (endLine >= startLine && this.afterLines.length > 0) {
      if (
        this.getGapState(gapKey).all ||
        (endLine - startLine + 1) <= 3 ||
        (this.getGapState(gapKey).top + this.getGapState(gapKey).bottom) >= (endLine - startLine + 1)
      ) {
        Column() {
          ForEach(this.sliceLines(startLine, endLine), (item: NumberedLine) => {
            this.ContextLineRow(item)
          }, (item: NumberedLine) => `${gapKey}-${item.lineNum}`)
        }
        .width('100%')
      } else {
        Column() {
          if (this.getGapState(gapKey).top > 0) {
            ForEach(
              this.sliceLines(startLine, startLine + this.getGapState(gapKey).top - 1),
              (item: NumberedLine) => {
                this.ContextLineRow(item)
              },
              (item: NumberedLine) => `${gapKey}-t-${item.lineNum}`,
            )
          }

          Row({ space: 8 }) {
            Button({ type: ButtonType.Normal }) {
              Text(`+${(endLine - startLine + 1) - this.getGapState(gapKey).top - this.getGapState(gapKey).bottom} more lines`)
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
              this.expandGap(gapKey, 'all');
            })

            if (canDown) {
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
                this.expandGap(gapKey, 'down');
              })
            }

            if (canUp) {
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
                this.expandGap(gapKey, 'up');
              })
            }
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding({ top: 5, bottom: 5 })
          .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
          .border({ width: { top: 0.5, bottom: 0.5 }, color: surfacesOf(this.pal()).hairline })

          if (this.getGapState(gapKey).bottom > 0) {
            ForEach(
              this.sliceLines(endLine - this.getGapState(gapKey).bottom + 1, endLine),
              (item: NumberedLine) => {
                this.ContextLineRow(item)
              },
              (item: NumberedLine) => `${gapKey}-b-${item.lineNum}`,
            )
          }
        }
        .width('100%')
      }
    }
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
        if (this.parsedHunks().length === 0) {
          Text(this.ctxLoaded ? '无详细差异内容' : '正在加载改动详情…')
            .fontSize(FS_META)
            .fontColor(this.pal().textMuted)
            .padding(SP_3)
        } else {
          Column() {
            // 顶部未改动上下文
            if (this.afterLines.length > 0 && this.parsedHunks().length > 0) {
              this.GapBlock('lead', 1, this.parsedHunks()[0].newStart - 1, false, true, this.gapVersion)
            }

            ForEach(this.parsedHunks(), (hunk: ParsedHunk, idx: number) => {
              Column() {
                ForEach(hunk.lines, (dl: DiffLine, li: number) => {
                  this.HunkLineRow(dl)
                }, (dl: DiffLine, li: number) => `h-${idx}-${li}`)

                if (this.afterLines.length > 0 && idx + 1 < this.parsedHunks().length) {
                  this.GapBlock(
                    `mid-${idx}`,
                    hunk.newEnd + 1,
                    this.parsedHunks()[idx + 1].newStart - 1,
                    true,
                    true,
                    this.gapVersion,
                  )
                }
              }
              .width('100%')
            }, (hunk: ParsedHunk, idx: number) => `hk-${idx}-${hunk.newStart}`)

            // 尾部未改动上下文
            if (this.afterLines.length > 0 && this.parsedHunks().length > 0) {
              this.GapBlock(
                'trail',
                this.parsedHunks()[this.parsedHunks().length - 1].newEnd + 1,
                this.afterLines.length,
                true,
                false,
                this.gapVersion,
              )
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
