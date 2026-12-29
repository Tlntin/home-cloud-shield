import { fileIo as fs } from '@kit.CoreFileKit';
import { formBindingData, formProvider } from '@kit.FormKit';
import { util } from '@kit.ArkTS';
import { VpnHeartbeat } from '../data/VpnHealth';
import { widgetMode, widgetPhase } from '../data/WidgetStatus';

interface WidgetSettings {
  disclaimerAccepted?: boolean;
  proxyModeEnabled?: boolean;
}

interface SessionCounts {
  allowedQueries: number;
  blockedQueries: number;
}

export interface WidgetHeartbeat extends VpnHeartbeat {
  nativeStats?: SessionCounts;
}

interface Baseline {
  previousSession?: string;
  cumAllowed: number;
  cumBlocked: number;
  natAllowed: number;
  natBlocked: number;
}

export class ShieldData {
  formId: string = '';
  token: string = '';
  square: boolean = false;
  phase: string = 'setup';
  session: string = '';
  allowed: number = 0;
  blocked: number = 0;
}

export function readText(path: string): string {
  try { return fs.readTextSync(path); } catch (_) { return ''; }
}

export function writeFile(path: string, text: string): void {
  const temp = path + '.writing';
  const file = fs.openSync(temp, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
  try {
    if (text && fs.writeSync(file.fd, text) !== new util.TextEncoder().encodeInto(text).length) {
      throw new Error('Incomplete write');
    }
  } finally { fs.closeSync(file); }
  fs.renameSync(temp, path);
}

export function instance(dir: string, id: string): string {
  return /^[0-9]{1,20}$/.test(id) ? dir + '/shield_forms/' + id : '';
}

export function heartbeat(dir: string): WidgetHeartbeat | undefined {
  const path = dir + '/vpn/status.json';
  try {
    if (!fs.accessSync(path)) return undefined;
    const status = JSON.parse(fs.readTextSync(path)) as WidgetHeartbeat;
    if (status && typeof status.phase === 'string') return status;
  } catch (_) {}
  // Only an absent file means first launch. Never start over unreadable state.
  return { phase: 'unknown', running: false, updatedAt: '' };
}

export function widgetData(dir: string, override: string = ''): ShieldData {
  const data = new ShieldData();
  const status = heartbeat(dir);
  let mode = readText(dir + '/vpn/widget_mode');
  if (!mode || mode === 'setup') {
    // Existing installations may add a card before opening the upgraded app.
    try {
      const saved = JSON.parse(readText(dir + '/vpn/ui_state.json')) as WidgetSettings;
      mode = widgetMode(!!saved.disclaimerAccepted, !!saved.proxyModeEnabled);
    } catch (_) {}
  }
  data.phase = mode === 'vpn' ? (override || widgetPhase(status, Date.now())) : (mode || 'setup');
  data.session = status?.sessionId ?? '';
  try {
    const base = JSON.parse(readText(dir + '/vpn/notify_counts.json')) as Baseline;
    // A failed launch can leave the previous heartbeat on disk after rebasing.
    const stats = base.previousSession && base.previousSession === data.session ? undefined : status?.nativeStats;
    data.allowed = base.cumAllowed + Math.max(0, (stats?.allowedQueries ?? 0) - base.natAllowed);
    data.blocked = base.cumBlocked + Math.max(0, (stats?.blockedQueries ?? 0) - base.natBlocked);
  } catch (_) { /* No history yet. */ }
  return data;
}

export function bindInstance(data: ShieldData, id: string, layout: string): ShieldData {
  data.formId = id;
  data.square = layout.startsWith('2:');
  data.token = layout.slice(2);
  return data;
}

export function updateInstance(dir: string, id: string, phase: string = ''): void {
  const path = instance(dir, id);
  const layout = path ? readText(path) : '';
  if (!layout) return;
  const data = bindInstance(widgetData(dir, phase), id, layout);
  formProvider.updateForm(id, formBindingData.createFormBindingData(data)).catch(() => {
    console.warn('ShieldWidget: update failed');
  });
}

let lastPhase: string = '';
let lastPush: number = 0;

// Refresh at transitions and on the existing idle heartbeat, never per DNS query.
export function publishHeartbeat(dir: string, phase: string): void {
  const now = Date.now();
  if (phase === lastPhase && now - lastPush < 30000) return;
  lastPhase = phase;
  lastPush = now;
  refreshWidgets(dir);
}

export function refreshWidgets(dir: string, override: string = ''): void {
  try {
    for (const id of fs.listFileSync(dir + '/shield_forms')) {
      updateInstance(dir, id, override);
    }
  } catch (_) { /* No cards installed. */ }
}
