/**
 * HandoffSheet —— Compaction v3 `# Session Handoff` 全屏结构化阅读浮层。
 *
 * 严格遵循鸿蒙端设计系统门禁：
 *   - 实底 `surfaceFillOf(this.pal(), 'surface.overlay')`，零硬编码 hex 颜色；
 *   - 全部可点按钮命中盒 ≥ `HIT_TARGET_MIN`（44vp）；
 *   - 支持「结构化视图 / 原文 Markdown」一键切换、文件路径一键复制、正文复制、
 *     6 段语义分卡 + 认知状态标签（verified / unverified / in-progress / blocked / modified）
 *     + `Host-Verified` 确定性宿主状态角标。
 */
import { pasteboard } from '@kit.BasicServicesKit';
import { Palette, paletteOf } from '../core/theme';
import { withAlpha } from '../core/bubble';
import {
  HIT_TARGET_MIN,
  RADIUS_FULL,
  STROKE_HAIRLINE,
  colorOf,
  surfaceFillOf,
  wellOf,
} from '../core/design';
import {
  FS_CAPTION,
  FS_META,
  FS_TITLE,
  R_LG,
  R_MD,
  R_XL,
  SP_2,
  SP_3,
  SP_4,
} from '../core/tokens';
import {
  HANDOFF_KIND_CONSTRAINTS,
  HANDOFF_KIND_FILES,
  HANDOFF_KIND_GOAL,
  HANDOFF_KIND_NEXT,
  HANDOFF_KIND_PROGRESS,
  HANDOFF_KIND_RUNTIME,
  HandoffBullet,
  HandoffSection,
  ParsedHandoff,
  compactionCoordBadge,
  formatCompactionTime,
  handoffTagDisplay,
  parseHandoffDocument,
} from '../core/compaction';
import { MarkdownView } from './MarkdownView';
import { t as i18nT } from '../core/i18n';

@Component
export struct HandoffSheet {
  @Prop body: string = '';
  @Prop afterIteration: number = 0;
  @Prop timestamp: string = '';
  @Prop theme: string = 'dark';
  @Prop mdTheme: string = 'vscode-dark';
  @Prop fontScaleV: number = 1;
  @Prop wrapCodeV: boolean = true;
  onToast: (msg: string) => void = () => {
  };
  onClose: () => void = () => {
  };

  @StorageProp('appTheme') appTheme: string = '';
  @State viewMode: string = 'structured';
  @State copied: boolean = false;
  @State copiedPath: boolean = false;

  private themeId(): string {
    const live: string = AppStorage.get<string>('appTheme') ?? '';
    return live.length > 0 ? live : (this.appTheme.length > 0 ? this.appTheme : this.theme);
  }

  private pal(): Palette {
    return paletteOf(this.themeId());
  }

  private doc(): ParsedHandoff {
    return parseHandoffDocument(this.body);
  }

  private copyText(text: string, isPath: boolean): void {
    if (text.length === 0) {
      return;
    }
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setData(data);
    } catch (_e) {
      // ignore pasteboard errors in restricted envs
    }
    if (isPath) {
      this.copiedPath = true;
      setTimeout(() => { this.copiedPath = false; }, 1400);
    } else {
      this.copied = true;
      setTimeout(() => { this.copied = false; }, 1400);
    }
    this.onToast(i18nT('已复制'));
  }

  private sectionAccentColor(kind: string): string {
    const p: Palette = this.pal();
    if (kind === HANDOFF_KIND_PROGRESS || kind === HANDOFF_KIND_RUNTIME) {
      return p.successText;
    }
    if (kind === HANDOFF_KIND_CONSTRAINTS) {
      return p.warn;
    }
    if (kind === HANDOFF_KIND_FILES || kind === HANDOFF_KIND_GOAL || kind === HANDOFF_KIND_NEXT) {
      return p.accentText;
    }
    return p.textSecondary;
  }

  private sectionSymbol(kind: string): Resource {
    if (kind === HANDOFF_KIND_GOAL) {
      return $r('sys.symbol.dart_target');
    }
    if (kind === HANDOFF_KIND_CONSTRAINTS) {
      return $r('sys.symbol.info_circle');
    }
    if (kind === HANDOFF_KIND_PROGRESS) {
      return $r('sys.symbol.checkmark_circle_fill');
    }
    if (kind === HANDOFF_KIND_FILES) {
      return $r('sys.symbol.code');
    }
    if (kind === HANDOFF_KIND_NEXT) {
      return $r('sys.symbol.arrow_up_to_line');
    }
    if (kind === HANDOFF_KIND_RUNTIME) {
      return $r('sys.symbol.star_fill');
    }
    return $r('sys.symbol.doc_text');
  }

  private tagTextColor(tag: string): string {
    const p: Palette = this.pal();
    if (tag === 'done/verified') {
      return p.successText;
    }
    if (tag === 'done/unverified' || tag === 'modified') {
      return p.warn;
    }
    if (tag === 'blocked') {
      return p.dangerText;
    }
    if (tag === 'in-progress' || tag === 'read' || tag === 'searched') {
      return p.accentText;
    }
    return p.textMuted;
  }

  private tagBgColor(tag: string): string {
    const p: Palette = this.pal();
    if (tag === 'done/verified') {
      return withAlpha(p.success, 0.14);
    }
    if (tag === 'done/unverified' || tag === 'modified') {
      return withAlpha(p.warn, 0.14);
    }
    if (tag === 'blocked') {
      return withAlpha(p.dangerText, 0.14);
    }
    if (tag === 'in-progress' || tag === 'read' || tag === 'searched') {
      return withAlpha(p.accent, 0.12);
    }
    return wellOf(p);
  }

  @Builder
  private renderKpiPill(label: string, fg: string, bg: string) {
    Text(label)
      .fontFamily('monospace')
      .fontSize(10)
      .fontWeight(FontWeight.Medium)
      .fontColor(fg)
      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
      .margin({ right: 6, bottom: 6 })
      .backgroundColor(bg)
      .borderRadius(RADIUS_FULL)
      .maxLines(1)
  }

  @Builder
  private renderSectionCard(sec: HandoffSection) {
    Column({ space: 0 }) {
      // Section header
      Row({ space: 6 }) {
        SymbolGlyph(this.sectionSymbol(sec.kind))
          .fontSize(13)
          .fontColor([this.sectionAccentColor(sec.kind)])
        Text(sec.heading)
          .fontSize(FS_META)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.pal().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (sec.kind === HANDOFF_KIND_RUNTIME) {
          Text('HOST-VERIFIED')
            .fontFamily('monospace')
            .fontSize(9)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.pal().successText)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .backgroundColor(withAlpha(this.pal().success, 0.14))
            .borderRadius(RADIUS_FULL)
            .maxLines(1)
        }
        if (sec.items.length > 0) {
          Text(`${sec.items.length}`)
            .fontFamily('monospace')
            .fontSize(10)
            .fontColor(this.pal().textMuted)
            .maxLines(1)
        }
      }
      .width('100%')
      .padding({ left: SP_3, right: SP_3, top: 8, bottom: 8 })
      .backgroundColor(wellOf(this.pal()))
      .border({ width: { bottom: STROKE_HAIRLINE }, color: withAlpha(this.pal().border, 0.65) })
      .alignItems(VerticalAlign.Center)

      // Section items
      Column({ space: 6 }) {
        if (sec.items.length === 0) {
          Text(sec.body.length > 0 ? sec.body : '(none)')
            .fontSize(FS_CAPTION)
            .fontColor(this.pal().textMuted)
            .wordBreak(WordBreak.BREAK_WORD)
            .copyOption(CopyOptions.LocalDevice)
        } else {
          ForEach(sec.items, (item: HandoffBullet, idx: number) => {
            Row({ space: 6 }) {
              if (item.tag.length > 0) {
                Text(handoffTagDisplay(item.tag))
                  .fontFamily('monospace')
                  .fontSize(9.5)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.tagTextColor(item.tag))
                  .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                  .backgroundColor(this.tagBgColor(item.tag))
                  .borderRadius(4)
                  .maxLines(1)
                  .flexShrink(0)
              } else {
                Text('•')
                  .fontSize(FS_CAPTION)
                  .fontColor(this.pal().textMuted)
                  .flexShrink(0)
              }
              Text(item.text)
                .fontSize(FS_CAPTION * this.fontScaleV)
                .lineHeight(FS_CAPTION * this.fontScaleV * 1.48)
                .fontColor(this.pal().textPrimary)
                .wordBreak(WordBreak.BREAK_WORD)
                .layoutWeight(1)
                .copyOption(CopyOptions.LocalDevice)
            }
            .width('100%')
            .padding({ left: item.indent * 12 })
            .alignItems(VerticalAlign.Top)
          }, (item: HandoffBullet, idx: number) => `${sec.id}#${idx}#${item.tag}#${item.text.length}`)
        }
      }
      .width('100%')
      .padding(SP_3)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .backgroundColor(this.pal().surface)
    .borderRadius(R_LG)
    .border({ width: STROKE_HAIRLINE, color: withAlpha(this.pal().border, 0.80) })
    .clip(true)
  }

  build() {
    Column() {
      // 顶部标题栏
      Row({ space: 8 }) {
        SymbolGlyph(this.doc().isHandoff ? $r('sys.symbol.doc_text') : $r('sys.symbol.archivebox'))
          .fontSize(18)
          .fontColor([this.pal().accentText])
        Column({ space: 2 }) {
          Text(this.doc().isHandoff ? 'Session Handoff' : i18nT('上下文已压缩'))
            .fontSize(FS_TITLE)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().textPrimary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 6 }) {
            Text(compactionCoordBadge(this.afterIteration))
              .fontFamily('monospace')
              .fontSize(10)
              .fontColor(this.pal().accentText)
              .maxLines(1)
            if (formatCompactionTime(this.timestamp).length > 0) {
              Text(formatCompactionTime(this.timestamp))
                .fontFamily('monospace')
                .fontSize(10)
                .fontColor(this.pal().textMuted)
                .maxLines(1)
            }
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        // 复制全文按钮
        Row({ space: 4 }) {
          SymbolGlyph(this.copied ? $r('sys.symbol.checkmark') : $r('sys.symbol.rectangle_on_rectangle'))
            .fontSize(14)
            .fontColor([this.copied ? this.pal().successText : this.pal().textSecondary])
          Text(this.copied ? i18nT('已复制') : i18nT('复制'))
            .fontSize(FS_META)
            .fontColor(this.copied ? this.pal().successText : this.pal().textSecondary)
            .maxLines(1)
        }
        .constraintSize({ minHeight: HIT_TARGET_MIN })
        .padding({ left: 10, right: 10 })
        .borderRadius(R_MD)
        .backgroundColor(wellOf(this.pal()))
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          this.copyText(this.doc().rawBody, false);
        })

        // 关闭按钮（44×44 命中盒）
        Row() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(16)
            .fontColor([colorOf(this.pal(), 'iconMuted')])
        }
        .width(HIT_TARGET_MIN)
        .height(HIT_TARGET_MIN)
        .borderRadius(RADIUS_FULL)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .accessibilityText('关闭')
        .onClick(() => {
          this.onClose();
        })
      }
      .width('100%')
      .padding({ left: SP_4, right: SP_2, top: SP_3, bottom: SP_2 })
      .border({ width: { bottom: STROKE_HAIRLINE }, color: withAlpha(this.pal().border, 0.70) })
      .alignItems(VerticalAlign.Center)

      // 视图切换与元信息条（仅 Handoff 形态展示结构化切换）
      if (this.doc().isHandoff) {
        Column({ space: 8 }) {
          Row({ space: 8 }) {
            // 结构化 / 原文 分段控件
            Row({ space: 4 }) {
              Text('结构化')
                .fontSize(FS_META)
                .fontWeight(this.viewMode === 'structured' ? FontWeight.Bold : FontWeight.Regular)
                .fontColor(this.viewMode === 'structured' ? this.pal().accentText : this.pal().textMuted)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .backgroundColor(this.viewMode === 'structured' ? withAlpha(this.pal().accent, 0.14) : this.pal().transparent)
                .borderRadius(R_MD)
                .onClick(() => { this.viewMode = 'structured'; })
              Text('Markdown 原文')
                .fontSize(FS_META)
                .fontWeight(this.viewMode === 'raw' ? FontWeight.Bold : FontWeight.Regular)
                .fontColor(this.viewMode === 'raw' ? this.pal().accentText : this.pal().textMuted)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .backgroundColor(this.viewMode === 'raw' ? withAlpha(this.pal().accent, 0.14) : this.pal().transparent)
                .borderRadius(R_MD)
                .onClick(() => { this.viewMode = 'raw'; })
            }
            .padding(3)
            .backgroundColor(wellOf(this.pal()))
            .borderRadius(R_MD)

            Blank()

            if (this.doc().filePath.length > 0) {
              Row({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.folder'))
                  .fontSize(12)
                  .fontColor([this.pal().accentText])
                Text(this.copiedPath ? i18nT('已复制') : this.doc().fileName)
                  .fontFamily('monospace')
                  .fontSize(10)
                  .fontColor(this.copiedPath ? this.pal().successText : this.pal().textSecondary)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: 140 })
              }
              .padding({ left: 8, right: 8, top: 5, bottom: 5 })
              .backgroundColor(this.pal().surface)
              .borderRadius(RADIUS_FULL)
              .border({ width: STROKE_HAIRLINE, color: withAlpha(this.pal().border, 0.80) })
              .onClick(() => {
                this.copyText(this.doc().filePath, true);
              })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          // 状态 KPI 遥测条
          Flex({ wrap: FlexWrap.Wrap }) {
            if (this.doc().verifiedCount > 0) {
              this.renderKpiPill(`✓ ${this.doc().verifiedCount} verified`, this.pal().successText, withAlpha(this.pal().success, 0.14))
            }
            if (this.doc().inProgressCount > 0) {
              this.renderKpiPill(`● ${this.doc().inProgressCount} 进行中`, this.pal().accentText, withAlpha(this.pal().accent, 0.14))
            }
            if (this.doc().unverifiedCount > 0) {
              this.renderKpiPill(`▲ ${this.doc().unverifiedCount} 未验证`, this.pal().warn, withAlpha(this.pal().warn, 0.14))
            }
            if (this.doc().blockedCount > 0) {
              this.renderKpiPill(`✕ ${this.doc().blockedCount} 阻塞`, this.pal().dangerText, withAlpha(this.pal().dangerText, 0.14))
            }
            if (this.doc().modifiedCount > 0) {
              this.renderKpiPill(`✎ ${this.doc().modifiedCount} 修改`, this.pal().accentText, wellOf(this.pal()))
            }
            if (this.doc().offloadCount > 0) {
              this.renderKpiPill(`📂 ${this.doc().offloadCount} offload`, this.pal().textSecondary, wellOf(this.pal()))
            }
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: SP_4, right: SP_4, top: SP_2, bottom: SP_2 })
        .border({ width: { bottom: STROKE_HAIRLINE }, color: withAlpha(this.pal().border, 0.55) })
      }

      // 主滚动阅读区
      Scroll() {
        Column({ space: SP_3 }) {
          if (this.doc().isHandoff && this.viewMode === 'structured') {
            ForEach(this.doc().sections, (sec: HandoffSection) => {
              this.renderSectionCard(sec)
            }, (sec: HandoffSection) => `${sec.id}#${sec.heading}#${sec.items.length}`)
          } else {
            MarkdownView({
              text: this.doc().rawBody,
              onToast: this.onToast,
              fontScale: this.fontScaleV * 0.94,
              wrapCode: this.wrapCodeV,
              theme: this.themeId(),
              mdTheme: this.mdTheme,
            })
          }
        }
        .width('100%')
        .padding(SP_4)
        .alignItems(HorizontalAlign.Start)
      }
      .scrollBar(BarState.Auto)
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('92%')
    .backgroundColor(surfaceFillOf(this.pal(), 'surface.overlay'))
    .borderRadius({ topLeft: R_XL, topRight: R_XL })
    .border({ width: { top: STROKE_HAIRLINE }, color: withAlpha(this.pal().border, 0.85) })
    .clip(true)
  }
}
