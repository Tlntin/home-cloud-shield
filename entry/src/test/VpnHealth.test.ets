import { describe, expect, it } from '@ohos/hypium';
import { networkForVpnCreation, ownsVpnStatus, recoverableVpnFailure, shouldRecheckNetwork, UnderlyingNetwork, vpnHealth, VpnHeartbeat,
  vpnStoppedSince } from '../main/ets/data/VpnHealth';

function heartbeat(phase: string, reason: string = ''): VpnHeartbeat {
  return { phase: phase, running: phase === 'running', updatedAt: new Date().toISOString(),
    extensionPid: 1234, exitReason: reason };
}

export default function vpnHealthTest() {
  describe('vpnHealth', () => {
    it('keeps observed DNS during teardown without overwriting current IPv6 availability', 0, () => {
      const wifi: UnderlyingNetwork = { netId: 2, dns: ['192.168.0.1'], ipv4Only: true };
      const missing: UnderlyingNetwork = { netId: 2, dns: [], ipv4Only: false };
      const offline: UnderlyingNetwork = { netId: 0, dns: [], ipv4Only: false };
      const restored = networkForVpnCreation(missing, wifi);
      expect(restored.dns[0]).assertEqual(wifi.dns[0]);
      expect(restored.ipv4Only).assertFalse();
      expect(networkForVpnCreation(offline, wifi).netId).assertEqual(2);
      expect(networkForVpnCreation(missing).dns.length).assertEqual(0);
    });

    it('never overrides fresh DNS or carries it across distinct networks', 0, () => {
      const previous: UnderlyingNetwork = { netId: 2, dns: ['192.168.0.1'], ipv4Only: true };
      const next: UnderlyingNetwork = { netId: 3, dns: [], ipv4Only: true };
      const fresh: UnderlyingNetwork = { netId: 2, dns: ['192.168.0.2'], ipv4Only: true };
      expect(networkForVpnCreation(next, previous).dns.length).assertEqual(0);
      expect(networkForVpnCreation(fresh, previous).dns[0]).assertEqual(fresh.dns[0]);
    });

    it('rechecks missing DNS once without polling offline or retrying stable routes', 0, () => {
      expect(shouldRecheckNetwork('propertiesChange', false, 0)).assertTrue();
      expect(shouldRecheckNetwork('netLost', false, 0)).assertTrue();
      expect(shouldRecheckNetwork('retry', false, 0)).assertFalse();
      expect(shouldRecheckNetwork('netAvailable', false, 1)).assertFalse();
    });

    it('verifies a rebuilt tunnel once even when the first snapshot had DNS', 0, () => {
      expect(shouldRecheckNetwork('netAvailable', true, 2)).assertTrue();
      expect(shouldRecheckNetwork('retry', true, 2)).assertFalse();
      expect(shouldRecheckNetwork('retry', true, 0)).assertFalse();
    });

    it('only a stop after the request supersedes a late start grant', 0, () => {
      const stop = heartbeat('stopped');
      const stamp = Date.parse(stop.updatedAt);
      expect(vpnStoppedSince(JSON.stringify(stop), stamp)).assertTrue();
      expect(vpnStoppedSince(JSON.stringify(stop), stamp + 1)).assertFalse();
      expect(vpnStoppedSince(JSON.stringify(heartbeat('stopping')), stamp)).assertTrue();
      expect(vpnStoppedSince(JSON.stringify(heartbeat('error', 'setup_error')), stamp)).assertTrue();
      expect(vpnStoppedSince(JSON.stringify(heartbeat('error', 'app_tunnel_exited')), stamp)).assertFalse();
      expect(vpnStoppedSince(JSON.stringify(heartbeat('running')), stamp)).assertFalse();
      expect(vpnStoppedSince('{', stamp)).assertFalse();
    });

    it('ignores late teardown from an older session with the same PID', 0, () => {
      const current = heartbeat('running');
      current.sessionId = 'new';
      const raw = JSON.stringify(current);
      expect(ownsVpnStatus(raw, 'old')).assertFalse();
      expect(ownsVpnStatus(raw, 'new')).assertTrue();
      expect(ownsVpnStatus('', 'old')).assertFalse();
      expect(ownsVpnStatus('{', 'old')).assertFalse();
      expect(ownsVpnStatus(JSON.stringify(heartbeat('running')), 'old')).assertFalse();
    });

    it('requires stale status and confirmed process loss', 0, () => {
      const s = heartbeat('running');
      expect(vpnHealth(s, false, 0)).assertEqual('healthy');
      expect(vpnHealth(s, true, 0)).assertEqual('process_gone');
      expect(recoverableVpnFailure(vpnHealth(s, true, 0))).assertTrue();
      expect(vpnHealth(s, true, 1)).assertEqual('heartbeat_stalled');
      expect(recoverableVpnFailure(vpnHealth(s, true, 1))).assertFalse();
      expect(recoverableVpnFailure(vpnHealth(s, true, -1))).assertFalse();
    });
    it('does not restart over stop or incomplete shutdown', 0, () => {
      expect(recoverableVpnFailure(vpnHealth(heartbeat('stopped'), true, 0))).assertFalse();
      expect(recoverableVpnFailure(vpnHealth(heartbeat('stopping'), true, 0))).assertFalse();
      const s = heartbeat('error', 'app_tunnel_exited');
      expect(recoverableVpnFailure(vpnHealth(s, false, 1))).assertFalse();
      s.teardownComplete = true;
      expect(recoverableVpnFailure(vpnHealth(s, false, 1))).assertTrue();
      expect(recoverableVpnFailure(vpnHealth(s, false, -1))).assertFalse();
    });
    it('distinguishes a failed network rebuild from setup or permission errors', 0, () => {
      expect(recoverableVpnFailure(vpnHealth(heartbeat('error', 'reconfigure_error'), false, 0))).assertTrue();
      const failed = heartbeat('error', 'setup_error');
      expect(vpnHealth(failed, false, 1)).assertEqual('unknown');
      expect(vpnHealth(failed, false, 0)).assertEqual('setup_error');
      failed.teardownComplete = true;
      expect(vpnHealth(failed, false, 1)).assertEqual('setup_error');
      expect(recoverableVpnFailure(vpnHealth(failed, false, 1))).assertFalse();
      expect(recoverableVpnFailure(vpnHealth(heartbeat('error'), false, 0))).assertFalse();
    });
    it('ignores unreadable stamps and respects pending startup', 0, () => {
      const s = heartbeat('creating');
      expect(vpnHealth(s, false, 0)).assertEqual('pending');
      expect(vpnHealth(s, true, 0)).assertEqual('process_gone');
      s.updatedAt = '';
      expect(recoverableVpnFailure(vpnHealth(s, true, 0))).assertFalse();
    });
  });
}
