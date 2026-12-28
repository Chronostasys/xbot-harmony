/**
 * SystemEventCard.ets — Flagship HarmonyOS card for unified system & async
 * notification events (`xbot.notification/v1`).
 *
 * Design principles (user-approved flagship Porcelain Light / Obsidian Dark):
 *   - 95% monochrome restraint: verified `sys.symbol.*` icons, `STROKE_HAIRLINE`
 *     borders, `surfaceFillOf(pal, 'surface.card')`, recessed `wellOf(pal)`
 *     monospace log well, zero rainbow icon circles, zero thick left stripes,
 *     zero emoji, zero hardcoded color literals.
 *   - Semantic color strictly scoped to tiny 5vp status dot (`success`/`dangerText`/`warn`).
 *   - Collapsed single-line header by default; tap expands details in place.
 *   - Multi-item batch renders as an inset-grouped `异步事件 · N` ledger with
 *     independent row expansion.
 *   - Single `interrupt` renders as a right-biased sleek neutral `补充` pill
 *     with full `MarkdownView` support.
 */
import {
  buildFallbackNotificationEnvelope,
  formatNotificationDuration,
  isAskAnswerEnvelope,
  isHiddenNotificationEnvelope,
  isInterjectEnvelope,
  notificationBatchHeader,
  notificationBodyOf,
  notificationHasDetails,
  notificationStatusTextOf,
  notificationStatusToneOf,
  notificationSubjectOf,
  notificationTitleOf,
  NotificationEnvelope,
  NotificationItem,
  NotificationKind,
} from '../core/notification';
import { Palette, paletteOf } from '../core/theme';
import { BUBBLE } from '../core/bubble';
import {
  colorOf,
  hairlineOf,
  PRESS_OPACITY,
  RADIUS_CARD,
  RADIUS_FULL,
  SPACE_HAIR,
  SPACE_SM,
  SPACE_XS,
  SPACE_XXS,
  STROKE_HAIRLINE,
  structuralRuleOf,
  surfaceFillOf,
  wellOf,
} from '../core/design';
import { FS_CAPTION, FS_META, R_MD, SP_1, SP_2, SP_3 } from '../core/tokens';
import { MarkdownView } from './MarkdownView';
import { animFast } from './anim';

const ICON_SIZE: number = 14;
const DOT_SIZE: number = 5;
const CHEVRON_SIZE: number = 12;
const COPY_BTN_SIZE: number = 26;
const LOG_MAX_H: number = 260;

function iconForKind(kind: NotificationKind): Resource {
  if (kind === 'bg_task') { return $r('sys.symbol.code'); }
  if (kind === 'subagent') { return $r('sys.symbol.person_2'); }
  if (kind === 'cron') { return $r('sys.symbol.clock'); }
  if (kind === 'interrupt') { return $r('sys.symbol.bolt_fill'); }
  if (kind === 'delivered') { return $r('sys.symbol.paperplane_fill'); }
  if (kind === 'structured') { return $r('sys.symbol.checkmark_circle'); }
  if (kind === 'ask_answer') { return $r('sys.symbol.checkmark_circle'); }
  if (kind === 'pre_turn_end') { return $r('sys.symbol.lightbulb'); }
  if (kind === 'loop') { return $r('sys.symbol.arrow_2_circlepath'); }
  if (kind === 'auto_retry') { return $r('sys.symbol.arrow_2_circlepath'); }
  if (kind === 'llm_error') { return $r('sys.symbol.exclamationmark_triangle'); }
  if (kind === 'truncated') { return $r('sys.symbol.exclamationmark_circle'); }
  if (kind === 'cancel') { return $r('sys.symbol.minus_circle'); }
  if (kind === 'restart') { return $r('sys.symbol.arrow_clockwise'); }
  return $r('sys.symbol.doc_text');
}

function dotColorOf(p: Palette, item: NotificationItem): string {
  const tone = notificationStatusToneOf(item);
  if (tone === 'success') { return colorOf(p, 'successText'); }
  if (tone === 'error') { return colorOf(p, 'dangerText'); }
  if (tone === 'warning') { return colorOf(p, 'warn'); }
  return colorOf(p, 'textMuted');
}

@Component
struct SystemEventItemRow {
  @Prop item: NotificationItem = { kind: 'async' };
  @Prop grouped: boolean = false;
  @Prop theme: string = 'dark';
  @StorageProp('appTheme') appTheme: string = '';
  @Prop mdTheme: string = 'vscode-dark';
  @Prop fontScaleV: number = 1;
  @Prop wrapCodeV: boolean = true;
  @State open: boolean = false;
  @State copied: boolean = false;
  onImage: (src: string) => void = (src: string) => {};
  loadImage: (src: string) => Promise<ArrayBuffer> = async (s: string): Promise<ArrayBuffer> => {
    return new ArrayBuffer(0);
  };
  onToast: (msg: string) => void = (msg: string) => {};
  onCopy: (text: string, what: string) => void = (text: string, what: string) => {};

  private themeId(): string {
    const live: string = AppStorage.get<string>('appTheme') ?? '';
    return live.length > 0 ? live : (this.appTheme.length > 0 ? this.appTheme : this.theme);
  }

  private pal(): Palette {
    return paletteOf(this.themeId());
  }

  private hasDetails(): boolean {
    return notificationHasDetails(this.item);
  }

  private isMonoBody(): boolean {
    return this.item.kind === 'bg_task' || this.item.kind === 'loop';
  }

  private exitLabel(): string {
    return this.item.exit_code !== undefined ? `exit ${this.item.exit_code}` : '';
  }

  build() {
    Column() {
      Row({ space: SPACE_XS }) {
        SymbolGlyph(iconForKind(this.item.kind))
          .fontSize(ICON_SIZE)
          .fontColor([colorOf(this.pal(), 'iconMuted')])
          .flexShrink(0)

        Row({ space: SPACE_XS }) {
          Text(notificationTitleOf(this.item))
            .fontSize(FS_CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(colorOf(this.pal(), 'textPrimary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .flexShrink(0)

          if (notificationSubjectOf(this.item).length > 0) {
            Text(notificationSubjectOf(this.item))
              .fontSize(FS_META)
              .fontFamily(this.item.kind === 'bg_task' || this.item.kind === 'subagent' ? 'monospace' : undefined)
              .fontColor(colorOf(this.pal(), 'textSecondary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
        }
        .layoutWeight(1)
        .alignItems(VerticalAlign.Center)

        Row({ space: SPACE_XS }) {
          if (this.exitLabel().length > 0) {
            Text(this.exitLabel())
              .fontSize(FS_META)
              .fontFamily('monospace')
              .fontColor(this.item.exit_code === 0
                ? colorOf(this.pal(), 'textMuted')
                : colorOf(this.pal(), 'dangerText'))
          }
          if (formatNotificationDuration(this.item.elapsed_ms).length > 0) {
            Text(formatNotificationDuration(this.item.elapsed_ms))
              .fontSize(FS_META)
              .fontColor(colorOf(this.pal(), 'textMuted'))
          }
          if (notificationStatusTextOf(this.item).length > 0) {
            Row({ space: SPACE_HAIR }) {
              Circle()
                .width(DOT_SIZE)
                .height(DOT_SIZE)
                .fill(dotColorOf(this.pal(), this.item))
              Text(notificationStatusTextOf(this.item))
                .fontSize(FS_META)
                .fontColor(colorOf(this.pal(), 'textSecondary'))
            }
            .alignItems(VerticalAlign.Center)
          }
          if (this.hasDetails()) {
            SymbolGlyph(this.open ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
              .fontSize(CHEVRON_SIZE)
              .fontColor([colorOf(this.pal(), 'iconMuted')])
          }
        }
        .flexShrink(0)
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .constraintSize({ minHeight: 40 })
      .padding({ left: SP_3, right: SP_3, top: SP_2, bottom: SP_2 })
      .alignItems(VerticalAlign.Center)
      .stateStyles({
        pressed: { .opacity(PRESS_OPACITY) },
        normal: { .opacity(1) },
      })
      .onClick(() => {
        if (!this.hasDetails()) { return; }
        this.getUIContext().animateTo(animFast(), () => {
          this.open = !this.open;
        });
      })

      if (this.open && this.hasDetails()) {
        Column({ space: SPACE_XS }) {
          if (this.item.task !== undefined && this.item.task.length > 0
            && (this.item.kind === 'bg_task' || this.item.kind === 'subagent')) {
            Row({ space: SPACE_XS }) {
              Text(this.item.kind === 'bg_task' ? `$ ${this.item.task}` : this.item.task)
                .fontSize(FS_META)
                .fontFamily('monospace')
                .fontColor(colorOf(this.pal(), 'textSecondary'))
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              if (this.item.id !== undefined && this.item.id.length > 0) {
                Text(`#${this.item.id}`)
                  .fontSize(FS_META)
                  .fontFamily('monospace')
                  .fontColor(colorOf(this.pal(), 'textMuted'))
                  .flexShrink(0)
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }

          if (this.item.error !== undefined && this.item.error.length > 0) {
            Text(this.item.error)
              .width('100%')
              .fontSize(FS_META)
              .fontFamily('monospace')
              .fontColor(colorOf(this.pal(), 'dangerText'))
              .padding({ left: SP_2, right: SP_2, top: SP_1, bottom: SP_1 })
              .backgroundColor(colorOf(this.pal(), 'dangerBg'))
              .borderRadius(R_MD)
              .wordBreak(WordBreak.BREAK_WORD)
              .copyOption(CopyOptions.LocalDevice)
          }

          if (notificationBodyOf(this.item).length > 0) {
            Stack({ alignContent: Alignment.TopEnd }) {
              Scroll() {
                if (this.isMonoBody()) {
                  Text(notificationBodyOf(this.item))
                    .width('100%')
                    .fontSize(FS_META)
                    .fontFamily('monospace')
                    .lineHeight(18)
                    .fontColor(colorOf(this.pal(), 'textSecondary'))
                    .wordBreak(WordBreak.BREAK_WORD)
                    .copyOption(CopyOptions.LocalDevice)
                } else {
                  MarkdownView({
                    text: notificationBodyOf(this.item),
                    onImage: (src: string) => {
                      this.onImage(src);
                    },
                    loadImage: (src: string) => {
                      return this.loadImage(src);
                    },
                    onToast: this.onToast,
                    fontScale: this.fontScaleV,
                    wrapCode: this.wrapCodeV,
                    theme: this.themeId(),
                    mdTheme: this.mdTheme,
                  })
                }
              }
              .width('100%')
              .constraintSize({ maxHeight: LOG_MAX_H })
              .padding({ left: SP_2, right: COPY_BTN_SIZE + SP_2, top: SP_2, bottom: SP_2 })

              Row() {
                SymbolGlyph(this.copied ? $r('sys.symbol.checkmark') : $r('sys.symbol.rectangle_on_rectangle'))
                  .fontSize(12)
                  .fontColor([colorOf(this.pal(), 'iconMuted')])
              }
              .width(COPY_BTN_SIZE)
              .height(COPY_BTN_SIZE)
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .margin({ top: SPACE_XXS, right: SPACE_XXS })
              .borderRadius(R_MD)
              .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
              .border({ width: STROKE_HAIRLINE, color: structuralRuleOf(this.pal()) })
              .accessibilityText(this.copied ? '已复制' : '复制内容')
              .stateStyles({
                pressed: { .opacity(PRESS_OPACITY) },
                normal: { .opacity(1) },
              })
              .onClick(() => {
                this.onCopy(notificationBodyOf(this.item), notificationTitleOf(this.item));
                this.copied = true;
              })
            }
            .width('100%')
            .backgroundColor(wellOf(this.pal()))
            .borderRadius(R_MD)
            .border({ width: STROKE_HAIRLINE, color: hairlineOf(this.pal()) })
          }
        }
        .width('100%')
        .padding({ left: SP_3, right: SP_3, top: SP_2, bottom: SP_2 })
        .border({ width: { top: STROKE_HAIRLINE }, color: hairlineOf(this.pal()) })
        .alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
    .backgroundColor(this.grouped ? undefined : surfaceFillOf(this.pal(), 'surface.card'))
    .borderRadius(this.grouped ? 0 : RADIUS_CARD)
    .border(this.grouped ? undefined : { width: STROKE_HAIRLINE, color: structuralRuleOf(this.pal()) })
    .clip(true)
  }
}

@Component
export struct SystemEventCard {
  @Prop envelope: NotificationEnvelope | null = null;
  @Prop fallbackContent: string = '';
  /** True when rendered inline inside IterBlocksView (no outer user-row horizontal padding). */
  @Prop inline: boolean = false;
  @Prop theme: string = 'dark';
  @StorageProp('appTheme') appTheme: string = '';
  @Prop mdTheme: string = 'vscode-dark';
  @Prop fontScaleV: number = 1;
  @Prop wrapCodeV: boolean = true;
  onImage: (src: string) => void = (src: string) => {};
  loadImage: (src: string) => Promise<ArrayBuffer> = async (s: string): Promise<ArrayBuffer> => {
    return new ArrayBuffer(0);
  };
  onToast: (msg: string) => void = (msg: string) => {};
  onCopy: (text: string, what: string) => void = (text: string, what: string) => {};

  private themeId(): string {
    const live: string = AppStorage.get<string>('appTheme') ?? '';
    return live.length > 0 ? live : (this.appTheme.length > 0 ? this.appTheme : this.theme);
  }

  private pal(): Palette {
    return paletteOf(this.themeId());
  }

  private resolved(): NotificationEnvelope {
    if (this.envelope !== null && this.envelope.items.length > 0) {
      return this.envelope;
    }
    return buildFallbackNotificationEnvelope(this.fallbackContent);
  }

  build() {
    if (!isHiddenNotificationEnvelope(this.resolved())) {
      Column({ space: SPACE_XXS }) {
        if (isAskAnswerEnvelope(this.resolved())) {
          Row() {
            Blank()
            Column({ space: SPACE_XS }) {
              Row({ space: SPACE_XS }) {
                Row({ space: SPACE_HAIR }) {
                  SymbolGlyph($r('sys.symbol.checkmark_circle'))
                    .fontSize(11)
                    .fontColor([colorOf(this.pal(), 'successText')])
                  Text(
                    ((this.resolved().items[0].selected?.length ?? 0) === 0 &&
                      (this.resolved().items[0].note ?? '').trim().length === 0)
                      ? '已确认'
                      : '已决策'
                  )
                    .fontSize(FS_META)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(colorOf(this.pal(), 'successText'))
                }
                .padding({ left: SP_1 + 2, right: SP_1 + 2, top: 2, bottom: 2 })
                .borderRadius(RADIUS_FULL)
                .backgroundColor(wellOf(this.pal()))
                .border({ width: STROKE_HAIRLINE, color: hairlineOf(this.pal()) })
                .flexShrink(0)

                if ((this.resolved().items[0].title ?? '').trim().length > 0) {
                  Text((this.resolved().items[0].title ?? '').trim())
                    .fontSize(FS_META)
                    .fontColor(colorOf(this.pal(), 'textMuted'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              if ((this.resolved().items[0].selected?.length ?? 0) > 0) {
                Flex({ wrap: FlexWrap.Wrap }) {
                  ForEach(
                    (this.resolved().items[0].selected ?? []) as string[],
                    (label: string, idx: number) => {
                      Row({ space: SPACE_HAIR }) {
                        SymbolGlyph($r('sys.symbol.checkmark'))
                          .fontSize(11)
                          .fontColor([colorOf(this.pal(), 'successText')])
                        Text(label)
                          .fontSize(FS_CAPTION)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(colorOf(this.pal(), 'textPrimary'))
                      }
                      .padding({ left: SP_2, right: SP_2, top: SP_1, bottom: SP_1 })
                      .margin({ right: SPACE_XS, bottom: SPACE_XXS })
                      .borderRadius(R_MD)
                      .backgroundColor(wellOf(this.pal()))
                      .border({ width: STROKE_HAIRLINE, color: structuralRuleOf(this.pal()) })
                    },
                    (label: string, idx: number) => `${label}#${idx}`,
                  )
                }
              }

              if ((this.resolved().items[0].note ?? '').trim().length > 0) {
                MarkdownView({
                  text: (this.resolved().items[0].note ?? '').trim(),
                  onImage: (src: string) => {
                    this.onImage(src);
                  },
                  loadImage: (src: string) => {
                    return this.loadImage(src);
                  },
                  onToast: this.onToast,
                  fontScale: this.fontScaleV,
                  wrapCode: this.wrapCodeV,
                  theme: this.themeId(),
                  mdTheme: this.mdTheme,
                })
              }
            }
            .constraintSize({ maxWidth: '84%' })
            .padding({ left: SP_3, right: SP_3, top: SP_2, bottom: SP_2 })
            .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
            .borderRadius(RADIUS_CARD)
            .border({ width: STROKE_HAIRLINE, color: structuralRuleOf(this.pal()) })
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
        } else if (isInterjectEnvelope(this.resolved())) {
        Row() {
          Blank()
          Column({ space: SPACE_XXS }) {
            Row({ space: SPACE_HAIR }) {
              SymbolGlyph($r('sys.symbol.bolt_fill'))
                .fontSize(11)
                .fontColor([colorOf(this.pal(), 'iconMuted')])
              Text('补充')
                .fontSize(FS_META)
                .fontWeight(FontWeight.Medium)
                .fontColor(colorOf(this.pal(), 'textSecondary'))
            }
            .padding({ left: SP_1 + 2, right: SP_1 + 2, top: 2, bottom: 2 })
            .borderRadius(RADIUS_FULL)
            .backgroundColor(wellOf(this.pal()))
            .border({ width: STROKE_HAIRLINE, color: hairlineOf(this.pal()) })

            MarkdownView({
              text: notificationBodyOf(this.resolved().items[0]),
              onImage: (src: string) => {
                this.onImage(src);
              },
              loadImage: (src: string) => {
                return this.loadImage(src);
              },
              onToast: this.onToast,
              fontScale: this.fontScaleV,
              wrapCode: this.wrapCodeV,
              theme: this.themeId(),
              mdTheme: this.mdTheme,
            })
          }
          .constraintSize({ maxWidth: '84%' })
          .padding({ left: SP_3, right: SP_3, top: SP_2, bottom: SP_2 })
          .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
          .borderRadius(RADIUS_CARD)
          .border({ width: STROKE_HAIRLINE, color: structuralRuleOf(this.pal()) })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
      } else if (this.resolved().items.length === 1) {
        SystemEventItemRow({
          item: this.resolved().items[0],
          grouped: false,
          theme: this.themeId(),
          mdTheme: this.mdTheme,
          fontScaleV: this.fontScaleV,
          wrapCodeV: this.wrapCodeV,
          onImage: this.onImage,
          loadImage: this.loadImage,
          onToast: this.onToast,
          onCopy: this.onCopy,
        })
      } else {
        Text(notificationBatchHeader(this.resolved().items.length))
          .fontSize(FS_META)
          .fontWeight(FontWeight.Medium)
          .fontColor(colorOf(this.pal(), 'textMuted'))
          .padding({ left: SPACE_XXS })

        Column() {
          ForEach(this.resolved().items as NotificationItem[], (item: NotificationItem, idx: number) => {
            Column() {
              if (idx > 0) {
                Divider()
                  .strokeWidth(STROKE_HAIRLINE)
                  .color(hairlineOf(this.pal()))
                  .margin({ left: SP_3 })
              }
              SystemEventItemRow({
                item: item,
                grouped: true,
                theme: this.themeId(),
                mdTheme: this.mdTheme,
                fontScaleV: this.fontScaleV,
                wrapCodeV: this.wrapCodeV,
                onImage: this.onImage,
                loadImage: this.loadImage,
                onToast: this.onToast,
                onCopy: this.onCopy,
              })
            }
            .width('100%')
          }, (item: NotificationItem, idx: number) => `${item.kind}#${item.id ?? ''}#${idx}`)
        }
        .width('100%')
        .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
        .borderRadius(RADIUS_CARD)
        .border({ width: STROKE_HAIRLINE, color: structuralRuleOf(this.pal()) })
        .clip(true)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(this.inline ? { top: SPACE_XXS, bottom: SPACE_XXS } : { left: BUBBLE.assistantPadX, right: BUBBLE.assistantPadX })
    .margin(this.inline ? { top: SPACE_XXS, bottom: SPACE_XXS } : { top: BUBBLE.rowPadY, bottom: BUBBLE.rowPadY })
    }
  }
}
