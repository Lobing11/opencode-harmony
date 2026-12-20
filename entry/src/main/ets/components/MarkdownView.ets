import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { webview } from '@kit.ArkWeb';
import { encodeBase64 } from '../utils/base64';
import { encodeUtf8 } from '../utils/utf8';

interface MarkdownLabels {
  copy: string;
  copied: string;
  code: string;
}

class MarkdownBridge {
  private heightHandler: (height: number) => void = (height: number): void => {};
  private copyHandler: (code: string) => void = (code: string): void => {};
  private linkHandler: (url: string) => void = (url: string): void => {};

  setHandlers(
    heightHandler: (height: number) => void,
    copyHandler: (code: string) => void,
    linkHandler: (url: string) => void
  ): void {
    this.heightHandler = heightHandler;
    this.copyHandler = copyHandler;
    this.linkHandler = linkHandler;
  }

  clearHandlers(): void {
    this.heightHandler = (height: number): void => {};
    this.copyHandler = (code: string): void => {};
    this.linkHandler = (url: string): void => {};
  }

  postHeight(height: number): void {
    this.heightHandler(height);
  }

  copyCode(code: string): void {
    this.copyHandler(code);
  }

  openLink(url: string): void {
    this.linkHandler(url);
  }
}

/**
 * Markdown renderer for assistant messages (M4).
 *
 * Loads the local rawfile page (markdown-it 14.1.0, html:false, CSP blocks
 * remote resources) in an ArkWeb component. JS reports the rendered content
 * height through javaScriptProxy; ArkTS only sets the Web height and exposes
 * copy/link bridge methods. While streaming, ChatPage keeps using the native
 * text bubble; completed messages use this component.
 */
@ComponentV2
export struct MarkdownView {
  @Param markdown: string = '';
  @Event onHeightChanged: () => void = () => {};
  @Local heightVp: number = 24;
  @Local isPageReady: boolean = false;
  @Local hasFailed: boolean = false;
  private controller: webview.WebviewController = new webview.WebviewController();
  private bridge: MarkdownBridge = new MarkdownBridge();
  private copyLabel: string = '';
  private copiedLabel: string = '';
  private codeLabel: string = '';

  aboutToAppear(): void {
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    if (context !== undefined) {
      try {
        this.copyLabel = context.resourceManager.getStringSync($r('app.string.md_code_copy').id);
        this.copiedLabel = context.resourceManager.getStringSync($r('app.string.md_code_copied').id);
        this.codeLabel = context.resourceManager.getStringSync($r('app.string.md_code_label').id);
      } catch (error) {
        // Fall back to the page's built-in labels.
      }
    }
    this.bridge.setHandlers(
      (height: number): void => {
        this.onHeight(height);
      },
      (code: string): void => {
        this.onCopyCode(code);
      },
      (url: string): void => {
        this.onOpenLink(url);
      }
    );
  }

  aboutToDisappear(): void {
    this.bridge.clearHandlers();
    try {
      this.controller.stop();
    } catch (error) {
      // The controller may already be released.
    }
  }

  @Monitor('markdown')
  onMarkdownChanged(monitor: IMonitor): void {
    this.pushMarkdown();
  }

  private async initLabelsAndRender(): Promise<void> {
    if (!this.isPageReady) {
      return;
    }
    try {
      if (this.copyLabel.length > 0 && this.copiedLabel.length > 0 && this.codeLabel.length > 0) {
        const labels: MarkdownLabels = {
          copy: this.copyLabel,
          copied: this.copiedLabel,
          code: this.codeLabel
        };
        const labelsBase64: string = encodeBase64(encodeUtf8(JSON.stringify(labels)));
        await this.controller.runJavaScript(`window.__md.setLabels("${labelsBase64}")`);
      }
      await this.pushMarkdown();
    } catch (error) {
      this.hasFailed = true;
    }
  }

  private async pushMarkdown(): Promise<void> {
    if (!this.isPageReady) {
      return;
    }
    try {
      const markdownBase64: string = encodeBase64(encodeUtf8(this.markdown));
      await this.controller.runJavaScript(`window.__md.render("${markdownBase64}")`);
      this.hasFailed = false;
    } catch (error) {
      this.hasFailed = true;
    }
  }

  private onHeight(height: number): void {
    const next: number = Math.max(20, Math.min(Math.ceil(height), 12000));
    if (next !== this.heightVp) {
      this.heightVp = next;
      this.onHeightChanged();
    }
  }

  private onCopyCode(code: string): void {
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, code);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.showToast(this.copiedLabel.length > 0 ? this.copiedLabel : $r('app.string.md_code_copied'));
      }).catch((error: BusinessError) => {
        this.showToast($r('app.string.md_copy_failed'));
      });
    } catch (error) {
      this.showToast($r('app.string.md_copy_failed'));
    }
  }

  private onOpenLink(url: string): void {
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      return;
    }
    const context: common.UIAbilityContext | undefined =
      this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (context === undefined) {
      this.showToast($r('app.string.md_open_link_failed'));
      return;
    }
    try {
      context.openLink(url).catch((error: BusinessError) => {
        this.showToast($r('app.string.md_open_link_failed'));
      });
    } catch (error) {
      this.showToast($r('app.string.md_open_link_failed'));
    }
  }

  private showToast(message: ResourceStr): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (error) {
      // Toast is best effort.
    }
  }

  build() {
    if (this.hasFailed) {
      Text(this.markdown)
        .fontSize(16)
        .lineHeight(24)
        .fontColor($r('app.color.text_primary'))
        .width('100%')
    } else {
      Web({ src: $rawfile('markdown/index.html'), controller: this.controller })
        .javaScriptAccess(true)
        .domStorageAccess(false)
        .fileAccess(false)
        .javaScriptProxy({
          object: this.bridge,
          name: 'mdBridge',
          methodList: ['postHeight', 'copyCode', 'openLink'],
          controller: this.controller
        })
        .onPageEnd((event: OnPageEndEvent) => {
          this.isPageReady = true;
          this.initLabelsAndRender();
        })
        .onConsole((event: OnConsoleEvent): boolean => {
          return false;
        })
        .width('100%')
        .height(this.heightVp)
    }
  }
}
