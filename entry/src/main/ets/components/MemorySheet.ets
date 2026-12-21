/**
 * MemorySheet.ets —— 鸿蒙端「长期记忆管理」原生面板（对齐 Web `MemoryPanel` / `/api/memory`）。
 *
 * 功能：
 *   - 分类筛选（全部 / fact / preference / decision / event / experience）+ 关键词搜索
 *   - 展示每条记忆的类型、作用域、重要度、关键词与正文
 *   - 就地编辑记忆正文并保存（`POST /api/memory/update`）
 *   - 删除记忆（`POST /api/memory/delete`）
 *
 * 严格遵循 xbot-harmony 门禁：
 *   - 零颜色字面量，统一 `palOnce()` / `colorOf` / `surfaceFillOf` / `hairlineOf`
 *   - 所有 `surface.input` 输入框均带 `STROKE_HAIRLINE` 结构边框
 *   - 所有自定义可点元素均带 `PRESS_OPACITY` 按压态；所有图标按钮均带 `accessibilityText`
 *   - 使用 `sheetTransition()` 底座过渡，零 `LoadingProgress`
 */
import { Palette, paletteOf, ShadowLayer, shadowLayersOf } from '../core/theme';
import { V6MemoryItem, filterMemoryItems } from '../core/interactions';
import {
  HIT_TARGET_MIN,
  INSET_ROW_X,
  PRESS_OPACITY,
  RADIUS_CARD,
  RADIUS_CHIP,
  RADIUS_PILL,
  RADIUS_SHEET,
  SHEET_ACTION_GLYPH,
  SHEET_WIDTH,
  SPACE_MD,
  SPACE_SM,
  SPACE_XS,
  SPACE_XXS,
  STROKE_HAIRLINE,
  SURFACE_CARD,
  colorOf,
  hairlineOf,
  structuralRuleOf,
  surfaceFillOf,
  typeOf,
} from '../core/design';
import { sheetTransition } from './anim';

const MEMORY_TYPES: string[] = ['all', 'fact', 'preference', 'decision', 'event', 'experience'];

function memTypeLabel(t: string): string {
  if (t === 'all') {
    return '全部';
  }
  if (t === 'fact') {
    return '事实';
  }
  if (t === 'preference') {
    return '偏好';
  }
  if (t === 'decision') {
    return '决策';
  }
  if (t === 'event') {
    return '事件';
  }
  if (t === 'experience') {
    return '经验';
  }
  return t;
}

@Component
export struct MemorySheet {
  @Prop theme: string = 'dark';
  @Prop loading: boolean = false;
  items: V6MemoryItem[] = [];

  onRefresh: () => void = () => {};
  onUpdate: (id: number, content: string, keywords: string, tags: string, importance: number) => Promise<void> =
    async (): Promise<void> => {};
  onDelete: (id: number) => Promise<void> = async (): Promise<void> => {};
  onClose: () => void = () => {};

  @State selectedType: string = 'all';
  @State query: string = '';
  @State editingId: number = 0;
  @State editDraft: string = '';
  @State feedback: string = '';

  private palCache: Palette | null = null;
  private palThemeCache: string = '';

  private palOnce(): Palette {
    const c: Palette | null = this.palCache;
    if (c !== null && this.palThemeCache === this.theme) {
      return c;
    }
    const fresh: Palette = paletteOf(this.theme);
    this.palCache = fresh;
    this.palThemeCache = this.theme;
    return fresh;
  }

  private cPrimary(): string {
    return this.palOnce().textPrimary;
  }

  private cSecondary(): string {
    return this.palOnce().textSecondary;
  }

  private cMuted(): string {
    return colorOf(this.palOnce(), 'iconMuted');
  }

  private cAccent(): string {
    return this.palOnce().accent;
  }

  private cDanger(): string {
    return colorOf(this.palOnce(), 'dangerText');
  }

  private bgOverlay(): string {
    return surfaceFillOf(this.palOnce(), 'surface.overlay');
  }

  private bgCard(): string {
    return surfaceFillOf(this.palOnce(), SURFACE_CARD);
  }

  private bgInput(): string {
    return surfaceFillOf(this.palOnce(), 'surface.input');
  }

  private cHairline(): string {
    return hairlineOf(this.palOnce());
  }

  private cStructural(): string {
    return structuralRuleOf(this.palOnce());
  }

  private sheetLayers(): ShadowLayer[] {
    return shadowLayersOf(this.palOnce(), 'sheet');
  }

  private visibleItems(): V6MemoryItem[] {
    return filterMemoryItems(this.items, this.selectedType, this.query);
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Row() {
        Blank()
      }
      .width('100%')
      .height('100%')
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      .onClick(() => {
        this.onClose();
      })

      Column({ space: SPACE_SM }) {
        // Header
        Row({ space: SPACE_XS }) {
          Text(`长期记忆 (${this.items.length})`)
            .fontSize(typeOf('type.headline').size)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.cPrimary())
            .layoutWeight(1)

          Row() {
            SymbolGlyph($r('sys.symbol.arrow_clockwise'))
              .fontSize(SHEET_ACTION_GLYPH)
              .fontColor([this.cMuted()])
          }
          .width(HIT_TARGET_MIN)
          .height(HIT_TARGET_MIN)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .accessibilityText('刷新长期记忆')
          .onClick(() => {
            this.onRefresh();
          })

          Row() {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(SHEET_ACTION_GLYPH)
              .fontColor([this.cMuted()])
          }
          .width(HIT_TARGET_MIN)
          .height(HIT_TARGET_MIN)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .accessibilityText('关闭记忆面板')
          .onClick(() => {
            this.onClose();
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // Search box
        TextInput({ text: this.query, placeholder: '搜索记忆内容或关键词…' })
          .width('100%')
          .height(38)
          .fontSize(typeOf('type.callout').size)
          .fontColor(this.cPrimary())
          .placeholderColor(this.cMuted())
          .backgroundColor(this.bgInput())
          .border({ width: STROKE_HAIRLINE, color: this.cStructural() })
          .borderRadius(RADIUS_CHIP)
          .padding({ left: SPACE_SM, right: SPACE_SM })
          .onChange((v: string) => {
            this.query = v;
          })

        // Category pills
        Scroll() {
          Row({ space: SPACE_XS }) {
            ForEach(MEMORY_TYPES, (tp: string) => {
              Row() {
                Text(memTypeLabel(tp))
                  .fontSize(typeOf('type.micro').size)
                  .fontWeight(this.selectedType === tp ? FontWeight.Medium : FontWeight.Regular)
                  .fontColor(this.selectedType === tp ? this.cAccent() : this.cSecondary())
              }
              .height(28)
              .padding({ left: SPACE_SM, right: SPACE_SM })
              .borderRadius(RADIUS_PILL)
              .backgroundColor(this.selectedType === tp ? this.bgCard() : Color.Transparent)
              .border({
                width: STROKE_HAIRLINE,
                color: this.selectedType === tp ? this.cAccent() : this.cStructural(),
              })
              .alignItems(VerticalAlign.Center)
              .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
              .onClick(() => {
                this.selectedType = tp;
              })
            }, (tp: string) => tp)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .clip(true)

        if (this.loading) {
          Text('加载中…')
            .fontSize(typeOf('type.caption').size)
            .fontColor(this.cMuted())
            .width('100%')
        }
        if (this.feedback.length > 0) {
          Text(this.feedback)
            .fontSize(typeOf('type.caption').size)
            .fontColor(this.cAccent())
            .width('100%')
        }

        // Memory items list
        Scroll() {
          Column({ space: SPACE_SM }) {
            if (this.visibleItems().length === 0) {
              Text('暂无匹配的长期记忆。')
                .fontSize(typeOf('type.body').size)
                .fontColor(this.cMuted())
                .padding({ top: SPACE_MD, bottom: SPACE_MD })
            } else {
              ForEach(this.visibleItems(), (item: V6MemoryItem) => {
                Column({ space: SPACE_XS }) {
                  Row({ space: SPACE_XS }) {
                    Text(memTypeLabel(item.type))
                      .fontSize(typeOf('type.micro').size)
                      .fontColor(this.cAccent())
                      .padding({ left: SPACE_XS, right: SPACE_XS, top: 2, bottom: 2 })
                      .borderRadius(RADIUS_CHIP)
                      .backgroundColor(this.bgOverlay())
                    Text(item.scope)
                      .fontSize(typeOf('type.micro').size)
                      .fontColor(this.cMuted())
                    Blank().layoutWeight(1)
                    if (this.editingId !== item.id) {
                      Row() {
                        Text('编辑')
                          .fontSize(typeOf('type.micro').size)
                          .fontColor(this.cSecondary())
                      }
                      .height(26)
                      .padding({ left: SPACE_XS, right: SPACE_XS })
                      .borderRadius(RADIUS_CHIP)
                      .alignItems(VerticalAlign.Center)
                      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                      .onClick(() => {
                        this.editingId = item.id;
                        this.editDraft = item.content;
                        this.feedback = '';
                      })
                    }
                    Row() {
                      Text('删除')
                        .fontSize(typeOf('type.micro').size)
                        .fontColor(this.cDanger())
                    }
                    .height(26)
                    .padding({ left: SPACE_XS, right: SPACE_XS })
                    .borderRadius(RADIUS_CHIP)
                    .alignItems(VerticalAlign.Center)
                    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                    .onClick(() => {
                      this.onDelete(item.id)
                        .then(() => {
                          this.feedback = '已删除记忆';
                        })
                        .catch(() => {
                          this.feedback = '删除失败';
                        });
                    })
                  }
                  .width('100%')

                  if (this.editingId === item.id) {
                    TextArea({ text: this.editDraft, placeholder: '输入记忆正文…' })
                      .width('100%')
                      .height(78)
                      .fontSize(typeOf('type.callout').size)
                      .fontColor(this.cPrimary())
                      .placeholderColor(this.cMuted())
                      .backgroundColor(this.bgInput())
                      .border({ width: STROKE_HAIRLINE, color: this.cStructural() })
                      .borderRadius(RADIUS_CHIP)
                      .padding(SPACE_XS)
                      .onChange((v: string) => {
                        this.editDraft = v;
                      })
                    Row({ space: SPACE_XS }) {
                      Blank().layoutWeight(1)
                      Row() {
                        Text('取消')
                          .fontSize(typeOf('type.caption').size)
                          .fontColor(this.cSecondary())
                      }
                      .height(30)
                      .padding({ left: SPACE_SM, right: SPACE_SM })
                      .borderRadius(RADIUS_PILL)
                      .border({ width: STROKE_HAIRLINE, color: this.cStructural() })
                      .alignItems(VerticalAlign.Center)
                      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                      .onClick(() => {
                        this.editingId = 0;
                        this.editDraft = '';
                      })
                      Row() {
                        Text('保存')
                          .fontSize(typeOf('type.caption').size)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(this.cAccent())
                      }
                      .height(30)
                      .padding({ left: SPACE_SM, right: SPACE_SM })
                      .borderRadius(RADIUS_PILL)
                      .border({ width: STROKE_HAIRLINE, color: this.cAccent() })
                      .alignItems(VerticalAlign.Center)
                      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                      .onClick(() => {
                        const nextText: string = this.editDraft.trim();
                        if (nextText.length === 0) {
                          return;
                        }
                        this.onUpdate(item.id, nextText, item.keywords, item.tags, item.importance)
                          .then(() => {
                            this.editingId = 0;
                            this.editDraft = '';
                            this.feedback = '已保存修改';
                          })
                          .catch(() => {
                            this.feedback = '保存失败';
                          });
                      })
                    }
                    .width('100%')
                  } else {
                    Text(item.content)
                      .fontSize(typeOf('type.callout').size)
                      .fontColor(this.cPrimary())
                      .width('100%')
                    if (item.keywords.length > 0 || item.tags.length > 0) {
                      Text([item.keywords, item.tags].filter((s: string) => s.length > 0).join(' · '))
                        .fontSize(typeOf('type.micro').size)
                        .fontColor(this.cMuted())
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                    }
                  }
                }
                .width('100%')
                .padding(INSET_ROW_X)
                .borderRadius(RADIUS_CARD)
                .backgroundColor(this.bgCard())
                .border({ width: STROKE_HAIRLINE, color: this.cStructural() })
              }, (item: V6MemoryItem) => `${item.id}:${item.content.length}`)
            }
          }
          .width('100%')
          .padding({ bottom: SPACE_MD })
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
      .width(SHEET_WIDTH)
      .height('76%')
      .padding({ left: SPACE_MD, right: SPACE_MD, top: SPACE_SM, bottom: SPACE_MD })
      .backgroundColor(this.bgOverlay())
      .borderRadius({ topLeft: RADIUS_SHEET, topRight: RADIUS_SHEET })
      .border({ width: { top: STROKE_HAIRLINE }, color: this.cHairline() })
      .shadow(this.sheetLayers().length > 0 ? this.sheetLayers()[0] : { radius: 0 })
      .transition(sheetTransition())
    }
    .width('100%')
    .height('100%')
  }
}
