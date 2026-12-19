import localUnitTest from './LocalUnit.test';
import networkTest from './Network.test';
import storageTest from './Storage.test';
import healthCheckTest from './HealthCheck.test';

export default function testsuite() {
  localUnitTest();
  networkTest();
  storageTest();
  healthCheckTest();
}
