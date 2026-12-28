/**
 * V6HubSheet.ets —— 鸿蒙端统一 v6 交互中心（待决策 AskCard / 多类型 Artifact + 批注 /
 * Rewind 分支树切换 + Plan Mode 切换）。
 *
 * 严格遵循 xbot-harmony 门禁与 ArkTS 纪律：
 *   - 零颜色字面量（全走 `palOnce()` / `colorOf` / `surfaceFillOf` / `hairlineOf`）
 *   - 单一 `palOnce()` 色板缓存，避免 `this.pal()` 重复分配
 *   - 所有 `surface.input` 输入框均带 `STROKE_HAIRLINE` 结构边框
 *   - 使用 `sheetTransition()` 底座过渡，零 `LoadingProgress`，零 `.opacity(x ? 1 : 0)`
 *   - 所有外部数组使用普通成员 + 回调驱动（无 `@Prop` 深拷贝）
 */
import { Palette, paletteOf, ShadowLayer, shadowLayersOf } from '../core/theme';
import {
  V6Artifact,
  V6AskCard,
  V6AskOption,
  V6LineageBranch,
  V6ReviewComment,
  artifactKindLabel,
  canSubmitAsk,
  draftCommentsForTarget,
} from '../core/interactions';
import {
  HIT_TARGET_MIN,
  INSET_ROW_X,
  INSET_ROW_Y,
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

@Component
export struct V6HubSheet {
  @Prop theme: string = 'dark';
  @Prop initialTab: number = 0; // 0=asks, 1=artifacts, 2=branches
  @Prop sessionMode: string = 'normal';
  @Prop loading: boolean = false;
  @Prop statusHint: string = '';

  asks: V6AskCard[] = [];
  artifacts: V6Artifact[] = [];
  comments: V6ReviewComment[] = [];
  branches: V6LineageBranch[] = [];
  sideSessions: V6LineageBranch[] = [];
  currentChatId: string = '';

  onRespondAsk: (askId: string, action: string, selectedIds: string[], freeText: string) => Promise<void> =
    async (): Promise<void> => {};
  onJumpToSession: (channel: string, chatId: string) => void = () => {};
  onLoadArtifactDetail: (artifactId: string) => Promise<V6Artifact | null> =
    async (): Promise<V6Artifact | null> => null;
  onOpenArtifactReader: (artifactId: string) => void = () => {};
  onProceedArtifact: (artifactId: string) => Promise<void> = async (): Promise<void> => {};
  onAddArtifactComment: (artifactId: string, body: string) => Promise<void> = async (): Promise<void> => {};
  onSubmitArtifactComments: (artifactId: string) => Promise<void> = async (): Promise<void> => {};
  onSwitchBranch: (tenantId: number) => Promise<void> = async (): Promise<void> => {};
  onCreateSideQuestion: (question: string) => Promise<void> = async (): Promise<void> => {};
  onPromoteSideQuestion: (chatId: string, label: string) => Promise<void> = async (): Promise<void> => {};
  onTogglePlanMode: () => Promise<void> = async (): Promise<void> => {};
  onRefresh: () => void = () => {};
  onClose: () => void = () => {};

  @State activeTab: number = 0;
  @State selectedAskId: string = '';
  @State selectedOptionIds: string[] = [];
  @State askFreeText: string = '';
  @State submitting: boolean = false;

  @State openedArtifact: V6Artifact | null = null;
  @State commentDraft: string = '';
  @State sideDraft: string = '';
  @State actionFeedback: string = '';

  private palCache: Palette | null = null;
  private palThemeCache: string = '';

  aboutToAppear(): void {
    this.activeTab = this.initialTab;
    if (this.asks.length > 0 && this.selectedAskId.length === 0) {
      this.selectedAskId = this.asks[0].id;
    }
  }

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

  private cSuccess(): string {
    return colorOf(this.palOnce(), 'successText');
  }

  private cWarn(): string {
    return this.palOnce().warn;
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

  private isOptSelected(optId: string): boolean {
    for (let i = 0; i < this.selectedOptionIds.length; i++) {
      if (this.selectedOptionIds[i] === optId) {
        return true;
      }
    }
    return false;
  }

  private toggleOption(ask: V6AskCard, optId: string): void {
    if (ask.mode === 'multi') {
      const next: string[] = [];
      let existed: boolean = false;
      for (let i = 0; i < this.selectedOptionIds.length; i++) {
        if (this.selectedOptionIds[i] === optId) {
          existed = true;
        } else {
          next.push(this.selectedOptionIds[i]);
        }
      }
      if (!existed) {
        next.push(optId);
      }
      this.selectedOptionIds = next;
    } else {
      this.selectedOptionIds = [optId];
    }
  }

  private submitAskCard(ask: V6AskCard, action: string): void {
    if (this.submitting) {
      return;
    }
    if (action === 'confirm' && !canSubmitAsk(ask, this.selectedOptionIds, this.askFreeText)) {
      this.actionFeedback = '请先选择选项或输入补充说明';
      return;
    }
    this.submitting = true;
    this.actionFeedback = '';
    const ids: string[] = this.selectedOptionIds.slice();
    const txt: string = this.askFreeText.trim();
    this.onRespondAsk(ask.id, action, ids, txt)
      .then(() => {
        this.selectedOptionIds = [];
        this.askFreeText = '';
        this.actionFeedback = action === 'dismiss' ? '已忽略该提问' : '已提交决策';
        this.submitting = false;
      })
      .catch((e: Error) => {
        this.actionFeedback = e.message.length > 0 ? e.message : '提交失败';
        this.submitting = false;
      });
  }

  private openArtifact(art: V6Artifact): void {
    this.openedArtifact = art;
    this.actionFeedback = '';
    this.onLoadArtifactDetail(art.id)
      .then((detail: V6Artifact | null) => {
        if (detail !== null) {
          this.openedArtifact = detail;
        }
      })
      .catch(() => {
        // 保留已加载的摘要信息
      });
  }

  @Builder
  TabButton(idx: number, label: string) {
    Row() {
      Text(label)
        .fontSize(typeOf('type.caption').size)
        .fontWeight(this.activeTab === idx ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.activeTab === idx ? this.cAccent() : this.cSecondary())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 120 })
    }
    .height(32)
    .padding({ left: SPACE_SM, right: SPACE_SM })
    .borderRadius(RADIUS_PILL)
    .backgroundColor(this.activeTab === idx ? this.bgCard() : Color.Transparent)
    .border(this.activeTab === idx ? { width: STROKE_HAIRLINE, color: this.cStructural() } : { width: 0 })
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
    .onClick(() => {
      this.activeTab = idx;
      this.openedArtifact = null;
      this.actionFeedback = '';
    })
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
          Text('工作台 v6')
            .fontSize(typeOf('type.headline').size)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.cPrimary())
            .layoutWeight(1)

          // Plan Mode Toggle Pill
          Row({ space: SPACE_XXS }) {
            Text(this.sessionMode === 'plan' ? 'Plan: ON' : 'Plan')
              .fontSize(typeOf('type.micro').size)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.sessionMode === 'plan' ? this.cAccent() : this.cSecondary())
          }
          .height(30)
          .padding({ left: SPACE_SM, right: SPACE_SM })
          .borderRadius(RADIUS_PILL)
          .backgroundColor(this.bgCard())
          .border({ width: STROKE_HAIRLINE, color: this.sessionMode === 'plan' ? this.cAccent() : this.cStructural() })
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .onClick(() => {
            this.onTogglePlanMode().catch(() => {
              this.actionFeedback = '切换 Plan Mode 失败';
            });
          })

          // Refresh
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
          .accessibilityText('刷新工作台')
          .onClick(() => {
            this.onRefresh();
          })

          // Close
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
          .accessibilityText('关闭工作台')
          .onClick(() => {
            this.onClose();
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // Segmented tabs: Asks / Artifacts / Branches & /btw
        Row({ space: SPACE_XS }) {
          this.TabButton(0, `待决策 (${this.asks.length})`)
          this.TabButton(1, `产物 (${this.artifacts.length})`)
          this.TabButton(2, `分支/旁白 (${this.branches.length + this.sideSessions.length})`)
        }
        .width('100%')

        if (this.loading) {
          Text('加载中…')
            .fontSize(typeOf('type.caption').size)
            .fontColor(this.cMuted())
            .width('100%')
        }
        if (this.statusHint.length > 0 || this.actionFeedback.length > 0) {
          Text(this.actionFeedback.length > 0 ? this.actionFeedback : this.statusHint)
            .fontSize(typeOf('type.caption').size)
            .fontColor(this.cAccent())
            .width('100%')
        }

        // Scrollable tab content
        Scroll() {
          Column({ space: SPACE_SM }) {
            if (this.activeTab === 0) {
              if (this.asks.length === 0) {
                Text('当前没有待处理的提问或审批。')
                  .fontSize(typeOf('type.body').size)
                  .fontColor(this.cMuted())
                  .padding({ top: SPACE_MD, bottom: SPACE_MD })
              } else {
                ForEach(this.asks, (ask: V6AskCard) => {
                  Column({ space: SPACE_XS }) {
                    Row({ space: SPACE_XS }) {
                      Text(ask.title.length > 0 ? ask.title : '需要确认')
                        .fontSize(typeOf('type.subhead').size)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.cPrimary())
                        .layoutWeight(1)
                      if (ask.originAgent.length > 0) {
                        Text(ask.originAgent)
                          .fontSize(typeOf('type.micro').size)
                          .fontColor(this.cAccent())
                          .padding({ left: SPACE_XS, right: SPACE_XS, top: 2, bottom: 2 })
                          .borderRadius(RADIUS_CHIP)
                          .backgroundColor(this.bgOverlay())
                      }
                    }
                    .width('100%')

                    if (ask.prompt.length > 0) {
                      Text(ask.prompt)
                        .fontSize(typeOf('type.callout').size)
                        .fontColor(this.cSecondary())
                        .width('100%')
                    }

                    if (ask.options.length > 0) {
                      Column({ space: SPACE_XXS }) {
                        ForEach(ask.options, (opt: V6AskOption) => {
                          Row({ space: SPACE_XS }) {
                            Column({ space: 2 }) {
                              Text(opt.recommended ? `${opt.label} (推荐)` : opt.label)
                                .fontSize(typeOf('type.callout').size)
                                .fontWeight(this.isOptSelected(opt.id) ? FontWeight.Medium : FontWeight.Regular)
                                .fontColor(this.isOptSelected(opt.id) ? this.cAccent() : this.cPrimary())
                                .width('100%')
                              if (opt.description.length > 0) {
                                Text(opt.description)
                                  .fontSize(typeOf('type.micro').size)
                                  .fontColor(this.cMuted())
                              }
                            }
                            .layoutWeight(1)
                            .alignItems(HorizontalAlign.Start)
                          }
                          .width('100%')
                          .constraintSize({ minHeight: HIT_TARGET_MIN })
                          .padding({ left: INSET_ROW_X, right: INSET_ROW_X, top: INSET_ROW_Y, bottom: INSET_ROW_Y })
                          .borderRadius(RADIUS_CHIP)
                          .backgroundColor(this.bgOverlay())
                          .border({
                            width: STROKE_HAIRLINE,
                            color: this.isOptSelected(opt.id) ? this.cAccent() : this.cHairline(),
                          })
                          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                          .onClick(() => {
                            this.toggleOption(ask, opt.id);
                          })
                        }, (opt: V6AskOption) => `${ask.id}:${opt.id}`)
                      }
                      .width('100%')
                    }

                    TextInput({ text: this.askFreeText, placeholder: '补充说明（可选）' })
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
                        this.askFreeText = v;
                      })

                    Row({ space: SPACE_SM }) {
                      if (ask.chatId.length > 0 && ask.chatId !== this.currentChatId) {
                        Row() {
                          Text('跳至会话')
                            .fontSize(typeOf('type.caption').size)
                            .fontColor(this.cSecondary())
                        }
                        .height(34)
                        .padding({ left: SPACE_SM, right: SPACE_SM })
                        .borderRadius(RADIUS_PILL)
                        .border({ width: STROKE_HAIRLINE, color: this.cStructural() })
                        .justifyContent(FlexAlign.Center)
                        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                        .onClick(() => {
                          this.onJumpToSession(ask.channel.length > 0 ? ask.channel : 'web', ask.chatId);
                        })
                      }
                      Blank().layoutWeight(1)
                      Row() {
                        Text('忽略')
                          .fontSize(typeOf('type.caption').size)
                          .fontColor(this.cSecondary())
                      }
                      .height(34)
                      .padding({ left: SPACE_MD, right: SPACE_MD })
                      .borderRadius(RADIUS_PILL)
                      .border({ width: STROKE_HAIRLINE, color: this.cStructural() })
                      .justifyContent(FlexAlign.Center)
                      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                      .onClick(() => {
                        this.submitAskCard(ask, 'dismiss');
                      })

                      Row() {
                        Text(this.submitting ? '提交中…' : '确认提交')
                          .fontSize(typeOf('type.caption').size)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(this.cAccent())
                      }
                      .height(34)
                      .padding({ left: SPACE_MD, right: SPACE_MD })
                      .borderRadius(RADIUS_PILL)
                      .backgroundColor(this.bgOverlay())
                      .border({ width: STROKE_HAIRLINE, color: this.cAccent() })
                      .justifyContent(FlexAlign.Center)
                      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                      .onClick(() => {
                        this.submitAskCard(ask, 'confirm');
                      })
                    }
                    .width('100%')
                  }
                  .width('100%')
                  .padding(INSET_ROW_X)
                  .borderRadius(RADIUS_CARD)
                  .backgroundColor(this.bgCard())
                  .border({ width: STROKE_HAIRLINE, color: this.cStructural() })
                }, (ask: V6AskCard) => `${ask.id}:${ask.status}`)
              }
            } else if (this.activeTab === 1) {
              if (this.openedArtifact !== null) {
                Column({ space: SPACE_XS }) {
                  Row({ space: SPACE_XS }) {
                    Row({ space: 2 }) {
                      SymbolGlyph($r('sys.symbol.chevron_left'))
                        .fontSize(12)
                        .fontColor([this.cAccent()])
                      Text('返回列表')
                        .fontSize(typeOf('type.caption').size)
                        .fontColor(this.cAccent())
                    }
                    .height(32)
                    .padding({ right: SPACE_SM })
                    .alignItems(VerticalAlign.Center)
                    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                    .onClick(() => {
                      this.openedArtifact = null;
                    })
                    Blank().layoutWeight(1)
                    if (this.openedArtifact.requestFeedback) {
                      Row() {
                        Text('批准并继续')
                          .fontSize(typeOf('type.caption').size)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(this.cSuccess())
                      }
                      .height(32)
                      .padding({ left: SPACE_SM, right: SPACE_SM })
                      .borderRadius(RADIUS_PILL)
                      .border({ width: STROKE_HAIRLINE, color: this.cSuccess() })
                      .alignItems(VerticalAlign.Center)
                      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                      .onClick(() => {
                        if (this.openedArtifact !== null) {
                          this.onProceedArtifact(this.openedArtifact.id)
                            .then(() => {
                              this.actionFeedback = '已批准并通知 Agent 继续执行';
                            })
                            .catch(() => {
                              this.actionFeedback = '批准失败';
                            });
                        }
                      })
                    }
                  }
                  .width('100%')

                  Text(`${this.openedArtifact.title}  (v${this.openedArtifact.version})`)
                    .fontSize(typeOf('type.subhead').size)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.cPrimary())
                    .width('100%')

                  Text(this.openedArtifact.content.length > 0
                    ? this.openedArtifact.content
                    : (this.openedArtifact.summary.length > 0 ? this.openedArtifact.summary : '正在加载正文…'))
                    .fontSize(typeOf('type.callout').size)
                    .fontColor(this.cSecondary())
                    .width('100%')
                    .padding(SPACE_SM)
                    .borderRadius(RADIUS_CHIP)
                    .backgroundColor(this.bgCard())
                    .border({ width: STROKE_HAIRLINE, color: this.cStructural() })

                  // Inline review comment box for this artifact
                  Row({ space: SPACE_XS }) {
                    TextInput({ text: this.commentDraft, placeholder: '添加批注…' })
                      .layoutWeight(1)
                      .height(36)
                      .fontSize(typeOf('type.callout').size)
                      .fontColor(this.cPrimary())
                      .placeholderColor(this.cMuted())
                      .backgroundColor(this.bgInput())
                      .border({ width: STROKE_HAIRLINE, color: this.cStructural() })
                      .borderRadius(RADIUS_CHIP)
                      .padding({ left: SPACE_SM, right: SPACE_SM })
                      .onChange((v: string) => {
                        this.commentDraft = v;
                      })

                    Row() {
                      Text('添加')
                        .fontSize(typeOf('type.caption').size)
                        .fontColor(this.cAccent())
                    }
                    .height(36)
                    .padding({ left: SPACE_SM, right: SPACE_SM })
                    .borderRadius(RADIUS_CHIP)
                    .border({ width: STROKE_HAIRLINE, color: this.cAccent() })
                    .alignItems(VerticalAlign.Center)
                    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                    .onClick(() => {
                      const body: string = this.commentDraft.trim();
                      if (this.openedArtifact !== null && body.length > 0) {
                        this.onAddArtifactComment(this.openedArtifact.id, body)
                          .then(() => {
                            this.commentDraft = '';
                            this.actionFeedback = '已添加批注草稿';
                          })
                          .catch(() => {
                            this.actionFeedback = '添加批注失败';
                          });
                      }
                    })
                  }
                  .width('100%')

                  if (draftCommentsForTarget(this.comments, this.openedArtifact.id).length > 0) {
                    Row() {
                      Text(`发送全部批注 (${draftCommentsForTarget(this.comments, this.openedArtifact.id).length})`)
                        .fontSize(typeOf('type.caption').size)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.cAccent())
                    }
                    .width('100%')
                    .height(36)
                    .borderRadius(RADIUS_PILL)
                    .border({ width: STROKE_HAIRLINE, color: this.cAccent() })
                    .justifyContent(FlexAlign.Center)
                    .alignItems(VerticalAlign.Center)
                    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                    .onClick(() => {
                      if (this.openedArtifact !== null) {
                        this.onSubmitArtifactComments(this.openedArtifact.id)
                          .then(() => {
                            this.actionFeedback = '已批量提交批注给 Agent';
                          })
                          .catch(() => {
                            this.actionFeedback = '提交批注失败';
                          });
                      }
                    })
                  }
                }
                .width('100%')
              } else if (this.artifacts.length === 0) {
                Text('当前会话暂无产物（Artifact）。')
                  .fontSize(typeOf('type.body').size)
                  .fontColor(this.cMuted())
                  .padding({ top: SPACE_MD, bottom: SPACE_MD })
              } else {
                ForEach(this.artifacts, (art: V6Artifact) => {
                  Row({ space: SPACE_SM }) {
                    Row() {
                      SymbolGlyph(art.kind === 'image'
                        ? $r('sys.symbol.picture')
                        : (art.kind === 'code' || art.kind === 'html' || art.kind === 'svg' || art.kind === 'csv'
                          ? $r('sys.symbol.code')
                          : $r('sys.symbol.doc_text')))
                        .fontSize(16)
                        .fontColor([this.cAccent()])
                    }
                    .width(34)
                    .height(34)
                    .borderRadius(10)
                    .backgroundColor(this.bgOverlay())
                    .justifyContent(FlexAlign.Center)
                    .alignItems(VerticalAlign.Center)

                    Column({ space: 4 }) {
                      Row({ space: 6 }) {
                        Text(art.title.length > 0 ? art.title : art.fileName)
                          .fontSize(14)
                          .fontWeight(600)
                          .lineHeight(20)
                          .fontColor(this.cPrimary())
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .layoutWeight(1)
                        Text(`v${art.version}`)
                          .fontSize(11)
                          .fontFamily('monospace')
                          .fontWeight(500)
                          .fontColor(this.cMuted())
                      }
                      .width('100%')
                      .alignItems(VerticalAlign.Center)

                      Row({ space: 6 }) {
                        Text(artifactKindLabel(art.kind))
                          .fontSize(11)
                          .fontWeight(500)
                          .fontColor(this.cSecondary())
                        if (art.reviewStatus === 'waiting') {
                          Text('· 待确认')
                            .fontSize(11)
                            .fontWeight(500)
                            .fontColor(this.cWarn())
                        } else if (art.reviewStatus === 'proceeded') {
                          Text('· 已确认')
                            .fontSize(11)
                            .fontWeight(500)
                            .fontColor(this.cSuccess())
                        }
                        if (art.draftCommentCount > 0) {
                          Text(`· ${art.draftCommentCount} 批注`)
                            .fontSize(11)
                            .fontWeight(500)
                            .fontColor(this.cAccent())
                        }
                      }
                      .alignItems(VerticalAlign.Center)

                      if (art.summary.length > 0) {
                        Text(art.summary)
                          .fontSize(12.5)
                          .lineHeight(18)
                          .fontColor(this.cSecondary())
                          .maxLines(2)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .width('100%')
                      }
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)

                    SymbolGlyph($r('sys.symbol.chevron_right'))
                      .fontSize(13)
                      .fontColor([this.cMuted()])
                  }
                  .width('100%')
                  .padding({ left: SPACE_SM, right: SPACE_SM, top: 12, bottom: 12 })
                  .borderRadius(RADIUS_CARD)
                  .backgroundColor(this.bgCard())
                  .border({ width: STROKE_HAIRLINE, color: this.cStructural() })
                  .alignItems(VerticalAlign.Center)
                  .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                  .onClick(() => {
                    this.onOpenArtifactReader(art.id);
                  })
                }, (art: V6Artifact) => `${art.id}:v${art.version}:${art.reviewStatus}:${art.draftCommentCount}`)
              }
            } else {
              // Tab 2: /btw Side Question Composer + Side Sessions + Rewind Tree Branches
              Column({ space: SPACE_XS }) {
                Text('开启旁白提问 (/btw)')
                  .fontSize(typeOf('type.caption').size)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.cSecondary())
                  .width('100%')
                Row({ space: SPACE_XS }) {
                  TextInput({ text: this.sideDraft, placeholder: '基于当前上下文并发旁白提问…' })
                    .layoutWeight(1)
                    .height(36)
                    .fontSize(typeOf('type.callout').size)
                    .fontColor(this.cPrimary())
                    .placeholderColor(this.cMuted())
                    .backgroundColor(this.bgInput())
                    .border({ width: STROKE_HAIRLINE, color: this.cStructural() })
                    .borderRadius(RADIUS_CHIP)
                    .padding({ left: SPACE_SM, right: SPACE_SM })
                    .onChange((v: string) => {
                      this.sideDraft = v;
                    })
                  Row() {
                    Text('提问')
                      .fontSize(typeOf('type.caption').size)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.cAccent())
                  }
                  .height(36)
                  .padding({ left: SPACE_SM, right: SPACE_SM })
                  .borderRadius(RADIUS_CHIP)
                  .border({ width: STROKE_HAIRLINE, color: this.cAccent() })
                  .alignItems(VerticalAlign.Center)
                  .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                  .onClick(() => {
                    const q: string = this.sideDraft.trim();
                    if (q.length === 0) {
                      return;
                    }
                    this.onCreateSideQuestion(q)
                      .then(() => {
                        this.sideDraft = '';
                        this.actionFeedback = '已创建并切换到旁白会话';
                      })
                      .catch(() => {
                        this.actionFeedback = '创建旁白提问失败';
                      });
                  })
                }
                .width('100%')
              }
              .width('100%')
              .padding(INSET_ROW_X)
              .borderRadius(RADIUS_CARD)
              .backgroundColor(this.bgCard())
              .border({ width: STROKE_HAIRLINE, color: this.cStructural() })

              if (this.sideSessions.length > 0) {
                Text(`旁白会话 (${this.sideSessions.length})`)
                  .fontSize(typeOf('type.caption').size)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.cSecondary())
                  .width('100%')
                ForEach(this.sideSessions, (side: V6LineageBranch) => {
                  Row({ space: SPACE_XS }) {
                    Column({ space: 2 }) {
                      Text(side.label.length > 0 ? side.label : `旁白 #${side.tenantId}`)
                        .fontSize(typeOf('type.subhead').size)
                        .fontColor(this.cPrimary())
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                      Text(side.running ? '运行中' : `${side.messageCount} 轮对话`)
                        .fontSize(typeOf('type.micro').size)
                        .fontColor(this.cMuted())
                        .width('100%')
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)

                    Row() {
                      Text('打开')
                        .fontSize(typeOf('type.micro').size)
                        .fontColor(this.cAccent())
                    }
                    .height(30)
                    .padding({ left: SPACE_SM, right: SPACE_SM })
                    .borderRadius(RADIUS_PILL)
                    .border({ width: STROKE_HAIRLINE, color: this.cAccent() })
                    .alignItems(VerticalAlign.Center)
                    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                    .onClick(() => {
                      this.onJumpToSession(side.channel, side.chatId);
                    })

                    Row() {
                      Text('提升')
                        .fontSize(typeOf('type.micro').size)
                        .fontColor(this.cSecondary())
                    }
                    .height(30)
                    .padding({ left: SPACE_SM, right: SPACE_SM })
                    .borderRadius(RADIUS_PILL)
                    .border({ width: STROKE_HAIRLINE, color: this.cStructural() })
                    .alignItems(VerticalAlign.Center)
                    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                    .onClick(() => {
                      this.onPromoteSideQuestion(side.chatId, side.label)
                        .then(() => {
                          this.actionFeedback = '已提升为侧栏独立会话';
                        })
                        .catch(() => {
                          this.actionFeedback = '提升失败';
                        });
                    })
                  }
                  .width('100%')
                  .padding(INSET_ROW_X)
                  .borderRadius(RADIUS_CARD)
                  .backgroundColor(this.bgCard())
                  .border({ width: STROKE_HAIRLINE, color: this.cStructural() })
                }, (side: V6LineageBranch) => `side:${side.chatId}:${side.running ? '1' : '0'}`)
              }

              if (this.branches.length === 0) {
                Text('当前会话暂无 Rewind 分支记录。')
                  .fontSize(typeOf('type.body').size)
                  .fontColor(this.cMuted())
                  .padding({ top: SPACE_MD, bottom: SPACE_MD })
              } else {
                ForEach(this.branches, (br: V6LineageBranch) => {
                  Row({ space: SPACE_SM }) {
                    Column({ space: 2 }) {
                      Row({ space: SPACE_XS }) {
                        Text(br.label.length > 0 ? br.label : `分支 #${br.tenantId}`)
                          .fontSize(typeOf('type.subhead').size)
                          .fontWeight(br.active ? FontWeight.Medium : FontWeight.Regular)
                          .fontColor(br.active ? this.cAccent() : this.cPrimary())
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .layoutWeight(1)
                        if (br.active) {
                          Text('当前')
                            .fontSize(typeOf('type.micro').size)
                            .fontColor(this.cSuccess())
                        }
                      }
                      .width('100%')
                      Text(`${br.forkKind.length > 0 ? br.forkKind : 'main'} · ${br.messageCount} 条消息`)
                        .fontSize(typeOf('type.micro').size)
                        .fontColor(this.cMuted())
                        .width('100%')
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)

                    if (!br.active) {
                      Row() {
                        Text('切换')
                          .fontSize(typeOf('type.caption').size)
                          .fontColor(this.cAccent())
                      }
                      .height(32)
                      .padding({ left: SPACE_SM, right: SPACE_SM })
                      .borderRadius(RADIUS_PILL)
                      .border({ width: STROKE_HAIRLINE, color: this.cAccent() })
                      .alignItems(VerticalAlign.Center)
                      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                      .onClick(() => {
                        this.onSwitchBranch(br.tenantId)
                          .then(() => {
                            this.actionFeedback = '已切换分支';
                          })
                          .catch(() => {
                            this.actionFeedback = '切换分支失败';
                          });
                      })
                    }
                  }
                  .width('100%')
                  .padding(INSET_ROW_X)
                  .borderRadius(RADIUS_CARD)
                  .backgroundColor(this.bgCard())
                  .border({
                    width: STROKE_HAIRLINE,
                    color: br.active ? this.cAccent() : this.cStructural(),
                  })
                }, (br: V6LineageBranch) => `${br.tenantId}:${br.active ? '1' : '0'}`)
              }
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
      .height('74%')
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
