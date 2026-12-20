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
  INSET_CHIP_X, INSET_CHIP_Y, INSET_PILL_X, INSET_PILL_Y, MARKER_GLYPH, MARKER_GLYPH_DASHED,
  MARKER_SPINNER, RADIUS_CHIP, RADIUS_PILL, SPACE_HAIR, SPACE_XXS, STROKE_HAIRLINE, TYPE_CHIP,
  colorOf, specularRimOf, typeOf,
} from '../core/design';
import { withAlpha } from '../core/bubble';
import { ST_DONE, ST_ERROR } from '../core/toolstatus';
import { AnsiSpan, ansiBgOf, ansiFgOf } from '../core/ansi';
import { paletteOf } from '../core/theme';
import { FileLangMeta, extractToolFilePath, getFileLangMeta, shortFileParamForPill } from '../core/filelang';
import {
  PILL_MARKER_SLOT, PILL_LIVE_GLOW_RADIUS,
  SHAPE_CHECK, SHAPE_CROSS, SHAPE_MINUS, SHAPE_RING,
  ToolPillLabelParts,
  chipBgOf, glowColorOf, markerShape, pillBgOf, pillBorderColorOf, pillSurfaceBgOf, splitToolPillLabel,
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
  /** 目标文件路径（由调用方结合 args/label 抽取，空时从 label 回退解析，用于渲染文件语言徽标）。 */
  @Prop filePath: string = '';
  /** 语义状态档：done / error / running / pending / killed（**由后端 status 判定**）。 */
  @Prop kind: string = ST_DONE;
  /** 状态 chip 文案（空 = 不渲染 —— 成功态安静）。 */
  @Prop chip: string = '';
  /** Diff 新增行数（>0 时在胶囊尾部以翡翠绿 `+N` 紧凑展示）。 */
  @Prop diffAdds: number = 0;
  /** Diff 删除行数（>0 时在胶囊尾部以玫瑰红 `-M` 紧凑展示）。 */
  @Prop diffDels: number = 0;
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

  private labelParts(): ToolPillLabelParts {
    const parts: ToolPillLabelParts = splitToolPillLabel(this.label, this.toolName);
    if (parts.param.length > 0) {
      const compact: string = shortFileParamForPill(this.toolName, parts.param);
      if (compact !== parts.param) {
        return new ToolPillLabelParts(parts.title, compact);
      }
    }
    return parts;
  }

  private fileLangMeta(): FileLangMeta | null {
    if (this.kind !== ST_DONE) {
      return null;
    }
    const path: string = this.filePath.length > 0
      ? this.filePath
      : extractToolFilePath(this.toolName, this.label);
    if (path.length === 0) {
      return null;
    }
    return getFileLangMeta(path, this.themeId());
  }

  build() {
    // ⛔ 必须用 Flex(NoWrap) + flexShrink：Row 下长文本在窄胶囊里会把尾部的「生成中 N 字」/「执行中」
    //   chip 挤出裁剪区（P0 回归实证）。Flex(NoWrap) + 标签 flexGrow(1)/flexShrink(1) + 状态图标与
    //   chip flexShrink(0) 保证 chip 与 +N -M 徽标永不被挤掉。
    Flex({ direction: FlexDirection.Row, wrap: FlexWrap.NoWrap, alignItems: ItemAlign.Center }) {
      // ── 前导槽：完成态文件类工具展示 Antigravity 语言微徽标（MD/TS/PY/GO/ETS…），其余展示清晰状态字形 ──
      if (this.fileLangMeta() !== null) {
        Stack() {
          Text(this.fileLangMeta()!.tag)
            .fontSize(this.fileLangMeta()!.tag.length >= 3 ? 7.5 : 8.5)
            .fontWeight(FontWeight.Bold)
            .fontFamily('monospace')
            .fontColor(this.fileLangMeta()!.fg)
            .maxLines(1)
        }
        .width(18).height(18)
        .borderRadius(5)
        .backgroundColor(this.fileLangMeta()!.bg)
        .alignContent(Alignment.Center)
        .flexShrink(0)
      } else {
        Stack() {
          if (markerShape(this.kind) === SHAPE_CHECK) {
            SymbolGlyph($r('sys.symbol.checkmark'))
              .fontSize(12).fontWeight(FontWeight.Bold).fontColor([coreStatusColorOf(this.kind, this.themeId())])
          } else if (markerShape(this.kind) === SHAPE_CROSS) {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(11).fontWeight(FontWeight.Bold).fontColor([coreStatusColorOf(this.kind, this.themeId())])
          } else if (markerShape(this.kind) === SHAPE_MINUS) {
            SymbolGlyph($r('sys.symbol.minus_circle'))
              .fontSize(12).fontColor([coreStatusColorOf(this.kind, this.themeId())])
          } else if (markerShape(this.kind) === SHAPE_RING) {
            SymbolGlyph($r('sys.symbol.circle_dashed'))
              .fontSize(12).fontColor([coreStatusColorOf(this.kind, this.themeId())])
          } else {
            LoadingProgress().width(13).height(13).color(coreStatusColorOf(this.kind, this.themeId()))
          }
        }
        .width(16).height(16)
        .alignContent(Alignment.Center)
        .flexShrink(0)
      }

      if (this.labelSpans.length > 0) {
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
        .margin({ left: SPACE_XXS + SPACE_HAIR })
        .flexGrow(1)
        .flexShrink(1)
      } else {
        Text() {
          Span(this.labelParts().title)
            .fontSize(typeOf('type.caption').size)
            .fontWeight(FontWeight.Medium)
            .fontColor(corePillTextColorOf(this.kind, this.themeId()))
          if (this.labelParts().param.length > 0) {
            Span(` ${this.labelParts().param}`)
              .fontSize(typeOf('type.caption').size)
              .fontWeight(FontWeight.Normal)
              .fontColor(this.kind === ST_ERROR
                ? corePillTextColorOf(this.kind, this.themeId())
                : paletteOf(this.themeId()).textSecondary)
          }
        }
        .fontSize(typeOf('type.caption').size)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .margin({ left: SPACE_XXS + SPACE_HAIR })
        .flexGrow(1)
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
          .fontWeight(FontWeight.Bold)
          .fontFamily('monospace')
          .fontColor(colorOf(paletteOf(this.themeId()), 'successText'))
          .margin({ left: SPACE_XXS })
          .maxLines(1)
          .flexShrink(0)
      }
      if (this.diffDels > 0) {
        Text(`-${this.diffDels}`)
          .fontSize(typeOf(TYPE_CHIP).size)
          .fontWeight(FontWeight.Bold)
          .fontFamily('monospace')
          .fontColor(colorOf(paletteOf(this.themeId()), 'dangerText'))
          .margin({ left: this.diffAdds > 0 ? 3 : SPACE_XXS })
          .maxLines(1)
          .flexShrink(0)
      }

      if (this.kind === ST_DONE && this.fileLangMeta() !== null && this.chip.length === 0) {
        SymbolGlyph($r('sys.symbol.checkmark'))
          .fontSize(10)
          .fontWeight(FontWeight.Bold)
          .fontColor([coreStatusColorOf(this.kind, this.themeId())])
          .margin({ left: SPACE_XXS })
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
    .width('100%')
    // ⛔ 恒定高度 + 恒定 border 宽度：无论选中 / pending 转圈 / diff 徽标增减，
    //   胶囊的几何盒严格锁定（0px 横向/纵向抖动），非高亮态仅将描边色置为透明。
    .height(32)
    .padding({ left: INSET_PILL_X + 1, right: INSET_PILL_X + 2 })
    .backgroundColor(pillSurfaceBgOf(this.kind, this.selected, this.themeId()))
    .borderRadius(RADIUS_PILL)
    .border({
      width: STROKE_HAIRLINE,
      color: (this.selected || this.live || this.kind === ST_ERROR)
        ? pillBorderColorOf(this.kind, this.selected, this.live, this.themeId())
        : Color.Transparent,
    })
    .clip(true)
    .shadow({
      radius: this.live ? PILL_LIVE_GLOW_RADIUS : 0,
      color: glowColorOf(this.kind, this.live, this.themeId()),
      offsetX: 0, offsetY: 0,
    })
  }
}
