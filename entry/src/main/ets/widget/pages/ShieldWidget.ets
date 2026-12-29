import { widgetCount } from '../WidgetCount';

const storage = new LocalStorage();

@Entry(storage)
@Component
struct ShieldWidget {
  @LocalStorageProp('formId') formId: string = '';
  @LocalStorageProp('token') token: string = '';
  @LocalStorageProp('square') square: boolean = false;
  @LocalStorageProp('phase') phase: string = 'setup';
  @LocalStorageProp('session') session: string = '';
  @LocalStorageProp('allowed') allowed: number = 0;
  @LocalStorageProp('blocked') blocked: number = 0;

  private control(): void {
    const refresh = this.pending() || this.needsSetup();
    postCardAction(this, {
      action: 'call', abilityName: 'EntryAbility',
      params: { method: 'shieldControl', formId: this.formId, token: this.token, session: this.session,
        command: refresh ? 'refresh' : (this.phase === 'running' ? 'stop' : 'start') }
    });
  }

  private pending(): boolean {
    return this.phase === 'starting' || this.phase === 'stopping';
  }

  private needsSetup(): boolean {
    return this.phase === 'setup' || this.phase === 'proxy';
  }

  private indicatorColor(): ResourceColor {
    if (this.phase === 'running') return $r('app.color.widget_green');
    if (this.phase === 'error') return $r('app.color.widget_red');
    if (this.phase === 'stopped') return $r('app.color.widget_muted');
    return $r('app.color.widget_blue');
  }

  private label(): Resource {
    if (this.phase === 'setup') return $r('app.string.widget_setup');
    if (this.phase === 'proxy') return $r('app.string.widget_proxy');
    if (this.phase === 'running') return $r('app.string.widget_active');
    if (this.phase === 'stopped') return $r('app.string.stopped');
    if (this.phase === 'error') return $r('app.string.widget_error');
    if (this.phase === 'starting') return $r('app.string.widget_starting');
    if (this.phase === 'stopping') return $r('app.string.widget_stopping');
    return $r('app.string.widget_check');
  }

  @Builder
  switchButton() {
    Stack() {
      if (this.pending()) {
        Row({ space: 3 }) {
          ForEach([0, 1, 2], (item: number) => {
            Row().width(4).height(4).borderRadius(2).backgroundColor($r('app.color.widget_ink'))
          })
        }
      } else {
        SymbolGlyph($r('sys.symbol.power'))
          .fontSize(this.square ? 22 : 18)
          .fontColor([this.phase === 'running' ? '#0E355E' : '#D3E2FB'])
      }
    }
    .width(this.square ? 40 : 34).height(this.square ? 40 : 34)
    .borderRadius(this.square ? 14 : 12)
    .backgroundColor(this.phase === 'running' ? '#EAF3FF' : '#1FFFFFFF')
  }

  @Builder
  count(blocked: boolean) {
    Column({ space: 3 }) {
      Text(blocked ? $r('app.string.blocked') : $r('app.string.allowed'))
        .fontSize(11).fontColor(this.phase === 'running' ? '#D8EDFF' : $r('app.color.widget_muted')).maxLines(1)
      Text(widgetCount(blocked ? this.blocked : this.allowed))
        .fontColor(blocked && this.phase !== 'running' ? $r('app.color.widget_blue') : $r('app.color.widget_ink'))
        .fontWeight(FontWeight.Bold).maxLines(1).minFontSize(11).maxFontSize(19)
    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
  }

  @Builder
  name() {
    Text($r('app.string.widget_name')).fontColor($r('app.color.widget_ink'))
      .fontWeight(FontWeight.Bold).maxLines(1).minFontSize(10).maxFontSize(this.square ? 17 : 15)
  }

  @Builder
  status() {
    Row({ space: 5 }) {
      Row().width(6).height(6).borderRadius(3).backgroundColor(this.indicatorColor())
      Text(this.label()).fontWeight(FontWeight.Medium)
        .fontColor(this.phase === 'running' ? '#E0F5FF' : $r('app.color.widget_muted'))
        .maxLines(1).minFontSize(9).maxFontSize(12)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 'calc(100% - 11vp)' })
    }
    .width('100%')
    .layoutWeight(this.square ? 1 : 0)
    .justifyContent(this.square && !this.needsSetup() ? FlexAlign.End : FlexAlign.Start)
  }

  @Builder
  shield() {
    Image($r('app.media.shield_glass'))
      .width(this.square ? 56 : 42).height(this.square ? 56 : 42)
  }

  build() {
    Column() {
      if (this.square) {
        Row() {
          this.shield()
          Blank()
          if (this.needsSetup()) {
            this.name()
          } else {
            this.switchButton()
          }
        }.width('100%')
        Blank()
        Row({ space: 6 }) {
          if (!this.needsSetup()) {
            this.name()
          }
          this.status()
        }.width('100%')
        Blank()
        Divider().color($r('app.color.widget_line'))
        Blank()
        Row({ space: 12 }) {
          this.count(true)
          this.count(false)
        }.width('100%')
      } else {
        Row({ space: 6 }) {
          this.shield()
          Column({ space: 3 }) {
            this.name()
            this.status()
          }.alignItems(HorizontalAlign.Start).layoutWeight(1).height('100%')
          .justifyContent(FlexAlign.Center)
          if (!this.needsSetup()) {
            this.switchButton()
          }
        }.width('100%').height('100%')
      }
    }
    .padding(this.square ? 14 : 9).height('100%').width('100%')
    .linearGradient({
      angle: 135,
      colors: this.phase === 'running'
        ? [[$r('app.color.widget_on_bg'), 0], [$r('app.color.widget_on_mid'), 0.58], [$r('app.color.widget_on_end'), 1]]
        : [[$r('app.color.widget_bg'), 0], [$r('app.color.widget_mid'), 0.5], [$r('app.color.widget_bg'), 1]]
    })
    .accessibilityText(this.phase === 'running' ? $r('app.string.stopFilter') :
      (this.phase === 'stopped' ? $r('app.string.startFilter') : this.label()))
    .onClick(() => this.control())
  }
}
