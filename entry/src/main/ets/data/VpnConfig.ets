import { Want } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { AppSplitEntry, AppSplitFile, HTTPS_ALL_HOSTS, parseAppSplitDnsAllowlist } from './AppSplit';
import { DnsRewriteRule } from './DnsRewrites';
import { ResolverName } from './DnsServers';
import { ruleLineText } from './DnsRuleComposer';
import { subscriptionCacheName } from './SubscriptionCache';

export const VPN_BUNDLE_NAME = 'com.tlntin.home_cloud_shield';
export const VPN_MODULE_NAME = 'entry';
export const VPN_ABILITY_NAME = 'MyVpnExtAbility';
export type LangCode = 'zhHans' | 'en' | 'zhHant';

export interface RuleProfile {
  id: string;
  name: string;
  content: string;
  enabled: boolean;
  updatedAt: number;
  builtIn?: boolean;
}

// An online filter shared by both DNS engines.
export interface FilterSubscription {
  id: number;
  name: string;
  url: string;
  enabled: boolean;
  // Local download/validation status. The app fetches each enabled list, validates
  // it looks like a rule list, and caches it on disk: 'ok' (downloaded + valid),
  // 'failed' (unreachable or not a rule list — force-disabled), 'loading', or
  // undefined (not fetched yet). `lines` is the cached rule-line count.
  state?: string;
  lines?: number;
  err?: string;
}

// Full-mode AdGuardHome advanced DNS settings.
export interface AdvancedDnsConfig {
  blockingMode: string;   // default | nxdomain | refused | null_ip
  upstreamMode: string;   // load_balance | parallel | fastest_addr | sequential
  enableDnssec: boolean;
  cacheEnabled: boolean;
  cacheSizeMb: number;
  cacheOptimistic: boolean;
  ratelimit: number;      // 0 = unlimited
}

export interface PersistState {
  // Read only to remove generated service rules from older installations.
  blockedServiceIds?: string[];
  configSyncEnabled?: boolean;
  configSyncDeviceId?: string;
  keepAliveEnabled?: boolean;
  audioKeepAliveEnabled?: boolean;
  locationKeepAliveEnabled?: boolean;
  dataTransferKeepAliveEnabled?: boolean;
  autoStartFilterEnabled?: boolean;
  persistentNotificationEnabled?: boolean;
  notificationRefreshSeconds?: number;
  language?: LangCode;
  themeMode?: number;
  paletteId?: string;
  ruleProfiles?: RuleProfile[];
  dnsCacheTtlSeconds?: number;
  blockAaaa?: boolean;
  blockIpv6Connections?: boolean;
  upstreamDnsIp?: string;
  savedResolvers?: string[];
  resolverNames?: ResolverName[];
  autoSortResolvers?: boolean;
  probeOnNetworkChange?: boolean;
  upstreamAutoEnabled?: boolean;
  logRetentionDays?: number;
  logMaxSizeMb?: number;
  logRetentionDefaultsApplied?: boolean;
  clearDnsLogOnStart?: boolean;
  clearDebugLogOnStart?: boolean;
  fullModeEnabled?: boolean;
  proxyModeEnabled?: boolean;
  dnsProxyPort?: string;
  aghHttpPort?: string;
  aghWebEnabled?: boolean;
  filterSubscriptions?: FilterSubscription[];
  dnsRewrites?: DnsRewriteRule[];
  advancedDns?: AdvancedDnsConfig;
  disclaimerAccepted?: boolean;
  appSplitMode?: string;
  appSplitList?: AppSplitEntry[];
  appSplitDnsAllowlistEnabled?: boolean;
  appSplitDnsAllowlist?: string;
  appTunnelEnabled?: boolean;
  appTunnelRules?: string;
  httpsPathsEnabled?: boolean;
  httpsPaths?: string;
}

export function mergedRules(profiles: RuleProfile[], runtime: boolean): string {
  const chunks: string[] = [];
  let customStarted = false;
  profiles.forEach((profile: RuleProfile) => {
    if (!profile.enabled) {
      return;
    }
    let normalized = profile.content.replace(/\r\n?/g, '\n').trim();
    if (runtime && normalized.includes('! hcs:disabled ')) {
      normalized = normalized.split('\n').filter((line: string) => ruleLineText(line) === line.trim()).join('\n').trim();
    }
    if (normalized.length > 0) {
      if (runtime && profile.builtIn && !customStarted) {
        chunks.push('! hcs:custom');
        customStarted = true;
      }
      // A comment in an imported list must never elevate its priority.
      chunks.push(runtime ? normalized.replace(/^[^\S\n]*! hcs:(?:custom[^\S\n]*|subs[^\n]*)$/gm, '') : normalized);
    }
  });
  return chunks.join('\n\n');
}

export function runtimeRules(text: string, full: boolean, subscriptions: FilterSubscription[], dir: string): string {
  if (!full) {
    const files = new Set<string>();
    for (const sub of subscriptions) {
      if (sub.enabled && sub.state !== 'failed' && cached(dir, sub.url)) {
        files.add(subscriptionCacheName(sub.url));
      }
    }
    if (files.size > 0) {
      text = '! hcs:subs ' + Array.from(files).join(' ') + '\n' + text;
    }
  }
  return text;
}

function cached(dir: string, url: string): boolean {
  try { return fileIo.statSync(dir + '/' + subscriptionCacheName(url)).size > 0; } catch (_) { return false; }
}

export function upstreamText(state: PersistState): string {
  const manual = (state.upstreamDnsIp ?? '').trim();
  return state.upstreamAutoEnabled ? '__AUTO__\n' + manual : manual;
}

function enabledBundles(state: PersistState): string[] {
  return (state.appSplitList ?? []).filter((e: AppSplitEntry) => e.enabled).map((e: AppSplitEntry) => e.bundle);
}

export function splitText(state: PersistState, tunnel: boolean): string {
  const cfg: AppSplitFile = { mode: state.appSplitMode ?? 'off', bundles: enabledBundles(state) };
  if (cfg.mode === 'only' && cfg.bundles.length > 0 && state.appSplitDnsAllowlistEnabled) {
    cfg.dnsAllowlist = parseAppSplitDnsAllowlist(state.appSplitDnsAllowlist ?? '');
  }
  if (cfg.mode === 'only' && cfg.bundles.length > 0 && state.appTunnelEnabled && tunnel) {
    cfg.tunnelRules = state.appTunnelRules;
    if (state.httpsPathsEnabled) {
      cfg.httpsPaths = (state.httpsPaths ?? '').trim() || HTTPS_ALL_HOSTS;
    }
  }
  return JSON.stringify(cfg);
}

// The extension resolves its own private file paths, also after a permission dialog.
export function vpnWant(state: PersistState): Want {
  const port = parseInt(state.aghHttpPort ?? '', 10);
  return {
    deviceId: '',
    bundleName: VPN_BUNDLE_NAME,
    moduleName: VPN_MODULE_NAME,
    abilityName: VPN_ABILITY_NAME,
    parameters: {
      blockAaaa: state.blockAaaa ?? false,
      blockIpv6Connections: state.blockIpv6Connections ?? false,
      dnsCacheTtlSeconds: state.dnsCacheTtlSeconds ?? 3600,
      logRetentionDays: state.logRetentionDays ?? 7,
      logMaxSizeMb: state.logMaxSizeMb ?? 20,
      clearDnsLogOnStart: state.clearDnsLogOnStart ?? false,
      clearDebugLogOnStart: state.clearDebugLogOnStart ?? false,
      filterMode: state.fullModeEnabled ? 'full' : 'lightweight',
      // Exclude lists that failed to download/validate — the full engine should
      // not try to fetch a URL we already know is broken or not a rule list.
      aghFiltersJson: JSON.stringify(
        (state.filterSubscriptions ?? []).filter((s: FilterSubscription) => s.state !== 'failed')),
      aghRewritesJson: JSON.stringify(state.dnsRewrites),
      aghAdvancedJson: JSON.stringify(state.advancedDns),
      aghHttpPort: port >= 1024 && port <= 65535 ? port : 3000,
      aghWebEnabled: state.aghWebEnabled ?? false,
      appSplitMode: state.appSplitMode ?? 'off',
      appSplitBundles: JSON.stringify(enabledBundles(state)),
    },
  };
}
