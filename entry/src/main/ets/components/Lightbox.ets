/**
 * Lightbox —— **图片全屏查看器**（E5）。从 `pages/Index.ets` 的 `@Builder ImageViewer()` 抽出成
 * 真 `@Component`（页面侧只留"取字节 + 解码 + 显隐"这三件事）。
 *
 * ── web 权威（`/Users/bobli/src/xbot/web`，只读取证）──────────────────────────────
 *   · `src/components/agent/Lightbox.tsx`：markdown 图片点击 ⇒ 全屏浮层；关闭 = **Esc / 点遮罩**
 *     （`:42-44` 的 onKey + `:66` 的 onClick）、右上/底部一枚"Esc"按钮（`:88-95`）；
 *     容器 `bg-black/85 backdrop-blur-sm`（`:67`）、图 `max-h-[85vh] rounded-lg shadow-2xl`（`:74`）、
 *     图下**一行 caption**（alt 截断 + "Open original" 外链 + 关闭）。
 *   · `src/components/file/ImagePreview.tsx`：文件面板里的"点图放大"（走 Dialog）。
 *   ⇒ 本组件对齐"**点开全屏 + 点遮罩关 + 工具栏**"，并按本仓设计系统落面/发丝/柔影/字型。
 *   ⚠️ **原生补充**（web 没有的）：双指缩放 / 双击 1↔2.5 / 放大后单指平移 + 松手惯性
 *      （判据全在 `core/imgops.ets`）+ **下滑关闭**（`shouldDismissBySwipe`，仅在未放大时生效）。
 *
 * ── 2026-11-26 用户 P1：「点开图片放大后，永远居中导致没法看边缘细节」────────────────
 *   两层真根因（都不是"手感"问题，是算术坏的）：
 *   ① 平移边界恒为 0 —— `imgW/imgH` 只有声明、**从未赋值**（恒 0）⇒ `panLimit` 恒 0；
 *   ② 缩放恒绕**视口中心** —— 越放大，想看的边缘越跑出屏。
 *   ⇒ 现在：`fitContain` 取 Contain 的真实显示尺寸当边界（`PixelMap.getImageInfoSync()` 喂像素）；
 *   `applyZoom` 做**锚点缩放**（双指 = 捏合中心、双击 = 双击点，手指按住哪哪不动）；
 *   `flingTarget` 给松手惯性（看大图边缘不必反复抓-拖-放）。手势挂在**未变换的** `Stack` 上，
 *   这样手势坐标就是视口坐标，与锚点口径一致。
 *
 * ── ⛔ 四条硬纪律（每条都有门禁可查）─────────────────────────────────────────────
 *   1. **可见性 = 页面状态的函数**：本组件**不持有**显隐 flag（挂载由页面 `if (pixel !== null || busy)` 定）
 *      ⇒ 本文件**无任何 `.opacity(三元)`**（门禁 ⑨ A1 结构上不可能命中；同 `Toast`/`SplashOverlay`）。
 *   2. **出入场只做装饰**：走 `.transition(lightboxTransition())`（`components/anim.ets` 具名工厂，
 *      时长/曲线/缩放起点全部来自 `core/motion.ets` + `tokens`）⇒ 动画被打断也不会"永久不可见"。
 *   3. **面/发丝/柔影/字型全走唯一口径**：`surfaceFillOf(p,'surface.canvas'|'surface.overlay')` /
 *      `hairlineOf(p)` / `shadowRadiusOf(p,'overlay') + elevationColorOf(p, ELEV_OVERLAY)` / `typeOf` 角色。
 *      ⛔ 无颜色字面量、⛔ 无裸字号/裸圆角（历史实现用的 `pal().border` 已换 `hairlineOf`）。
 *   4. **在飞唯一性**：本组件**不启动光球**、**无循环动画**（缩放/平移是手势跟随，不是"在飞"）。
 *
 * ⚠️ 孤儿风险：ArkTS 不检查无消费者的组件（`docs/ARKTS-GOTCHAS.md` 批次13）⇒ 必须由页面接线后才进编译图
 *    （接线 spec 见交付说明；`pages/Index.ets` 归主 agent）。
 */
import image from '@ohos.multimedia.image';
import { Palette, paletteOf, ShadowLayer, shadowLayersOf } from '../core/theme';
import {
  PRESS_OPACITY, RADIUS_CARD, SPACE_SM, SPACE_XS, STROKE_HAIRLINE,
  colorOf, hairlineOf, surfaceFillOf, typeOf, ICON_LG, HIT_TARGET_MIN } from '../core/design';
import {
  FitSize, ZoomState, applyZoom, clampOffset, fitContain, flingMoved, flingTarget,
  isZoomed, nextZoom, panLimit, scaleText, shouldDismissBySwipe,
} from '../core/imgops';
import { animEaseOut, lightboxTransition } from './anim';
import { t as i18nT } from '../core/i18n';

/** 工具栏/说明的字型角色（`docs/DESIGN-SYSTEM.md §12` 合法表内）。 */
const TYPE_LABEL: string = 'type.body';
const TYPE_META: string = 'type.caption';

@Component
export struct Lightbox {
  /** 应用主题名（与全仓组件同口径）。 */
  @Prop theme: string = 'dark';
  /**
   * 已解码位图（页面负责取字节 + 解码）。
   *
   * ⛔ **不能是 `@Prop`**（2026-10-17 用户 P0：点开聊天里的图片 ⇒ 整个 App 卡死）：
   *   `@Prop` 对**对象**做深拷贝（`docs/ARKTS-GOTCHAS.md` §3），而 `PixelMap` 是原生位图
   *   （整块像素缓冲）。深拷贝会复制/遍历整张位图；更糟的是页面流式期每次重渲都会再拷贝一次
   *   ⇒ UI 线程被钉死。改成**普通成员**：构造时拿引用（零拷贝），页面用互斥 `if` 分支
   *   在 pixel 就绪时**重建**本组件（见 `Index.ets` 的 `if (imagePixel !== null) … else if (imageBusy)`）。
   *   `busy`/`label` 同理走普通成员（分支切换时重新构造，不需要响应式深拷贝）。
   */
  pixel: image.PixelMap | null = null;
  /** 解码中（显示 loading + 文案）。 */
  busy: boolean = false;
  /** 说明行（文件名 / alt；空 ⇒ 只留工具栏）。 */
  label: string = '';
  /** 关闭（页面据此收起：`pixel=null; busy=false`）。 */
  onClose: () => void = () => {
  };
  /** SaveButton 授权成功后触发（页面做"存相册"的实际动作）。 */
  onSave: () => void = () => {
  };
  /** 轻提示（如"需要授权才能保存到相册"）—— 走页面已有的自绘 toast。 */
  onToast: (msg: string) => void = () => {
  };

  // ── 视口 / 图片尺寸（平移边界要用；`onAreaChange` 与页面解码结果喂进来）──
  @State private viewW: number = 0;
  @State private viewH: number = 0;
  /**
   * 图像**固有像素**尺寸（`PixelMap.getImageInfoSync()` 在 `aboutToAppear` 取）。
   *
   * ⛔ 曾经只有声明、**从未赋值**（恒 0）⇒ `panLimit(zoom, viewW, 0)` 恒 0 ⇒ `clampOffset` 恒 0
   *   ⇒ `tx/ty` 永远为 0 ⇒ **放大后一拖就回中、边缘细节永远看不到**（用户 2026-11-26 亲报）。
   *   平移边界必须用 `fitContain(imgW, imgH, viewW, viewH)` 的**显示尺寸**，不是像素尺寸。
   */
  private imgW: number = 0;
  private imgH: number = 0;
  // ── 手势状态（**组件内部**：缩放/平移是视图瞬态，页面不该关心）──
  // ⛔ 成员名**不能**叫 `scale` —— `CustomComponent` 基类已有 `scale` ⇒ ArkTS `10505001
  //    Property 'scale' … not assignable to the same property in base type 'CustomComponent'`
  //    （`docs/ARKTS-GOTCHAS.md` 已入库的同款坑）。⇒ 用 `zoom`。
  @State private zoom: number = 1;
  @State private tx: number = 0;
  @State private ty: number = 0;
  @State private dragY: number = 0;
  /** 双指起手时的缩放（`PinchGesture.scale` 是**相对本次手势**的倍数 ⇒ 必须乘在基准上）。 */
  private baseScale: number = 1;
  /** 单指起手时的位移（`PanGesture.offsetX/Y` 同理是相对量）。 */
  private baseX: number = 0;
  private baseY: number = 0;

  private pal(): Palette {
    return paletteOf(this.theme);
  }

  /** 工具栏的两层柔影（浅色 = 贴合 + 环境；深色 = 透明 + 原值）—— `core/theme.shadowLayersOf`。 */
  private overlayLayers(): ShadowLayer[] {
    return shadowLayersOf(this.pal(), 'overlay');
  }

  /** 图在 `objectFit:Contain` 下的**显示尺寸**（平移边界的唯一口径）。 */
  private fit(): FitSize {
    return fitContain(this.imgW, this.imgH, this.viewW, this.viewH);
  }

  /** 把当前 zoom/tx/ty **按当前视口重新夹取**（视口变了 —— 转屏/键盘/工具栏换行 —— 必须回收）。 */
  private clampPan(): void {
    const f: FitSize = this.fit();
    this.tx = clampOffset(this.tx, panLimit(this.zoom, this.viewW, f.w));
    this.ty = clampOffset(this.ty, panLimit(this.zoom, this.viewH, f.h));
  }

  /**
   * 缩放的**唯一出口**（双指 / 双击都走它）：夹取 + 锚点定位 + 边界归一。
   *
   * 锚点 = 相对**视口中心**的偏移（vp）：`0,0` = 正中（旧行为），正数往右/下。
   */
  private applyZoomTo(target: number, anchorX: number, anchorY: number): void {
    const cur: ZoomState = { zoom: this.zoom, tx: this.tx, ty: this.ty };
    const next: ZoomState = applyZoom(cur, target, anchorX, anchorY, this.fit(), this.viewW, this.viewH);
    this.zoom = next.zoom;
    this.tx = next.tx;
    this.ty = next.ty;
  }

  /** 复位（双击回 1 / 点"复位" / 关闭前）—— 单一出口。 */
  private resetView(): void {
    this.zoom = 1;
    this.tx = 0;
    this.ty = 0;
    this.dragY = 0;
  }

  /** 带动画复位：双击回 1 / 点「复位」时"缩回去"，而不是瞬跳（时长/曲线走底座工厂）。 */
  private resetViewAnimated(): void {
    animateTo(animEaseOut(), () => {
      this.resetView();
    });
  }

  aboutToAppear(): void {
    // 每次挂载都是"干净的一份"（对齐旧实现的"下次打开是干净的"）。
    this.resetView();
    // 固有像素尺寸：平移边界的唯一来源。取不到 ⇒ 退化为"不可平移"（不给错误边界），
    // 缩放/双击/关闭/保存都不受影响。
    this.imgW = 0;
    this.imgH = 0;
    if (this.pixel !== null) {
      try {
        const info: image.ImageInfo = this.pixel.getImageInfoSync();
        this.imgW = Number(info.size.width);
        this.imgH = Number(info.size.height);
      } catch (err) {
        this.imgW = 0;
        this.imgH = 0;
      }
    }
  }

  @Builder
  Toolbar() {
    Row({ space: SPACE_XS }) {
      Text(this.label.length > 0 ? this.label : i18nT('图片'))
        .fontSize(typeOf(TYPE_LABEL).size)
        .fontWeight(typeOf(TYPE_LABEL).weight)
        .fontColor(colorOf(this.pal(), 'textPrimary'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (isZoomed(this.zoom)) {
        Text(scaleText(this.zoom))
          .fontSize(typeOf(TYPE_META).size)
          .fontColor(colorOf(this.pal(), 'textSecondary'))
          // 兜底不溢出（本值恒短如 "250%"，但**判据要求每个 Text 都有兜底**；`BREAK_ALL` 对短串是 no-op）
          .wordBreak(WordBreak.BREAK_ALL)
        Text(i18nT('复位'))
          .constraintSize({ minHeight: HIT_TARGET_MIN })
          .fontSize(typeOf(TYPE_META).size)
          .fontColor(colorOf(this.pal(), 'accentSoft'))
          .padding(SPACE_XS)
          // 按下反馈（统一口径：值取 `PRESS_OPACITY`；判据 = `interactive_feedback` ⑤/⑥/⑦）。
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .onClick(() => {
            this.resetViewAnimated();
          })
      }
      // 保存到相册：走系统安全组件（SaveButton）—— 用户授权后才有写权限 ⇒ 不申请相册写权限、不静默失败。
      // ⚠️ `SaveButton` 是**系统安全组件**：`SaveButtonAttribute` **不支持** `stateStyles`/`opacity`
      //    （实测编译红 `Property 'stateStyles' does not exist on type 'SaveButtonAttribute'`）
      //    ⇒ 按下反馈只能由**祖先容器**给（正是 `interactive_feedback` ⑦ 的"祖先覆盖"通道）。
      Row() {
        SaveButton({ icon: SaveIconStyle.FULL_FILLED, text: SaveDescription.SAVE_IMAGE, buttonType: ButtonType.Capsule })
          .onClick((event: ClickEvent, result: SaveButtonOnClickResult) => {
            if (result === SaveButtonOnClickResult.SUCCESS) {
              this.onSave();
            } else {
              this.onToast('需要授权才能保存到相册');
            }
          })
      }
      // 按下反馈（统一口径：值取 `PRESS_OPACITY`；与背板/关闭/复位同一常量）。
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      // ⛔ 关闭 X：真机实测 `responseRegion` 负偏移外扩**无效** ⇒ 真实 44×44 布局盒承载 `onClick`；
      //    图标视觉尺寸不变（仍 16，盒内居中）。
      Row() {
        SymbolGlyph($r('sys.symbol.xmark')).fontSize(ICON_LG)
          .fontColor([colorOf(this.pal(), 'textSecondary')])
      }
      .width(HIT_TARGET_MIN).height(HIT_TARGET_MIN)
      .justifyContent(FlexAlign.Center)
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      .accessibilityText(i18nT('关闭'))
      .onClick(() => {
        this.onClose();
      })
    }
    .width('100%')
    .padding({ left: SPACE_SM, right: SPACE_SM, top: SPACE_XS, bottom: SPACE_XS })
    .backgroundColor(surfaceFillOf(this.pal(), 'surface.overlay'))
    .borderRadius(RADIUS_CARD)
    .border({ width: STROKE_HAIRLINE, color: hairlineOf(this.pal()) })
    // 贴合层（near）：浅色 = `elev2` 小半径贴合影；深色 = 透明（不渲染 ⇒ 净观感不变）。
    .shadow({
      radius: this.overlayLayers()[0].radius,
      color: this.overlayLayers()[0].color,
      offsetX: 0,
      offsetY: this.overlayLayers()[0].offsetY,
    })
  }

  @Builder
  Body() {
    if (this.busy) {
      Column() {
        LoadingProgress().width(32).height(32).color(colorOf(this.pal(), 'accent'))
        Text(i18nT('加载图片…'))
          .fontSize(typeOf(TYPE_META).size)
          .fontColor(colorOf(this.pal(), 'textSecondary'))
          .margin({ top: SPACE_XS })
      }
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else if (this.pixel !== null) {
      // ⛔ 手势挂在**未变换的** `Stack` 上，`.scale()/.translate()` 只挂在 `Image` 上。
      //   原因：手势坐标（`pinchCenterX` / `fingerList[0].localX` / `offsetX`）必须是**视口坐标**
      //   才对得上 `zoomAnchor` 的锚点口径；挂到被缩放/平移的元素上，同一根手指的落点会随
      //   变换而读出不同坐标 ⇒ 锚点漂移、拖动跟进速度也不对。
      Stack() {
        Image(this.pixel)
          .objectFit(ImageFit.Contain)
          .width('100%')
          .height('100%')
          .scale({ x: this.zoom, y: this.zoom })
          .translate({ x: this.tx, y: this.ty })
      }
      .layoutWeight(1)
      .width('100%')
      .clip(true)
      .gesture(
        GestureGroup(GestureMode.Parallel,
          // 双指缩放：以**捏合中心**为锚点（旧实现恒绕视口中心 ⇒ 越放大越看不到边缘）
          PinchGesture({ fingers: 2 })
            .onActionStart(() => {
              this.baseScale = this.zoom;
            })
            .onActionUpdate((e: GestureEvent) => {
              // `e.scale` 是**相对本次手势**的倍数 ⇒ 必须乘在起手时的基准上（否则指数级失控）
              this.applyZoomTo(this.baseScale * e.scale,
                e.pinchCenterX - this.viewW / 2, e.pinchCenterY - this.viewH / 2);
            }),
          // 单指拖动：**未放大 = 下滑关闭**（阈值判据在 core/imgops）；
          // **放大 = 平移**（边界 = `fitContain` 的显示尺寸，⛔ 不是像素尺寸）
          PanGesture({ fingers: 1 })
            .onActionStart(() => {
              this.baseX = this.tx;
              this.baseY = this.ty;
            })
            .onActionUpdate((e: GestureEvent) => {
              if (!isZoomed(this.zoom)) {
                this.dragY = Math.max(0, e.offsetY);   // 只认向下
                return;
              }
              const f: FitSize = this.fit();
              this.tx = clampOffset(this.baseX + e.offsetX, panLimit(this.zoom, this.viewW, f.w));
              this.ty = clampOffset(this.baseY + e.offsetY, panLimit(this.zoom, this.viewH, f.h));
            })
            .onActionEnd((e: GestureEvent) => {
              if (shouldDismissBySwipe(this.dragY, this.viewH, this.zoom)) {
                this.onClose();
                return;
              }
              this.dragY = 0;   // 未达阈值 ⇒ 弹回
              if (!isZoomed(this.zoom)) {
                return;
              }
              // 惯性：看大图边缘时不用反复"抓-拖-放"（速度 × 投影窗，再夹进边界）
              const f: FitSize = this.fit();
              const nx: number = flingTarget(this.tx, e.velocityX, panLimit(this.zoom, this.viewW, f.w));
              const ny: number = flingTarget(this.ty, e.velocityY, panLimit(this.zoom, this.viewH, f.h));
              if (!flingMoved(this.tx, nx) && !flingMoved(this.ty, ny)) {
                return;
              }
              animateTo(animEaseOut(), () => {
                this.tx = nx;
                this.ty = ny;
              });
            }),
          // 双击：1 ↔ 2.5，且**放大到双击点**（旧实现恒放大正中 ⇒ 想看边缘还得再拖）
          TapGesture({ count: 2 })
            .onAction((e: GestureEvent) => {
              const target: number = nextZoom(this.zoom);
              if (!isZoomed(target)) {
                this.resetViewAnimated();
                return;
              }
              const finger: FingerInfo | undefined = e.fingerList.length > 0 ? e.fingerList[0] : undefined;
              this.applyZoomTo(target,
                finger !== undefined ? finger.localX - this.viewW / 2 : 0,
                finger !== undefined ? finger.localY - this.viewH / 2 : 0);
            })
        )
      )
      .onAreaChange((oldArea: Area, newArea: Area) => {
        this.viewW = Number(newArea.width);
        this.viewH = Number(newArea.height);
        // 视口变了（转屏 / 工具栏换行）⇒ 旧位移可能越界，按新边界回收
        this.clampPan();
      })
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // ── 背板：点它 = 关闭（web `Lightbox.tsx:66`）。色 = 唯一面口径的画布面（⛔ 不用裸 `pal().appBg`）。──
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(surfaceFillOf(this.pal(), 'surface.canvas'))
        // 按下反馈（"点任意处关闭"要**看得见**才算给到确认；与关闭/复位同一常量口径）。
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => {
          this.onClose();
        })

      // ── 内容：点它**不**关闭（= web 的 `stopPropagation`）；未达阈值时随下滑手势跟随 ──
      Column({ space: SPACE_SM }) {
        // ── 多层柔影（C3 推广，G1）：`shadowLayersOf` 恒返 [near, far] ─────────────────────────
        // 浅色：near = 贴合影（小半径）、far = 环境影（大半径）；深色：near 透明、far = 原值（逐字节不变）。
        // ⛔ ArkUI 每元素只能挂一层 `.shadow()` ⇒ 外层 `Stack` 承载 far（同 `SyntheticCard` 范例）。
        Stack() {
          this.Toolbar()
        }
        // 环境层（far）：浅色 = 大半径环境柔影；深色 = 该档原值（`elev3`/`glow`，逐字节不变）。
        .width('100%')
        .backgroundColor(surfaceFillOf(this.pal(), 'surface.overlay'))
        .borderRadius(RADIUS_CARD)
        .shadow({
          radius: this.overlayLayers()[1].radius,
          color: this.overlayLayers()[1].color,
          offsetX: 0,
          offsetY: this.overlayLayers()[1].offsetY,
        })
        this.Body()
      }
      .width('100%')
      .height('100%')
      .padding({ left: SPACE_SM, right: SPACE_SM, top: SPACE_SM, bottom: SPACE_SM })
      .translate({ y: this.dragY })
      // 内容层使用默认命中测试：**Block 会连子节点（Toolbar 的保存/关闭/复位）一起挡掉**，
      // 真机实测整页打开后所有按钮都点不动（用户 2026-10-19 P0）。默认模式已是顶层
      // 命中、天然挡住背板兄弟；不要再加 Block。
    }
    .width('100%')
    .height('100%')
    // 图片查看器必须是**最高层**：页面里 Lightbox 之后还有 WebSurface / splash / toast 等
    // 全屏兄弟；只要其中任一个在 z 序上更高，视觉上仍看到图片，但所有点击都被它吃掉
    //（用户 2026-10-19：X/保存图片全无反应）。显式抬到最高层，不依赖插入顺序。
    .zIndex(1000)
    // 出入场 = 装饰（静息态不靠它）：具名工厂，时长/曲线/缩放起点全部来自底座。
    .transition(lightboxTransition())
  }
}
