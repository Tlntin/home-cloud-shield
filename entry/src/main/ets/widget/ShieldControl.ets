import { common } from '@kit.AbilityKit';
import { rpc } from '@kit.IPCKit';
import { vpnExtension } from '@kit.NetworkKit';
import vpnclientbridge from 'libvpnclientbridge.so';
import { widgetMode, widgetPhase, widgetSessionMatches, commandResult } from '../data/WidgetStatus';
import { VPN_BACKGROUND_CHECK_MS } from '../data/VpnHealth';
import { filterKeepAlive } from '../data/FilterKeepAlive';
import { mergedRules, PersistState, runtimeRules, splitText, upstreamText, vpnWant } from '../data/VpnConfig';
import { START_SETTLE_GRACE_MS, vpnLaunch, waitForVpnRequest } from '../data/VpnLaunchState';
import { heartbeat, instance, readText, refreshWidgets, widgetData, writeFile } from './ShieldState';

class Reply implements rpc.Parcelable {
  marshalling(out: rpc.MessageSequence): boolean {
    try { out.writeInt(0); return true; } catch (_) { return false; }
  }

  unmarshalling(input: rpc.MessageSequence): boolean {
    try { input.readInt(); return true; } catch (_) { return false; }
  }
}

interface ControlRequest {
  formId: string;
  session: string;
  token: string;
  command: string;
}

interface PageControl {
  ready: () => boolean;
  change: (starting: boolean, pending: boolean, success: boolean) => void;
}

let page: PageControl | undefined;
let inFlight = false;
let starting = false;
let stoppedByCard = false;
let confirmedSession = '';
let healthTimer = -1;

// A UI opened after a successful background call can recognize its session
// before the extension has written its first foreground heartbeat.
export function isCardSession(id?: string): boolean {
  return confirmedSession.length > 0 && confirmedSession === id;
}

// With no Index page, release the continuous task after an external VPN stop.
// Once the user opens the app, the page's existing watchdog takes over.
function monitorCardStart(dir: string): void {
  if (page || healthTimer >= 0 || filterKeepAlive.continuousTaskId < 0) return;
  healthTimer = setInterval(() => {
    if (inFlight) return;
    const status = heartbeat(dir);
    if (status && !page && filterKeepAlive.continuousTaskId >= 0) {
      const phase = widgetPhase(status, Date.now());
      if (phase === 'running' || phase === 'starting') return;
      if (phase === 'unknown' && vpnclientbridge.processState(status.extensionPid ?? -1) !== 0) {
        refreshWidgets(dir);
        return;
      }
    }
    clearInterval(healthTimer);
    healthTimer = -1;
    if (!page && status && filterKeepAlive.continuousTaskId >= 0) {
      void filterKeepAlive.stop(false);
      refreshWidgets(dir);
    }
  }, VPN_BACKGROUND_CHECK_MS);
}

export function attachControl(view?: PageControl): boolean {
  page = view;
  if (view && healthTimer >= 0) {
    clearInterval(healthTimer);
    healthTimer = -1;
  }
  if (view && inFlight) view.change(starting, true, false);
  return inFlight || stoppedByCard;
}

export function clearCardStop(): void {
  stoppedByCard = false;
}

export function updateWidgetMode(dir: string, accepted: boolean, proxy: boolean): void {
  const path = dir + '/vpn/widget_mode';
  const mode = widgetMode(accepted, proxy);
  if (readText(path) === mode) return;
  try {
    writeFile(path, mode);
    refreshWidgets(dir);
  } catch (_) { console.warn('ShieldWidget: mode unavailable'); }
}

function prepare(dir: string, settings: PersistState): void {
  const path = dir + '/vpn/';
  if (!settings.ruleProfiles || !settings.filterSubscriptions || !settings.appSplitList ||
    typeof settings.upstreamDnsIp !== 'string') throw new Error('Incomplete settings');
  const rules = runtimeRules(mergedRules(settings.ruleProfiles, true), !!settings.fullModeEnabled,
    settings.filterSubscriptions, path + 'subs');
  writeFile(path + 'filters.txt', rules);
  writeFile(path + 'upstream.txt', upstreamText(settings));
  writeFile(path + 'app_split.json', splitText(settings, vpnclientbridge.appTunnelAvailable()));
  const counts = widgetData(dir);
  writeFile(path + 'notify_counts.json', JSON.stringify({
    previousSession: counts.session, cumAllowed: counts.allowed, cumBlocked: counts.blocked, natAllowed: 0, natBlocked: 0
  }));
}

// The system can resolve start before the extension has finished creating the TUN.
// Only the new session's running heartbeat confirms a successful start.
async function settled(dir: string, session: string, start: boolean, seq: number): Promise<boolean> {
  const deadline = Date.now() + START_SETTLE_GRACE_MS;
  while (vpnLaunch.owns(seq) && Date.now() < deadline) {
    const status = heartbeat(dir);
    const result = commandResult(status, session, start);
    if (result !== undefined) {
      if (result) confirmedSession = start ? (status?.sessionId ?? '') : '';
      return result;
    }
    await new Promise<void>((resolve) => setTimeout(resolve, 250));
  }
  return false;
}

async function control(context: common.UIAbilityContext, request: ControlRequest): Promise<void> {
  const dir = context.filesDir;
  if (!request || typeof request.formId !== 'string' || typeof request.token !== 'string' ||
    typeof request.session !== 'string') return;
  const path = instance(dir, request.formId);
  if (!path || !request.token || readText(path).slice(2) !== request.token || inFlight) return;
  if (request.command === 'refresh') {
    refreshWidgets(dir);
    return;
  }
  if (request.command !== 'start' && request.command !== 'stop') return;
  if (vpnLaunch.pendingStart || vpnLaunch.pendingStop) {
    // A system request may outlive the timeout. Do not reset the error to
    // "stopped" or enqueue another request while authorization is unresolved.
    refreshWidgets(dir, vpnLaunch.pendingStart && vpnLaunch.requestedAt === 0 ? 'error' : '');
    return;
  }
  if ((page && !page.ready()) || Date.now() - vpnLaunch.requestedAt < START_SETTLE_GRACE_MS) {
    refreshWidgets(dir);
    return;
  }
  const current = heartbeat(dir);
  if (!widgetSessionMatches(current, request.session)) {
    refreshWidgets(dir);
    return;
  }
  let phase = widgetPhase(current, Date.now());
  if (current?.extensionPid && (phase === 'running' || phase === 'unknown' || phase === 'error')) {
    const live: number = vpnclientbridge.processState(current.extensionPid);
    if (live === 0) phase = 'stopped';
    else if (live === 1 && current.running) phase = 'running';
  }
  const start = request.command === 'start';
  if (start && phase === 'error' && current?.teardownComplete && !current.running) phase = 'stopped';
  if (phase !== (start ? 'stopped' : 'running')) {
    refreshWidgets(dir, phase === 'unknown' ? 'error' : phase);
    return;
  }
  const settings = JSON.parse(readText(dir + '/vpn/ui_state.json')) as PersistState;
  if (!settings.disclaimerAccepted || settings.proxyModeEnabled) {
    updateWidgetMode(dir, !!settings.disclaimerAccepted, !!settings.proxyModeEnabled);
    return;
  }
  inFlight = true;
  starting = start;
  console.info('ShieldWidget: ' + request.command + ' requested');
  const seq = vpnLaunch.claim();
  let success = false;
  page?.change(start, true, false);
  refreshWidgets(dir, start ? 'starting' : 'stopping');
  try {
    const want = vpnWant(settings);
    if (start) {
      prepare(dir, settings);
      const pending = vpnExtension.startVpnExtensionAbility(want);
      vpnLaunch.trackStart(pending);
      if (!(await waitForVpnRequest(pending))) {
        // A delayed system grant can arrive after the desktop timeout.
        pending.then(async () => {
          if (!vpnLaunch.owns(seq)) return;
          const running = await settled(dir, request.session, true, seq);
          if (!vpnLaunch.owns(seq)) return;
          if (running) {
            stoppedByCard = false;
            await filterKeepAlive.start(context, settings);
            if (!vpnLaunch.owns(seq)) return;
            monitorCardStart(dir);
            page?.change(true, false, true);
          }
          refreshWidgets(dir);
        }).catch(() => {});
        return;
      }
      if (!vpnLaunch.owns(seq)) return;
      await filterKeepAlive.start(context, settings);
    } else {
      const stop = vpnLaunch.trackStop(vpnExtension.stopVpnExtensionAbility(want), true);
      if (!(await waitForVpnRequest(stop))) {
        stop.then(async () => {
          if (!vpnLaunch.owns(seq)) return;
          const stopped = await settled(dir, request.session, false, seq);
          if (!vpnLaunch.owns(seq)) return;
          if (stopped) {
            stoppedByCard = true;
            await filterKeepAlive.stop(false);
            if (!vpnLaunch.owns(seq)) return;
            page?.change(false, false, true);
          }
          refreshWidgets(dir);
        }).catch(() => {});
        return;
      }
    }
    success = await settled(dir, request.session, start, seq);
    if (!vpnLaunch.owns(seq)) return;
    if (success) {
      stoppedByCard = !start;
      if (start) monitorCardStart(dir);
      else await filterKeepAlive.stop(false);
    }
    if (!success && start && vpnLaunch.owns(seq)) await filterKeepAlive.stop(false);
  } finally {
    console.info('ShieldWidget: ' + request.command + (success ? ' confirmed' : ' unconfirmed'));
    inFlight = false;
    if (vpnLaunch.owns(seq)) {
      vpnLaunch.requestedAt = 0;
      page?.change(start, false, success);
      refreshWidgets(dir, success ? '' : 'error');
    }
  }
}

export function handleShieldCall(context: common.UIAbilityContext, message: rpc.MessageSequence): rpc.Parcelable {
  try {
    const request = JSON.parse(message.readString()) as ControlRequest;
    control(context, request).catch(() => {
      console.warn('ShieldWidget: VPN request failed');
      refreshWidgets(context.filesDir, 'error');
    });
  } catch (_) { /* Ignore malformed calls. */ }
  return new Reply();
}
