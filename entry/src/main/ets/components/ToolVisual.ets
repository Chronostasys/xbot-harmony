/**
 * 工具 pill —— **live 块与 committed 块共用的唯一视觉**（对齐 web `FoldedToolGroup.toolPill`）。
 *
 * ⛔ 必须是 **@Component + @Prop**，**不能**用带参全局 `@Builder`：
 *   带参 `@Builder` 的参数是"调用那一刻的快照"，其子树**不随参数变化重建**
 *   （`docs/ARKTS-GOTCHAS.md §4`）。用它承载"每帧都在变的状态"时症状是：
 *   **状态永远停在第一帧**（真机实测：批量工具刚创建时服务端全是 `pending` ⇒ 所有 pill
 *   永远显示「排队」，done/executing 都不更新 —— 用户 2026-10-10「tool done 和 tool
 *   executing 没区别」的真正根因）。
 *
 * 分工（本波收敛）：
 *   · **判据**（raw status ⇒ 语义档）在 `core/toolstatus.ets`（唯一，纯函数）；
 *   · **视觉映射**（语义档 ⇒ 颜色/底色/柔影）在 `core/toolvisual.ets`（纯函数，**可脱机单测**）；
 *   · 本文件**只管画** —— 不再自持任何颜色映射（此前 `statusColorOf/pillTextColorOf/
 *     liveShadowColorOf` 三个私有实现散在这里，无法单测）。
 *
 * 状态一律以后端为准（`pending` 就是排队，不许私自改判）。
 *
 * 布局用 `Flex(NoWrap)` + `flexShrink`（与 web `inline-flex` 同构）：名称可收缩、状态标记与
 * chip 不可收缩 ⇒ 「执行中」chip 永不被长参数挤掉。
 *
 * ⛔ 本文件**不新增任何动效**：同一时刻只允许一个在飞动效（= 光球，`docs/DESIGN-SYSTEM.md §8`）；
 *    pill 的"在飞"只用**静态**语言（状态色 + 柔影；扫光由调用方提供）。
 *    排队态的符号缩放呼吸是批次22 已定稿的**纯附加**，本波不动（要动先问）。
 */
import {
  ICON_SM, INSET_CHIP_X, INSET_CHIP_Y, INSET_PILL_X, INSET_PILL_Y, MARKER_GLYPH, MARKER_GLYPH_DASHED,
  MARKER_SPINNER, RADIUS_CHIP, RADIUS_PILL, SPACE_HAIR, SPACE_XXS, STROKE_HAIRLINE, TYPE_CHIP,
  colorOf, insetHairlineOf, surfaceFillOf, typeOf,
} from '../core/design';
import { ST_DONE, ST_ERROR } from '../core/toolstatus';
import { AnsiSpan, ansiBgOf, ansiFgOf } from '../core/ansi';
import { paletteOf } from '../core/theme';
import {
  PILL_MARKER_SLOT, PILL_LIVE_GLOW_RADIUS,
  SHAPE_CHECK, SHAPE_CROSS, SHAPE_MINUS, SHAPE_RING,
  TOOL_CAT_AGENT, TOOL_CAT_EDIT, TOOL_CAT_READ, TOOL_CAT_SEARCH, TOOL_CAT_SHELL,
  chipBgOf, glowColorOf, markerShape, pillBgOf, toolCategoryOf,
  pillTextColorOf as corePillTextColorOf, statusColorOf as coreStatusColorOf,
} from '../core/toolvisual';

/**
 * 状态 → 语义色 —— **兼容旧导入点**（`components/MessageRow.ets` / `components/ToolPopover.ets`
 * 从本文件取 `statusColorOf`）。实现已迁到 `core/toolvisual.ets`（可单测），此处只转发。
 */
export function statusColorOf(kind: string, theme: string): string {
  return coreStatusColorOf(kind, theme);
}

/** pill 文本色（转发 `core/toolvisual`；保留导出以免破坏既有导入点）。 */
export function pillTextColorOf(kind: string, theme: string): string {
  return corePillTextColorOf(kind, theme);
}

@Component
export struct ToolPill {
  /** 展示文本（名称/标签，**不含**状态 badge —— 状态由 chip 表达）。 */
  @Prop label: string = '';
  /** 工具原名（用于渲染类别语义图标，如 Shell / ApplyPatch / Read / Grep）。 */
  @Prop toolName: string = '';
  /** 语义状态档：done / error / running / pending / killed（**由后端 status 判定**）。 */
  @Prop kind: string = ST_DONE;
  /** 状态 chip 文案（空 = 不渲染 —— 成功态安静）。 */
  @Prop chip: string = '';
  /** Diff 新增行数（>0 时在胶囊尾部以翡翠绿 `+N` 紧凑展示）。 */
  @Prop diffAdds: number = 0;
  /** Diff 删除行数（>0 时在胶囊尾部以玫瑰红 `-M` 紧凑展示）。 */
  @Prop diffDels: number = 0;
  /** 文件语言微徽标（如 PY / RS / GO / TS / ETS / CU；非空时替代通用文档图标）。 */
  @Prop fileBadgeTag: string = '';
  @Prop fileBadgeColor: string = '';
  /** 是否"在飞"（运行/生成中）—— 决定扫光/柔影（**由调用方用 `isInFlight` 判好**）。 */
  @Prop live: boolean = false;
  /** 是否是当前打开浮层的那一枚（提亮一档）。 */
  @Prop selected: boolean = false;
  /** 正在为该枚预取详情（点开后显示转圈；与 `+N` 徽标同口径）。 */
  @Prop pending: boolean = false;
  @Prop theme: string = 'dark';
  /**
   * **生效主题的全局订阅**（§21.124 用户亲报「切主题后老文字颜色不变、新的才变」）。
   *
   * ⛔ 本组件挂在 `MessageRow` 的**带参 `@Builder` 子树**（`AssistantBlock(this.row)`）里 ——
   *   该子树在主题变化时**不重建**（参数是同一个 `ChatRow` 引用 ⇒ ArkUI V1 判「参数没变」，
   *   见 `docs/ARKTS-GOTCHAS.md §4/§37`）⇒ 子树里组件在**创建那刻**拿到的 `@Prop theme`
   *   会**永久冻结**（旧块停旧色板、新建块才用新色板 = 用户看到的「老的不变、新的才变」）。
   * ✅ 正解 = 本仓范式（同 `MessageRow.themeId()` / `MarkdownView`）：**组件自己订阅**
   *   `AppStorage('appTheme')` ⇒ 主题变更直接驱动本组件重绘，不经父级投递。
   */
  @StorageProp('appTheme') appTheme: string = '';
  /** 生效主题：全局订阅优先，`@Prop theme` 仅兜底（同 `MessageRow.themeId()`）。 */
  private themeId(): string {
    return this.appTheme.length > 0 ? this.appTheme : this.theme;
  }
  /**
   * 标签的 ANSI span（由**调用方**用 `core/ansi` 的 `ansiSpansIfAny(text, ansiPaletteOf(pal))` 算好）。
   * 空 ⇒ 走原纯文本路径（不引入多余 Span 节点）。
   */
  @Prop labelSpans: AnsiSpan[] = [];

  build() {
    Flex({ direction: FlexDirection.Row, alignItems: ItemAlign.Center }) {
      // ── 状态标记：**恒定 14px 槽、不可收缩** ────────────────────────────────
      // 恒定槽宽是"所有 pill 的图标/名字左对齐"的前提（web 实测要求）。
      Stack() {
        if (markerShape(this.kind) === SHAPE_CHECK) {
          // 成功：**描边绿勾**（安静，不喧哗）
          SymbolGlyph($r('sys.symbol.checkmark_circle'))
            .fontSize(MARKER_GLYPH).fontColor([coreStatusColorOf(this.kind, this.themeId())])
        } else if (markerShape(this.kind) === SHAPE_CROSS) {
          SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
            .fontSize(MARKER_GLYPH).fontColor([coreStatusColorOf(this.kind, this.themeId())])
        } else if (markerShape(this.kind) === SHAPE_MINUS) {
          SymbolGlyph($r('sys.symbol.minus_circle'))
            .fontSize(MARKER_GLYPH).fontColor([coreStatusColorOf(this.kind, this.themeId())])
        } else if (markerShape(this.kind) === SHAPE_RING) {
          // 排队态：**静态**虚线空心圆（形态档 `SHAPE_RING`）。
          // ⛔ 批次23 裁决：**删除**原先的循环符号效果 `ScaleSymbolEffect`（用户重做指令
          //   「极简、苹果科技感、干净」+ `docs/DESIGN-SYSTEM.md §8.1` 节奏契约 —— 在飞组的
          //   呼吸/脉冲必须是**主呼吸刻度的整数分数或倍数**，而系统符号动效自带节奏 ⇒ 不在刻度上
          //   = 私造时长；且 §8.2「同一时刻只允许一个主高亮源」——挂在语义最安静的档会造成
          //   "排队比执行中更抓眼"的**层级倒置**）。
          // ⚠️ 不触碰"执行中/生成中"的 `LoadingProgress`（真机已定稿：执行中必须是**会动的原生
          //   指示器**，静态字符被用户明确否掉 ⇒ 不拿可能静默的符号动效去替换它）。
          // ⚠️ 静态标记的**最终形态**归 `design-lead` 的设计系统（`docs/REDESIGN-INPUT-PILL.md §C3`）；
          //   有机器门禁守护：`tools/lint/inflight-single-source.sh`（A 类循环动效准白名单）。
          SymbolGlyph($r('sys.symbol.circle_dashed'))
            .fontSize(MARKER_GLYPH_DASHED).fontColor([coreStatusColorOf(this.kind, this.themeId())])
        } else {
          // 运行/生成中（SHAPE_SPINNER）：**会动的**原生指示器（静态字符是 TUI 观感，用户明确否掉）
          LoadingProgress().width(MARKER_SPINNER).height(MARKER_SPINNER).color(coreStatusColorOf(this.kind, this.themeId()))
        }
      }
      .width(PILL_MARKER_SLOT + 4).height(PILL_MARKER_SLOT + 4)
      .borderRadius(RADIUS_CHIP)
      .backgroundColor(surfaceFillOf(paletteOf(this.themeId()), 'surface.well'))
      .flexShrink(0)

      if (this.fileBadgeTag.length > 0) {
        Text(this.fileBadgeTag)
          .fontSize(9)
          .fontWeight(FontWeight.Bold)
          .fontFamily('monospace')
          .fontColor(this.fileBadgeColor.length > 0
            ? this.fileBadgeColor
            : coreStatusColorOf(this.kind, this.themeId()))
          .backgroundColor(surfaceFillOf(paletteOf(this.themeId()), 'surface.well'))
          .padding({ left: 4, right: 4, top: 1, bottom: 1 })
          .borderRadius(4)
          .margin({ left: SPACE_XXS })
          .flexShrink(0)
      } else if (toolCategoryOf(this.toolName).length > 0) {
        SymbolGlyph(
          toolCategoryOf(this.toolName) === TOOL_CAT_SHELL
            ? $r('sys.symbol.chevron_right')
            : (toolCategoryOf(this.toolName) === TOOL_CAT_EDIT
              ? $r('sys.symbol.square_and_pencil')
              : (toolCategoryOf(this.toolName) === TOOL_CAT_READ
                ? $r('sys.symbol.doc_text')
                : (toolCategoryOf(this.toolName) === TOOL_CAT_SEARCH
                  ? $r('sys.symbol.magnifyingglass')
                  : $r('sys.symbol.person_2'))))
        )
          .fontSize(ICON_SM)
          .fontColor([this.selected
            ? coreStatusColorOf(this.kind, this.themeId())
            : colorOf(paletteOf(this.themeId()), 'iconMuted')])
          .margin({ left: SPACE_XXS })
          .flexShrink(0)
      }

      if (this.labelSpans.length > 0) {
        // ANSI 逐 span 上色（对齐 web `AnsiText.tsx:205` 的消费点；判据与渲染同源 = `core/ansi`）。
        // ⛔ 颜色零字面量：前景走 `ansiFgOf`（未定色时继承 pill 文本色 `corePillTextColorOf`），
        //    背景走 `ansiBgOf`（未定色时继承 pill 真实底色 `pillBgOf` —— ⛔ 别传 `transparent`：
        //    反色（SGR 7）会把它当作"字色" ⇒ 文字透明不可见）。
        Text() {
          ForEach(this.labelSpans, (sp: AnsiSpan, si: number) => {
            Span(sp.text)
              .fontSize(typeOf('type.caption').size)
              .fontColor(ansiFgOf(sp, corePillTextColorOf(this.kind, this.themeId()),
                pillBgOf(this.kind, this.selected, this.themeId())))
              .fontWeight(sp.bold ? FontWeight.Bold : FontWeight.Normal)
              .fontStyle(sp.italic ? FontStyle.Italic : FontStyle.Normal)
              .decoration({
                type: sp.strike ? TextDecorationType.LineThrough
                  : (sp.underline ? TextDecorationType.Underline : TextDecorationType.None),
                color: ansiFgOf(sp, corePillTextColorOf(this.kind, this.themeId()),
                  pillBgOf(this.kind, this.selected, this.themeId())),
              })
              .textBackgroundStyle({
                color: ansiBgOf(sp, corePillTextColorOf(this.kind, this.themeId()),
                  pillBgOf(this.kind, this.selected, this.themeId())),
              })
          }, (sp: AnsiSpan, si: number) => `pl${si}`)
        }
        .fontSize(typeOf('type.caption').size)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .margin({ left: SPACE_XXS })
        .flexShrink(1)
      } else {
        Text(this.label)
          .fontSize(typeOf('type.caption').size)
          .fontColor(corePillTextColorOf(this.kind, this.themeId()))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ left: SPACE_XXS })
          // 名称**可收缩**（长参数截断出省略号），状态标记/chip 不可收缩 ⇒ chip 永不被挤掉
          .flexShrink(1)
      }

      // ⛔ 预取详情期间显示转圈（与 `+N` 徽标同口径）：点击后到浮层打开之间给一个明确的"在取"信号。
      if (this.pending) {
        LoadingProgress()
          .width(typeOf(TYPE_CHIP).size + 4)
          .height(typeOf(TYPE_CHIP).size + 4)
          .color(coreStatusColorOf(this.kind, this.themeId()))
          .margin({ left: SPACE_XXS })
          .flexShrink(0)
      }

      if (this.diffAdds > 0) {
        Text(`+${this.diffAdds}`)
          .fontSize(typeOf(TYPE_CHIP).size)
          .fontWeight(FontWeight.Medium)
          .fontFamily('monospace')
          .fontColor(colorOf(paletteOf(this.themeId()), 'successText'))
          .backgroundColor(chipBgOf(this.kind, this.selected, this.themeId()))
          .padding({ left: INSET_CHIP_X, right: INSET_CHIP_X, top: INSET_CHIP_Y, bottom: INSET_CHIP_Y })
          .borderRadius(RADIUS_CHIP)
          .margin({ left: SPACE_XXS })
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .flexShrink(0)
      }
      if (this.diffDels > 0) {
        Text(`-${this.diffDels}`)
          .fontSize(typeOf(TYPE_CHIP).size)
          .fontWeight(FontWeight.Medium)
          .fontFamily('monospace')
          .fontColor(colorOf(paletteOf(this.themeId()), 'dangerText'))
          .backgroundColor(chipBgOf(this.kind, this.selected, this.themeId()))
          .padding({ left: INSET_CHIP_X, right: INSET_CHIP_X, top: INSET_CHIP_Y, bottom: INSET_CHIP_Y })
          .borderRadius(RADIUS_CHIP)
          .margin({ left: SPACE_HAIR })
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .flexShrink(0)
      }

      if (this.chip.length > 0) {
        Text(this.chip)
          .fontSize(typeOf(TYPE_CHIP).size)
          .fontColor(coreStatusColorOf(this.kind, this.themeId()))
          // ⛔ chip 底色**恒 ≠ pill 底色**（否则选中 pill 上 chip"消失"）—— 见 `core/toolvisual.chipBgOf`
          .backgroundColor(chipBgOf(this.kind, this.selected, this.themeId()))
          .padding({ left: INSET_CHIP_X, right: INSET_CHIP_X, top: INSET_CHIP_Y, bottom: INSET_CHIP_Y })
          .borderRadius(RADIUS_CHIP)
          .margin({ left: SPACE_XXS })
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .flexShrink(0)
      }
    }
    .padding({ left: INSET_PILL_X, right: INSET_PILL_X, top: INSET_PILL_Y, bottom: INSET_PILL_Y })
    .backgroundColor(pillBgOf(this.kind, this.selected, this.themeId()))
    .borderRadius(RADIUS_PILL)
    .border({
      width: STROKE_HAIRLINE,
      color: this.selected || this.kind === ST_ERROR
        ? coreStatusColorOf(this.kind, this.themeId())
        : insetHairlineOf(paletteOf(this.themeId())),
    })
    .clip(true)
    .shadow({
      radius: this.live ? PILL_LIVE_GLOW_RADIUS : 0,
      color: glowColorOf(this.kind, this.live, this.themeId()),
      offsetX: 0, offsetY: 0,
    })
  }
}
