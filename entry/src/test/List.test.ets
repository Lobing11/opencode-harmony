import localUnitTest from './LocalUnit.test';
import networkTest from './Network.test';

export default function testsuite() {
  localUnitTest();
  networkTest();
}
