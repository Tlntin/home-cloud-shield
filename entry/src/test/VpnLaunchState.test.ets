import { describe, expect, it } from '@ohos/hypium';
import { VpnLaunchState } from '../main/ets/data/VpnLaunchState';

export default function vpnLaunchStateTest() {
  describe('vpnLaunchState', () => {
    it('a late permission probe cannot stop a newer start', 0, () => {
      const state = new VpnLaunchState();
      const probe = state.claim();
      const start = state.claim();
      expect(state.owns(probe)).assertFalse();
      expect(state.owns(start)).assertTrue();
    });

    it('keeps the startup timestamp until the extension reports status', 0, async () => {
      const state = new VpnLaunchState();
      const request = Promise.resolve();
      state.trackStart(request);
      const stamp = state.requestedAt;
      expect(stamp > 0 && state.pendingStart === request).assertTrue();
      await request;
      expect(state.pendingStart === undefined).assertTrue();
      expect(state.requestedAt).assertEqual(stamp);
    });

    it('an older completion cannot clear a newer request', 0, async () => {
      const state = new VpnLaunchState();
      const previous = Promise.resolve();
      const current = previous.then(() => {});
      state.trackStart(previous);
      state.trackStart(current);
      await previous;
      expect(state.pendingStart === current).assertTrue();
      await current;
      expect(state.pendingStart === undefined).assertTrue();
    });

    it('keeps an issued probe stop visible to the next page until it settles', 0, async () => {
      const state = new VpnLaunchState();
      const stop = Promise.resolve();
      const cleanup = state.trackProbeStop(stop);
      state.claim();
      expect(state.probeStop === stop).assertTrue();
      await cleanup;
      expect(state.probeStop === undefined).assertTrue();
    });

    it('releases both pending requests on system errors', 0, async () => {
      const state = new VpnLaunchState();
      const failed = Promise.reject<void>(new Error('denied'));
      state.trackStart(failed);
      let rejected = false;
      try {
        await state.trackProbeStop(failed);
      } catch (_) {
        rejected = true;
      }
      expect(rejected && state.pendingStart === undefined && state.probeStop === undefined).assertTrue();
    });
  });
}
