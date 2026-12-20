/**
 * WelcomePromptDeck.ets —— 空会话页的快捷起步卡片组（对齐 web V4 `WelcomePromptDeck.tsx`）。
 *
 * 视觉纪律：
 *   · 零颜色字面量：全部取自 `paletteOf` / `surfaceFillOf` / `surfacesOf`；
 *   · 2×2 精密卡片网格 + 「换一批」轻量胶囊切换 3 组场景；
 *   · 图标全部选用 SDK21 已核实的 `sys.symbol.*` 系统矢量符号。
 */
import { Palette, paletteOf, surfacesOf } from '../core/theme';
import { withAlpha } from '../core/bubble';
import {
  ICON_MD, ICON_SM, PRESS_OPACITY, RADIUS_CARD, RADIUS_FULL, RADIUS_CHIP,
  SPACE_HAIR, SPACE_SM, SPACE_XS, SPACE_XXS, STROKE_HAIRLINE, surfaceFillOf, typeOf,
} from '../core/design';
import { t as i18nT } from '../core/i18n';

class PromptCardItem {
  id: string;
  symbol: Resource;
  title: string;
  desc: string;
  prompt: string;
  tone: string;

  constructor(id: string, symbol: Resource, title: string, desc: string, prompt: string, tone: string) {
    this.id = id;
    this.symbol = symbol;
    this.title = title;
    this.desc = desc;
    this.prompt = prompt;
    this.tone = tone;
  }
}

@Component
export struct WelcomePromptDeck {
  @Prop theme: string = 'dark';
  @StorageProp('appTheme') appTheme: string = '';
  onPickPrompt: (prompt: string) => void = (prompt: string) => {};

  @State deckIndex: number = 0;

  private themeId(): string {
    return this.appTheme.length > 0 ? this.appTheme : this.theme;
  }

  private pal(): Palette {
    return paletteOf(this.themeId());
  }

  private toneColor(tone: string): string {
    const p: Palette = this.pal();
    if (tone === 'success') {
      return p.successText;
    }
    if (tone === 'warn') {
      return p.warn;
    }
    if (tone === 'danger') {
      return p.dangerText;
    }
    return p.accent;
  }

  private currentCards(): PromptCardItem[] {
    const idx: number = this.deckIndex % 3;
    if (idx === 1) {
      return [
        new PromptCardItem(
          'refactor', $r('sys.symbol.square_and_pencil'),
          i18nT('重构模块'), i18nT('理清边界并消除重复逻辑'),
          '帮我审视当前项目的核心模块，指出可以解耦或简化的地方并给出重构方案。', 'accent'
        ),
        new PromptCardItem(
          'perf', $r('sys.symbol.bolt_fill'),
          i18nT('性能剖析'), i18nT('定位渲染卡顿与慢查询'),
          '帮我排查当前项目的性能瓶颈，列出最影响体验的热点并提出优化建议。', 'warn'
        ),
        new PromptCardItem(
          'tests', $r('sys.symbol.checkmark_circle'),
          i18nT('补齐单测'), i18nT('覆盖关键边界与回归路径'),
          '请检查近期改动并为核心逻辑补充高判别力的单元测试。', 'success'
        ),
        new PromptCardItem(
          'risk', $r('sys.symbol.exclamationmark_triangle'),
          i18nT('安全审计'), i18nT('检查权限、鉴权与异常兜底'),
          '请对当前代码库做一次安全与稳定性巡检，重点关注错误处理与边界条件。', 'danger'
        ),
      ];
    }
    if (idx === 2) {
      return [
        new PromptCardItem(
          'goal', $r('sys.symbol.dart_target'),
          i18nT('设定目标'), i18nT('拆解里程碑并持续推进'),
          '我想推进一个多步骤任务，请先帮我梳理清晰的目标和执行清单。', 'warn'
        ),
        new PromptCardItem(
          'search', $r('sys.symbol.magnifyingglass'),
          i18nT('代码导览'), i18nT('快速摸清目录与主链路'),
          '请帮我快速梳理当前工作区的项目结构、入口文件与核心数据流。', 'accent'
        ),
        new PromptCardItem(
          'docs', $r('sys.symbol.doc_text'),
          i18nT('文档整理'), i18nT('生成清晰说明与变更记录'),
          '请根据最近的提交记录整理一份简洁清晰的变更说明文档。', 'success'
        ),
        new PromptCardItem(
          'ops', $r('sys.symbol.computer'),
          i18nT('环境巡检'), i18nT('检查构建、进程与依赖状态'),
          '请检查当前项目的构建状态、运行环境与未提交改动。', 'accent'
        ),
      ];
    }
    return [
      new PromptCardItem(
        'review', $r('sys.symbol.code'),
        i18nT('代码审查'), i18nT('检查最近改动与潜在隐患'),
        '请帮我审查当前工作区最近的 git diff，指出潜在 bug、性能问题和改进建议。', 'accent'
      ),
      new PromptCardItem(
        'arch', $r('sys.symbol.square_grid_2x2'),
        i18nT('架构梳理'), i18nT('理顺模块分层与调用链路'),
        '请梳理当前项目的核心架构、状态流转与关键文件职责。', 'success'
      ),
      new PromptCardItem(
        'debug', $r('sys.symbol.lightbulb'),
        i18nT('定位 Bug'), i18nT('分析报错日志并给出根因'),
        '帮我定位最近一次失败或异常的根本原因，并给出最小化修复方案。', 'warn'
      ),
      new PromptCardItem(
        'auto', $r('sys.symbol.gearshape'),
        i18nT('构建验证'), i18nT('一键运行测试并排查红灯'),
        '请运行当前项目的测试与静态检查，汇总结果并协助修复失败项。', 'accent'
      ),
    ];
  }

  @Builder
  PromptTile(card: PromptCardItem) {
    Column({ space: SPACE_XXS }) {
      Row({ space: SPACE_XS }) {
        Stack() {
          SymbolGlyph(card.symbol)
            .fontSize(ICON_MD)
            .fontColor([this.toneColor(card.tone)])
        }
        .width(26)
        .height(26)
        .borderRadius(RADIUS_CHIP)
        .backgroundColor(withAlpha(this.toneColor(card.tone), 0.14))
        .alignContent(Alignment.Center)

        Text(card.title)
          .fontSize(typeOf('type.callout').size)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.pal().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(card.desc)
        .fontSize(typeOf('type.caption').size)
        .fontColor(this.pal().textMuted)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .lineHeight(17)
        .width('100%')
    }
    .width('48.5%')
    .padding({ left: SPACE_SM, right: SPACE_SM, top: SPACE_SM, bottom: SPACE_SM })
    .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
    .borderRadius(RADIUS_CARD)
    .border({
      width: STROKE_HAIRLINE,
      color: {
        top: surfacesOf(this.pal()).specularRim,
        left: surfacesOf(this.pal()).hairline,
        right: surfacesOf(this.pal()).hairline,
        bottom: surfacesOf(this.pal()).hairline,
      },
    })
    .alignItems(HorizontalAlign.Start)
    .stateStyles({
      pressed: { .opacity(PRESS_OPACITY).scale({ x: 0.98, y: 0.98 }) },
      normal: { .opacity(1).scale({ x: 1, y: 1 }) },
    })
    .onClick(() => {
      this.onPickPrompt(card.prompt);
    })
  }

  build() {
    Column({ space: SPACE_XS }) {
      // 顶栏：页码 + 换一批胶囊
      Row() {
        Text(`${(this.deckIndex % 3) + 1} / 3`)
          .fontSize(typeOf('type.micro').size)
          .fontFamily('monospace')
          .fontColor(this.pal().textMuted)
        Blank()
        Row({ space: SPACE_HAIR + 2 }) {
          SymbolGlyph($r('sys.symbol.arrow_2_circlepath'))
            .fontSize(ICON_SM)
            .fontColor([this.pal().textSecondary])
          Text(i18nT('换一批'))
            .fontSize(typeOf('type.micro').size)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.pal().textSecondary)
        }
        .padding({ left: SPACE_SM, right: SPACE_SM, top: 5, bottom: 5 })
        .backgroundColor(surfaceFillOf(this.pal(), 'surface.card'))
        .borderRadius(RADIUS_FULL)
        .border({ width: STROKE_HAIRLINE, color: surfacesOf(this.pal()).hairline })
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => {
          this.deckIndex = (this.deckIndex + 1) % 3;
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // 2×2 卡片网格（用两行 Row 精确对称布局，零溢出）
      Row() {
        this.PromptTile(this.currentCards()[0])
        Blank()
        this.PromptTile(this.currentCards()[1])
      }
      .width('100%')

      Row() {
        this.PromptTile(this.currentCards()[2])
        Blank()
        this.PromptTile(this.currentCards()[3])
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: SPACE_SM, right: SPACE_SM, top: SPACE_XS })
  }
}
