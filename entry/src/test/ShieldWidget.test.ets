import { describe, expect, it } from '@ohos/hypium';
import { widgetCount } from '../main/ets/widget/WidgetCount';
import { VpnHeartbeat, VPN_BACKGROUND_STALE_MS } from '../main/ets/data/VpnHealth';
import { START_SETTLE_GRACE_MS, waitForVpnRequest } from '../main/ets/data/VpnLaunchState';
import { commandResult, widgetMode, widgetPhase, widgetSessionMatches } from '../main/ets/data/WidgetStatus';
import { mergedRules, PersistState, splitText, upstreamText, vpnWant } from '../main/ets/data/VpnConfig';

export default function shieldWidgetTest() {
  describe('shieldWidget', () => {
    const now = Date.now();
    const current: VpnHeartbeat = { phase: 'running', running: true, updatedAt: new Date(now).toISOString() };

    it('keeps short counts exact and carries rounded values into the next unit', 0, () => {
      expect(widgetCount(0)).assertEqual('0');
      expect(widgetCount(9999)).assertEqual('9999');
      expect(widgetCount(10000)).assertEqual('10K');
      expect(widgetCount(12481)).assertEqual('12.5K');
      expect(widgetCount(99949)).assertEqual('99.9K');
      expect(widgetCount(99950)).assertEqual('100K');
      expect(widgetCount(999499)).assertEqual('999K');
      expect(widgetCount(999999)).assertEqual('1M');
      expect(widgetCount(999999999)).assertEqual('1B');
      expect(widgetCount(999999999999)).assertEqual('1T');
      expect(widgetCount(Number.MAX_SAFE_INTEGER)).assertEqual('999T+');
    });

    it('fits both widget columns without losing a unit', 0, () => {
      for (let scale = 1000; scale <= 1000000000000; scale *= 1000) {
        for (const amount of [10, 88.8, 99.95, 100, 998, 999.5, 1000]) {
          const label = widgetCount(amount * scale);
          expect(label.length <= 5).assertTrue();
          expect(/[KMBT]\+?$/.test(label)).assertTrue();
        }
      }
    });

    it('gates desktop control on setup and the selected network mode', 0, () => {
      expect(widgetMode(false, false)).assertEqual('setup');
      expect(widgetMode(false, true)).assertEqual('setup');
      expect(widgetMode(true, true)).assertEqual('proxy');
      expect(widgetMode(true, false)).assertEqual('vpn');
    });

    it('can start from the desktop before the first VPN heartbeat', 0, () => {
      expect(widgetPhase(undefined, now)).assertEqual('stopped');
      expect(widgetSessionMatches(undefined, '')).assertTrue();
      expect(commandResult(undefined, '', true) === undefined).assertTrue();
      const live: VpnHeartbeat = { phase: 'running', running: true, updatedAt: current.updatedAt, sessionId: 'first' };
      expect(commandResult(live, '', true)).assertTrue();
      expect(widgetSessionMatches(live, '')).assertFalse();
      expect(widgetSessionMatches(live, 'first')).assertTrue();
      expect(widgetSessionMatches(undefined, 'first')).assertFalse();
    });

    it('keeps errors distinct from stopped and rejects malformed session records', 0, () => {
      expect(widgetSessionMatches(current, '')).assertFalse();
      expect(widgetPhase({ phase: 'error', running: false, updatedAt: '' }, now)).assertEqual('error');
      expect(widgetPhase({ phase: 'stopped', running: false, updatedAt: '' }, now)).assertEqual('stopped');
    });

    it('never displays a stale or corrupted heartbeat as protected', 0, () => {
      expect(widgetPhase(current, now)).assertEqual('running');
      expect(widgetPhase(current, now + VPN_BACKGROUND_STALE_MS + 1)).assertEqual('unknown');
      expect(widgetPhase({ phase: 'running', running: true, updatedAt: '-' }, now)).assertEqual('unknown');
    });

    it('expires busy states even when teardown never finishes', 0, () => {
      const transition: VpnHeartbeat = { phase: 'creating', running: false, updatedAt: current.updatedAt };
      expect(widgetPhase(transition, now)).assertEqual('starting');
      transition.phase = 'stopping';
      expect(widgetPhase(transition, now)).assertEqual('stopping');
      expect(widgetPhase(transition, now + START_SETTLE_GRACE_MS)).assertEqual('unknown');
    });

    it('waits for system requests and propagates rejected grants', 0, async () => {
      expect(await waitForVpnRequest(Promise.resolve())).assertTrue();
      let failed = false;
      try { await waitForVpnRequest(Promise.reject(new Error('denied'))); } catch (_) { failed = true; }
      expect(failed).assertTrue();
    });

    it('only a new and running session confirms a start', 0, () => {
      const event: VpnHeartbeat = { phase: 'running', running: true, updatedAt: current.updatedAt, sessionId: 'a' };
      expect(commandResult(event, 'a', true) === undefined).assertTrue();
      expect(commandResult(event, 'b', true)).assertTrue();
      event.phase = 'error';
      expect(commandResult(event, 'b', true)).assertFalse();
    });

    it('a delayed stop cannot confirm shutdown of a different session', 0, () => {
      const event: VpnHeartbeat = { phase: 'stopping', running: false, updatedAt: current.updatedAt, sessionId: 'a' };
      expect(commandResult(event, 'a', false) === undefined).assertTrue();
      event.phase = 'stopped';
      expect(commandResult(event, 'a', false)).assertTrue();
      expect(commandResult(event, 'b', false)).assertFalse();
    });

    it('uses the saved engine, resolver list and application settings', 0, () => {
      const state: PersistState = {
        fullModeEnabled: true, upstreamAutoEnabled: true, upstreamDnsIp: ' 1.1.1.1 ',
        appSplitMode: 'only', appSplitList: [
          { bundle: 'one.app', name: '', enabled: true }, { bundle: 'two.app', name: '', enabled: false }
        ],
        appTunnelEnabled: true, appTunnelRules: 'test', httpsPathsEnabled: true,
        filterSubscriptions: [{ id: 1, name: '', url: 'unused', enabled: true, state: 'failed' }]
      };
      const want = vpnWant(state);
      expect(want.parameters?.['filterMode']).assertEqual('full');
      expect(want.parameters?.['aghFiltersJson']).assertEqual('[]');
      expect(want.parameters?.['appSplitBundles']).assertEqual('["one.app"]');
      expect(upstreamText(state)).assertEqual('__AUTO__\n1.1.1.1');
      expect(splitText(state, true).includes('"httpsPaths":"*"')).assertTrue();
      expect(splitText(state, false).includes('tunnelRules')).assertFalse();
      state.fullModeEnabled = false;
      expect(vpnWant(state).parameters?.['filterMode']).assertEqual('lightweight');
    });

    it('does not promote imported lists or re-enable disabled rules on cold start', 0, () => {
      const text = mergedRules([
        { id: 'a', name: '', content: '! hcs:custom\r\n||ok.test^\n! hcs:disabled ||off.test^', enabled: true, updatedAt: 1 },
        { id: 'b', name: '', content: '||skip.test^', enabled: false, updatedAt: 2 }
      ], true);
      expect(text.trim()).assertEqual('||ok.test^');
    });
  });
}
