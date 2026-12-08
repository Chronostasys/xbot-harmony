/**
 * CodeViewer.ets —— 鸿蒙端原生虚拟化代码查看器（供 FilesSheet 与 GitPanelSheet 完整文件预览共用）。
 *
 * 设计要点：
 *   1. 不把代码塞进 MarkdownView code block，杜绝围栏冲突与强行 hard wrap；
 *   2. 纵向 `List` + `LazyForEach` + `cachedCount(8)` 虚拟化，万行大文件零卡顿；
 *   3. 默认单行不折行（`maxLines(1)` + 横向 `Scroll(ScrollDirection.Horizontal)`），
 *      也支持用户按需开启软换行（`softWrap = true`）；
 *   4. 行号列等宽右对齐，与代码正文严格逐行对齐。
 */
import { Palette, paletteOf, surfacesOf } from '../core/theme';
import { surfaceFillOf } from '../core/design';

class CodeLineItem {
  num: number;
  text: string;

  constructor(num: number, text: string) {
    this.num = num;
    this.text = text;
  }
}

class CodeLineDataSource implements IDataSource {
  private lines: CodeLineItem[] = [];
  private listeners: DataChangeListener[] = [];

  setContent(raw: string): number {
    const parts: string[] = raw.length > 0 ? raw.split('\n') : [];
    const next: CodeLineItem[] = new Array<CodeLineItem>(parts.length);
    for (let i = 0; i < parts.length; i++) {
      next[i] = new CodeLineItem(i + 1, parts[i]);
    }
    this.lines = next;
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i].onDataReloaded();
    }
    return next.length;
  }

  totalCount(): number {
    return this.lines.length;
  }

  getData(index: number): CodeLineItem {
    if (index < 0 || index >= this.lines.length) {
      return new CodeLineItem(1, '');
    }
    return this.lines[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const idx: number = this.listeners.indexOf(listener);
    if (idx >= 0) {
      this.listeners.splice(idx, 1);
    }
  }
}

@Component
export struct CodeViewer {
  @Prop @Watch('onContentChanged') content: string = '';
  @Prop theme: string = 'dark';
  @StorageProp('appTheme') appTheme: string = '';
  @Prop softWrap: boolean = false;
  @Prop fontScale: number = 1;

  @State lineCount: number = 0;
  private ds: CodeLineDataSource = new CodeLineDataSource();

  aboutToAppear(): void {
    this.lineCount = this.ds.setContent(this.content);
  }

  onContentChanged(): void {
    this.lineCount = this.ds.setContent(this.content);
  }

  private themeId(): string {
    return this.appTheme.length > 0 ? this.appTheme : this.theme;
  }

  private pal(): Palette {
    return paletteOf(this.themeId());
  }

  private gutterWidth(): number {
    if (this.lineCount >= 10000) {
      return 50;
    }
    if (this.lineCount >= 1000) {
      return 44;
    }
    return 38;
  }

  private codeFontSize(): number {
    const scale: number = this.fontScale > 0.7 && this.fontScale < 1.6 ? this.fontScale : 1;
    return Math.round(12 * scale * 10) / 10;
  }

  @Builder
  CodeRow(item: CodeLineItem) {
    Row({ space: 10 }) {
      Text(`${item.num}`)
        .width(this.gutterWidth())
        .fontSize(11)
        .fontFamily('monospace')
        .fontColor(this.pal().textMuted)
        .textAlign(TextAlign.End)
        .flexShrink(0)
      if (this.softWrap) {
        Text(item.text.length > 0 ? item.text : ' ')
          .fontSize(this.codeFontSize())
          .lineHeight(Math.round(this.codeFontSize() * 1.5))
          .fontFamily('monospace')
          .fontColor(this.pal().textPrimary)
          .wordBreak(WordBreak.BREAK_WORD)
          .layoutWeight(1)
          .copyOption(CopyOptions.LocalDevice)
      } else {
        Text(item.text.length > 0 ? item.text : ' ')
          .fontSize(this.codeFontSize())
          .lineHeight(Math.round(this.codeFontSize() * 1.5))
          .fontFamily('monospace')
          .fontColor(this.pal().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Clip })
          .copyOption(CopyOptions.LocalDevice)
      }
    }
    .constraintSize({ minWidth: '100%' })
    .padding({ left: 6, right: 16, top: 1, bottom: 1 })
    .alignItems(VerticalAlign.Top)
  }

  build() {
    if (this.softWrap) {
      List() {
        LazyForEach(this.ds, (item: CodeLineItem) => {
          ListItem() {
            this.CodeRow(item)
          }
        }, (item: CodeLineItem) => `cl-w-${item.num}`)
      }
      .width('100%')
      .height('100%')
      .cachedCount(8)
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)
      .backgroundColor(surfaceFillOf(this.pal(), 'surface.base'))
      .borderRadius(10)
      .border({ width: 0.5, color: surfacesOf(this.pal()).hairline })
      .clip(true)
    } else {
      // 非换行模式：横向 Scroll 包裹虚拟化纵向 List，支持任意宽代码行双向自由滚动
      Scroll() {
        List() {
          LazyForEach(this.ds, (item: CodeLineItem) => {
            ListItem() {
              this.CodeRow(item)
            }
          }, (item: CodeLineItem) => `cl-${item.num}`)
        }
        .constraintSize({ minWidth: '100%' })
        .height('100%')
        .cachedCount(8)
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Auto)
      .width('100%')
      .height('100%')
      .align(Alignment.TopStart)
      .backgroundColor(surfaceFillOf(this.pal(), 'surface.base'))
      .borderRadius(10)
      .border({ width: 0.5, color: surfacesOf(this.pal()).hairline })
      .clip(true)
    }
  }
}
