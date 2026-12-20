/**
 * CodeViewer.ets —— 鸿蒙端原生虚拟化代码查看器（供 FilesSheet 与 GitPanelSheet 完整文件预览共用）。
 *
 * 设计要点：
 *   1. 不把代码塞进 MarkdownView code block，杜绝围栏冲突与强行 hard wrap；
 *   2. 纵向 `List` + `LazyForEach` + `cachedCount(8)` 虚拟化，万行大文件零卡顿；
 *   3. 逐行复用 Prism4j 语法高亮（`core/highlight.ets` + `core/mdview.ets:codeTokenColor`），
 *      仅高亮当前可视区 ~25 行，永不触发整文件 20KB 截断且配色与聊天代码块完全一致；
 *   4. 非换行模式下预计算最长行显示列宽并显式赋给 `List.width(contentWidthVp)`，
 *      确保外层 `Scroll(ScrollDirection.Horizontal)` 在 ArkUI 下真正可左右自由滚动。
 */
import { Palette, paletteOf, surfacesOf } from '../core/theme';
import { HlSpan, highlightCode } from '../core/highlight';
import { codeTokenColor } from '../core/mdview';
import { wellOf } from '../core/design';
import { DEFAULT_MD_THEME } from '../core/mdtheme';

class CodeLineItem {
  num: number;
  text: string;

  constructor(num: number, text: string) {
    this.num = num;
    this.text = text;
  }
}

/** 计算单行显示列宽（ASCII=1，Tab=4，CJK/宽字符=2），用于给横向 Scroll 内的 List 设真实宽度。 */
function visualColsOf(line: string): number {
  let cols: number = 0;
  for (let i = 0; i < line.length; i++) {
    const c: number = line.charCodeAt(i);
    if (c === 9) {
      cols += 4;
    } else if (c > 0x7f) {
      cols += 2;
    } else {
      cols += 1;
    }
  }
  return cols;
}

class CodeLineDataSource implements IDataSource {
  private lines: CodeLineItem[] = [];
  private listeners: DataChangeListener[] = [];
  maxCols: number = 0;

  setContent(raw: string): number {
    const parts: string[] = raw.length > 0 ? raw.split('\n') : [];
    const next: CodeLineItem[] = new Array<CodeLineItem>(parts.length);
    let widest: number = 0;
    for (let i = 0; i < parts.length; i++) {
      const line: string = parts[i];
      next[i] = new CodeLineItem(i + 1, line);
      const cols: number = visualColsOf(line);
      if (cols > widest) {
        widest = cols;
      }
    }
    this.maxCols = widest;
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
  @Prop language: string = '';
  @Prop theme: string = 'dark';
  @Prop mdTheme: string = DEFAULT_MD_THEME;
  @StorageProp('appTheme') appTheme: string = '';
  @StorageProp('mdTheme') appMdTheme: string = '';
  @Prop softWrap: boolean = false;
  @Prop fontScale: number = 1;

  @State lineCount: number = 0;
  @State maxCols: number = 0;
  private ds: CodeLineDataSource = new CodeLineDataSource();

  aboutToAppear(): void {
    this.syncContent();
  }

  onContentChanged(): void {
    this.syncContent();
  }

  private syncContent(): void {
    this.lineCount = this.ds.setContent(this.content);
    this.maxCols = this.ds.maxCols;
  }

  private themeId(): string {
    return this.appTheme.length > 0 ? this.appTheme : this.theme;
  }

  private mdThemeId(): string {
    return this.appMdTheme.length > 0 ? this.appMdTheme : (this.mdTheme.length > 0 ? this.mdTheme : DEFAULT_MD_THEME);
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

  /** 横向 Scroll 内 List 的真实宽度（vp）：大于屏宽时触发 ArkUI 横向滚动，彻底解决长行被裁/滚不动。 */
  private contentWidthVp(): number {
    const charW: number = this.codeFontSize() * 0.65;
    const needed: number = Math.ceil(this.gutterWidth() + 10 + this.maxCols * charW + 40);
    return needed > 360 ? needed : 360;
  }

  private plainSpan(text: string): HlSpan {
    const sp: HlSpan = new HlSpan();
    sp.text = text;
    sp.key = '';
    return sp;
  }

  private lineSpans(line: string): HlSpan[] {
    if (line.length === 0) {
      return [this.plainSpan(' ')];
    }
    if (this.language.length === 0) {
      return [this.plainSpan(line)];
    }
    return highlightCode(line, this.language);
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
        Text() {
          ForEach(this.lineSpans(item.text), (sp: HlSpan, si: number) => {
            Span(sp.text)
              .fontColor(codeTokenColor(sp.key, this.pal(), this.mdThemeId()))
          }, (sp: HlSpan, si: number) => `w-${item.num}-${si}-${sp.key}-${sp.text.length}`)
        }
        .fontSize(this.codeFontSize())
        .lineHeight(Math.round(this.codeFontSize() * 1.5))
        .fontFamily('monospace')
        .wordBreak(WordBreak.BREAK_WORD)
        .layoutWeight(1)
        .copyOption(CopyOptions.LocalDevice)
      } else {
        Text() {
          ForEach(this.lineSpans(item.text), (sp: HlSpan, si: number) => {
            Span(sp.text)
              .fontColor(codeTokenColor(sp.key, this.pal(), this.mdThemeId()))
          }, (sp: HlSpan, si: number) => `s-${item.num}-${si}-${sp.key}-${sp.text.length}`)
        }
        .fontSize(this.codeFontSize())
        .lineHeight(Math.round(this.codeFontSize() * 1.5))
        .fontFamily('monospace')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Clip })
        .copyOption(CopyOptions.LocalDevice)
      }
    }
    .width(this.softWrap ? '100%' : this.contentWidthVp())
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
      .backgroundColor(wellOf(this.pal()))
      .borderRadius(10)
      .border({ width: 0.5, color: surfacesOf(this.pal()).hairline })
      .clip(true)
    } else {
      // 非换行模式：List 必须显式给宽 `contentWidthVp()`，外层横向 Scroll 才会产生真实横滚范围
      Scroll() {
        List() {
          LazyForEach(this.ds, (item: CodeLineItem) => {
            ListItem() {
              this.CodeRow(item)
            }
          }, (item: CodeLineItem) => `cl-${item.num}`)
        }
        .width(this.contentWidthVp())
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
      .backgroundColor(wellOf(this.pal()))
      .borderRadius(10)
      .border({ width: 0.5, color: surfacesOf(this.pal()).hairline })
      .clip(true)
    }
  }
}
