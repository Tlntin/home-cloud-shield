import { describe, expect, it } from '@ohos/hypium';
import { formatTraffic, readNetworkActivity, requestPageCount, requestPageIndex, sortRequests,
  trafficTotal } from '../main/ets/data/HTTPSActivity';
import { deviceAppChoices, sharedBundleName } from '../main/ets/data/AppSplit';

export default function networkActivityTest() {
  describe('networkActivity', () => {
    const time = '2026-12-13T01:00:00.000Z';
    const get = '\tHTTPS\tallowed\t192.0.2.1:443\tGET example.org/feed';
    const first = time + get;
    const last = '2026-12-13T01:00:01.000Z' + get + '\t1024';
    it('keeps historical decisions and rule text separate even beyond 60 later allows', 0, () => {
      const rule = '|https://example.org/feed|';
      const rows = [first.replace('allowed', 'blocked') + '\t0\t' + rule, first, first + '\t10\t@@' + rule];
      for (let n = 0; n < 120; n++) {
        rows.push(last + '\t-');
      }
      const entries = readNetworkActivity(rows, 0, rows.length);
      expect(entries.length).assertEqual(123);
      expect(entries[122].blocked).assertEqual(true);
      expect(entries[122].rule).assertEqual(rule);
      expect(entries[121].rule).assertEqual('');
      expect(entries[120].rule).assertEqual('@@' + rule);
      expect(entries[0].rule).assertEqual('-');
      expect(sortRequests(entries, 'count').length).assertEqual(4);
      expect(readNetworkActivity([first + '\t-\t-', first + '\tbad\t-'], 0, 2).length).assertEqual(1);
    });

    it('orders by request start even when responses finish out of order', 0, () => {
      const rows = [last, first, first];
      const recent = readNetworkActivity(rows, 0, 3);
      expect(recent[0].bytes).assertEqual(1024);
      expect(recent[1].key === recent[2].key).assertEqual(false);
      expect(trafficTotal(recent)).assertEqual('≥ 1 KB');
      expect(readNetworkActivity(rows, Date.parse(time) + 1, 60).length).assertEqual(1);
      expect(readNetworkActivity(rows, 0, 1)[0].bytes).assertEqual(1024);
    });

    it('sorts bytes without mutating time order and groups only identical decisions', 0, () => {
      const rows = [first + '\t2048', last, first.replace('GET ', 'POST ') + '\t40',
        first.replace('allowed', 'blocked') + '\t0', first + '\t-7', first + '?test=1\t500'];
      const entries = readNetworkActivity(rows, 0, 60);
      expect(entries.length).assertEqual(4);
      expect(sortRequests(entries, 'traffic')[0].bytes).assertEqual(2048);
      const groups = sortRequests(entries, 'count');
      expect(groups.length).assertEqual(3);
      expect(groups[0].count).assertEqual(2);
      expect(groups[0].bytes).assertEqual(3072);
      expect(entries[0].bytes).assertEqual(1024);
      expect(entries[0].count).assertEqual(1);
      expect(formatTraffic(0)).assertEqual('0 B');
      expect(formatTraffic(-1)).assertEqual('—');
      expect(formatTraffic(1572864)).assertEqual('1.5 MB');
      expect(formatTraffic(1320702444)).assertEqual('1.23 GB');
    });

    it('clamps shared DNS and HTTP pages at boundaries and after clearing or grouping', 0, () => {
      expect(requestPageCount(0)).assertEqual(1);
      expect(requestPageCount(100)).assertEqual(1);
      expect(requestPageCount(101)).assertEqual(2);
      expect(requestPageCount(237)).assertEqual(3);
      expect(requestPageIndex(-1, 237)).assertEqual(0);
      expect(requestPageIndex(2, 237)).assertEqual(2);
      expect(requestPageIndex(2, 200)).assertEqual(1);
      expect(requestPageIndex(2, 0)).assertEqual(0);
    });

    it('extracts a shared bundle and imports unique apps without selecting them', 0, () => {
      const link = 'https://appgallery.huawei.com/app/detail?id=com.example.player&channelId=SHARE';
      expect(sharedBundleName('Music ' + link)).assertEqual('com.example.player');
      expect(sharedBundleName('com.example.app')).assertEqual('com.example.app');
      const apps = deviceAppChoices('[{"bundleName":"com.example.one","label":"Music"},' +
        '{"bundleName":"com.example.one"},{"bundleName":"invalid"},{"bundleName":"com.example.self"}]',
        'com.example.self');
      expect(apps.length).assertEqual(1);
      expect(apps[0].enabled).assertEqual(false);
      expect(apps[0].name).assertEqual('Music');
    });
  });
}
