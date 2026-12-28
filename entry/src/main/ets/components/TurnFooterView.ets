/**
 * TurnFooterView.ets —— 已完成助手轮次的底部交互栏（web `TurnFooter.tsx` 同构）。
 *
 * 性能纪律（见 `docs/ARKTS-GOTCHAS.md`）：
 *   - `iterations` / `changedFiles` 为普通成员（严禁 `@Prop` 深拷贝整轮工具与 diff 数据）；
 *   - `summary` 与 `relTime` 在 `aboutToAppear()` 一次性算好缓存，`build()` 内零解析、零数组分配。
 */
import { ChangedFileStat, HistoryIteration, TurnArtifactRef } from '../core/types';
import { Palette, paletteOf, surfacesOf } from '../core/theme';
import { withAlpha } from '../core/bubble';
import { FS_CAPTION, FS_META, R_MD, R_LG, SP_1, SP_2, SP_3 } from '../core/tokens';
import { PRESS_OPACITY, RADIUS_CARD, RADIUS_CHIP, RADIUS_FULL, STROKE_HAIRLINE, surfaceFillOf } from '../core/design';
import { animGentleSpring } from './anim';
import {
  TurnChangedFile,
  TurnDiffSummary,
  aggregateTurnDiffs,
  formatRelativeTime,
} from '../core/turnreview';
import {
  ResolvedTurnArtifact,
  V6_ARTIFACTS_REV_KEY,
  aggregateTurnArtifacts,
  formatCompactArtifactBytes,
  getLiveArtifactsSnapshot,
  isLiveArtifactsLoaded,
  turnHasRawArtifacts,
} from '../core/turnartifact';

@Component
export struct TurnFooterView {
  /** 普通成员（非 @Prop）：已完成轮次的迭代/改动列表不可变，避免 ArkUI 每次父重绘深拷贝。 */
  turnID: number = 0;
  iterations: HistoryIteration[] = [];
  changedFiles: ChangedFileStat[] = [];
  turnArtifacts: TurnArtifactRef[] = [];
  cwd: string = '';
  timestamp: string = '';
  copyText: string = '';
  @Prop feedbackRating: number = 0;
  @Prop theme: string = 'dark';
  @StorageProp('appTheme') appTheme: string = '';
  @StorageProp(V6_ARTIFACTS_REV_KEY) artifactsRev: number = 0;

  onOpenReview: (summary: TurnDiffSummary, focusPath: string) => void =
    (summary: TurnDiffSummary, focusPath: string) => {};
  onOpenArtifact: (artifactId: string) => void = (artifactId: string) => {};
  onRate: (target: number) => void = (target: number) => {};
  onCopyReply: (text: string) => void = (text: string) => {};

  @State filesExpanded: boolean = false;
  @State copied: boolean = false;

  /** 挂载时一次性聚合缓存，build() 内零重复解析 unified diff。 */
  private cachedSummary: TurnDiffSummary = new TurnDiffSummary([], 0, 0);
  private cachedRelTime: string = '';
  private hasRawArts: boolean = false;
  private cachedArtifactsRev: number = -1;
  private cachedArtifacts: ResolvedTurnArtifact[] = [];

  aboutToAppear(): void {
    this.cachedSummary = aggregateTurnDiffs(this.iterations, this.cwd, this.changedFiles);
    this.cachedRelTime = formatRelativeTime(this.timestamp, Date.now());
    this.hasRawArts = turnHasRawArtifacts(this.iterations, this.turnArtifacts);
  }

  private resolvedArtifacts(): ResolvedTurnArtifact[] {
    if (!this.hasRawArts) {
      return [];
    }
    if (this.cachedArtifactsRev !== this.artifactsRev) {
      this.cachedArtifacts = aggregateTurnArtifacts(
        this.iterations,
        this.turnArtifacts,
        getLiveArtifactsSnapshot(),
        isLiveArtifactsLoaded(),
      );
      this.cachedArtifactsRev = this.artifactsRev;
    }
    return this.cachedArtifacts;
  }

  private artifactKindSymbol(kind: string): Resource {
    if (kind === 'image') { return $r('sys.symbol.picture'); }
    if (kind === 'code' || kind === 'html' || kind === 'svg' || kind === 'csv') { return $r('sys.symbol.code'); }
    return $r('sys.symbol.doc_text');
  }

  private artifactVersionLabel(art: ResolvedTurnArtifact): string {
    if (art.turnVersion > 0) {
      if (art.latestVersion > art.turnVersion) {
        return `v${art.turnVersion} · 最新 v${art.latestVersion}`;
      }
      return `v${art.turnVersion}`;
    }
    return art.latestVersion > 0 ? `v${art.latestVersion}` : '';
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
      // 0. 本轮已发布的产物交付卡片（位于改动文件卡片正上方，1:1 对齐 Web `TurnFooter.tsx:222` + `TurnArtifactCards.tsx`）
      if (this.resolvedArtifacts().length > 0) {
        Column({ space: SP_2 }) {
          ForEach(this.resolvedArtifacts(), (art: ResolvedTurnArtifact) => {
            this.ArtifactDeliverableCard(art)
          }, (art: ResolvedTurnArtifact) => `${art.key}#v${art.turnVersion}#l${art.latestVersion}#${art.reviewStatus}#c${art.draftCommentCount}#d${art.deleted ? 1 : 0}`)
        }
        .width('100%')
      }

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
  ArtifactDeliverableCard(art: ResolvedTurnArtifact) {
    Row({ space: 12 }) {
      // 左侧语义图标块（无冗余双层描边，柔和品牌浅底）
      Row() {
        SymbolGlyph(this.artifactKindSymbol(art.kind))
          .fontSize(16)
          .fontColor([art.deleted ? this.pal().textMuted : this.pal().accentText])
      }
      .width(34)
      .height(34)
      .borderRadius(10)
      .backgroundColor(art.deleted
        ? surfaceFillOf(this.pal(), 'surface.base')
        : withAlpha(this.pal().accent, 0.10))
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
      .margin({ top: 1 })

      // 中间：标题 + 版本 + 状态圆点徽标 + 2 行摘要
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Text(art.title)
            .fontSize(14)
            .fontWeight(600)
            .lineHeight(20)
            .fontColor(this.pal().textPrimary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)

          if (this.artifactVersionLabel(art).length > 0) {
            Text(this.artifactVersionLabel(art))
              .fontSize(11)
              .fontFamily('monospace')
              .fontWeight(500)
              .fontColor(this.pal().textMuted)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(RADIUS_FULL)
              .backgroundColor(this.pal().surfaceAlt)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (art.deleted || art.reviewStatus === 'waiting' || art.reviewStatus === 'proceeded' || art.draftCommentCount > 0) {
          Row({ space: 6 }) {
            if (art.deleted) {
              Text('已删除')
                .fontSize(11)
                .fontWeight(500)
                .fontColor(this.pal().textMuted)
                .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                .borderRadius(RADIUS_FULL)
                .backgroundColor(this.pal().surfaceAlt)
            } else {
              if (art.reviewStatus === 'waiting') {
                Row({ space: 4 }) {
                  Column()
                    .width(5)
                    .height(5)
                    .borderRadius(RADIUS_FULL)
                    .backgroundColor(this.pal().warn)
                  Text('待确认')
                    .fontSize(11)
                    .fontWeight(500)
                    .fontColor(this.pal().warn)
                }
                .padding({ left: 7, right: 8, top: 2, bottom: 2 })
                .borderRadius(RADIUS_FULL)
                .backgroundColor(withAlpha(this.pal().warn, 0.12))
                .alignItems(VerticalAlign.Center)
              }
              if (art.reviewStatus === 'proceeded') {
                Row({ space: 3 }) {
                  SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                    .fontSize(11)
                    .fontColor([this.pal().successText])
                  Text('已确认')
                    .fontSize(11)
                    .fontWeight(500)
                    .fontColor(this.pal().successText)
                }
                .padding({ left: 7, right: 8, top: 2, bottom: 2 })
                .borderRadius(RADIUS_FULL)
                .backgroundColor(withAlpha(this.pal().successText, 0.12))
                .alignItems(VerticalAlign.Center)
              }
              if (art.draftCommentCount > 0) {
                Text(`${art.draftCommentCount} 批注`)
                  .fontSize(11)
                  .fontWeight(500)
                  .fontColor(this.pal().accentText)
                  .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                  .borderRadius(RADIUS_FULL)
                  .backgroundColor(withAlpha(this.pal().accent, 0.12))
              }
            }
          }
          .alignItems(VerticalAlign.Center)
        }

        if (art.summary.length > 0) {
          Text(art.summary)
            .fontSize(12.5)
            .lineHeight(18)
            .fontColor(this.pal().textSecondary)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        } else if (art.fileName.length > 0 && art.fileName !== art.title) {
          Text(art.sizeBytes > 0
            ? `${art.fileName} · ${formatCompactArtifactBytes(art.sizeBytes)}`
            : art.fileName)
            .fontSize(11.5)
            .lineHeight(16)
            .fontFamily('monospace')
            .fontColor(this.pal().textMuted)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        } else if (art.sizeBytes > 0) {
          Text(formatCompactArtifactBytes(art.sizeBytes))
            .fontSize(11.5)
            .lineHeight(16)
            .fontFamily('monospace')
            .fontColor(this.pal().textMuted)
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      // 右侧克制箭头（不额外占宽，留足标题与摘要阅读空间）
      if (!art.deleted && art.id.length > 0) {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(13)
          .fontColor([this.pal().textMuted])
          .margin({ top: 10 })
      }
    }
    .width('100%')
    .padding({ left: SP_3, right: SP_3, top: 12, bottom: 12 })
    .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
    .borderRadius(RADIUS_CARD)
    .border({ width: STROKE_HAIRLINE, color: surfacesOf(this.pal()).hairline })
    .alignItems(VerticalAlign.Top)
    .opacity(art.deleted || art.id.length === 0 ? 0.6 : 1)
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(art.deleted || art.id.length === 0 ? 0.6 : 1) } })
    .onClick(() => {
      if (!art.deleted && art.id.length > 0) {
        this.onOpenArtifact(art.id);
      }
    })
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
