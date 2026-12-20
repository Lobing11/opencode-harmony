import { ProjectListPage } from './ProjectListPage';
import { SessionListPage } from './SessionListPage';
import { NewSessionPage } from './NewSessionPage';
import { ServerConfigPage } from './ServerConfigPage';
import { ChatPage } from './ChatPage';
import { DeviceListPage, DeviceListParams } from './DeviceListPage';
import { PairingPage } from './PairingPage';
import { TransferCenterPage } from './TransferCenterPage';
import { RemotePickPage } from './RemotePickPage';
import { AboutPage } from './AboutPage';
import {
  ShareReceiveResult,
  registerSharePocListener,
  unregisterSharePocListener
} from '../services/ShareReceiveService';

/**
 * Application shell (M3): a single Navigation stack. The project list is the
 * first destination pushed onto the stack; session list, new session, server
 * settings, devices/pairing, transfer center and remote file pick are pushed
 * on top of it. All business calls live in pages via services/; this shell
 * owns navigation only.
 */
@Entry
@ComponentV2
struct HomePage {
  private pathStack: NavPathStack = new NavPathStack();

  aboutToAppear(): void {
    this.ensureInitialPage();
    registerSharePocListener((result: ShareReceiveResult): void => {
      this.openShareDevices(result);
    });
  }

  aboutToDisappear(): void {
    unregisterSharePocListener();
  }

  private openShareDevices(result: ShareReceiveResult): void {
    const paths: string[] = [];
    let index: number = 0;
    while (index < result.files.length) {
      const copied: string = result.files[index].copiedPath;
      if (copied.length > 0) {
        paths.push(copied);
      }
      index += 1;
    }
    if (paths.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: $r('app.string.share_no_files') });
      return;
    }
    const params: DeviceListParams = { mode: 'select', sharedFiles: paths };
    this.pathStack.pushPathByName('DeviceListPage', params);
  }

  private ensureInitialPage(): void {
    if (this.pathStack.size() === 0) {
      const params: Record<string, Object> = {};
      this.pathStack.pushPathByName('ProjectListPage', params);
    }
  }

  @Builder
  pageMap(name: string) {
    if (name === 'ProjectListPage') {
      ProjectListPage()
    } else if (name === 'SessionListPage') {
      SessionListPage()
    } else if (name === 'NewSessionPage') {
      NewSessionPage()
    } else if (name === 'ServerConfigPage') {
      ServerConfigPage()
    } else if (name === 'ChatPage') {
      ChatPage()
    } else if (name === 'DeviceListPage') {
      DeviceListPage()
    } else if (name === 'PairingPage') {
      PairingPage()
    } else if (name === 'TransferCenterPage') {
      TransferCenterPage()
    } else if (name === 'RemotePickPage') {
      RemotePickPage()
    } else if (name === 'AboutPage') {
      AboutPage()
    }
  }

  build() {
    Navigation(this.pathStack) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.page_background'))
    }
    .navDestination(this.pageMap)
    .mode(NavigationMode.Stack)
    .hideTitleBar(true)
    .backgroundColor($r('app.color.page_background'))
    .width('100%')
    .height('100%')
    .onAppear(() => {
      this.ensureInitialPage();
    })
  }
}
