/**
 * ArtifactReaderSheet —— 大厂编辑台风格全屏产物（Artifact）阅读与评审页。
 *
 * 设计与工程纪律：
 *   - ⛔ 零带参 `@Builder` 承载响应式态（ArkUI V1 中带参 `@Builder` 按值传参不会随 `@State` 更新
 *     ⇒ 此前 `SegmentButton` 点击「源码」后高亮卡死在「渲染」）；全部响应式分段/徽标/Diff 视图均直接内联在 `build()`；
 *   - 真正的多类型渲染：
 *     · HTML / SVG 产物：原生 `ArkWeb`（`ArtifactHtmlCanvas` + `loadData` + `baseUrl`）全幅实景渲染，
 *       完整支持 CSS、JS 交互（如暗亮切换/标签页/Mock）、缩放与顺滑独立滚动；
 *     · Markdown 产物：全幅 `MarkdownView` 纸面排版；
 *     · CSV / TSV 产物：自动转为 GFM 表格由 `MarkdownView` 渲染，源码模式展示原始文本；
 *     · 代码产物：语言高亮代码渲染 + 原文源码模式；
 *     · 图片产物：`AuthImage` 鉴权加载 + 点击大图灯箱；
 *     · 多版本产物（`version > 1`）：`Diff v(N-1)→vN` 逐行增删对比。
 *   - 底部固定操作坞：实时响应式批注抽屉（`@StorageProp(V6_COMMENTS_REV_KEY)`，新增/删除/发给 Agent 修订即刻刷新）
 *     + 全幅主按钮「批准并继续」/「发给 Agent 修订 (N)」。
 */
import { pasteboard } from '@kit.BasicServicesKit';
import { webview } from '@kit.ArkWeb';
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Palette, paletteOf, isLightPalette } from '../core/theme';
import { withAlpha } from '../core/bubble';
import {
  HIT_TARGET_MIN,
  PRESS_OPACITY,
  RADIUS_CARD,
  RADIUS_CHIP,
  RADIUS_FULL,
  RADIUS_PILL,
  SHEET_ACTION_GLYPH,
  SPACE_LG,
  SPACE_MD,
  SPACE_SM,
  SPACE_XL,
  SPACE_XS,
  SPACE_XXS,
  STROKE_HAIRLINE,
  STROKE_RAIL,
  colorOf,
  hairlineOf,
  surfaceFillOf,
  wellOf,
} from '../core/design';
import {
  V6Artifact,
  V6ReviewComment,
  artifactKindLabel,
  draftCommentsForTarget,
} from '../core/interactions';
import {
  V6_ARTIFACTS_REV_KEY,
  V6_COMMENTS_REV_KEY,
  formatCompactArtifactBytes,
  getLiveArtifactsSnapshot,
  getLiveCommentsSnapshot,
} from '../core/turnartifact';
import { MarkdownView } from './MarkdownView';
import { AuthImage } from './AuthImage';
import { sheetTransition } from './anim';
import { fs, fw, lh } from './SettingsRows';
import { t as i18nT } from '../core/i18n';

class ArtifactDiffLine {
  kind: string = 'ctx'; // 'ctx' | 'add' | 'del'
  text: string = '';

  constructor(kind: string, text: string) {
    this.kind = kind;
    this.text = text;
  }
}

class ArtifactDiffStats {
  lines: ArtifactDiffLine[] = [];
  added: number = 0;
  removed: number = 0;

  constructor(lines: ArtifactDiffLine[], added: number, removed: number) {
    this.lines = lines;
    this.added = added;
    this.removed = removed;
  }
}

function computeSimpleArtifactDiff(before: string, after: string): ArtifactDiffStats {
  const a: string[] = before.replace(/\r\n/g, '\n').split('\n');
  const b: string[] = after.replace(/\r\n/g, '\n').split('\n');
  const out: ArtifactDiffLine[] = [];
  let added: number = 0;
  let removed: number = 0;
  let i: number = 0;
  let j: number = 0;
  while (i < a.length || j < b.length) {
    if (i < a.length && j < b.length && a[i] === b[j]) {
      out.push(new ArtifactDiffLine('ctx', a[i]));
      i++;
      j++;
    } else {
      let foundInB: boolean = false;
      if (i < a.length && j < b.length) {
        const limit: number = Math.min(b.length, j + 8);
        for (let k = j + 1; k < limit; k++) {
          if (b[k] === a[i]) {
            foundInB = true;
            break;
          }
        }
      }
      if (j < b.length && (i >= a.length || foundInB)) {
        out.push(new ArtifactDiffLine('add', b[j]));
        added++;
        j++;
      } else if (i < a.length) {
        out.push(new ArtifactDiffLine('del', a[i]));
        removed++;
        i++;
      }
    }
  }
  return new ArtifactDiffStats(out, added, removed);
}

function codeFenceLangFor(fileName: string, kind: string): string {
  const dot: number = fileName.lastIndexOf('.');
  if (dot >= 0 && dot < fileName.length - 1) {
    const ext: string = fileName.substring(dot + 1).toLowerCase();
    if (ext === 'ts' || ext === 'tsx') { return 'typescript'; }
    if (ext === 'js' || ext === 'jsx') { return 'javascript'; }
    if (ext === 'py') { return 'python'; }
    if (ext === 'rs') { return 'rust'; }
    if (ext === 'go') { return 'go'; }
    if (ext === 'ets') { return 'typescript'; }
    if (ext === 'json') { return 'json'; }
    if (ext === 'yaml' || ext === 'yml') { return 'yaml'; }
    if (ext === 'html' || ext === 'htm' || ext === 'svg') { return 'html'; }
    if (ext === 'css') { return 'css'; }
    if (ext === 'sql') { return 'sql'; }
    if (ext === 'sh') { return 'bash'; }
    if (ext === 'csv' || ext === 'tsv') { return 'csv'; }
  }
  if (kind === 'html' || kind === 'svg') { return 'html'; }
  if (kind === 'csv') { return 'csv'; }
  return 'text';
}

function formatRelNs(ns: number): string {
  if (!(ns > 0)) {
    return '';
  }
  const diffSec: number = Math.max(0, Math.floor((Date.now() - ns / 1000000) / 1000));
  if (diffSec < 60) { return '刚刚'; }
  if (diffSec < 3600) { return `${Math.floor(diffSec / 60)} 分钟前`; }
  if (diffSec < 86400) { return `${Math.floor(diffSec / 3600)} 小时前`; }
  return `${Math.floor(diffSec / 86400)} 天前`;
}

function countLines(text: string): number {
  if (text.length === 0) {
    return 0;
  }
  return text.split('\n').length;
}

function isHtmlArtifact(d: V6Artifact | null): boolean {
  if (d === null) {
    return false;
  }
  if (d.kind === 'html') {
    return true;
  }
  const fn: string = d.fileName.toLowerCase();
  return fn.endsWith('.html') || fn.endsWith('.htm');
}

function isSvgArtifact(d: V6Artifact | null): boolean {
  if (d === null) {
    return false;
  }
  if (d.kind === 'svg') {
    return true;
  }
  return d.fileName.toLowerCase().endsWith('.svg');
}

function isCsvArtifact(d: V6Artifact | null): boolean {
  if (d === null) {
    return false;
  }
  if (d.kind === 'csv') {
    return true;
  }
  const fn: string = d.fileName.toLowerCase();
  return fn.endsWith('.csv') || fn.endsWith('.tsv');
}

function csvToMarkdownTable(raw: string, delimiter: string): string {
  const lines: string[] = raw.replace(/\r\n/g, '\n').split('\n');
  const rows: string[][] = [];
  for (let li = 0; li < lines.length && rows.length < 200; li++) {
    const line: string = lines[li];
    if (line.trim().length === 0) {
      continue;
    }
    const cells: string[] = [];
    let cur: string = '';
    let inQuotes: boolean = false;
    for (let i = 0; i < line.length; i++) {
      const ch: string = line[i];
      if (ch === '"') {
        if (inQuotes && i + 1 < line.length && line[i + 1] === '"') {
          cur += '"';
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (ch === delimiter && !inQuotes) {
        cells.push(cur.trim());
        cur = '';
      } else {
        cur += ch;
      }
    }
    cells.push(cur.trim());
    rows.push(cells);
  }
  if (rows.length === 0) {
    return raw;
  }
  let cols: number = 0;
  for (let r = 0; r < rows.length; r++) {
    if (rows[r].length > cols) {
      cols = rows[r].length;
    }
  }
  if (cols === 0) {
    return raw;
  }
  const esc = (s: string): string => s.replace(/\|/g, '\\|');
  const out: string[] = [];
  const head: string[] = [];
  const sep: string[] = [];
  for (let c = 0; c < cols; c++) {
    head.push(c < rows[0].length ? esc(rows[0][c]) : '');
    sep.push('---');
  }
  out.push(`| ${head.join(' | ')} |`);
  out.push(`| ${sep.join(' | ')} |`);
  for (let r = 1; r < rows.length; r++) {
    const rowCells: string[] = [];
    for (let c = 0; c < cols; c++) {
      rowCells.push(c < rows[r].length ? esc(rows[r][c]) : '');
    }
    out.push(`| ${rowCells.join(' | ')} |`);
  }
  return out.join('\n');
}

function buildHtmlDocument(raw: string, isSvg: boolean, bgColor: string, fgColor: string): string {
  if (isSvg) {
    return `<!doctype html><html><head><meta charset="utf-8"/><meta name="viewport" content="width=device-width,initial-scale=1"/>`
      + `<style>html,body{margin:0;padding:16px;min-height:100vh;box-sizing:border-box;display:flex;align-items:center;justify-content:center;background:${bgColor};color:${fgColor};}svg{max-width:100%;height:auto;}</style>`
      + `</head><body>${raw}</body></html>`;
  }
  const lower: string = raw.toLowerCase();
  if (lower.includes('<html') || lower.includes('<!doctype')) {
    if (lower.includes('name="viewport"') || lower.includes("name='viewport'")) {
      return raw;
    }
    const headIdx: number = lower.indexOf('<head>');
    if (headIdx >= 0) {
      return `${raw.substring(0, headIdx + 6)}<meta name="viewport" content="width=device-width,initial-scale=1"/>${raw.substring(headIdx + 6)}`;
    }
    return raw;
  }
  return `<!doctype html><html><head><meta charset="utf-8"/><meta name="viewport" content="width=device-width,initial-scale=1"/>`
    + `<style>html,body{margin:0;padding:16px;background:${bgColor};color:${fgColor};font-family:-apple-system,BlinkMacSystemFont,sans-serif;line-height:1.6;}</style>`
    + `</head><body>${raw}</body></html>`;
}

let artifactPreviewFileSeq: number = 0;

/**
 * 独立 ArkWeb 画布组件：专门用于 HTML / SVG 产物的原生全幅实景渲染。
 *
 * ⛔ 为什么用沙箱 `file://<cacheDir>/artifact_preview/*.html` 而不是 `Web({ src: 'about:blank' }) + onControllerAttached → loadData`：
 *   ArkWeb 挂载时 `onControllerAttached` 先于初始 `src: 'about:blank'` 导航触发 ⇒ 在回调里调 `loadData`
 *   会被紧随其后的 `about:blank` 导航直接冲成白屏（真机实证）。写入应用沙箱临时 HTML 文件后直接作为
 *   `Web({ src: fileUrl })` 首帧入口，零竞态、零 `#`/`%` URL 截断、支持任意体积 CSS/JS/SVG。
 */
@Component
struct ArtifactHtmlCanvas {
  @Prop @Watch('onPayloadChange') html: string = '';
  @Prop @Watch('onPayloadChange') isSvg: boolean = false;
  @Prop bgColor: string = '';
  @Prop fgColor: string = '';

  @State fileUrl: string = '';
  @State renderErr: string = '';

  private webCtrl: webview.WebviewController = new webview.WebviewController();
  private attached: boolean = false;
  private loadedSig: string = '';
  private fallbackDoc: string = '';
  private fallbackLoaded: boolean = false;

  aboutToAppear(): void {
    this.prepareDocument(false);
  }

  private writeSandboxHtml(doc: string): string {
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    const dir: string = `${ctx.cacheDir}/artifact_preview`;
    try {
      fileIo.mkdirSync(dir, true);
    } catch (_e) {
      // directory already exists
    }
    artifactPreviewFileSeq = (artifactPreviewFileSeq + 1) % 4;
    const filePath: string = `${dir}/preview_${artifactPreviewFileSeq}.html`;
    const f: fileIo.File = fileIo.openSync(
      filePath,
      fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC,
    );
    try {
      fileIo.writeSync(f.fd, doc);
    } finally {
      fileIo.closeSync(f);
    }
    return `file://${filePath}`;
  }

  private prepareDocument(isUpdate: boolean): void {
    if (this.html.length === 0) {
      return;
    }
    const sig: string = `${this.isSvg ? 'svg' : 'html'}#${this.html.length}#${this.html.slice(0, 64)}#${this.html.slice(-64)}`;
    if (sig === this.loadedSig) {
      return;
    }
    this.loadedSig = sig;
    this.renderErr = '';
    const doc: string = buildHtmlDocument(this.html, this.isSvg, this.bgColor, this.fgColor);
    try {
      const nextUrl: string = this.writeSandboxHtml(doc);
      this.fallbackDoc = '';
      this.fileUrl = nextUrl;
      if (isUpdate && this.attached) {
        try {
          this.webCtrl.loadUrl(nextUrl);
        } catch (_e) {
          // ignore transient reload error
        }
      }
    } catch (e) {
      hilog.warn(0x0000, 'xbot-artifact', 'sandbox write failed, fallback to loadData: %{public}s', String(e));
      this.fallbackDoc = doc;
      this.fallbackLoaded = false;
      this.fileUrl = 'about:blank';
    }
  }

  private onPayloadChange(): void {
    this.prepareDocument(true);
  }

  build() {
    Column() {
      if (this.renderErr.length > 0) {
        Text(this.renderErr)
          .fontSize(13)
          .fontColor(this.fgColor)
          .padding(SPACE_MD)
      } else if (this.fileUrl.length > 0) {
        Web({ src: this.fileUrl, controller: this.webCtrl })
          .width('100%')
          .height('100%')
          .fileAccess(true)
          .javaScriptAccess(true)
          .domStorageAccess(true)
          .imageAccess(true)
          .onlineImageAccess(true)
          .mixedMode(MixedMode.All)
          .zoomAccess(true)
          .overviewModeAccess(true)
          .horizontalScrollBarAccess(true)
          .verticalScrollBarAccess(true)
          .darkMode(WebDarkMode.Auto)
          .backgroundColor(this.bgColor)
          .onControllerAttached(() => {
            this.attached = true;
          })
          .onPageEnd((ev) => {
            // 仅当回退路径落到 about:blank 且尚未注入正文时，在 about:blank 导航彻底结束后再调 loadData，绝不被冲白
            if (this.fallbackDoc.length > 0 && !this.fallbackLoaded && ev !== undefined && ev.url === 'about:blank') {
              this.fallbackLoaded = true;
              try {
                this.webCtrl.loadData(this.fallbackDoc, 'text/html', 'UTF-8', 'https://artifact.local/', 'https://artifact.local/');
              } catch (_e) {
                this.renderErr = 'HTML 渲染加载失败，可切换至「源码」查看';
              }
            }
          })
          .onErrorReceive((ev) => {
            if (ev !== undefined && ev.request !== undefined && ev.request.isMainFrame()) {
              const info: string = ev.error !== undefined ? ev.error.getErrorInfo() : 'unknown';
              hilog.warn(0x0000, 'xbot-artifact', 'web main-frame error: %{public}s', info);
            }
          })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.bgColor)
  }
}

@Component
export struct ArtifactReaderSheet {
  @Prop @Watch('onTargetChange') artifactId: string = '';
  @Prop theme: string = 'dark';
  @Prop mdTheme: string = 'vscode-dark';
  @Prop fontScaleV: number = 1;
  @Prop wrapCodeV: boolean = true;
  artifacts: V6Artifact[] = [];
  comments: V6ReviewComment[] = [];

  onLoadDetail: (artifactId: string) => Promise<V6Artifact | null> = async (): Promise<V6Artifact | null> => null;
  onLoadVersionText: (artifactId: string, version: number) => Promise<string> = async (): Promise<string> => '';
  onProceed: (artifactId: string) => Promise<void> = async (): Promise<void> => {};
  onAddComment: (artifactId: string, body: string, fileName: string, version: number) => Promise<void> =
    async (): Promise<void> => {};
  onDeleteComment: (commentId: string) => Promise<void> = async (): Promise<void> => {};
  onSubmitComments: (artifactId: string) => Promise<void> = async (): Promise<void> => {};
  onImage: (src: string) => void = () => {};
  loadImage: (src: string) => Promise<ArrayBuffer> = async (): Promise<ArrayBuffer> => new ArrayBuffer(0);
  onToast: (msg: string) => void = () => {};
  onClose: () => void = () => {};

  @StorageProp('appTheme') appTheme: string = '';
  @StorageProp(V6_ARTIFACTS_REV_KEY) artifactsRev: number = 0;
  @StorageProp(V6_COMMENTS_REV_KEY) commentsRev: number = 0;
  @State doc: V6Artifact | null = null;
  @State contentText: string = '';
  @State loading: boolean = true;
  @State loadError: string = '';
  @State viewMode: string = 'rendered'; // 'rendered' | 'source' | 'diff'
  @State prevVersionText: string = '';
  @State diffLoading: boolean = false;
  @State diffLines: ArtifactDiffLine[] = [];
  @State diffAdded: number = 0;
  @State diffRemoved: number = 0;
  @State copied: boolean = false;
  @State proceeding: boolean = false;
  @State commentsOpen: boolean = false;
  @State commentDraft: string = '';
  @State submittingComment: boolean = false;
  @State sendingBatch: boolean = false;

  private loadSeq: number = 0;

  aboutToAppear(): void {
    this.reloadArtifact();
  }

  private onTargetChange(): void {
    this.viewMode = 'rendered';
    this.prevVersionText = '';
    this.diffLines = [];
    this.diffAdded = 0;
    this.diffRemoved = 0;
    this.commentsOpen = false;
    this.reloadArtifact();
  }

  private themeId(): string {
    const live: string = AppStorage.get<string>('appTheme') ?? '';
    return live.length > 0 ? live : (this.appTheme.length > 0 ? this.appTheme : this.theme);
  }

  private pal(): Palette {
    return paletteOf(this.themeId());
  }

  private findInList(id: string): V6Artifact | null {
    const _rev: number = this.artifactsRev;
    const live: V6Artifact[] = _rev >= 0 ? getLiveArtifactsSnapshot() : [];
    const src: V6Artifact[] = live.length > 0 ? live : this.artifacts;
    for (let i = 0; i < src.length; i++) {
      if (src[i].id === id) {
        return src[i];
      }
    }
    return null;
  }

  private reloadArtifact(): void {
    const id: string = this.artifactId;
    if (id.length === 0) {
      this.loading = false;
      this.loadError = '未指定产物 ID';
      return;
    }
    const seq: number = ++this.loadSeq;
    const cached: V6Artifact | null = this.findInList(id);
    if (cached !== null) {
      this.doc = cached;
      this.contentText = cached.content.length > 0 ? cached.content : '';
    } else {
      this.doc = null;
      this.contentText = '';
    }
    this.loading = this.contentText.length === 0;
    this.loadError = '';
    if (cached !== null && cached.kind === 'image') {
      this.loading = false;
      return;
    }
    this.onLoadDetail(id).then((detail: V6Artifact | null) => {
      if (seq !== this.loadSeq) {
        return;
      }
      if (detail !== null) {
        this.doc = detail;
        this.contentText = detail.content;
        if (this.viewMode === 'diff' && this.prevVersionText.length > 0) {
          this.recomputeDiff(this.prevVersionText, this.contentText);
        }
      } else if (this.doc === null) {
        this.loadError = '加载产物正文失败';
      }
      this.loading = false;
    }).catch(() => {
      if (seq !== this.loadSeq) {
        return;
      }
      if (this.contentText.length === 0) {
        this.loadError = '加载产物正文失败';
      }
      this.loading = false;
    });
  }

  private effectiveDoc(): V6Artifact | null {
    const live: V6Artifact | null = this.findInList(this.artifactId);
    return live !== null ? live : this.doc;
  }

  private targetComments(): V6ReviewComment[] {
    const _rev: number = this.commentsRev;
    const live: V6ReviewComment[] = _rev >= 0 ? getLiveCommentsSnapshot() : [];
    const src: V6ReviewComment[] = live.length > 0 || _rev > 0 ? live : this.comments;
    const out: V6ReviewComment[] = [];
    for (let i = 0; i < src.length; i++) {
      if (src[i].targetId === this.artifactId) {
        out.push(src[i]);
      }
    }
    return out;
  }

  private draftCount(): number {
    return draftCommentsForTarget(this.targetComments(), this.artifactId).length;
  }

  private kindSymbol(kind: string): Resource {
    if (kind === 'image') { return $r('sys.symbol.picture'); }
    if (kind === 'code' || kind === 'html' || kind === 'svg' || kind === 'csv') { return $r('sys.symbol.code'); }
    return $r('sys.symbol.doc_text');
  }

  private subtitleMeta(d: V6Artifact | null): string {
    if (d === null) {
      return '';
    }
    const parts: string[] = [];
    parts.push(`v${d.version > 0 ? d.version : 1}`);
    parts.push(artifactKindLabel(d.kind));
    if (d.sizeBytes > 0) {
      parts.push(formatCompactArtifactBytes(d.sizeBytes));
    }
    const rel: string = formatRelNs(d.updatedAtNs);
    if (rel.length > 0) {
      parts.push(rel);
    }
    return parts.join(' · ');
  }

  private recomputeDiff(before: string, after: string): void {
    const stats: ArtifactDiffStats = computeSimpleArtifactDiff(before, after);
    this.diffLines = stats.lines;
    this.diffAdded = stats.added;
    this.diffRemoved = stats.removed;
  }

  private toggleDiffMode(): void {
    const d: V6Artifact | null = this.effectiveDoc();
    if (d === null || d.version <= 1) {
      return;
    }
    if (this.viewMode === 'diff') {
      this.viewMode = 'rendered';
      return;
    }
    this.viewMode = 'diff';
    if (this.prevVersionText.length > 0) {
      this.recomputeDiff(this.prevVersionText, this.contentText);
      return;
    }
    this.diffLoading = true;
    const seq: number = this.loadSeq;
    this.onLoadVersionText(d.id, d.version - 1).then((txt: string) => {
      if (seq !== this.loadSeq) {
        return;
      }
      this.prevVersionText = txt;
      this.recomputeDiff(txt, this.contentText);
      this.diffLoading = false;
    }).catch(() => {
      if (seq !== this.loadSeq) {
        return;
      }
      this.diffLoading = false;
    });
  }

  private copyContent(): void {
    const text: string = this.contentText;
    if (text.length === 0) {
      return;
    }
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setData(data);
    } catch (_e) {
      // ignore pasteboard error
    }
    this.copied = true;
    setTimeout(() => { this.copied = false; }, 1400);
    this.onToast(i18nT('已复制产物全文'));
  }

  private renderedMarkdownBody(d: V6Artifact): string {
    const raw: string = this.contentText;
    if (d.kind === 'markdown' || d.fileName.toLowerCase().endsWith('.md')
      || d.fileName.toLowerCase().endsWith('.markdown')) {
      return raw;
    }
    if (isCsvArtifact(d)) {
      return csvToMarkdownTable(raw, d.fileName.toLowerCase().endsWith('.tsv') ? '\t' : ',');
    }
    const lang: string = codeFenceLangFor(d.fileName, d.kind);
    return `\`\`\`${lang}\n${raw}\n\`\`\``;
  }

  private isFullBleedWebPreview(): boolean {
    const d: V6Artifact | null = this.effectiveDoc();
    return this.viewMode === 'rendered'
      && !this.loading
      && this.loadError.length === 0
      && this.contentText.length > 0
      && (isHtmlArtifact(d) || isSvgArtifact(d));
  }

  private needsProceed(d: V6Artifact | null): boolean {
    return d !== null && d.requestFeedback && d.reviewStatus !== 'proceeded';
  }

  build() {
    Column({ space: 0 }) {
      // ── 1. 统一大厂顶栏（与 SettingsPanel 同源的柔圆动作按钮 + 干净排版层级）──
      Row({ space: SPACE_XXS }) {
        Column({ space: 2 }) {
          Text(this.effectiveDoc() !== null && (this.effectiveDoc()!.title.length > 0 || this.effectiveDoc()!.fileName.length > 0)
            ? (this.effectiveDoc()!.title.length > 0 ? this.effectiveDoc()!.title : this.effectiveDoc()!.fileName)
            : '产物预览')
            .fontSize(fs('type.headline'))
            .fontWeight(fw('type.headline'))
            .lineHeight(lh('type.headline'))
            .fontColor(this.pal().textPrimary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')

          if (this.subtitleMeta(this.effectiveDoc()).length > 0) {
            Text(this.subtitleMeta(this.effectiveDoc()))
              .fontSize(12)
              .lineHeight(16)
              .fontColor(this.pal().textMuted)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (this.contentText.length > 0) {
          Row() {
            Row() {
              SymbolGlyph(this.copied ? $r('sys.symbol.checkmark') : $r('sys.symbol.rectangle_on_rectangle'))
                .fontSize(SHEET_ACTION_GLYPH)
                .fontColor([this.copied ? this.pal().successText : colorOf(this.pal(), 'iconMuted')])
            }
            .width(34)
            .height(34)
            .justifyContent(FlexAlign.Center)
            .alignItems(VerticalAlign.Center)
            .backgroundColor(this.pal().surfaceAlt)
            .borderRadius(RADIUS_FULL)
          }
          .width(HIT_TARGET_MIN)
          .height(HIT_TARGET_MIN)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .accessibilityText('复制全文')
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .onClick(() => {
            this.copyContent();
          })
        }

        Row() {
          Row() {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(SHEET_ACTION_GLYPH)
              .fontColor([colorOf(this.pal(), 'iconMuted')])
          }
          .width(34)
          .height(34)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .backgroundColor(this.pal().surfaceAlt)
          .borderRadius(RADIUS_FULL)
        }
        .width(HIT_TARGET_MIN)
        .height(HIT_TARGET_MIN)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .accessibilityText('关闭产物预览')
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => {
          this.onClose();
        })
      }
      .width('100%')
      .padding({ left: SPACE_LG, right: SPACE_XS, top: SPACE_XS, bottom: SPACE_XS })
      .alignItems(VerticalAlign.Center)

      // ── 2. 紧凑工具条：直接内联响应式分段控件（绝不走带参 @Builder，点击立即切换高亮）+ 状态圆点徽标 ──
      Row({ space: SPACE_XS }) {
        if ((this.effectiveDoc()?.kind ?? 'markdown') !== 'image') {
          Row({ space: 2 }) {
            // 渲染 / 预览
            Row() {
              Text('渲染')
                .fontSize(12.5)
                .fontWeight(this.viewMode === 'rendered' ? 600 : 400)
                .fontColor(this.viewMode === 'rendered' ? this.pal().textPrimary : this.pal().textSecondary)
                .maxLines(1)
            }
            .height(28)
            .padding({ left: 13, right: 13 })
            .borderRadius(7)
            .backgroundColor(this.viewMode === 'rendered' ? surfaceFillOf(this.pal(), 'surface.card') : Color.Transparent)
            .shadow(this.viewMode === 'rendered' && isLightPalette(this.pal())
              ? { radius: 4, color: withAlpha(this.pal().textPrimary, 0.08), offsetX: 0, offsetY: 1 }
              : { radius: 0, color: Color.Transparent, offsetX: 0, offsetY: 0 })
            .justifyContent(FlexAlign.Center)
            .alignItems(VerticalAlign.Center)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .onClick(() => {
              this.viewMode = 'rendered';
            })

            // 源码
            Row() {
              Text('源码')
                .fontSize(12.5)
                .fontWeight(this.viewMode === 'source' ? 600 : 400)
                .fontColor(this.viewMode === 'source' ? this.pal().textPrimary : this.pal().textSecondary)
                .maxLines(1)
            }
            .height(28)
            .padding({ left: 13, right: 13 })
            .borderRadius(7)
            .backgroundColor(this.viewMode === 'source' ? surfaceFillOf(this.pal(), 'surface.card') : Color.Transparent)
            .shadow(this.viewMode === 'source' && isLightPalette(this.pal())
              ? { radius: 4, color: withAlpha(this.pal().textPrimary, 0.08), offsetX: 0, offsetY: 1 }
              : { radius: 0, color: Color.Transparent, offsetX: 0, offsetY: 0 })
            .justifyContent(FlexAlign.Center)
            .alignItems(VerticalAlign.Center)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .onClick(() => {
              this.viewMode = 'source';
            })

            // Diff（仅多版本产物显示）
            if ((this.effectiveDoc()?.version ?? 1) > 1) {
              Row() {
                Text(`Diff v${(this.effectiveDoc()?.version ?? 2) - 1}→v${this.effectiveDoc()?.version ?? 2}`)
                  .fontSize(12.5)
                  .fontWeight(this.viewMode === 'diff' ? 600 : 400)
                  .fontColor(this.viewMode === 'diff' ? this.pal().textPrimary : this.pal().textSecondary)
                  .maxLines(1)
              }
              .height(28)
              .padding({ left: 11, right: 11 })
              .borderRadius(7)
              .backgroundColor(this.viewMode === 'diff' ? surfaceFillOf(this.pal(), 'surface.card') : Color.Transparent)
              .shadow(this.viewMode === 'diff' && isLightPalette(this.pal())
                ? { radius: 4, color: withAlpha(this.pal().textPrimary, 0.08), offsetX: 0, offsetY: 1 }
                : { radius: 0, color: Color.Transparent, offsetX: 0, offsetY: 0 })
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
              .onClick(() => {
                this.toggleDiffMode();
              })
            }
          }
          .padding(3)
          .borderRadius(10)
          .backgroundColor(wellOf(this.pal()))
        }

        Blank().layoutWeight(1)

        // 直接内联响应式状态圆点徽标
        if (this.effectiveDoc() !== null && this.effectiveDoc()!.reviewStatus === 'waiting') {
          Row({ space: 5 }) {
            Column()
              .width(6)
              .height(6)
              .borderRadius(RADIUS_FULL)
              .backgroundColor(this.pal().warn)
            Text('待确认')
              .fontSize(12)
              .fontWeight(500)
              .fontColor(this.pal().warn)
          }
          .height(26)
          .padding({ left: 9, right: 10 })
          .borderRadius(RADIUS_FULL)
          .backgroundColor(withAlpha(this.pal().warn, 0.12))
          .alignItems(VerticalAlign.Center)
        } else if (this.effectiveDoc() !== null && this.effectiveDoc()!.reviewStatus === 'proceeded') {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
              .fontSize(12)
              .fontColor([this.pal().successText])
            Text('已确认')
              .fontSize(12)
              .fontWeight(500)
              .fontColor(this.pal().successText)
          }
          .height(26)
          .padding({ left: 8, right: 10 })
          .borderRadius(RADIUS_FULL)
          .backgroundColor(withAlpha(this.pal().successText, 0.12))
          .alignItems(VerticalAlign.Center)
        }
      }
      .width('100%')
      .padding({ left: SPACE_LG, right: SPACE_LG, top: 2, bottom: SPACE_SM })
      .border({ width: { bottom: STROKE_HAIRLINE }, color: hairlineOf(this.pal()) })
      .alignItems(VerticalAlign.Center)

      // ── 3. 主内容画布 ──
      // 分支 A：HTML / SVG 渲染模式直接走全幅原生 ArkWeb（不套 Scroll，1:1 对齐 Web 全幅 iframe）
      if (this.isFullBleedWebPreview()) {
        Column() {
          ArtifactHtmlCanvas({
            html: this.contentText,
            isSvg: isSvgArtifact(this.effectiveDoc()),
            bgColor: surfaceFillOf(this.pal(), 'surface.canvas'),
            fgColor: this.pal().textPrimary,
          })
        }
        .layoutWeight(1)
        .width('100%')
      } else {
        // 分支 B：Markdown / CSV / 代码 / 图片 / 源码 / Diff 滚动阅读画布
        Scroll() {
          Column({ space: SPACE_MD }) {
            // 轻盈的文档扉页信息（无框文件名 + 左竖栏摘要导语，严格使用 vp 行高杜绝重叠）
            if (this.effectiveDoc() !== null
              && (this.effectiveDoc()!.fileName.length > 0
                || this.effectiveDoc()!.originAgent.length > 0
                || this.effectiveDoc()!.summary.length > 0)) {
              Column({ space: SPACE_XS }) {
                if (this.effectiveDoc()!.fileName.length > 0 || this.effectiveDoc()!.originAgent.length > 0) {
                  Row({ space: 6 }) {
                    SymbolGlyph(this.kindSymbol(this.effectiveDoc()!.kind))
                      .fontSize(12)
                      .fontColor([this.pal().textMuted])
                    if (this.effectiveDoc()!.fileName.length > 0) {
                      Text(this.effectiveDoc()!.fileName)
                        .fontSize(12)
                        .lineHeight(17)
                        .fontFamily('monospace')
                        .fontColor(this.pal().textMuted)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                    }
                    if (this.effectiveDoc()!.originAgent.length > 0) {
                      Text(this.effectiveDoc()!.originAgent)
                        .fontSize(11)
                        .lineHeight(15)
                        .fontFamily('monospace')
                        .fontColor(this.pal().accentText)
                        .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                        .borderRadius(RADIUS_FULL)
                        .backgroundColor(withAlpha(this.pal().accent, 0.10))
                    }
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)
                }

                if (this.effectiveDoc()!.summary.length > 0) {
                  Column() {
                    Text(this.effectiveDoc()!.summary)
                      .fontSize(13.5)
                      .lineHeight(21)
                      .fontColor(this.pal().textSecondary)
                      .wordBreak(WordBreak.BREAK_WORD)
                      .width('100%')
                  }
                  .width('100%')
                  .padding({ left: SPACE_SM, top: 2, bottom: 2 })
                  .border({ width: { left: STROKE_RAIL }, color: withAlpha(this.pal().accent, 0.35) })
                }

                Divider()
                  .strokeWidth(STROKE_HAIRLINE)
                  .color(hairlineOf(this.pal()))
                  .margin({ top: SPACE_XXS })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }

            if (this.loading) {
              Column({ space: SPACE_XS }) {
                Text('正在加载产物内容…')
                  .fontSize(13.5)
                  .lineHeight(20)
                  .fontColor(this.pal().textMuted)
              }
              .width('100%')
              .padding({ top: 56, bottom: 56 })
              .alignItems(HorizontalAlign.Center)
            } else if (this.loadError.length > 0) {
              Column({ space: SPACE_SM }) {
                Text(this.loadError)
                  .fontSize(14)
                  .lineHeight(20)
                  .fontColor(this.pal().dangerText)
                Row() {
                  Text('重新加载')
                    .fontSize(13)
                    .fontWeight(500)
                    .fontColor(this.pal().accentText)
                }
                .height(38)
                .padding({ left: SPACE_MD, right: SPACE_MD })
                .borderRadius(RADIUS_FULL)
                .backgroundColor(withAlpha(this.pal().accent, 0.12))
                .alignItems(VerticalAlign.Center)
                .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                .onClick(() => {
                  this.reloadArtifact();
                })
              }
              .width('100%')
              .padding({ top: 48, bottom: 48 })
              .alignItems(HorizontalAlign.Center)
            } else if (this.effectiveDoc() !== null && this.effectiveDoc()!.kind === 'image') {
              Column() {
                AuthImage({
                  src: `/api/artifacts/${encodeURIComponent(this.effectiveDoc()!.id)}/content?version=${this.effectiveDoc()!.version}`,
                  load: this.loadImage,
                  theme: this.themeId(),
                  onOpen: (s: string) => {
                    this.onImage(s);
                  },
                })
              }
              .width('100%')
              .borderRadius(RADIUS_CARD)
              .clip(true)
              .border({ width: STROKE_HAIRLINE, color: hairlineOf(this.pal()) })
            } else if (this.viewMode === 'diff') {
              if (this.diffLoading) {
                Row() {
                  Text('正在加载上一版本对比…')
                    .fontSize(13)
                    .lineHeight(19)
                    .fontColor(this.pal().textMuted)
                }
                .width('100%')
                .padding({ top: 36, bottom: 36 })
                .justifyContent(FlexAlign.Center)
              } else {
                Column({ space: 0 }) {
                  Row({ space: SPACE_XS }) {
                    Text(`v${(this.effectiveDoc()?.version ?? 2) - 1} → v${this.effectiveDoc()?.version ?? 2}`)
                      .fontSize(12)
                      .fontFamily('monospace')
                      .fontWeight(600)
                      .fontColor(this.pal().textPrimary)
                      .layoutWeight(1)
                    Text(`+${this.diffAdded}`)
                      .fontSize(11.5)
                      .fontFamily('monospace')
                      .fontWeight(600)
                      .fontColor(this.pal().successText)
                    Text(`-${this.diffRemoved}`)
                      .fontSize(11.5)
                      .fontFamily('monospace')
                      .fontWeight(600)
                      .fontColor(this.pal().dangerText)
                  }
                  .width('100%')
                  .padding({ left: SPACE_SM, right: SPACE_SM, top: 8, bottom: 8 })
                  .backgroundColor(wellOf(this.pal()))
                  .border({ width: { bottom: STROKE_HAIRLINE }, color: hairlineOf(this.pal()) })

                  Column({ space: 0 }) {
                    ForEach(this.diffLines, (ln: ArtifactDiffLine, idx: number) => {
                      Text(`${ln.kind === 'add' ? '+' : (ln.kind === 'del' ? '-' : ' ')} ${ln.text}`)
                        .fontSize(12)
                        .fontFamily('monospace')
                        .lineHeight(19)
                        .fontColor(ln.kind === 'add'
                          ? this.pal().successText
                          : (ln.kind === 'del' ? this.pal().dangerText : this.pal().textSecondary))
                        .backgroundColor(ln.kind === 'add'
                          ? withAlpha(this.pal().successText, 0.10)
                          : (ln.kind === 'del' ? withAlpha(this.pal().dangerText, 0.10) : Color.Transparent))
                        .width('100%')
                        .padding({ left: SPACE_SM, right: SPACE_SM, top: 1, bottom: 1 })
                        .wordBreak(WordBreak.BREAK_WORD)
                        .copyOption(CopyOptions.LocalDevice)
                    }, (ln: ArtifactDiffLine, idx: number) => `diff#${idx}#${ln.kind}`)
                  }
                  .width('100%')
                  .padding({ top: 4, bottom: 4 })
                }
                .width('100%')
                .borderRadius(RADIUS_CARD)
                .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
                .border({ width: STROKE_HAIRLINE, color: hairlineOf(this.pal()) })
                .clip(true)
              }
            } else if (this.viewMode === 'source') {
              Column({ space: 0 }) {
                Row({ space: SPACE_XS }) {
                  Text(this.effectiveDoc()?.fileName ?? 'source')
                    .fontSize(11.5)
                    .fontFamily('monospace')
                    .fontColor(this.pal().textMuted)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                  Text(`${countLines(this.contentText)} 行`)
                    .fontSize(11)
                    .fontFamily('monospace')
                    .fontColor(this.pal().textMuted)
                }
                .width('100%')
                .padding({ left: SPACE_SM, right: SPACE_SM, top: 8, bottom: 8 })
                .backgroundColor(wellOf(this.pal()))
                .border({ width: { bottom: STROKE_HAIRLINE }, color: hairlineOf(this.pal()) })

                Text(this.contentText)
                  .fontSize(12.5)
                  .fontFamily('monospace')
                  .lineHeight(20)
                  .fontColor(this.pal().textPrimary)
                  .width('100%')
                  .padding(SPACE_SM)
                  .wordBreak(WordBreak.BREAK_WORD)
                  .copyOption(CopyOptions.LocalDevice)
              }
              .width('100%')
              .borderRadius(RADIUS_CARD)
              .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
              .border({ width: STROKE_HAIRLINE, color: hairlineOf(this.pal()) })
              .clip(true)
            } else {
              // 默认：全幅纸面 Markdown / CSV 表格 / 代码块排版
              MarkdownView({
                text: this.effectiveDoc() !== null ? this.renderedMarkdownBody(this.effectiveDoc()!) : this.contentText,
                onImage: this.onImage,
                loadImage: this.loadImage,
                onToast: this.onToast,
                fontScale: this.fontScaleV * 0.95,
                wrapCode: this.wrapCodeV,
                theme: this.themeId(),
                mdTheme: this.mdTheme,
              })
            }
          }
          .width('100%')
          .padding({ left: SPACE_LG, right: SPACE_LG, top: SPACE_SM, bottom: SPACE_XL })
          .alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(1)
        .width('100%')
        .edgeEffect(EdgeEffect.Spring)
        .scrollBar(BarState.Auto)
        .align(Alignment.Top)
      }

      // ── 4. 展开式批注抽屉（明确告知「暂存修改意见 → 发给 Agent 修订」）──
      if (this.commentsOpen) {
        Column({ space: SPACE_XS }) {
          Row({ space: SPACE_XS }) {
            Text(this.targetComments().length > 0
              ? `修订批注 (${this.targetComments().length})`
              : '修订批注')
              .fontSize(13)
              .fontWeight(600)
              .fontColor(this.pal().textPrimary)
              .layoutWeight(1)
            Text('收起')
              .fontSize(12)
              .fontColor(this.pal().textMuted)
              .padding({ left: SPACE_XS, right: 2, top: 4, bottom: 4 })
              .onClick(() => {
                this.commentsOpen = false;
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text('批注会先暂存为草稿；点「发给 Agent 修订」后将打包通知 Agent 按你的意见修改本产物。')
            .fontSize(12)
            .lineHeight(18)
            .fontColor(this.pal().textMuted)
            .width('100%')

          if (this.targetComments().length > 0) {
            Scroll() {
              Column({ space: 6 }) {
                ForEach(this.targetComments(), (cm: V6ReviewComment) => {
                  Row({ space: SPACE_XS }) {
                    Text(cm.status === 'draft' ? '草稿' : '已发给 Agent')
                      .fontSize(10.5)
                      .fontWeight(500)
                      .fontColor(cm.status === 'draft' ? this.pal().warn : this.pal().successText)
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .borderRadius(RADIUS_CHIP)
                      .backgroundColor(cm.status === 'draft'
                        ? withAlpha(this.pal().warn, 0.14)
                        : withAlpha(this.pal().successText, 0.12))
                      .margin({ top: 1 })
                    Text(cm.body)
                      .fontSize(13)
                      .lineHeight(19)
                      .fontColor(this.pal().textPrimary)
                      .layoutWeight(1)
                      .wordBreak(WordBreak.BREAK_WORD)
                    if (cm.status === 'draft') {
                      Text('删除')
                        .fontSize(11.5)
                        .fontColor(this.pal().dangerText)
                        .padding({ left: 6, right: 4, top: 2, bottom: 2 })
                        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                        .onClick(() => {
                          this.onDeleteComment(cm.id).then(() => {
                            this.onToast('已删除批注草稿');
                          }).catch(() => {
                            this.onToast('删除批注失败');
                          });
                        })
                    }
                  }
                  .width('100%')
                  .padding({ left: SPACE_SM, right: SPACE_SM, top: 8, bottom: 8 })
                  .borderRadius(RADIUS_PILL)
                  .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
                  .border({ width: STROKE_HAIRLINE, color: hairlineOf(this.pal()) })
                  .alignItems(VerticalAlign.Top)
                }, (cm: V6ReviewComment) => `${cm.id}:${cm.status}:${cm.body.length}`)
              }
              .width('100%')
            }
            .constraintSize({ maxHeight: 168 })
            .width('100%')
          }

          Row({ space: SPACE_XS }) {
            TextInput({ text: this.commentDraft, placeholder: '写下希望 Agent 修改的内容…' })
              .layoutWeight(1)
              .height(HIT_TARGET_MIN)
              .fontSize(13.5)
              .fontColor(this.pal().textPrimary)
              .placeholderColor(this.pal().textMuted)
              .backgroundColor(surfaceFillOf(this.pal(), 'surface.input'))
              .border({ width: STROKE_HAIRLINE, color: hairlineOf(this.pal()) })
              .borderRadius(RADIUS_CARD)
              .padding({ left: SPACE_SM, right: SPACE_SM })
              .onChange((v: string) => {
                this.commentDraft = v;
              })

            Row() {
              Text(this.submittingComment ? '保存中…' : '暂存')
                .fontSize(13.5)
                .fontWeight(600)
                .fontColor(this.commentDraft.trim().length > 0 ? this.pal().accentText : this.pal().textMuted)
            }
            .height(HIT_TARGET_MIN)
            .padding({ left: SPACE_MD, right: SPACE_MD })
            .borderRadius(RADIUS_CARD)
            .backgroundColor(this.commentDraft.trim().length > 0
              ? withAlpha(this.pal().accent, 0.14)
              : wellOf(this.pal()))
            .alignItems(VerticalAlign.Center)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .onClick(() => {
              const body: string = this.commentDraft.trim();
              if (this.artifactId.length > 0 && body.length > 0 && !this.submittingComment) {
                this.submittingComment = true;
                const d: V6Artifact | null = this.effectiveDoc();
                const fn: string = d !== null ? d.fileName : '';
                const ver: number = d !== null ? d.version : 0;
                this.onAddComment(this.artifactId, body, fn, ver).then(() => {
                  this.commentDraft = '';
                  this.submittingComment = false;
                  this.onToast('已暂存草稿，可点下方「发给 Agent 修订」');
                }).catch(() => {
                  this.submittingComment = false;
                  this.onToast('添加批注失败');
                });
              }
            })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: SPACE_LG, right: SPACE_LG, top: SPACE_SM, bottom: SPACE_SM })
        .backgroundColor(surfaceFillOf(this.pal(), 'surface.canvas'))
        .border({ width: { top: STROKE_HAIRLINE }, color: hairlineOf(this.pal()) })
      }

      // ── 5. 底部平衡操作坞（全幅 44vp 按钮节奏，告别左右散落空洞）──
      Row({ space: SPACE_SM }) {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.square_and_pencil'))
            .fontSize(15)
            .fontColor([this.commentsOpen ? this.pal().accentText : this.pal().textPrimary])
          Text('批注')
            .fontSize(14)
            .fontWeight(500)
            .fontColor(this.commentsOpen ? this.pal().accentText : this.pal().textPrimary)
          if (this.targetComments().length > 0) {
            Text(`${this.targetComments().length}`)
              .fontSize(11)
              .fontWeight(600)
              .fontColor(this.pal().accentText)
              .padding({ left: 6, right: 6, top: 1, bottom: 1 })
              .borderRadius(RADIUS_FULL)
              .backgroundColor(withAlpha(this.pal().accent, 0.14))
          }
        }
        .height(HIT_TARGET_MIN)
        .padding({ left: SPACE_MD, right: SPACE_MD })
        .borderRadius(RADIUS_CARD)
        .backgroundColor(this.commentsOpen ? withAlpha(this.pal().accent, 0.12) : this.pal().surfaceAlt)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .layoutWeight(!this.needsProceed(this.effectiveDoc()) && this.effectiveDoc()?.reviewStatus !== 'proceeded' && this.draftCount() === 0 ? 1 : 0)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => {
          this.commentsOpen = !this.commentsOpen;
        })

        if (this.draftCount() > 0) {
          Row({ space: 6 }) {
            if (!this.sendingBatch) {
              SymbolGlyph($r('sys.symbol.paperplane_fill'))
                .fontSize(14)
                .fontColor([this.pal().onAccent])
            }
            Text(this.sendingBatch ? '发送中…' : `发给 Agent 修订 (${this.draftCount()})`)
              .fontSize(14)
              .fontWeight(600)
              .fontColor(this.pal().onAccent)
              .maxLines(1)
          }
          .height(HIT_TARGET_MIN)
          .padding({ left: SPACE_SM, right: SPACE_SM })
          .borderRadius(RADIUS_CARD)
          .backgroundColor(this.pal().accent)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .layoutWeight(1)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .onClick(() => {
            if (this.artifactId.length > 0 && !this.sendingBatch) {
              this.sendingBatch = true;
              this.onSubmitComments(this.artifactId).then(() => {
                this.sendingBatch = false;
                this.onToast('已将批注发给 Agent，正在按意见修订');
              }).catch(() => {
                this.sendingBatch = false;
                this.onToast('发送批注失败');
              });
            }
          })
        }

        if (this.needsProceed(this.effectiveDoc()) && this.draftCount() === 0) {
          Row({ space: 6 }) {
            if (!this.proceeding) {
              SymbolGlyph($r('sys.symbol.checkmark'))
                .fontSize(14)
                .fontColor([this.pal().onAccent])
            }
            Text(this.proceeding ? '提交中…' : '批准并继续')
              .fontSize(14.5)
              .fontWeight(600)
              .fontColor(this.pal().onAccent)
          }
          .height(HIT_TARGET_MIN)
          .layoutWeight(1)
          .borderRadius(RADIUS_CARD)
          .backgroundColor(this.pal().accent)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .onClick(() => {
            if (this.artifactId.length > 0 && !this.proceeding) {
              this.proceeding = true;
              this.onProceed(this.artifactId).then(() => {
                this.proceeding = false;
                this.onToast('已批准并通知 Agent 继续执行');
              }).catch(() => {
                this.proceeding = false;
                this.onToast('批准失败');
              });
            }
          })
        } else if (this.effectiveDoc() !== null && this.effectiveDoc()!.reviewStatus === 'proceeded' && this.draftCount() === 0) {
          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
              .fontSize(15)
              .fontColor([this.pal().successText])
            Text('已批准并继续')
              .fontSize(14)
              .fontWeight(500)
              .fontColor(this.pal().successText)
          }
          .height(HIT_TARGET_MIN)
          .layoutWeight(1)
          .borderRadius(RADIUS_CARD)
          .backgroundColor(withAlpha(this.pal().successText, 0.12))
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
        }
      }
      .width('100%')
      .padding({ left: SPACE_LG, right: SPACE_LG, top: 10, bottom: 12 })
      .backgroundColor(surfaceFillOf(this.pal(), 'surface.canvas'))
      .border({ width: { top: STROKE_HAIRLINE }, color: hairlineOf(this.pal()) })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(surfaceFillOf(this.pal(), 'surface.canvas'))
    .padding({ top: SPACE_XS })
    .transition(sheetTransition())
  }
}
