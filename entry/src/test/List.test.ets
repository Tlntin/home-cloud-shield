import localUnitTest from './LocalUnit.test';
import ruleEditorTest from './RuleEditor.test';

export default function testsuite() {
  localUnitTest();
  ruleEditorTest();
}
