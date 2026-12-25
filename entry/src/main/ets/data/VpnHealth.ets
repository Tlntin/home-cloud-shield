export const VPN_BACKGROUND_CHECK_MS = 60000;
// The extension normally writes once every 30 s when the UI is hidden.
export const VPN_BACKGROUND_STALE_MS = 75000;

export interface UnderlyingNetwork {
  dns: string[];
  netId: number;
  ipv4Only: boolean;
}

// Destroying the previous tunnel can briefly hide the default network or
// just its DNS. Never borrow DNS from a known different network.
export function networkForVpnCreation(current: UnderlyingNetwork, observed?: UnderlyingNetwork): UnderlyingNetwork {
  if (!observed || observed.netId === 0) {
    return current;
  }
  if (current.netId === 0) {
    return observed;
  }
  if (current.netId === observed.netId && current.dns.length === 0 && observed.dns.length > 0) {
    return { netId: current.netId, dns: observed.dns, ipv4Only: current.ipv4Only };
  }
  return current;
}

// Deadlines from the handover, not delays from the previous read. A slow
// system call or a suspended timer must not trigger a burst of catch-up reads.
export const NETWORK_SETTLE_MS = 1500;
const DNS_RETRY_AT_MS: number[] = [3000, 6000, 12000, 20000, 30000, 45000, 60000];

export class DnsRecovery {
  private startedMs: number = -1;
  // Keep the network ID after expiry so repeated empty notifications cannot
  // start another minute of polling. A later DNS notification still wakes us.
  private missingNetId: number = -1;

  get missing(): boolean {
    return this.missingNetId >= 0;
  }

  onChange(now: number, propertyNetId: number = -1, wake: boolean = false): number {
    const propertiesWhileWaiting = propertyNetId >= 0 && this.missing;
    if (propertiesWhileWaiting && this.missingNetId === propertyNetId) {
      return wake ? 0 : -1;
    }
    this.startedMs = now;
    this.missingNetId = -1;
    return propertiesWhileWaiting && wake ? 0 : NETWORK_SETTLE_MS;
  }

  afterRead(now: number, network: UnderlyingNetwork): number {
    if (network.dns.length > 0) {
      this.missingNetId = -1;
      return -1;
    }
    this.missingNetId = network.netId;
    const elapsedMs = now - this.startedMs;
    for (const due of DNS_RETRY_AT_MS) {
      if (due > elapsedMs) {
        return due - elapsedMs;
      }
    }
    return -1;
  }
}

export interface VpnHeartbeat {
  sessionId?: string;
  phase: string;
  running: boolean;
  updatedAt: string;
  extensionPid?: number;
  exitReason?: string;
  teardownComplete?: boolean;
}

// A replacement can reuse the same process. Only the session that published
// the current heartbeat may finish its asynchronous teardown in status.json.
export function ownsVpnStatus(raw: string, sessionId: string): boolean {
  if (!sessionId) {
    return false;
  }
  try {
    return (JSON.parse(raw) as VpnHeartbeat).sessionId === sessionId;
  } catch (_) {
    return false;
  }
}

// An API success can be delivered after this extension has already stopped.
// A previous session's stop record must not veto a new grant.
export function vpnStoppedSince(raw: string, issuedAt: number): boolean {
  if (raw.length === 0) {
    return false;
  }
  try {
    const snapshot = JSON.parse(raw) as VpnHeartbeat;
    return Date.parse(snapshot.updatedAt) >= issuedAt && !snapshot.running &&
      (snapshot.phase === 'stopped' || snapshot.phase === 'stopping' ||
        (snapshot.phase === 'error' && snapshot.exitReason === 'setup_error'));
  } catch (_) {
    return false;
  }
}

// A missed heartbeat alone cannot distinguish a suspended extension from a
// dead one. Never stop a live process to "fix" a delayed timer.
export function vpnHealth(snapshot: VpnHeartbeat, stale: boolean, processState: number): string {
  if (!Number.isFinite(Date.parse(snapshot.updatedAt))) {
    return 'unknown';
  }
  if (snapshot.phase === 'stopped' || snapshot.phase === 'stopping' || snapshot.exitReason === 'lifecycle_stop') {
    return 'stopped';
  }
  if (snapshot.phase === 'error' && !snapshot.running) {
    if (snapshot.exitReason === 'setup_error' && (snapshot.teardownComplete || processState === 0)) {
      return 'setup_error';
    }
    if ((snapshot.exitReason === 'app_tunnel_exited' || snapshot.exitReason === 'reconfigure_error') &&
      ((snapshot.teardownComplete && processState === 1) || processState === 0)) {
      return snapshot.exitReason;
    }
    return 'unknown';
  }
  if (snapshot.phase !== 'running' && snapshot.phase !== 'creating' && snapshot.phase !== 'starting') {
    return 'unknown';
  }
  if (!stale) {
    return snapshot.running && snapshot.phase === 'running' ? 'healthy' : 'pending';
  }
  if (processState === 0) {
    return 'process_gone';
  }
  return processState === 1 ? 'heartbeat_stalled' : 'unknown';
}

export function recoverableVpnFailure(reason: string): boolean {
  return reason === 'process_gone' || reason === 'app_tunnel_exited' || reason === 'reconfigure_error';
}
