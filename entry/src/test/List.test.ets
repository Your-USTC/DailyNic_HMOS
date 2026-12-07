import localUnitTest from './LocalUnit.test';
import reserveLogicTest from './ReserveLogic.test';

export default function testsuite() {
  localUnitTest();
  reserveLogicTest();
}