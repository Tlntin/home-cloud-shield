import localUnitTest from './LocalUnit.test';
import ruleEditorTest from './RuleEditor.test';
import networkActivityTest from './NetworkActivity.test';

export default function testsuite() {
  localUnitTest();
  ruleEditorTest();
  networkActivityTest();
}
