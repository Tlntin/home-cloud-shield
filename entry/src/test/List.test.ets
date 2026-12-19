import localUnitTest from './LocalUnit.test';
import ruleEditorTest from './RuleEditor.test';
import networkActivityTest from './NetworkActivity.test';
import dnsRewritesTest from './DnsRewrites.test';
import dnsServersTest from './DnsServers.test';
import vpnLaunchStateTest from './VpnLaunchState.test';

export default function testsuite() {
  localUnitTest();
  ruleEditorTest();
  networkActivityTest();
  dnsRewritesTest();
  dnsServersTest();
  vpnLaunchStateTest();
}
