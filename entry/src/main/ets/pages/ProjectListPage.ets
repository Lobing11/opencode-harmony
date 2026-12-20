import { common } from '@kit.AbilityKit';
import { OpenCodeError, OpenCodeErrorKind, serverDetailOf } from '../network/OpenCodeError';
import { Project, projectDisplayName } from '../models/Project';
import { ProjectService } from '../services/ProjectService';
import { ServerConfigStore, StoredServerConfig } from '../storage/ServerConfigStore';
import { ServerPreferences } from '../storage/ServerPreferences';
import { CredentialStore } from '../storage/CredentialStore';
import { SelectionPreferences } from '../storage/SelectionPreferences';
import { AppState, getAppState } from '../store/AppState';
import { AppStateStore } from '../store/AppStateStore';
import { errorMessageFor } from '../utils/ErrorMessages';
import { SessionListParams } from './SessionListPage';
import { DeviceListParams } from './DeviceListPage';

interface ServerConfigParams {
  source: string;
}

/**
 * M3 项目列表（NavDestination，隐藏标题栏作为首页）：
 * - 每次显示（首次、从设置页/会话页返回）重新读取配置并拉取 GET /api/project
 * - 首次显示恢复上次选中项；上次选中的项目仍存在时自动进入会话列表
 * - 点击项目：持久化选中项并进入会话列表
 */
@ComponentV2
export struct ProjectListPage {
  @Local projects: Project[] = [];
  @Local isLoading: boolean = false;
  @Local hasError: boolean = false;
  @Local errorKind: OpenCodeErrorKind = OpenCodeErrorKind.Unknown;
  @Local errorStatusCode: number = 0;
  @Local errorDetail: string = '';
  @Local isConfigMissing: boolean = false;
  @Local selectionSaveFailed: boolean = false;
  @Local appState: AppState = getAppState();
  private pathStack: NavPathStack = new NavPathStack();
  private context: common.Context | undefined = undefined;
  private selectionStore: AppStateStore | undefined = undefined;
  private isReady: boolean = false;
  private isShown: boolean = false;
  private hasInitialized: boolean = false;
  private hasAutoOpenedConfig: boolean = false;
  private hasRestoredNavigation: boolean = false;
  private isRefreshInFlight: boolean = false;
  private pendingShownLoad: boolean = false;

  aboutToAppear(): void {
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    this.context = context;
    if (context !== undefined) {
      this.selectionStore = new AppStateStore(new SelectionPreferences(context), getAppState());
    }
  }

  private setupFromContext(ctx: NavDestinationContext): void {
    this.pathStack = ctx.pathStack;
    this.isReady = true;
    if (this.isShown) {
      this.onPageShown();
    }
  }

  private handleShown(): void {
    this.isShown = true;
    if (this.isReady) {
      this.onPageShown();
    }
  }

  private onPageShown(): void {
    if (this.isRefreshInFlight) {
      this.pendingShownLoad = true;
      return;
    }
    this.refreshOnShow();
  }

  private async refreshOnShow(): Promise<void> {
    if (this.isRefreshInFlight) {
      return;
    }
    this.isRefreshInFlight = true;
    try {
      if (!this.hasInitialized) {
        this.hasInitialized = true;
        const store: AppStateStore | undefined = this.selectionStore;
        if (store !== undefined) {
          try {
            await store.restore();
          } catch (error) {
            // An unreadable selection falls back to an empty state; projects still load.
          }
        }
        await this.loadProjects(true);
      } else {
        await this.loadProjects(false);
      }
    } finally {
      this.isRefreshInFlight = false;
      if (this.pendingShownLoad) {
        this.pendingShownLoad = false;
        this.refreshOnShow();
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

  private async loadProjects(allowAutoNavigation: boolean): Promise<void> {
    this.isLoading = true;
    this.hasError = false;
    this.errorDetail = '';
    this.isConfigMissing = false;
    try {
      const config: StoredServerConfig = await this.loadServerConfig();
      if (config.address.length === 0 || config.password.length === 0) {
        this.projects = [];
        this.isConfigMissing = true;
        if (allowAutoNavigation && !this.hasAutoOpenedConfig) {
          this.hasAutoOpenedConfig = true;
          this.openServerConfig();
        }
        return;
      }
      const service: ProjectService = ProjectService.forServer(config.address, config.port, config.password);
      const loaded: Project[] = await service.listProjects();
      this.projects = loaded;
      await this.restoreSelectedProject(loaded, allowAutoNavigation);
    } catch (error) {
      this.projects = [];
      this.setError(error);
    } finally {
      this.isLoading = false;
    }
  }

  private async restoreSelectedProject(projects: Project[], allowAutoNavigation: boolean): Promise<void> {
    const selectedID: string = this.appState.selectedProjectID;
    if (selectedID.length === 0) {
      return;
    }
    let matched: Project | undefined = undefined;
    for (let index = 0; index < projects.length; index++) {
      if (projects[index].id === selectedID) {
        matched = projects[index];
        break;
      }
    }
    if (matched === undefined) {
      await this.clearSelectionQuietly();
      return;
    }
    this.appState.selectedProjectName = projectDisplayName(matched);
    this.appState.selectedProjectCanonical = matched.canonical;
    if (allowAutoNavigation && !this.hasRestoredNavigation) {
      this.hasRestoredNavigation = true;
      this.pushSessionList(matched);
    }
  }

  private async clearSelectionQuietly(): Promise<void> {
    const store: AppStateStore | undefined = this.selectionStore;
    if (store === undefined) {
      return;
    }
    try {
      await store.clearSelection();
    } catch (error) {
      this.selectionSaveFailed = true;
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

  private pushSessionList(project: Project): void {
    const params: SessionListParams = {
      projectID: project.id,
      projectName: projectDisplayName(project),
      canonical: project.canonical
    };
    this.pathStack.pushPathByName('SessionListPage', params);
  }

  private async onProjectTap(project: Project): Promise<void> {
    const store: AppStateStore | undefined = this.selectionStore;
    if (store !== undefined) {
      try {
        await store.selectProject(project.id, projectDisplayName(project), project.canonical);
        this.selectionSaveFailed = false;
      } catch (error) {
        this.selectionSaveFailed = true;
      }
    }
    this.hasRestoredNavigation = true;
    this.pushSessionList(project);
  }

  private openServerConfig(): void {
    const params: ServerConfigParams = { source: 'projectList' };
    this.pathStack.pushPathByName('ServerConfigPage', params);
  }

  private openDevices(): void {
    const params: DeviceListParams = { mode: 'manage', sharedFiles: [] };
    this.pathStack.pushPathByName('DeviceListPage', params);
  }

  private projectTitle(project: Project): ResourceStr {
    const name: string = projectDisplayName(project);
    if (name.length === 0) {
      return $r('app.string.project_unnamed');
    }
    return name;
  }

  private isSelectedProject(project: Project): boolean {
    return this.appState.selectedProjectID === project.id;
  }

  build() {
    NavDestination() {
      Column({ space: 0 }) {
        Row() {
          Column({ space: 4 }) {
            Text($r('app.string.projects_title'))
              .fontSize(28)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
            Text($r('app.string.projects_subtitle'))
              .fontSize(13)
              .fontColor($r('app.color.text_secondary'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Row({ space: 8 }) {
            Button($r('app.string.action_server_settings'))
              .type(ButtonType.Normal)
              .height(36)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.accent'))
              .backgroundColor($r('app.color.selected_background'))
              .borderRadius(10)
              .padding({ left: 12, right: 12 })
              .onClick(() => {
                this.openServerConfig();
              })
            Button($r('app.string.action_devices'))
              .type(ButtonType.Normal)
              .height(36)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.accent'))
              .backgroundColor($r('app.color.selected_background'))
              .borderRadius(10)
              .padding({ left: 12, right: 12 })
              .onClick(() => {
                this.openDevices();
              })
          }
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ left: 20, right: 20, top: 20, bottom: 12 })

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
            Text($r('app.string.loading_projects'))
              .fontSize(14)
              .fontColor($r('app.color.text_secondary'))
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else if (this.isConfigMissing) {
          Column({ space: 16 }) {
            Column({ space: 8 }) {
              Text($r('app.string.projects_config_missing_title'))
                .fontSize(20)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              Text($r('app.string.projects_config_missing'))
                .fontSize(14)
                .lineHeight(22)
                .fontColor($r('app.color.text_secondary'))
                .textAlign(TextAlign.Center)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)

            Button($r('app.string.action_configure_server'))
              .type(ButtonType.Normal)
              .height(48)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.on_accent_text'))
              .backgroundColor($r('app.color.accent'))
              .borderRadius(12)
              .padding({ left: 24, right: 24 })
              .onClick(() => {
                this.openServerConfig();
              })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .padding({ left: 24, right: 24 })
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

            Row({ space: 12 }) {
              Button($r('app.string.action_retry'))
                .type(ButtonType.Normal)
                .layoutWeight(1)
                .height(46)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.on_accent_text'))
                .backgroundColor($r('app.color.accent'))
                .borderRadius(12)
                .onClick(() => {
                  this.loadProjects(false);
                })
              Button($r('app.string.action_server_settings'))
                .type(ButtonType.Normal)
                .layoutWeight(1)
                .height(46)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.input_background'))
                .borderRadius(12)
                .border({ width: 1, color: $r('app.color.border_default') })
                .onClick(() => {
                  this.openServerConfig();
                })
            }
            .width('100%')
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .padding({ left: 20, right: 20 })
        } else if (this.projects.length === 0) {
          Column({ space: 16 }) {
            Column({ space: 8 }) {
              Text($r('app.string.projects_empty_title'))
                .fontSize(20)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              Text($r('app.string.projects_empty'))
                .fontSize(14)
                .lineHeight(22)
                .fontColor($r('app.color.text_secondary'))
                .textAlign(TextAlign.Center)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)

            Button($r('app.string.action_refresh'))
              .type(ButtonType.Normal)
              .height(46)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.input_background'))
              .borderRadius(12)
              .border({ width: 1, color: $r('app.color.border_default') })
              .padding({ left: 24, right: 24 })
              .onClick(() => {
                this.loadProjects(false);
              })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .padding({ left: 24, right: 24 })
        } else {
          Row() {
            Text($r('app.string.projects_count', this.projects.length.toString()))
              .fontSize(12)
              .fontColor($r('app.color.text_tertiary'))
            Blank()
            Button($r('app.string.action_refresh'))
              .type(ButtonType.Normal)
              .height(32)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.accent'))
              .backgroundColor(Color.Transparent)
              .padding({ left: 8, right: 8 })
              .onClick(() => {
                this.loadProjects(false);
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .padding({ left: 20, right: 20, bottom: 8 })

          List({ space: 12 }) {
            ForEach(this.projects, (project: Project): void => {
              ListItem() {
                Column({ space: 8 }) {
                  Row({ space: 8 }) {
                    Text(this.projectTitle(project))
                      .fontSize(17)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                    if (this.isSelectedProject(project)) {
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

                  Text(project.canonical)
                    .fontSize(12)
                    .lineHeight(18)
                    .fontColor($r('app.color.text_secondary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')

                  if (project.vcs !== undefined && project.vcs.length > 0) {
                    Text(project.vcs)
                      .fontSize(11)
                      .fontColor($r('app.color.text_tertiary'))
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(6)
                      .backgroundColor($r('app.color.surface_muted'))
                  }
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                .padding(16)
                .borderRadius(16)
                .backgroundColor(this.isSelectedProject(project)
                  ? $r('app.color.selected_background')
                  : $r('app.color.input_background'))
                .border({ width: 1, color: $r('app.color.border_default') })
                .onClick(() => {
                  this.onProjectTap(project);
                })
              }
            }, (project: Project): string => project.id)
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 20, right: 20, bottom: 16 })
          .scrollBar(BarState.Off)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.page_background'))
    }
    .hideTitleBar(true)
    .onReady((ctx: NavDestinationContext) => {
      this.setupFromContext(ctx);
    })
    .onShown((_reason: VisibilityChangeReason) => {
      this.handleShown();
    })
  }
}
