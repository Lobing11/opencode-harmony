import { common } from '@kit.AbilityKit';
import { OpenCodeError, OpenCodeErrorKind, serverDetailOf } from '../network/OpenCodeError';
import { Session } from '../models/Session';
import { SessionService } from '../services/SessionService';
import { ServerConfigStore, StoredServerConfig } from '../storage/ServerConfigStore';
import { ServerPreferences } from '../storage/ServerPreferences';
import { CredentialStore } from '../storage/CredentialStore';
import { SelectionPreferences } from '../storage/SelectionPreferences';
import { AppState, getAppState } from '../store/AppState';
import { AppStateStore } from '../store/AppStateStore';
import { errorMessageFor } from '../utils/ErrorMessages';
import { NewSessionParams } from './SessionListPage';

/**
 * M3 新建会话（NavDestination）：
 * - POST /api/session，body 为 { title?, location: { directory } }
 * - 成功后把新会话写入选中态并返回会话列表；列表 onShown 会重新拉取
 */
@ComponentV2
export struct NewSessionPage {
  @Local titleText: string = '';
  @Local isCreating: boolean = false;
  @Local hasError: boolean = false;
  @Local errorKind: OpenCodeErrorKind = OpenCodeErrorKind.Unknown;
  @Local errorStatusCode: number = 0;
  @Local errorDetail: string = '';
  @Local projectName: string = '';
  @Local canonical: string = '';
  @Local appState: AppState = getAppState();
  private projectID: string = '';
  private pathStack: NavPathStack = new NavPathStack();
  private context: common.Context | undefined = undefined;
  private selectionStore: AppStateStore | undefined = undefined;

  aboutToAppear(): void {
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    this.context = context;
    if (context !== undefined) {
      this.selectionStore = new AppStateStore(new SelectionPreferences(context), getAppState());
    }
  }

  private setupFromContext(ctx: NavDestinationContext): void {
    this.pathStack = ctx.pathStack;
    const params: NewSessionParams | undefined = ctx.pathInfo.param as NewSessionParams | undefined;
    if (params !== undefined && params !== null) {
      if (typeof params.projectID === 'string') {
        this.projectID = params.projectID;
      }
      if (typeof params.projectName === 'string') {
        this.projectName = params.projectName;
      }
      if (typeof params.canonical === 'string') {
        this.canonical = params.canonical;
      }
    }
  }

  private async loadServerConfig(): Promise<StoredServerConfig> {
    const context: common.Context | undefined = this.context;
    if (context === undefined) {
      throw new OpenCodeError(OpenCodeErrorKind.Config, 'Missing application context');
    }
    const store: ServerConfigStore = new ServerConfigStore(new ServerPreferences(context), new CredentialStore());
    return await store.load();
  }

  private setError(error: Object): void {
    this.hasError = true;
    if (error instanceof OpenCodeError) {
      this.errorKind = error.kind;
      this.errorStatusCode = error.statusCode;
    } else {
      this.errorKind = OpenCodeErrorKind.Unknown;
      this.errorStatusCode = 0;
    }
    this.errorDetail = serverDetailOf(error);
  }

  private async createSession(): Promise<void> {
    if (this.isCreating) {
      return;
    }
    if (this.canonical.length === 0) {
      this.hasError = true;
      this.errorKind = OpenCodeErrorKind.InvalidRequest;
      this.errorStatusCode = 0;
      this.errorDetail = '';
      return;
    }
    this.isCreating = true;
    this.hasError = false;
    this.errorDetail = '';
    try {
      const config: StoredServerConfig = await this.loadServerConfig();
      if (config.address.length === 0 || config.password.length === 0) {
        throw new OpenCodeError(OpenCodeErrorKind.Config, 'Server is not configured');
      }
      const service: SessionService = SessionService.forServer(config.address, config.port, config.password);
      const created: Session = await service.createSession(this.canonical, this.titleText);
      const store: AppStateStore | undefined = this.selectionStore;
      if (store !== undefined) {
        try {
          await store.selectSession(created.id);
        } catch (error) {
          // In-memory selection is already updated; a failed write only affects restore after a kill.
        }
      }
      this.pathStack.pop();
    } catch (error) {
      this.setError(error);
    } finally {
      this.isCreating = false;
    }
  }

  private projectHeading(): ResourceStr {
    if (this.projectName.length === 0) {
      return $r('app.string.project_unnamed');
    }
    return this.projectName;
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 20 }) {
          Column({ space: 6 }) {
            Text($r('app.string.new_session_project_label'))
              .fontSize(12)
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
            Text(this.projectHeading())
              .fontSize(18)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
              .width('100%')
            if (this.canonical.length > 0) {
              Text(this.canonical)
                .fontSize(12)
                .lineHeight(18)
                .fontColor($r('app.color.text_secondary'))
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(16)
          .borderRadius(16)
          .backgroundColor($r('app.color.input_background'))
          .border({ width: 1, color: $r('app.color.border_default') })

          Column({ space: 8 }) {
            Text($r('app.string.new_session_title_label'))
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
            TextInput({ placeholder: $r('app.string.new_session_title_placeholder'), text: this.titleText })
              .width('100%')
              .height(48)
              .fontSize(15)
              .fontColor($r('app.color.text_primary'))
              .placeholderColor($r('app.color.text_tertiary'))
              .backgroundColor($r('app.color.input_background'))
              .borderRadius(12)
              .border({ width: 1, color: $r('app.color.border_default') })
              .enabled(!this.isCreating)
              .onChange((value: string) => {
                this.titleText = value;
                this.hasError = false;
                this.errorDetail = '';
              })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          if (this.hasError) {
            Column({ space: 6 }) {
              Text(errorMessageFor(this.errorKind, this.errorStatusCode))
                .fontSize(13)
                .lineHeight(20)
                .fontColor($r('app.color.error_text'))
                .width('100%')
              if (this.errorDetail.length > 0) {
                Text($r('app.string.error_server_detail', this.errorDetail))
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor($r('app.color.text_secondary'))
                  .maxLines(3)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
              }
            }
            .width('100%')
            .padding(12)
            .borderRadius(12)
            .backgroundColor($r('app.color.error_background'))
          }

          Button(this.isCreating ? $r('app.string.new_session_creating') : $r('app.string.new_session_create_button'))
            .type(ButtonType.Normal)
            .width('100%')
            .height(48)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.on_accent_text'))
            .backgroundColor($r('app.color.accent'))
            .borderRadius(12)
            .enabled(!this.isCreating)
            .onClick(() => {
              this.createSession();
            })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 20, bottom: 24 })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
      .backgroundColor($r('app.color.page_background'))
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .title($r('app.string.new_session_page_title'))
    .onReady((ctx: NavDestinationContext) => {
      this.setupFromContext(ctx);
    })
  }
}
