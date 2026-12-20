import { ProjectListPage } from './ProjectListPage';
import { SessionListPage } from './SessionListPage';
import { NewSessionPage } from './NewSessionPage';
import { ServerConfigPage } from './ServerConfigPage';
import { ChatPage } from './ChatPage';

/**
 * Application shell (M3): a single Navigation stack. The project list is the
 * first destination pushed onto the stack; session list, new session and server
 * settings are pushed on top of it. All business calls live in pages via
 * services/; this shell owns navigation only.
 */
@Entry
@ComponentV2
struct HomePage {
  private pathStack: NavPathStack = new NavPathStack();

  aboutToAppear(): void {
    this.ensureInitialPage();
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
