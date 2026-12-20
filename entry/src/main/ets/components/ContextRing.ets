/**
 * 上下文用量环（web `web/src/components/agent/ContextRing.tsx` + `TelemetryRadarPopover.tsx` 同构）。
 *
 * - 当服务端返回 `breakdown` 五分类占用时，使用 20×20 vp 高清 Canvas 绘制五色分段圆环
 *   （系统/工具定义、用户消息、助手回复、思考推理、工具调用与输出），否则回退为单色 ProgressType.Ring。
 * - 点击展开「上下文构成」详情浮层：五色堆叠占比条 + 总量/余量 + 五行分类明细 + 手动刷新按钮。
 */
import { Palette, paletteOf, shadowRadiusOf, surfacesOf } from '../core/theme';
import { FS_CAPTION, FS_META, R_MD, SP_1, SP_2, SP_3, SP_5, SP_7 } from '../core/tokens';
import { ELEV_OVERLAY, PRESS_OPACITY, RADIUS_CHIP, elevationColorOf, surfaceFillOf } from '../core/design';
import {
  CTX_RING_STROKE,
  CTX_ROLE_DANGER,
  ContextSegment,
  ctxBreakdownSegments,
  ctxColorRole,
  ctxDrawnPercent,
  ctxHeadroom,
  ctxLevel,
  ctxPercentText,
  ctxStatusLabel,
  ctxTokensAsK,
} from '../core/ctxring';
import { TokenUsage } from '../core/types';

/** 详情浮层宽度：容纳五分类图例 + 堆叠条 + 刷新按钮，窄屏手机亦可完整展示。 */
const CTX_POP_W: number = 296;
const RING_SIZE: number = SP_5; // 20vp

@Component
export struct ContextRing {
  @Prop @Watch('onVisualChange') percent: number = 0;
  @Prop label: string = '';
  @Prop @Watch('onVisualChange') usage: TokenUsage | undefined = undefined;
  @Prop @Watch('onVisualChange') theme: string = 'dark';
  @StorageProp('appTheme') @Watch('onVisualChange') appTheme: string = '';
  onRefresh: () => void = () => {};

  @State detailOpen: boolean = false;
  /** 最近一次 popup 被系统 dismiss 的时间戳（ms），防止点锚点关闭时 onWillDismiss + onClick 竞态。 */
  private lastDismissMs: number = 0;

  private canvasSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private canvasCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.canvasSettings);
  private canvasReady: boolean = false;

  private themeId(): string {
    return this.appTheme.length > 0 ? this.appTheme : this.theme;
  }

  private pal(): Palette {
    return paletteOf(this.themeId());
  }

  private segments(): ContextSegment[] {
    return ctxBreakdownSegments(this.usage);
  }

  private hasBreakdown(): boolean {
    return this.segments().length > 0;
  }

  private arcColor(): string {
    return ctxColorRole(ctxLevel(this.percent)) === CTX_ROLE_DANGER ? this.pal().statusError : this.pal().accent;
  }

  private statusColor(): string {
    if (this.percent >= 80) {
      return this.pal().statusError;
    }
    if (this.percent >= 65) {
      return this.pal().warn;
    }
    return this.pal().successText;
  }

  private onVisualChange(): void {
    if (this.canvasReady) {
      this.drawMultiColorRing();
    }
  }

  private drawMultiColorRing(): void {
    const ctx: CanvasRenderingContext2D = this.canvasCtx;
    const size: number = RING_SIZE;
    const cx: number = size / 2;
    const cy: number = size / 2;
    const radius: number = 7.5;
    const segs: ContextSegment[] = this.segments();

    ctx.clearRect(0, 0, size, size);

    // 底层轨道圆环
    ctx.beginPath();
    ctx.arc(cx, cy, radius, 0, Math.PI * 2, false);
    ctx.strokeStyle = surfacesOf(this.pal()).hairline;
    ctx.lineWidth = CTX_RING_STROKE;
    ctx.lineCap = 'butt';
    ctx.stroke();

    // 五分类彩色分段弧（从 12 点钟方向 -PI/2 顺时针绘制）
    const startBase: number = -Math.PI / 2;
    for (let i = 0; i < segs.length; i++) {
      const seg: ContextSegment = segs[i];
      if (seg.pct <= 0.05) {
        continue;
      }
      const a0: number = startBase + (seg.offsetPct / 100) * Math.PI * 2;
      const a1: number = startBase + ((seg.offsetPct + seg.pct) / 100) * Math.PI * 2;
      ctx.beginPath();
      ctx.arc(cx, cy, radius, a0, a1, false);
      ctx.strokeStyle = seg.color;
      ctx.lineWidth = 2.4;
      ctx.lineCap = 'butt';
      ctx.stroke();
    }
  }

  build() {
    Stack() {
      if (this.hasBreakdown()) {
        Canvas(this.canvasCtx)
          .width(SP_5).height(SP_5)
          .onReady(() => {
            this.canvasReady = true;
            this.drawMultiColorRing();
          })
      } else {
        Progress({ value: ctxDrawnPercent(this.percent), total: 100, type: ProgressType.Ring })
          .width(SP_5).height(SP_5)
          .backgroundColor(surfacesOf(this.pal()).hairline)
          .color(this.arcColor())
          .style({ strokeWidth: CTX_RING_STROKE, enableSmoothEffect: true })
      }
    }
    .width(SP_7).height(SP_7)
    .alignContent(Alignment.Center)
    .borderRadius(RADIUS_CHIP)
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
    .onClick(() => {
      if (!this.detailOpen && Date.now() - this.lastDismissMs < 280) {
        return;
      }
      const next: boolean = !this.detailOpen;
      this.detailOpen = next;
      if (next) {
        this.onRefresh();
      }
    })
    .bindPopup(this.detailOpen, {
      builder: this.DetailPop,
      placement: Placement.Top,
      enableArrow: false,
      mask: false,
      popupColor: surfaceFillOf(this.pal(), 'surface.overlay'),
      radius: RADIUS_CHIP,
      shadow: {
        radius: shadowRadiusOf(this.pal(), 'overlay'),
        color: elevationColorOf(this.pal(), ELEV_OVERLAY),
        offsetX: 0,
        offsetY: 0,
      },
      width: CTX_POP_W,
      onWillDismiss: (action: DismissPopupAction) => {
        this.lastDismissMs = Date.now();
        this.detailOpen = false;
        action.dismiss();
      },
      onStateChange: (e) => {
        if (!e.isVisible && this.detailOpen) {
          this.lastDismissMs = Date.now();
          this.detailOpen = false;
        }
      },
    })
  }

  @Builder
  DetailPop() {
    Column({ space: SP_2 }) {
      // 头部：标题 + 状态标签 + 刷新按钮
      Row({ space: SP_2 }) {
        Text('上下文构成')
          .fontSize(FS_CAPTION)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.pal().textPrimary)
          .layoutWeight(1)
        if (this.usage !== undefined && this.usage.breakdown !== undefined && this.usage.breakdown.message_count > 0) {
          Text(`${this.usage.breakdown.message_count} msgs`)
            .fontSize(FS_META)
            .fontFamily('monospace')
            .fontColor(this.pal().textMuted)
        }
        Text(ctxStatusLabel(this.percent))
          .fontSize(10)
          .fontWeight(FontWeight.Bold)
          .fontFamily('monospace')
          .fontColor(this.statusColor())
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(4)
          .border({ width: 0.5, color: this.statusColor() })
        Button({ type: ButtonType.Normal }) {
          SymbolGlyph($r('sys.symbol.arrow_clockwise'))
            .fontSize(13)
            .fontColor([this.pal().textMuted])
        }
        .width(24)
        .height(24)
        .backgroundColor(Color.Transparent)
        .borderRadius(6)
        .accessibilityText('刷新上下文构成')
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
        .onClick(() => {
          this.onRefresh();
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // 五色堆叠占比条（有 breakdown 时显示五色，否则单色进度条）
      Row() {
        if (this.hasBreakdown()) {
          ForEach(this.segments(), (seg: ContextSegment) => {
            if (seg.pct > 0.1) {
              Row()
                .height(8)
                .width(`${seg.pct.toFixed(2)}%`)
                .backgroundColor(seg.color)
            }
          }, (seg: ContextSegment) => seg.key)
        } else {
          Row()
            .height(8)
            .width(`${ctxDrawnPercent(this.percent).toFixed(1)}%`)
            .backgroundColor(this.arcColor())
        }
      }
      .width('100%')
      .height(8)
      .borderRadius(4)
      .clip(true)
      .backgroundColor(surfacesOf(this.pal()).hairline)

      // 总量与剩余余量
      Row() {
        Text(this.label)
          .fontSize(FS_META)
          .fontFamily('monospace')
          .fontColor(this.pal().textPrimary)
          .layoutWeight(1)
        Text(`剩余 ${ctxTokensAsK(ctxHeadroom(this.usage))}`)
          .fontSize(FS_META)
          .fontFamily('monospace')
          .fontColor(this.pal().textMuted)
      }
      .width('100%')

      // 五分类明细图例
      if (this.hasBreakdown()) {
        Column({ space: 4 }) {
          ForEach(this.segments(), (seg: ContextSegment) => {
            Row({ space: 6 }) {
              Row()
                .width(7)
                .height(7)
                .borderRadius(3.5)
                .backgroundColor(seg.color)
              Text(seg.label)
                .fontSize(FS_META)
                .fontColor(this.pal().textSecondary)
                .layoutWeight(1)
              Text(ctxTokensAsK(seg.tokens))
                .fontSize(FS_META)
                .fontFamily('monospace')
                .fontColor(this.pal().textPrimary)
              Text(`${ctxPercentText(Math.round(seg.sharePct * 10) / 10)}%`)
                .fontSize(FS_META)
                .fontFamily('monospace')
                .fontColor(this.pal().textMuted)
                .width(38)
                .textAlign(TextAlign.End)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }, (seg: ContextSegment) => seg.key)
        }
        .width('100%')
        .padding({ top: SP_1 })
      }
    }
    .width('100%')
    .padding({ left: SP_3, right: SP_3, top: SP_2, bottom: SP_2 })
    .borderRadius(R_MD)
  }
}
