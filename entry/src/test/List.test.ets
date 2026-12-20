import localUnitTest from './LocalUnit.test';
import networkTest from './Network.test';
import storageTest from './Storage.test';
import healthCheckTest from './HealthCheck.test';
import modelsTest from './Models.test';
import projectServiceTest from './ProjectService.test';
import sessionServiceTest from './SessionService.test';
import appStateStoreTest from './AppStateStore.test';
import sseParserTest from './SseParser.test';
import serverEventTest from './ServerEvent.test';
import chatServiceTest from './ChatService.test';
import reconnectBackoffTest from './ReconnectBackoff.test';
import fileImportTest from './FileImport.test';
import deviceTest from './Device.test';
import transferTest from './Transfer.test';
import updateTest from './Update.test';

export default function testsuite() {
  localUnitTest();
  networkTest();
  storageTest();
  healthCheckTest();
  modelsTest();
  projectServiceTest();
  sessionServiceTest();
  appStateStoreTest();
  sseParserTest();
  serverEventTest();
  chatServiceTest();
  reconnectBackoffTest();
  fileImportTest();
  deviceTest();
  transferTest();
  updateTest();
}
