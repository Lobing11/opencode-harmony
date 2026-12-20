import { bundleManager, common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { GitHubUpdateClient } from '../network/GitHubUpdateClient';
import {
  UPDATE_COMPARE_AVAILABLE,
  UPDATE_ERROR_INVALID_RESPONSE,
  UPDATE_ERROR_NETWORK,
  UPDATE_ERROR_NOT_FOUND,
  UPDATE_ERROR_RATE_LIMITED,
  UPDATE_ERROR_SERVER,
  UPDATE_ERROR_TIMEOUT,
  UPDATE_RELEASES_PAGE,
  UPDATE_STATE_AVAILABLE,
  UPDATE_STATE_CHECKING,
  UPDATE_STATE_ERROR,
  UPDATE_STATE_UP_TO_DATE,
  UpdateCache,
  UpdateCheckResult,
  UpdateService
} from '../services/UpdateService';
import { UpdatePreferences } from '../storage/UpdatePreferences';
import { formatSessionTime } from '../utils/DateTime';

const DEVELOPER_URL: string = 'https://github.com/Lobing11';
const REPO_URL: string = 'https://github.com/Lobing11/opencode-harmony';

function formatLocalDateTime(text: string): string {
  const ms: number = Date.parse(text);
  if (ms !== ms || ms <= 0) {
    return text;
  }
  const date: Date = new Date(ms);
  const pad = (value: number): string => value < 10 ? '0' + value.toString() : value.toString();
  return date.getFullYear().toString() + '-' + pad(date.getMonth() + 1) + '-' + pad(date.getDate()) + ' '
    + pad(date.getHours()) + ':' + pad(date.getMinutes());
}

@ComponentV2
export struct AboutPage {
  @Local versionName: string = '';
  @Local versionCode: string = '';
  @Local updateState: string = 'idle';
  @Local errorKind: string = '';
  @Local lastCheckedAt: number = 0;
  @Local tagName: string = '';
  @Local releaseHtmlUrl: string = '';
  @Local publishedAt: string = '';
  @Local releaseBody: string = '';
  @Local previousTag: string = '';
  @Local previousCheckedAt: number = 0;
  @Local previousCompareResult: string = '';
  private pathStack: NavPathStack = new NavPathStack();
  private context: common.Context | undefined = undefined;
  private service: UpdateService | undefined = undefined;

  aboutToAppear(): void {
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    this.context = context;
    if (context !== undefined) {
      this.service = new UpdateService(new GitHubUpdateClient(), new UpdatePreferences(context));
      this.loadVersionInfo().then((): void => {
        this.loadCacheOnEnter();
      });
    }
  }

  private async loadVersionInfo(): Promise<void> {
    try {
      const info: bundleManager.BundleInfo = await bundleManager.getBundleInfoForSelf(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.versionName = info.versionName;
      this.versionCode = info.versionCode.toString();
    } catch (error) {
      this.versionName = '—';
      this.versionCode = '—';
    }
  }

  private async loadCacheOnEnter(): Promise<void> {
    const service: UpdateService | undefined = this.service;
    if (service === undefined) {
      return;
    }
    const cache: UpdateCache | undefined = await service.loadCache();
    if (cache === undefined) {
      this.updateState = 'idle';
      return;
    }
    this.applyCache(cache);
    this.updateState = cache.compareResult === UPDATE_COMPARE_AVAILABLE
      ? UPDATE_STATE_AVAILABLE : UPDATE_STATE_UP_TO_DATE;
  }

  private applyCache(cache: UpdateCache): void {
    this.lastCheckedAt = cache.checkedAt;
    this.tagName = cache.tagName;
    this.releaseHtmlUrl = cache.htmlUrl;
    this.publishedAt = cache.publishedAt;
    this.releaseBody = cache.body;
  }

  private async checkUpdate(): Promise<void> {
    const service: UpdateService | undefined = this.service;
    if (service === undefined || this.updateState === UPDATE_STATE_CHECKING) {
      return;
    }
    if (this.versionName.length === 0 || this.versionName === '—') {
      await this.loadVersionInfo();
    }
    this.updateState = UPDATE_STATE_CHECKING;
    this.errorKind = '';
    const versionForRequest: string = this.versionName === '—' ? '0.0.0' : this.versionName;
    const result: UpdateCheckResult = await service.check(versionForRequest);
    if (result.state === UPDATE_STATE_ERROR) {
      this.updateState = UPDATE_STATE_ERROR;
      this.errorKind = result.errorKind;
      const previous: UpdateCache | undefined = result.previousCache;
      if (previous !== undefined) {
        this.previousTag = previous.tagName;
        this.previousCheckedAt = previous.checkedAt;
        this.previousCompareResult = previous.compareResult;
      } else {
        this.previousTag = '';
        this.previousCheckedAt = 0;
        this.previousCompareResult = '';
      }
      return;
    }
    const cache: UpdateCache | undefined = result.cache;
    if (cache !== undefined) {
      this.applyCache(cache);
      this.lastCheckedAt = result.checkedAt;
    }
    this.previousTag = '';
    this.previousCheckedAt = 0;
    this.previousCompareResult = '';
    this.updateState = result.state;
  }

  private async openExternal(url: string): Promise<void> {
    const context: common.Context | undefined = this.context;
    try {
      if (context === undefined) {
        throw new Error('Missing context');
      }
      const abilityContext: common.UIAbilityContext = context as common.UIAbilityContext;
      await abilityContext.openLink(url);
    } catch (error) {
      try {
        const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, url);
        const board: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
        await board.setData(data);
        this.toast($r('app.string.about_link_copy_failed'));
      } catch (copyError) {
        this.toast($r('app.string.about_link_copied_failed'));
      }
    }
  }

  private toast(message: Resource): void {
    this.getUIContext().getPromptAction().showToast({ message: message });
  }

  private errorText(): Resource {
    switch (this.errorKind) {
      case UPDATE_ERROR_NETWORK:
        return $r('app.string.update_error_network');
      case UPDATE_ERROR_TIMEOUT:
        return $r('app.string.update_error_timeout');
      case UPDATE_ERROR_RATE_LIMITED:
        return $r('app.string.update_error_rate_limited');
      case UPDATE_ERROR_SERVER:
        return $r('app.string.update_error_server');
      case UPDATE_ERROR_NOT_FOUND:
        return $r('app.string.update_error_not_found');
      case UPDATE_ERROR_INVALID_RESPONSE:
        return $r('app.string.update_error_invalid_response');
      default:
        return $r('app.string.update_error_unknown');
    }
  }

  private versionText(): string {
    return this.versionName.length > 0 ? this.versionName : '—';
  }

  private versionCodeText(): string {
    return this.versionCode.length > 0 ? this.versionCode : '—';
  }

  @Builder
  cardTitle(text: Resource) {
    Text(text)
      .fontSize(14)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.text_primary'))
      .width('100%')
  }

  @Builder
  checkUpdateSection() {
    Column({ space: 12 }) {
      this.cardTitle($r('app.string.about_check_update_title'))
      Text($r('app.string.about_current_version', this.versionText(), this.versionCodeText()))
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
        .width('100%')

      if (this.updateState === 'idle') {
        Button($r('app.string.update_check_button'))
          .type(ButtonType.Normal)
          .width('100%')
          .height(46)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.on_accent_text'))
          .backgroundColor($r('app.color.accent'))
          .borderRadius(12)
          .onClick(() => {
            this.checkUpdate();
          })
      } else if (this.updateState === UPDATE_STATE_CHECKING) {
        Row({ space: 10 }) {
          LoadingProgress()
            .width(18)
            .height(18)
            .color($r('app.color.accent'))
          Text($r('app.string.update_checking'))
            .fontSize(14)
            .fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ top: 4, bottom: 4 })

        Button($r('app.string.update_checking'))
          .type(ButtonType.Normal)
          .width('100%')
          .height(46)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.on_accent_text'))
          .backgroundColor($r('app.color.accent'))
          .borderRadius(12)
          .enabled(false)
          .opacity(0.5)
      } else if (this.updateState === UPDATE_STATE_UP_TO_DATE) {
        Text($r('app.string.update_up_to_date'))
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.success_text'))
          .width('100%')
        Text($r('app.string.update_last_checked', formatSessionTime(this.lastCheckedAt)))
          .fontSize(12)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
        Button($r('app.string.update_recheck_button'))
          .type(ButtonType.Normal)
          .width('100%')
          .height(44)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.surface_muted'))
          .borderRadius(12)
          .onClick(() => {
            this.checkUpdate();
          })
      } else if (this.updateState === UPDATE_STATE_AVAILABLE) {
        Text($r('app.string.update_available_title', this.tagName))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.accent'))
          .width('100%')
        Text($r('app.string.update_published_at', formatLocalDateTime(this.publishedAt)))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
        if (this.releaseBody.trim().length > 0) {
          Text(this.releaseBody.trim())
            .fontSize(13)
            .lineHeight(20)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(6)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .padding(12)
            .borderRadius(10)
            .backgroundColor($r('app.color.surface_muted'))
        } else {
          Text($r('app.string.update_notes_empty'))
            .fontSize(13)
            .lineHeight(20)
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
            .padding(12)
            .borderRadius(10)
            .backgroundColor($r('app.color.surface_muted'))
        }
        Text($r('app.string.update_last_checked', formatSessionTime(this.lastCheckedAt)))
          .fontSize(12)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
        Button($r('app.string.update_open_release'))
          .type(ButtonType.Normal)
          .width('100%')
          .height(46)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.on_accent_text'))
          .backgroundColor($r('app.color.accent'))
          .borderRadius(12)
          .onClick(() => {
            this.openExternal(this.releaseHtmlUrl.length > 0 ? this.releaseHtmlUrl : UPDATE_RELEASES_PAGE);
          })
        Button($r('app.string.update_recheck_button'))
          .type(ButtonType.Normal)
          .width('100%')
          .height(44)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.surface_muted'))
          .borderRadius(12)
          .onClick(() => {
            this.checkUpdate();
          })
      } else if (this.updateState === UPDATE_STATE_ERROR) {
        Column({ space: 10 }) {
          Text($r('app.string.update_error_title'))
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.error_text'))
            .width('100%')
          Text(this.errorText())
            .fontSize(13)
            .lineHeight(20)
            .fontColor($r('app.color.error_text'))
            .width('100%')
          Row({ space: 10 }) {
            Button($r('app.string.action_retry'))
              .type(ButtonType.Normal)
              .layoutWeight(1)
              .height(42)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.on_accent_text'))
              .backgroundColor($r('app.color.accent'))
              .borderRadius(10)
              .onClick(() => {
                this.checkUpdate();
              })
            Button($r('app.string.update_open_release_fallback'))
              .type(ButtonType.Normal)
              .layoutWeight(1)
              .height(42)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.input_background'))
              .border({ width: 1, color: $r('app.color.border_default') })
              .borderRadius(10)
              .onClick(() => {
                this.openExternal(UPDATE_RELEASES_PAGE);
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.error_background'))
        .alignItems(HorizontalAlign.Start)

        if (this.previousCheckedAt > 0) {
          if (this.previousCompareResult === UPDATE_COMPARE_AVAILABLE) {
            Text($r('app.string.update_previous_available', this.previousTag,
              formatSessionTime(this.previousCheckedAt)))
              .fontSize(12)
              .lineHeight(18)
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
          } else {
            Text($r('app.string.update_previous_up_to_date', formatSessionTime(this.previousCheckedAt)))
              .fontSize(12)
              .lineHeight(18)
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
          }
        }
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(16)
    .borderRadius(16)
    .backgroundColor($r('app.color.input_background'))
    .border({ width: 1, color: $r('app.color.border_default') })
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 14 }) {
          Column({ space: 8 }) {
            Image($r('app.media.startIcon'))
              .width(64)
              .height(64)
              .borderRadius(16)
            Text('OpenCode Harmony')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
            Text($r('app.string.about_version_format', this.versionText(), this.versionCodeText()))
              .fontSize(13)
              .fontColor($r('app.color.text_secondary'))
            Text($r('app.string.about_subtitle'))
              .fontSize(12)
              .fontColor($r('app.color.text_tertiary'))
              .textAlign(TextAlign.Center)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Center)
          .padding({ top: 12, bottom: 4 })

          Column({ space: 8 }) {
            this.cardTitle($r('app.string.about_intro_title'))
            Text($r('app.string.about_intro_body'))
              .fontSize(13)
              .lineHeight(21)
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(16)
          .borderRadius(16)
          .backgroundColor($r('app.color.input_background'))
          .border({ width: 1, color: $r('app.color.border_default') })

          Column({ space: 10 }) {
            this.cardTitle($r('app.string.about_developer_title'))
            Row({ space: 10 }) {
              Text($r('app.string.about_developer_name'))
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
                .layoutWeight(1)
              Button($r('app.string.about_github_profile'))
                .type(ButtonType.Normal)
                .height(36)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.accent'))
                .backgroundColor($r('app.color.selected_background'))
                .borderRadius(10)
                .padding({ left: 12, right: 12 })
                .onClick(() => {
                  this.openExternal(DEVELOPER_URL);
                })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(16)
          .borderRadius(16)
          .backgroundColor($r('app.color.input_background'))
          .border({ width: 1, color: $r('app.color.border_default') })

          Column({ space: 8 }) {
            Row({ space: 8 }) {
              this.cardTitle($r('app.string.about_repo_title'))
              Text('↗')
                .fontSize(15)
                .fontColor($r('app.color.accent'))
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            Text($r('app.string.about_repo_name'))
              .fontSize(14)
              .fontColor($r('app.color.accent'))
              .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(16)
          .borderRadius(16)
          .backgroundColor($r('app.color.input_background'))
          .border({ width: 1, color: $r('app.color.border_default') })
          .onClick(() => {
            this.openExternal(REPO_URL);
          })

          this.checkUpdateSection()

          Column({ space: 8 }) {
            this.cardTitle($r('app.string.about_privacy_title'))
            Text($r('app.string.about_privacy_body'))
              .fontSize(13)
              .lineHeight(21)
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(16)
          .borderRadius(16)
          .backgroundColor($r('app.color.input_background'))
          .border({ width: 1, color: $r('app.color.border_default') })

          Text($r('app.string.about_footer'))
            .fontSize(12)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ top: 6, bottom: 10 })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 16, bottom: 24 })
        .alignItems(HorizontalAlign.Center)
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
      .backgroundColor($r('app.color.page_background'))
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .title($r('app.string.about_title'))
    .onReady((ctx: NavDestinationContext) => {
      this.pathStack = ctx.pathStack;
    })
  }
}
