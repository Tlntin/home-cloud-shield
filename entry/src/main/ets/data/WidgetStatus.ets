import { VpnHeartbeat, VPN_BACKGROUND_STALE_MS } from './VpnHealth';
import { START_SETTLE_GRACE_MS } from './VpnLaunchState';

export function widgetMode(accepted: boolean, proxy: boolean): string {
  return !accepted ? 'setup' : (proxy ? 'proxy' : 'vpn');
}

// Only the VPN extension writes status.json. A configured app has no heartbeat
// until its very first start, including when the card initiates that start.
export function widgetPhase(status: VpnHeartbeat | undefined, now: number): string {
  if (!status) return 'stopped';
  const age = now - Date.parse(status.updatedAt);
  if (status.phase === 'stopped') return 'stopped';
  if (status.phase === 'error') return 'error';
  if (!Number.isFinite(age) || age < -1000) return 'unknown';
  if (status.running) return age > VPN_BACKGROUND_STALE_MS ? 'unknown' : 'running';
  if (age >= START_SETTLE_GRACE_MS) return 'unknown';
  if (status.phase === 'starting' || status.phase === 'creating') return 'starting';
  return status.phase === 'stopping' ? 'stopping' : 'unknown';
}

export function widgetSessionMatches(status: VpnHeartbeat | undefined, session: string): boolean {
  return status ? !!status.sessionId && status.sessionId === session : session === '';
}

export function commandResult(status: VpnHeartbeat | undefined, previous: string, start: boolean): boolean | undefined {
  if (!status?.sessionId) return undefined;
  const same = previous === status.sessionId;
  if (start && same) return undefined;
  if (!start && !same) return false;
  if (status.phase === 'error') return false;
  if (start && status.phase === 'running' && status.running) return true;
  if (status.phase === 'stopped') return !start;
  return undefined;
}
