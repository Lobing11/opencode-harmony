import { common } from '@kit.AbilityKit';
import { OpenCodeError, OpenCodeErrorKind, serverDetailOf } from '../network/OpenCodeError';
import { Session, sessionDisplayTitle } from '../models/Session';
import { isSelectedSessionGone, SessionService } from '../services/SessionService';
import { ServerConfigStore, StoredServerConfig } from '../storage/ServerConfigStore';
import { ServerPreferences } from '../storage/ServerPreferences';
import { CredentialStore } from '../storage/CredentialStore';
import { SelectionPreferences } from '../storage/SelectionPreferences';
import { AppState, getAppState } from '../store/AppState';
import { AppStateStore } from '../store/AppStateStore';
import { errorMessageFor } from '../utils/ErrorMessages';
import { formatSessionTime } from '../utils/DateTime';
import { ChatPageParams } from './ChatPage';

export interface SessionListParams {
  projectID: string;
  projectName: string;
  canonical: string;
}

export interface NewSessionParams {
  projectID: string;
  projectName: string;
  canonical: string;
}

/**
 * M3 会话列表（NavDestination）：
 * - GET /api/session?project=<id>&limit=50&order=desc
 * - 恢复上次选中的会话；不存在时清除过期选中项
 * - 每次显示（包括从新建会话页返回）重新拉取，保证新会话出现
 */
@ComponentV2
export struct SessionListPage {
  @Local sessions: Session[] = [];
  @Local isLoading: boolean = true;
  @Local hasError: boolean = false;
  @Local errorKind: OpenCodeErrorKind = OpenCodeErrorKind.Unknown;
  @Local errorStatusCode: number = 0;
  @Local errorDetail: string = '';
  @Local selectionSaveFailed: boolean = false;
  @Local projectName: string = '';
  @Local appState: AppState = getAppState();
  private projectID: string = '';
  private canonical: string = '';
  private pathStack: NavPathStack = new NavPathStack();
  private context: common.Context | undefined = undefined;
  private selectionStore: AppStateStore | undefined = undefined;
  private isReady: boolean = false;
  private isShown: boolean = false;

  aboutToAppear(): void {
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    this.context = context;
    if (context !== undefined) {
      this.selectionStore = new AppStateStore(new SelectionPreferences(context), getAppState());
    }
  }

  private setupFromContext(ctx: NavDestinationContext): void {
    this.pathStack = ctx.pathStack;
    const params: SessionListParams | undefined = ctx.pathInfo.param as SessionListParams | undefined;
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
    this.isReady = true;
    if (this.isShown) {
      this.refreshSessions();
    }
  }

  private handleShown(): void {
    this.isShown = true;
    if (this.isReady) {
      this.refreshSessions();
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

  private async refreshSessions(): Promise<void> {
    if (this.projectID.length === 0) {
      this.hasError = true;
      this.errorKind = OpenCodeErrorKind.InvalidRequest;
      this.errorStatusCode = 0;
      this.errorDetail = '';
      this.isLoading = false;
      return;
    }
    this.isLoading = true;
    this.hasError = false;
    this.errorDetail = '';
    try {
      const config: StoredServerConfig = await this.loadServerConfig();
      if (config.address.length === 0 || config.password.length === 0) {
        throw new OpenCodeError(OpenCodeErrorKind.Config, 'Server is not configured');
      }
      const service: SessionService = SessionService.forServer(config.address, config.port, config.password);
      const loaded: Session[] = await service.listSessions(this.projectID);
      this.sessions = loaded;
      await this.syncSelectedSession(loaded, service);
    } catch (error) {
      this.sessions = [];
      this.setError(error);
    } finally {
      this.isLoading = false;
    }
  }

  private async syncSelectedSession(sessions: Session[], service: SessionService): Promise<void> {
    const selectedID: string = this.appState.selectedSessionID;
    if (selectedID.length === 0) {
      return;
    }
    let found: boolean = false;
    for (let index = 0; index < sessions.length; index++) {
      if (sessions[index].id === selectedID) {
        found = true;
        break;
      }
    }
    if (found) {
      return;
    }
    // Not in the newest 50: confirm by id before clearing an older selection.
    const gone: boolean = await isSelectedSessionGone(service, selectedID);
    if (!gone) {
      return;
    }
    const store: AppStateStore | undefined = this.selectionStore;
    if (store !== undefined) {
      try {
        await store.clearSession();
        this.selectionSaveFailed = false;
      } catch (error) {
        this.selectionSaveFailed = true;
      }
    }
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

  private async onSessionTap(session: Session): Promise<void> {
    const store: AppStateStore | undefined = this.selectionStore;
    if (store !== undefined) {
      try {
        await store.selectSession(session.id);
        this.selectionSaveFailed = false;
      } catch (error) {
        this.selectionSaveFailed = true;
      }
    }
    const params: ChatPageParams = {
      sessionID: session.id,
      sessionTitle: sessionDisplayTitle(session)
    };
    this.pathStack.pushPathByName('ChatPage', params);
  }

  private openNewSession(): void {
    const params: NewSessionParams = {
      projectID: this.projectID,
      projectName: this.projectName,
      canonical: this.canonical
    };
    this.pathStack.pushPathByName('NewSessionPage', params);
  }

  private sessionTitle(session: Session): ResourceStr {
    const title: string = sessionDisplayTitle(session);
    if (title.length === 0) {
      return $r('app.string.session_untitled');
    }
    return title;
  }

  private sessionTime(session: Session): string {
    return formatSessionTime(session.time.updated);
  }

  private isSelectedSession(session: Session): boolean {
    return this.appState.selectedSessionID === session.id;
  }

  private projectHeading(): ResourceStr {
    if (this.projectName.length === 0) {
      return $r('app.string.project_unnamed');
    }
    return this.projectName;
  }

  build() {
    NavDestination() {
      Column({ space: 0 }) {
        Column({ space: 4 }) {
          Text(this.projectHeading())
            .fontSize(20)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          if (this.canonical.length > 0) {
            Text(this.canonical)
              .fontSize(12)
              .lineHeight(18)
              .fontColor($r('app.color.text_tertiary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 20, right: 20, top: 16, bottom: 12 })

        if (this.selectionSaveFailed) {
          Text($r('app.string.selection_save_failed'))
            .fontSize(12)
            .fontColor($r('app.color.error_text'))
            .width('100%')
            .padding({ left: 20, right: 20, bottom: 8 })
        }

        if (this.isLoading) {
          Column({ space: 12 }) {
            LoadingProgress()
              .width(28)
              .height(28)
              .color($r('app.color.accent'))
            Text($r('app.string.loading_sessions'))
              .fontSize(14)
              .fontColor($r('app.color.text_secondary'))
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else if (this.hasError) {
          Column({ space: 16 }) {
            Column({ space: 8 }) {
              Text(errorMessageFor(this.errorKind, this.errorStatusCode))
                .fontSize(15)
                .lineHeight(22)
                .fontWeight(FontWeight.Medium)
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
            .alignItems(HorizontalAlign.Start)
            .padding(16)
            .borderRadius(16)
            .backgroundColor($r('app.color.error_background'))

            Button($r('app.string.action_retry'))
              .type(ButtonType.Normal)
              .width('100%')
              .height(46)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.on_accent_text'))
              .backgroundColor($r('app.color.accent'))
              .borderRadius(12)
              .onClick(() => {
                this.refreshSessions();
              })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .padding({ left: 20, right: 20 })
        } else if (this.sessions.length === 0) {
          Column({ space: 8 }) {
            Text($r('app.string.sessions_empty_title'))
              .fontSize(20)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Text($r('app.string.sessions_empty'))
              .fontSize(14)
              .lineHeight(22)
              .fontColor($r('app.color.text_secondary'))
              .textAlign(TextAlign.Center)
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .padding({ left: 24, right: 24 })
        } else {
          List({ space: 12 }) {
            ForEach(this.sessions, (session: Session): void => {
              ListItem() {
                Column({ space: 8 }) {
                  Row({ space: 8 }) {
                    Text(this.sessionTitle(session))
                      .fontSize(16)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                    if (this.isSelectedSession(session)) {
                      Row({ space: 4 }) {
                        Row()
                          .width(6)
                          .height(6)
                          .borderRadius(3)
                          .backgroundColor($r('app.color.accent'))
                        Text($r('app.string.selected_tag'))
                          .fontSize(11)
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.accent'))
                      }
                      .alignItems(VerticalAlign.Center)
                    }
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  Row() {
                    if (this.sessionTime(session).length > 0) {
                      Text(this.sessionTime(session))
                        .fontSize(12)
                        .fontColor($r('app.color.text_tertiary'))
                    }
                    Blank()
                    Text(session.id)
                      .fontSize(11)
                      .fontColor($r('app.color.text_tertiary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .constraintSize({ maxWidth: '62%' })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                .padding(16)
                .borderRadius(16)
                .backgroundColor(this.isSelectedSession(session)
                  ? $r('app.color.selected_background')
                  : $r('app.color.input_background'))
                .border({ width: 1, color: $r('app.color.border_default') })
                .onClick(() => {
                  this.onSessionTap(session);
                })
              }
            }, (session: Session): string => session.id)
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 20, right: 20 })
          .scrollBar(BarState.Off)
        }

        Column() {
          Button($r('app.string.new_session_button'))
            .type(ButtonType.Normal)
            .width('100%')
            .height(48)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.on_accent_text'))
            .backgroundColor($r('app.color.accent'))
            .borderRadius(12)
            .enabled(this.projectID.length > 0 && !this.isLoading)
            .onClick(() => {
              this.openNewSession();
            })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 8, bottom: 16 })
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.page_background'))
    }
    .title($r('app.string.sessions_title'))
    .onReady((ctx: NavDestinationContext) => {
      this.setupFromContext(ctx);
    })
    .onShown((_reason: VisibilityChangeReason) => {
      this.handleShown();
    })
  }
}
