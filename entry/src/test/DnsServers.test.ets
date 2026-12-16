import { describe, expect, it } from '@ohos/hypium';
import { advancedResolver, DEFAULT_RESOLVER, dnsCards, DnsServer, effectiveResolvers, moveResolverUp,
  plainResolver, probeBootstrap, probeTargets, rankResolvers, resolverList } from '../main/ets/data/DnsServers';

export default function dnsServersTest() {
  describe('dnsServers', () => {
    it('probes only eligible active servers and uses the engine bootstrap fallback', 0, () => {
      const raw = 'tls://dns.example\n[/home.lan/]192.168.1.1\n2001:db8::1';
      expect(probeTargets(raw, true).join(',')).assertEqual('tls://dns.example,2001:db8::1');
      expect(probeTargets(raw, false).join(',')).assertEqual('2001:db8::1');
      expect(probeBootstrap(raw)).assertEqual('2001:db8::1');
      expect(probeBootstrap('quic://dns.example')).assertEqual(DEFAULT_RESOLVER);
      expect(probeTargets('', false)[0]).assertEqual(DEFAULT_RESOLVER);
      expect(rankResolvers('', false, []).length).assertEqual(0);
    });

    it('orders by median, keeps ties stable and leaves unrelated slots alone', 0, () => {
      const raw = '1.1.1.1,tls://dns.example,2.2.2.2,3.3.3.3,4.4.4.4';
      const ranked = rankResolvers(raw, false, [
        {value: '1.1.1.1', ms: -1}, {value: '3.3.3.3', ms: 25},
        {value: '2.2.2.2', ms: 25}, {value: '4.4.4.4', ms: 10}
      ]);
      expect(ranked.join(',')).assertEqual('4.4.4.4,tls://dns.example,2.2.2.2,3.3.3.3,1.1.1.1');
      expect(rankResolvers(raw, true, [{value: '4.4.4.4', ms: 1}]).join(',')).assertEqual(raw);
      const mixed = '1.1.1.1,[/home.lan/]192.168.1.1,quic://dns.example';
      expect(rankResolvers(mixed, true, [{value: '1.1.1.1', ms: 51}, {value: 'quic://dns.example', ms: 18}])
        .join(',')).assertEqual('quic://dns.example,[/home.lan/]192.168.1.1,1.1.1.1');
    });
    it('keeps full-only entries while reordering the lite fallback list', 0, () => {
      const input = resolverList('1.1.1.1\ntls://dns.example\n2001:db8::1,1.1.1.1');
      const moved = moveResolverUp(input, '2001:db8::1', false);
      expect(input[0]).assertEqual('1.1.1.1');
      const legacy = ['1.1.1.1', 'bad://', 'tls://dns.example'];
      expect(moveResolverUp(legacy, 'tls://dns.example', true)[0]).assertEqual('tls://dns.example');
      expect(moved.join(',')).assertEqual('2001:db8::1,tls://dns.example,1.1.1.1');
      expect(moveResolverUp(moved, 'tls://dns.example', true)[0]).assertEqual('tls://dns.example');
      expect(moveResolverUp(moved, 'tls://dns.example', false)[0]).assertEqual('2001:db8::1');
    });

    it('displays the effective fallback without losing the advanced selection', 0, () => {
      const raw = 'quic://dns.example';
      const lite = dnsCards(raw, [], false);
      expect(lite.every((item: DnsServer) => item.position === 0)).assertTrue();
      expect(effectiveResolvers(raw, false)[0]).assertEqual(DEFAULT_RESOLVER);
      expect(effectiveResolvers(raw, true).join(',')).assertEqual(raw);
      const full = dnsCards(raw, [], true);
      expect(full[0].position).assertEqual(1);
      expect(full[0].protocol).assertEqual('DoQ');
      expect(full[0].value).assertEqual(raw);
    });

    it('keeps disabled custom addresses and deduplicates presets', 0, () => {
      const cards = dnsCards(DEFAULT_RESOLVER, ['192.0.2.8', DEFAULT_RESOLVER], true);
      expect(cards.filter((item: DnsServer) => item.value === DEFAULT_RESOLVER).length).assertEqual(1);
      const custom = cards.find((item: DnsServer) => item.value === '192.0.2.8');
      expect(custom?.custom).assertTrue();
      expect(custom?.position).assertEqual(0);
    });

    it('keeps tap targets stable until explicit sorting or leaving the page', 0, () => {
      const order = dnsCards('', ['2001:db8::1'], false).map((item: DnsServer) => item.value);
      const first = dnsCards('223.5.5.5', [], false, order);
      expect(first[0].value).assertEqual(DEFAULT_RESOLVER);
      expect(first[1].position).assertEqual(1);
      expect(first.some((item: DnsServer) => item.value === '2001:db8::1')).assertFalse();
      const raw = '223.5.5.5\n119.29.29.29';
      const both = dnsCards(raw, [], false, order);
      expect(both[0].position).assertEqual(2);
      expect(both[1].position).assertEqual(1);
      expect(dnsCards(raw, [], false)[0].value).assertEqual('223.5.5.5');
    });

    it('applies the same selection to the cards, proxy and VPN', 0, () => {
      const raw = 'https://dns.example/dns-query\n1.1.1.1\ntls://[2001:db8::1]:853\n1.1.1.1';
      expect(effectiveResolvers(raw, false).join(',')).assertEqual('1.1.1.1');
      expect(effectiveResolvers(raw, true).length).assertEqual(3);
      expect(effectiveResolvers('', true)[0]).assertEqual(DEFAULT_RESOLVER);
      expect(dnsCards('', [], true)[0].position).assertEqual(0);
      expect(advancedResolver('tls://dns.example:70000')).assertFalse();
      expect(advancedResolver('https://?')).assertFalse();
      expect(advancedResolver('999.2.3.4:53')).assertFalse();
      expect(advancedResolver('[/home.lan/]192.168.0.1')).assertTrue();
    });

    it('checks the server after a domain selector and keeps valid overrides', 0, () => {
      expect(advancedResolver('[/home.lan/]999.2.3.4')).assertFalse();
      expect(advancedResolver('[/home.lan/]tls://host:99999')).assertFalse();
      expect(advancedResolver('[/home.lan/]')).assertFalse();
      expect(advancedResolver('[/home.lan/other.lan/]https://dns.example/dns-query')).assertTrue();
      expect(advancedResolver('[//]2001:db8::1')).assertTrue();
      expect(advancedResolver('[/home.lan/]#')).assertTrue();
      expect(effectiveResolvers('[/home.lan/]999.2.3.4\n1.1.1.1', true).join(',')).assertEqual('1.1.1.1');
    });

    it('distinguishes IP literals from encrypted URLs and broken IPs', 0, () => {
      expect(plainResolver('2001:db8::abcd')).assertTrue();
      expect(plainResolver('::ffff:192.0.2.5')).assertTrue();
      expect(plainResolver('1::2::3')).assertFalse();
      expect(plainResolver('1234:abcd')).assertFalse();
      expect(plainResolver('999.2.3.4')).assertFalse();
      expect(advancedResolver('999.2.3.4')).assertFalse();
      expect(advancedResolver('https://dns.example/dns-query')).assertTrue();
      expect(advancedResolver('tls://dns.example')).assertTrue();
      expect(advancedResolver('quic://dns.example')).assertTrue();
    });
  });
}
