/**
 * TurnFooterView.ets —— 已完成助手轮次的底部交互栏（web `TurnFooter.tsx` 同构）。
 *
 * 性能纪律（见 `docs/ARKTS-GOTCHAS.md`）：
 *   - `iterations` / `changedFiles` 为普通成员（严禁 `@Prop` 深拷贝整轮工具与 diff 数据）；
 *   - `summary` 与 `relTime` 在 `aboutToAppear()` 一次性算好缓存，`build()` 内零解析、零数组分配。
 */
import { ChangedFileStat, HistoryIteration } from '../core/types';
import { Palette, paletteOf, surfacesOf } from '../core/theme';
import { FS_CAPTION, FS_META, R_MD, R_LG, SP_1, SP_2, SP_3 } from '../core/tokens';
import { PRESS_OPACITY, RADIUS_CARD, RADIUS_CHIP, surfaceFillOf } from '../core/design';
import { animGentleSpring } from './anim';
import {
  TurnChangedFile,
  TurnDiffSummary,
  aggregateTurnDiffs,
  formatRelativeTime,
} from '../core/turnreview';

@Component
export struct TurnFooterView {
  /** 普通成员（非 @Prop）：已完成轮次的迭代/改动列表不可变，避免 ArkUI 每次父重绘深拷贝。 */
  turnID: number = 0;
  iterations: HistoryIteration[] = [];
  changedFiles: ChangedFileStat[] = [];
  cwd: string = '';
  timestamp: string = '';
  copyText: string = '';
  @Prop feedbackRating: number = 0;
  @Prop theme: string = 'dark';
  @StorageProp('appTheme') appTheme: string = '';

  onOpenReview: (summary: TurnDiffSummary, focusPath: string) => void =
    (summary: TurnDiffSummary, focusPath: string) => {};
  onRate: (target: number) => void = (target: number) => {};
  onCopyReply: (text: string) => void = (text: string) => {};

  @State filesExpanded: boolean = false;
  @State copied: boolean = false;

  /** 挂载时一次性聚合缓存，build() 内零重复解析 unified diff。 */
  private cachedSummary: TurnDiffSummary = new TurnDiffSummary([], 0, 0);
  private cachedRelTime: string = '';

  aboutToAppear(): void {
    this.cachedSummary = aggregateTurnDiffs(this.iterations, this.cwd, this.changedFiles);
    this.cachedRelTime = formatRelativeTime(this.timestamp, Date.now());
  }

  private themeId(): string {
    return this.appTheme.length > 0 ? this.appTheme : this.theme;
  }

  private pal(): Palette {
    return paletteOf(this.themeId());
  }

  private resolvedCopyText(): string {
    if (this.copyText.trim().length > 0) {
      return this.copyText;
    }
    for (let i = this.iterations.length - 1; i >= 0; i--) {
      const c: string | undefined = this.iterations[i].content;
      if (c !== undefined && c.trim().length > 0) {
        return c;
      }
    }
    return '';
  }

  build() {
    Column({ space: SP_2 }) {
      // 1. 改动文件汇总卡片（有文件改动时显示）
      if (this.cachedSummary.files.length > 0) {
        this.ChangedFilesCard(this.cachedSummary)
      }

      // 2. 底部静态操作栏（一键复制 / 点赞 / 点踩 / 相对时间；对齐 web TurnFooter.tsx）
      Row({ space: 4 }) {
        if (this.resolvedCopyText().length > 0) {
          Button({ type: ButtonType.Normal }) {
            SymbolGlyph(this.copied ? $r('sys.symbol.checkmark') : $r('sys.symbol.rectangle_on_rectangle'))
              .fontSize(14)
              .fontColor([this.copied ? this.pal().successText : this.pal().textMuted])
          }
          .width(28)
          .height(28)
          .backgroundColor(Color.Transparent)
          .borderRadius(6)
          .accessibilityText('复制回复')
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
          .onClick(() => {
            const text: string = this.resolvedCopyText();
            if (text.length > 0) {
              this.onCopyReply(text);
              this.copied = true;
            }
          })
        }

        Button({ type: ButtonType.Normal }) {
          SymbolGlyph($r('sys.symbol.hand_thumbsup'))
            .fontSize(14)
            .fontColor([this.feedbackRating === 1 ? this.pal().successText : this.pal().textMuted])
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
            .fontColor([this.feedbackRating === -1 ? this.pal().dangerText : this.pal().textMuted])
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

        if (this.cachedRelTime.length > 0) {
          Text(this.cachedRelTime)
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
            .fontColor(this.pal().successText)
          Text(`-${summary.totalRemoved}`)
            .fontSize(FS_META)
            .fontFamily('monospace')
            .fontColor(this.pal().dangerText)
          SymbolGlyph(this.filesExpanded ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
            .fontSize(12)
            .fontColor([this.pal().textMuted])
        }
        .layoutWeight(1)
        .alignItems(VerticalAlign.Center)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
        .onClick(() => {
          animateTo(animGentleSpring(), () => {
            this.filesExpanded = !this.filesExpanded;
          });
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
                .fontColor(this.pal().successText)
              Text(`-${file.removed}`)
                .fontSize(11)
                .fontFamily('monospace')
                .fontColor(this.pal().dangerText)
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
    .borderRadius(RADIUS_CARD)
    .border({ width: 0.5, color: surfacesOf(this.pal()).hairline })
    .geometryTransition(this.turnID > 0 ? `xbot-review-card-${this.turnID}` : '')
    .clip(true)
  }
}
