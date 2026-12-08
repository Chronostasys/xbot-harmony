/**
 * TurnFooterView.ets —— 已完成助手轮次的底部交互栏（web `TurnFooter.tsx` 同构）。
 *
 * 1. 文件改动汇总卡片（`N files changed +A -R > [Review]`）：
 *    - 点击左侧展开/折叠该轮改动文件列表（文件名 + 路径 + 单文件 +A -R）；
 *    - 点击右侧 `Review` 按钮或任意文件行，弹出底部 `ReviewSheet` 查看完整 diff 与上下文。
 * 2. 静态操作与时间行（`[复制] [👍] [👎] 4m ago`）：
 *    - 一键复制回复正文；
 *    - 点赞 / 点踩与后端 `/api/feedback`（SQLite）实时同步，供后续 DPO / RL 使用；
 *    - 相对时间展示。
 */
import { ChangedFileStat, HistoryIteration } from '../core/types';
import { Palette, paletteOf, surfacesOf } from '../core/theme';
import { FS_CAPTION, FS_META, R_MD, R_LG, SP_1, SP_2, SP_3 } from '../core/tokens';
import { PRESS_OPACITY, RADIUS_CHIP, surfaceFillOf } from '../core/design';
import {
  TurnChangedFile,
  TurnDiffSummary,
  aggregateTurnDiffs,
  formatRelativeTime,
} from '../core/turnreview';

const COLOR_ADD: string = '#10B981';
const COLOR_DEL: string = '#F43F5E';

@Component
export struct TurnFooterView {
  @Prop iterations: HistoryIteration[] = [];
  @Prop changedFiles: ChangedFileStat[] = [];
  @Prop cwd: string = '';
  @Prop replyText: string = '';
  @Prop timestamp: string = '';
  @Prop feedbackRating: number = 0;
  @Prop theme: string = 'dark';
  @StorageProp('appTheme') appTheme: string = '';

  onOpenReview: (summary: TurnDiffSummary, focusPath: string) => void =
    (summary: TurnDiffSummary, focusPath: string) => {};
  onCopyReply: (text: string) => void = (text: string) => {};
  onRate: (target: number) => void = (target: number) => {};

  @State filesExpanded: boolean = false;
  @State copied: boolean = false;

  private themeId(): string {
    return this.appTheme.length > 0 ? this.appTheme : this.theme;
  }

  private pal(): Palette {
    return paletteOf(this.themeId());
  }

  private diffSummary(): TurnDiffSummary {
    return aggregateTurnDiffs(this.iterations, this.cwd, this.changedFiles);
  }

  private relTimeText(): string {
    return formatRelativeTime(this.timestamp, Date.now());
  }

  build() {
    Column({ space: SP_2 }) {
      // 1. 改动文件汇总卡片（有文件改动时显示）
      if (this.diffSummary().files.length > 0) {
        this.ChangedFilesCard(this.diffSummary())
      }

      // 2. 底部静态操作栏（复制 / 点赞 / 点踩 / 相对时间）
      Row({ space: 4 }) {
        if (this.replyText.length > 0) {
          Button({ type: ButtonType.Normal }) {
            SymbolGlyph(this.copied ? $r('sys.symbol.checkmark') : $r('sys.symbol.rectangle_on_rectangle'))
              .fontSize(14)
              .fontColor([this.copied ? COLOR_ADD : this.pal().textMuted])
          }
          .width(28)
          .height(28)
          .backgroundColor(Color.Transparent)
          .borderRadius(6)
          .accessibilityText('复制回复')
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
          .onClick(() => {
            this.onCopyReply(this.replyText);
            this.copied = true;
            setTimeout(() => {
              this.copied = false;
            }, 1500);
          })
        }

        Button({ type: ButtonType.Normal }) {
          SymbolGlyph($r('sys.symbol.hand_thumbsup'))
            .fontSize(14)
            .fontColor([this.feedbackRating === 1 ? COLOR_ADD : this.pal().textMuted])
        }
        .width(28)
        .height(28)
        .backgroundColor(Color.Transparent)
        .borderRadius(6)
        .accessibilityText('有帮助')
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
        .onClick(() => {
          this.onRate(1);
        })

        Button({ type: ButtonType.Normal }) {
          SymbolGlyph($r('sys.symbol.hand_thumbsdown'))
            .fontSize(14)
            .fontColor([this.feedbackRating === -1 ? COLOR_DEL : this.pal().textMuted])
        }
        .width(28)
        .height(28)
        .backgroundColor(Color.Transparent)
        .borderRadius(6)
        .accessibilityText('需改进')
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
        .onClick(() => {
          this.onRate(-1);
        })

        if (this.relTimeText().length > 0) {
          Text(this.relTimeText())
            .fontSize(FS_META)
            .fontColor(this.pal().textMuted)
            .margin({ left: 4 })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .margin({ top: SP_2 })
  }

  @Builder
  ChangedFilesCard(summary: TurnDiffSummary) {
    Column() {
      // 头部行：`N files changed +A -R >` + `[Review]`
      Row({ space: SP_2 }) {
        Row({ space: 6 }) {
          Text(`${summary.files.length} ${summary.files.length === 1 ? 'file' : 'files'} changed`)
            .fontSize(FS_CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.pal().textPrimary)
          Text(`+${summary.totalAdded}`)
            .fontSize(FS_META)
            .fontFamily('monospace')
            .fontColor(COLOR_ADD)
          Text(`-${summary.totalRemoved}`)
            .fontSize(FS_META)
            .fontFamily('monospace')
            .fontColor(COLOR_DEL)
          SymbolGlyph(this.filesExpanded ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
            .fontSize(12)
            .fontColor([this.pal().textMuted])
        }
        .layoutWeight(1)
        .alignItems(VerticalAlign.Center)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
        .onClick(() => {
          this.filesExpanded = !this.filesExpanded;
        })

        Button({ type: ButtonType.Normal }) {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.doc_text'))
              .fontSize(12)
              .fontColor([this.pal().textSecondary])
            Text('Review')
              .fontSize(FS_META)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.pal().textPrimary)
          }
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
        }
        .backgroundColor(surfaceFillOf(this.pal(), 'surface.base'))
        .borderRadius(RADIUS_CHIP)
        .border({ width: 0.5, color: surfacesOf(this.pal()).hairline })
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
        .onClick(() => {
          this.onOpenReview(summary, '');
        })
      }
      .width('100%')
      .padding({ left: SP_3, right: SP_2, top: SP_2, bottom: SP_2 })
      .alignItems(VerticalAlign.Center)

      // 展开后的单文件列表
      if (this.filesExpanded) {
        Column({ space: 2 }) {
          ForEach(summary.files, (file: TurnChangedFile) => {
            Row({ space: 6 }) {
              Text(file.fileName)
                .fontSize(FS_META)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.pal().textPrimary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (file.dirPath.length > 0) {
                Text(file.dirPath)
                  .fontSize(11)
                  .fontColor(this.pal().textMuted)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
              } else {
                Blank().layoutWeight(1)
              }
              Text(`+${file.added}`)
                .fontSize(11)
                .fontFamily('monospace')
                .fontColor(COLOR_ADD)
              Text(`-${file.removed}`)
                .fontSize(11)
                .fontFamily('monospace')
                .fontColor(COLOR_DEL)
            }
            .width('100%')
            .padding({ left: SP_2, right: SP_2, top: 6, bottom: 6 })
            .borderRadius(R_MD)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
            .onClick(() => {
              this.onOpenReview(summary, file.path);
            })
          }, (file: TurnChangedFile) => file.path)
        }
        .width('100%')
        .padding({ left: SP_1, right: SP_1, top: SP_1, bottom: SP_1 })
        .border({ width: { top: 0.5 }, color: surfacesOf(this.pal()).hairline })
      }
    }
    .width('100%')
    .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
    .borderRadius(R_LG)
    .border({ width: 0.5, color: surfacesOf(this.pal()).hairline })
    .clip(true)
  }
}
