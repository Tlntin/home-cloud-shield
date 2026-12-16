import { describe, expect, it } from '@ohos/hypium';
import { ConfigRedirect, DnsRewriteRule, mergeDnsRewrites } from '../main/ets/data/DnsRewrites';

export default function dnsRewritesTest() {
  describe('dnsRewrites', () => {
    it('keeps both answers after repeated imports without mutating the old list', 0, () => {
      const current: DnsRewriteRule[] = [{ domain: 'example.org', answer: '192.0.2.1' }];
      const backup: ConfigRedirect[] = [
        { host: ' EXAMPLE.org ', redirect: '192.0.2.1', enabled: true },
        { host: 'Example.org', redirect: ' 2001:db8::1 ', enabled: true }
      ];
      const merged = mergeDnsRewrites(current, backup);
      expect(current.length).assertEqual(1);
      expect(merged.length).assertEqual(2);
      expect(merged[1].domain).assertEqual('example.org');
      expect(merged[1].answer).assertEqual('2001:db8::1');
      expect(mergeDnsRewrites(merged, backup).length).assertEqual(2);
    });

    it('skips disabled and blank records and keeps distinct domains', 0, () => {
      const backup: ConfigRedirect[] = [
        { host: 'a.example', redirect: '192.0.2.1', enabled: true },
        { host: 'b.example', redirect: '192.0.2.1', enabled: true },
        { host: 'c.example', redirect: '192.0.2.1', enabled: false },
        { host: 'd.example', redirect: ' ', enabled: true },
        { host: '', redirect: '192.0.2.2', enabled: true }
      ];
      expect(mergeDnsRewrites([], backup).length).assertEqual(2);
    });
  });
}
