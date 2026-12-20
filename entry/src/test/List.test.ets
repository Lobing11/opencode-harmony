import localUnitTest from './LocalUnit.test';
import networkTest from './Network.test';
import storageTest from './Storage.test';
import healthCheckTest from './HealthCheck.test';
import modelsTest from './Models.test';
import projectServiceTest from './ProjectService.test';
import sessionServiceTest from './SessionService.test';
import appStateStoreTest from './AppStateStore.test';

export default function testsuite() {
  localUnitTest();
  networkTest();
  storageTest();
  healthCheckTest();
  modelsTest();
  projectServiceTest();
  sessionServiceTest();
  appStateStoreTest();
}
