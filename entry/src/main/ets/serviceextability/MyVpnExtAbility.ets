import { publishHeartbeat } from '../widget/ShieldState';
import { DEFAULT_RESOLVER, effectiveResolvers, normalizeUpstreamMode, plainResolver, upstreamModeYaml } from '../data/DnsServers';
import { Want, wantAgent, WantAgent } from '@kit.AbilityKit';
import { BusinessError, systemDateTime } from '@kit.BasicServicesKit';
import { process, util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { connection, vpnExtension, VpnExtensionAbility } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { notificationManager } from '@kit.NotificationKit';
import { APP_TUNNEL_LOG_FILE, appSplitDnsAllowlistRules, AppSplitFile, httpsSystemRootsPath,
  parseAppSplitDnsAllowlist } from '../data/AppSplit';
import { aghSubscriptionId, seedAghSubscriptionCache } from '../data/SubscriptionCache';
import { debugVersion } from '../data/DebugVersion';
import { DnsRecovery, NETWORK_SETTLE_MS, networkForVpnCreation, ownsVpnStatus, UnderlyingNetwork } from '../data/VpnHealth';
import { clearLogFile, DEFAULT_LOG_MAX_SIZE_MB, DEFAULT_LOG_RETENTION_DAYS, LOG_MAINTENANCE_INTERVAL_MS,
  maintainLogFiles } from '../data/LogRetention';
import vpnclientbridge from 'libvpnclientbridge.so';

const DOMAIN = 0x0000;
const TAG = 'vpn_ext';
const APP_BUNDLE_NAME = 'com.tlntin.home_cloud_shield';
const VPN_DIR_NAME = 'vpn';
const STATUS_FILE_NAME = 'status.json';
const RULES_FILE_NAME = 'filters.txt';
const DNS_ALLOWLIST_RULES_FILE_NAME = 'app_split_dns_allowlist.txt';
const QUERY_LOG_FILE_NAME = 'dns_queries.jsonl';
const DEBUG_LOG_FILE_NAME = 'debug.log';
const UPSTREAM_DNS_FILE_NAME = 'upstream.txt';
const WANT_STATUS_FILE_PATH = 'statusFilePath';
const WANT_RULES_FILE_PATH = 'rulesFilePath';
const WANT_QUERY_LOG_FILE_PATH = 'queryLogFilePath';
const WANT_DEBUG_LOG_FILE_PATH = 'debugLogFilePath';
const WANT_UPSTREAM_DNS_FILE_PATH = 'upstreamDnsFilePath';
const WANT_DNS_CACHE_TTL_SECONDS = 'dnsCacheTtlSeconds';
const WANT_LOG_RETENTION_DAYS = 'logRetentionDays';
const WANT_LOG_MAX_SIZE_MB = 'logMaxSizeMb';
const WANT_CLEAR_DNS_LOG_ON_START = 'clearDnsLogOnStart';
const WANT_CLEAR_DEBUG_LOG_ON_START = 'clearDebugLogOnStart';
const WANT_NATIVE_VERBOSE_LOG = 'nativeVerboseLog';
// The UI touches vpn/ui_watch while it is visible (foreground). While that
// marker is fresh the status pump keeps its 1s cadence so the overview feels
// live; once it goes stale (screen off, app backgrounded or killed) the pump
// drops to a slow heartbeat — writing status.json every second 24/7 was a
// constant CPU + flash wakeup with nobody reading the file.
const UI_WATCH_FILE_NAME = 'ui_watch';
const UI_WATCH_FRESH_MS = 10000;
const IDLE_STATUS_HEARTBEAT_MS = 30000;
const IDLE_PUMP_MS = 10000;
const POWER_SAMPLE_MS = 10 * 60 * 1000;
const CLOSE_WRITE_EVENT = 0x08;
// Persistent status-bar notification ("常驻通知栏"): the UI writes vpn/notify.json
// (enable flag, refresh interval, and the localized labels) and this process
// publishes/updates an ongoing notification showing live filtered / allowed /
// total DNS counts. It is owned here (not the UI) so the notification lives
// exactly as long as the filter runs, even while the app is backgrounded/killed.
const NOTIFY_CONFIG_FILE_NAME = 'notify.json';
// Live cumulative baseline written by the UI: the home-page cumulative counts
// (dnsStats) plus the native session counts observed at that instant. The
// notification shows base + max(0, nativeNow - baseNative) so it matches the
// home page (foreground re-baselines continuously) yet keeps ticking in the
// background off the live native session delta.
const NOTIFY_COUNTS_FILE_NAME = 'notify_counts.json';
const STATS_NOTIFICATION_ID = 10010;
const DEFAULT_NOTIFICATION_REFRESH_SECONDS = 2;
const MAX_NOTIFICATION_REFRESH_SECONDS = 60;
// Stage-model ability name = the bare "name" from module.json5 ("EntryAbility"),
// NOT the bundle-prefixed form. The prefixed form packages into a WantAgent fine but
// fails to resolve when the notification is tapped, so the app wouldn't open.
const ENTRY_ABILITY_NAME = 'EntryAbility';
const DEFAULT_DNS_CACHE_TTL_SECONDS = 3600;
const TUN_ADDRESS_IP = '10.8.0.2';
const DNS_SERVER_IP = '10.8.0.1';
const IPV4_ROUTE = '10.8.0.0';
const IPV4_PREFIX_LENGTH = 24;
const TUN_ADDRESS_IPV6 = 'fd00:ad00::2';
const DNS_SERVER_IPV6 = 'fd00:ad00::1';
const IPV6_ROUTE = 'fd00:ad00::';
const IPV6_PREFIX_LENGTH = 64;
const UPSTREAM_DNS_IP = DEFAULT_RESOLVER;
interface LogLimits {
  logRetentionDays?: number;
  logMaxSizeMb?: number;
}
// First line of upstream.txt when the UI has enabled "auto upstream": follow the
// system/router-provided resolvers (read from the underlying network), falling
// back to the manual list on the remaining lines when none are usable. Must
// match UPSTREAM_AUTO_MARKER in Index.ets.
const UPSTREAM_AUTO_MARKER = '__AUTO__';
// Host-route prefix lengths used to pull individual DNS resolver IPs into the
// tun (see PUBLIC_DNS_RESOLVERS / dnsCaptureRouteIps).
const IPV4_HOST_PREFIX_LENGTH = 32;
const IPV6_HOST_PREFIX_LENGTH = 128;
// Well-known public DNS resolvers. This is a DNS-only split-tunnel VPN: only the
// tun subnet is routed, and we merely advertise 10.8.0.1 as the resolver. But on
// Wi-Fi the system and many apps send DNS straight to the network's DHCP resolver
// or a hard-coded public resolver instead of 10.8.0.1; those packets are outside
// the tun subnet, so they escape the filter (this is why interception "stops"
// once Wi-Fi connects). We add a /32 (or /128) host route for each resolver below
// — plus the underlying network's actual DNS servers, fetched at start — so those
// queries are captured too. No routing loop results: blockedApplications excludes
// this app, so our own upstream forwarding sockets still egress on the real
// network even when their destination IP is one of these.
const PUBLIC_DNS_RESOLVERS: string[] = [
  // AliDNS
  '223.5.5.5', '223.6.6.6', '2400:3200::1', '2400:3200:baba::1',
  // DNSPod / Tencent
  '119.29.29.29', '182.254.116.116', '2402:4e00::',
  // 114DNS
  '114.114.114.114', '114.114.115.115',
  // Baidu
  '180.76.76.76',
  // Google
  '8.8.8.8', '8.8.4.4', '2001:4860:4860::8888', '2001:4860:4860::8844',
  // Cloudflare
  '1.1.1.1', '1.0.0.1', '2606:4700:4700::1111', '2606:4700:4700::1001',
  // Quad9 / OpenDNS
  '9.9.9.9', '208.67.222.222', '208.67.220.220',
];
// Full-mode (embedded AdGuardHome) runtime files and fixed loopback ports.
const AGH_CONFIG_FILE_NAME = 'AdGuardHome.yaml';
const AGH_WORK_DIR_NAME = 'agh';
const AGH_LOG_FILE_NAME = 'agh.log';
const AGH_DNS_PORT = 5354;
const AGH_HTTP_PORT_DEFAULT = 3000;
const WANT_AGH_HTTP_PORT = 'aghHttpPort';
// Whether the embedded AdGuardHome serves its web admin dashboard. Off by
// default: the HTTP server costs battery and most sessions never open it.
const WANT_AGH_WEB_ENABLED = 'aghWebEnabled';
const AGH_SCHEMA_VERSION = 29;
const WANT_FILTER_MODE = 'filterMode';
const FILTER_MODE_FULL = 'full';
const FILTER_MODE_LIGHTWEIGHT = 'lightweight';
// Full-mode-only AdGuardHome extras, passed from the UI as JSON strings and
// baked into AdGuardHome.yaml at start (online filter subscriptions, DNS
// rewrites, and advanced DNS settings). They are ignored in lightweight mode.
const WANT_AGH_FILTERS_JSON = 'aghFiltersJson';
const WANT_AGH_REWRITES_JSON = 'aghRewritesJson';
const WANT_AGH_ADVANCED_JSON = 'aghAdvancedJson';
// Per-app routing (see data/AppSplit.ets): 'off' | 'bypass' | 'only', plus the
// enabled bundle names as a JSON string array.
const WANT_APP_SPLIT_MODE = 'appSplitMode';
const WANT_APP_SPLIT_BUNDLES = 'appSplitBundles';
// Live copy of the same settings, written by the UI on every change. The
// extension is a long-lived instance — a second startVpnExtensionAbility does
// not re-run onCreate, so Want params alone would never pick up edits made
// while it runs. Watching this file lets per-app changes rebuild the tun live.
const APP_SPLIT_FILE_NAME = 'app_split.json';
const APP_SPLIT_MAX_BUNDLES = 255;
const LEGACY_DEFAULT_RULES_TEXT = [
  '! AdGuard-style DNS rules',
  '! Supported examples:',
  '!   ||doubleclick.net^',
  '!   @@||allowed.example.com^',
  '!   ads.example.org',
  '||doubleclick.net^',
  '||googleadservices.com^',
  '||googlesyndication.com^'
].join('\n');

interface NativeStats {
  loadedSubscriptions?: number;
  running: boolean;
  tunFd: number;
  startedAtMs: number;
  totalPackets: number;
  totalBytes: number;
  ipv4Packets: number;
  ipv6Packets: number;
  tcpPackets: number;
  udpPackets: number;
  dnsPackets: number;
  allowedQueries: number;
  blockedQueries: number;
  loggedQueries: number;
  dnsCacheHits: number;
  dnsCacheMisses: number;
  lastQueryDomain: string;
  lastMatchedRule: string;
  lastError: string;
}

interface StatusSnapshot {
  sessionId: string;
  extensionPid: number;
  exitReason: string;
  teardownComplete: boolean;
  httpsRulesSignature: string;
  phase: string;
  running: boolean;
  note: string;
  updatedAt: string;
  tunFd: number;
  nativeStats: NativeStats;
  // The resolver actually in use (newline-joined) and whether it was auto-derived
  // from the system/router. Lets the UI show "Auto: 192.168.1.1".
  effectiveUpstream: string;
  upstreamAuto: boolean;
}

// Persistent-notification config written by the UI (vpn/notify.json). Labels are
// resolved against the in-app language override on the UI side and passed through
// verbatim, so this process never needs to localize.
interface NotifyConfig {
  enabled: boolean;
  refreshSeconds: number;
  title: string;
  blockedLabel: string;
  allowedLabel: string;
  totalLabel: string;
}

// Cumulative baseline + the native session counts captured at the same instant
// (see NOTIFY_COUNTS_FILE_NAME).
interface NotifyCounts {
  cumAllowed: number;
  cumBlocked: number;
  natAllowed: number;
  natBlocked: number;
}

// Full-mode AdGuardHome extras decoded from the Want JSON params.
interface AghFilterEntry {
  id: number;
  name: string;
  url: string;
  enabled: boolean;
}

interface AghRewriteEntry {
  domain: string;
  answer: string;
}

interface AghAdvancedConfig {
  blockingMode: string;
  upstreamMode: string;
  enableDnssec: boolean;
  cacheEnabled: boolean;
  cacheSizeMb: number;
  cacheOptimistic: boolean;
  ratelimit: number;
}

interface UpstreamConfig {
  auto: boolean;
  manual: string;
}

export default class MyVpnExtAbility extends VpnExtensionAbility {
  private vpnConnection?: vpnExtension.VpnConnection;
  private tunFd: number = -1;
  private statusFilePath: string = '';
  private rulesFilePath: string = '';
  private queryLogFilePath: string = '';
  private debugLogFilePath: string = '';
  private upstreamDnsFilePath: string = '';
  private upstreamDnsIp: string = UPSTREAM_DNS_IP;
  private upstreamConfig: UpstreamConfig = { auto: false, manual: UPSTREAM_DNS_IP };
  private filterMode: string = FILTER_MODE_LIGHTWEIGHT;
  private blockAaaa: boolean = false;
  private tunnelIpv4Only: boolean = false;
  private closing: boolean = false;
  private readonly sessionId: string = util.generateRandomUUID(true);
  private blockIpv6Connections: boolean = false;
  private aghConfigFilePath: string = '';
  private aghWorkDirPath: string = '';
  private aghLogFilePath: string = '';
  private aghFiltersJson: string = '[]';
  private aghRewritesJson: string = '[]';
  private aghAdvancedJson: string = '';
  private aghHttpPort: number = AGH_HTTP_PORT_DEFAULT;
  private aghWebEnabled: boolean = false;
  private appSplitMode: string = 'off';
  private appSplitBundles: string[] = [];
  private appSplitDnsAllowlist: string[] | undefined = undefined;
  private appTunnelRules: string | undefined = undefined;
  private httpsPaths: string = '';
  private appSplitFilePath: string = '';
  private lastAppSplitSignature: string = '';
  // Set when app_split.json changed the effective lists; onNetworkChanged then
  // rebuilds the tun even if the underlying DNS is unchanged.
  private appSplitDirty: boolean = false;
  private dnsCacheTtlSeconds: number = DEFAULT_DNS_CACHE_TTL_SECONDS;
  private logRetentionDays: number = DEFAULT_LOG_RETENTION_DAYS;
  private logMaxSizeMb: number = DEFAULT_LOG_MAX_SIZE_MB;
  private lastLogMaintenanceAt: number = 0;
  private logMaintenanceRunning: boolean = false;
  private clearDnsLogOnStart: boolean = false;
  private clearDebugLogOnStart: boolean = false;
  private uiWatchFilePath: string = '';
  private lastStatusWriteMs: number = 0;
  private statusTimer: number = -1;
  private uiWatcher?: fileIo.Watcher;
  private pumpIntervalMs: number = 0;
  private sampleStartMs: number = 0;
  private sampleCpuMs: number = 0;
  private sampleTunCpuMs: number = 0;
  private sampleTicks: number = 0;
  private sampleVisibleTicks: number = 0;
  // Persistent stats notification state (see NOTIFY_CONFIG_FILE_NAME).
  private notifyConfigFilePath: string = '';
  private lastNotifyConfigSignature: string = '';
  private notifyCountsFilePath: string = '';
  private lastNotifyCountsSignature: string = '';
  private lastLoadedSubscriptions: number = -1;
  private notifyBaseCumAllowed: number = 0;
  private notifyBaseCumBlocked: number = 0;
  private notifyBaseNatAllowed: number = 0;
  private notifyBaseNatBlocked: number = 0;
  private notificationEnabled: boolean = false;
  private notificationRefreshMs: number = DEFAULT_NOTIFICATION_REFRESH_SECONDS * 1000;
  private notificationTitle: string = '';
  private notificationBlockedLabel: string = 'Blocked';
  private notificationAllowedLabel: string = 'Allowed';
  private notificationTotalLabel: string = 'Total';
  private lastNotificationText: string = '';
  private lastNotificationPublishMs: number = 0;
  private notificationActive: boolean = false;
  private notificationWantAgent?: WantAgent;
  private lastPhase: string = 'idle';
  private exitReason: string = '';
  private teardownComplete: boolean = false;
  private lastRunning: boolean = false;
  private lastNote: string = 'DNS filter has not been started yet.';
  private lastRulesSignature: string = '';
  private lastHTTPSRulesSignature: string = '';
  private lastUpstreamSnapshot: string | undefined = undefined;
  private upstreamReloadPending: boolean = false;
  // Network-change watcher (Tier 2): when the underlying network switches, its
  // DNS servers change, so the per-resolver host routes baked into the tun at
  // create() go stale. We watch for changes and rebuild the tun when the set of
  // captured resolver IPs actually differs.
  private netConn?: connection.NetConnection;
  private netListenerActive: boolean = false;
  private netChangeDebounceTimer: number = -1;
  private networkEpoch: number = 0;
  private dnsRecovery: DnsRecovery = new DnsRecovery();
  private appliedNetwork?: UnderlyingNetwork;
  private lastDnsCaptureSignature: string = '';
  private reconfiguring: boolean = false;
  private pendingNetworkReason: string = '';

  private isLegacyDefaultRulesText(content: string): boolean {
    return content.replace(/\r\n/g, '\n').replace(/\r/g, '\n').trim() === LEGACY_DEFAULT_RULES_TEXT;
  }

  private permissionProbe: boolean = false;

  onCreate(want: Want): void {
    // A permission check must not start the engine, clear logs or publish status.
    this.permissionProbe = this.wantBooleanParam(want, 'permissionProbe', false);
    if (this.permissionProbe) {
      return;
    }
    hilog.info(DOMAIN, TAG, '==/vpn_ext/onCreate/ ability=%{public}s', want.abilityName ?? '');
    this.ensureRuntimeFiles(want);
    this.appendDebugLog(`==/vpn_ext/started/ session=${this.sessionId} ${vpnclientbridge.runtimeHealth()}`);
    // Smoke test (increment 1): prove the prebuilt AdGuardHome full-mode .so
    // links and loads inside the native module. Does not affect the lightweight
    // DNS path.
    try {
      const aghVer: string = vpnclientbridge.aghVersion();
      hilog.info(DOMAIN, TAG, '==/vpn_ext/agh_version/ %{public}s', aghVer);
      this.appendDebugLog(`==/vpn_ext/agh_version/ ${aghVer}`);
    } catch (err) {
      hilog.error(DOMAIN, TAG, '==/vpn_ext/agh_version_error/ %{public}s', this.errorMessage(err));
    }
    this.writeStatus('starting', false, 'Preparing DNS filter runtime.');
    this.setupVpn().catch((err: BusinessError) => {
      if (this.closing) {
        return;
      }
      const message = this.errorMessage(err);
      this.appendDebugLog(`==/vpn_ext/setup_error/ phase=${this.lastPhase} ${message}`);
      this.exitReason = 'setup_error';
      this.writeStatus('error', false, message);
      hilog.error(DOMAIN, TAG, '==/vpn_ext/setup_error/ %{public}s', message);
      this.destroyVpn().catch(() => {
      });
    });
  }

  onDestroy(): void {
    if (this.permissionProbe) {
      return;
    }
    // The platform does not tell us who requested destruction. Publish the
    // transition before asynchronous cleanup, even if the process dies mid-stop.
    this.appendDebugLog(`==/vpn_ext/on_destroy/ phase=${this.lastPhase} reconfiguring=${this.reconfiguring} reason=${this.exitReason || 'lifecycle_stop'}`);
    if (!this.closing) {
      this.exitReason = 'lifecycle_stop';
      this.writeStatus('stopping', false, 'VPN is stopping.');
    }
    hilog.info(DOMAIN, TAG, '%{public}s', '==/vpn_ext/onDestroy/');
    this.destroyVpn().catch((err: BusinessError) => {
      hilog.error(DOMAIN, TAG, '==/vpn_ext/destroy_error/ %{public}s', this.errorMessage(err));
    });
  }

  private ensureRuntimeFiles(want: Want): void {
    const vpnDir = `${this.context.filesDir}/${VPN_DIR_NAME}`;
    const statusPath = this.wantStringParam(want, WANT_STATUS_FILE_PATH);
    const rulesPath = this.wantStringParam(want, WANT_RULES_FILE_PATH);
    const queryLogPath = this.wantStringParam(want, WANT_QUERY_LOG_FILE_PATH);
    const debugLogPath = this.wantStringParam(want, WANT_DEBUG_LOG_FILE_PATH);
    const upstreamDnsPath = this.wantStringParam(want, WANT_UPSTREAM_DNS_FILE_PATH);

    this.statusFilePath = statusPath.length > 0 ? statusPath : `${vpnDir}/${STATUS_FILE_NAME}`;
    this.rulesFilePath = rulesPath.length > 0 ? rulesPath : `${vpnDir}/${RULES_FILE_NAME}`;
    this.queryLogFilePath = queryLogPath.length > 0 ? queryLogPath : `${vpnDir}/${QUERY_LOG_FILE_NAME}`;
    this.debugLogFilePath = debugLogPath.length > 0 ? debugLogPath : `${vpnDir}/${DEBUG_LOG_FILE_NAME}`;
    this.upstreamDnsFilePath = upstreamDnsPath.length > 0 ? upstreamDnsPath : `${vpnDir}/${UPSTREAM_DNS_FILE_NAME}`;
    this.filterMode = this.wantStringParam(want, WANT_FILTER_MODE) === FILTER_MODE_FULL
      ? FILTER_MODE_FULL
      : FILTER_MODE_LIGHTWEIGHT;
    this.aghConfigFilePath = `${vpnDir}/${AGH_CONFIG_FILE_NAME}`;
    this.aghWorkDirPath = `${vpnDir}/${AGH_WORK_DIR_NAME}`;
    this.aghLogFilePath = `${vpnDir}/${AGH_LOG_FILE_NAME}`;
    this.aghFiltersJson = this.wantStringParam(want, WANT_AGH_FILTERS_JSON);
    this.aghRewritesJson = this.wantStringParam(want, WANT_AGH_REWRITES_JSON);
    this.aghAdvancedJson = this.wantStringParam(want, WANT_AGH_ADVANCED_JSON);
    const httpPort: number = this.wantNumberParam(want, WANT_AGH_HTTP_PORT, AGH_HTTP_PORT_DEFAULT);
    this.aghHttpPort = (httpPort >= 1024 && httpPort <= 65535) ? httpPort : AGH_HTTP_PORT_DEFAULT;
    this.aghWebEnabled = this.wantBooleanParam(want, WANT_AGH_WEB_ENABLED, false);
    this.blockAaaa = this.wantBooleanParam(want, 'blockAaaa', false);
    this.blockIpv6Connections = this.wantBooleanParam(want, 'blockIpv6Connections', false);
    this.appSplitFilePath = `${vpnDir}/${APP_SPLIT_FILE_NAME}`;
    this.parseAppSplit(want);
    this.dnsCacheTtlSeconds = this.wantNumberParam(want, WANT_DNS_CACHE_TTL_SECONDS, DEFAULT_DNS_CACHE_TTL_SECONDS);
    this.logRetentionDays = this.wantNumberParam(want, WANT_LOG_RETENTION_DAYS, DEFAULT_LOG_RETENTION_DAYS);
    this.logMaxSizeMb = this.wantNumberParam(want, WANT_LOG_MAX_SIZE_MB, DEFAULT_LOG_MAX_SIZE_MB);
    this.clearDnsLogOnStart = this.wantBooleanParam(want, WANT_CLEAR_DNS_LOG_ON_START, false);
    this.clearDebugLogOnStart = this.wantBooleanParam(want, WANT_CLEAR_DEBUG_LOG_ON_START, false);
    this.uiWatchFilePath = `${vpnDir}/${UI_WATCH_FILE_NAME}`;
    this.notifyConfigFilePath = `${vpnDir}/${NOTIFY_CONFIG_FILE_NAME}`;
    this.notifyCountsFilePath = `${vpnDir}/${NOTIFY_COUNTS_FILE_NAME}`;
    this.loadNotifyConfig();
    this.loadNotifyCounts();
    this.lastNotifyConfigSignature = this.notifyConfigSignature();
    this.lastNotifyCountsSignature = this.notifyCountsSignature();
    // Native per-query hilog is off unless explicitly requested (battery).
    try {
      vpnclientbridge.setNativeVerboseLog(this.wantBooleanParam(want, WANT_NATIVE_VERBOSE_LOG, false));
    } catch (_) {
    }
    try {
      fileIo.mkdirSync(vpnDir, true);
    } catch (_) {
    }

    const existingRules: string = this.readTextFile(this.rulesFilePath);
    if (this.isLegacyDefaultRulesText(existingRules)) {
      this.writeTextFile(this.rulesFilePath, '');
    }
    this.upstreamConfig = this.parseUpstreamConfig(this.readUpstreamSnapshot() ?? '');
    // Provisional until createTunAndStartFilter resolves it against the live
    // network (auto mode). In manual mode this is already the final value.
    this.upstreamDnsIp = this.upstreamConfig.manual;
    if (this.clearDnsLogOnStart) {
      clearLogFile(this.queryLogFilePath);
      clearLogFile(`${this.aghWorkDirPath}/data/querylog.json`);
    }
    if (this.clearDebugLogOnStart) {
      clearLogFile(this.debugLogFilePath);
      clearLogFile(`${vpnDir}/${APP_TUNNEL_LOG_FILE}`);
    }
    this.checkLogMaintenance();
    hilog.info(
      DOMAIN,
      TAG,
      '==/vpn_ext/runtime_files/ status=%{public}s rules=%{public}s query=%{public}s',
      this.statusFilePath,
      this.rulesFilePath,
      this.queryLogFilePath
    );
    this.appendDebugLog(`==/vpn_ext/app_version/ ${debugVersion()}`);
    this.appendDebugLog(`==/vpn_ext/runtime_files/ status=${this.statusFilePath} rules=${this.rulesFilePath} query=${this.queryLogFilePath}`);
  }

  private wantStringParam(want: Want, key: string): string {
    try {
      const value = want.parameters?.[key];
      return typeof value === 'string' ? value : '';
    } catch (_) {
      return '';
    }
  }

  private wantNumberParam(want: Want, key: string, fallback: number): number {
    try {
      const value = want.parameters?.[key];
      if (typeof value === 'number' && Number.isFinite(value) && value >= 0) {
        return Math.floor(value);
      }
      if (typeof value === 'string') {
        const parsed = parseInt(value, 10);
        if (Number.isFinite(parsed) && parsed >= 0) {
          return parsed;
        }
      }
    } catch (_) {
    }
    return fallback;
  }

  private wantBooleanParam(want: Want, key: string, fallback: boolean): boolean {
    try {
      const value = want.parameters?.[key];
      return typeof value === 'boolean' ? value : fallback;
    } catch (_) {
      return fallback;
    }
  }

  private checkLogMaintenance(): void {
    const now = Date.now();
    if (this.logMaintenanceRunning || now - this.lastLogMaintenanceAt < LOG_MAINTENANCE_INTERVAL_MS) {
      return;
    }
    this.lastLogMaintenanceAt = now;
    this.logMaintenanceRunning = true;
    const vpnDir = `${this.context.filesDir}/${VPN_DIR_NAME}`;
    try {
      const settings = JSON.parse(this.readTextFile(`${vpnDir}/ui_state.json`)) as LogLimits;
      const days = settings.logRetentionDays;
      const size = settings.logMaxSizeMb;
      if (typeof days === 'number' && Number.isFinite(days) && days >= 0) {
        this.logRetentionDays = Math.floor(days);
      }
      if (typeof size === 'number' && Number.isFinite(size) && size >= 0) {
        this.logMaxSizeMb = Math.floor(size);
      }
    } catch (_) {
    }
    const days = this.logRetentionDays;
    const size = this.logMaxSizeMb;
    maintainLogFiles([this.queryLogFilePath, `${this.aghWorkDirPath}/data/querylog.json`], days, size).then(() =>
      maintainLogFiles([this.debugLogFilePath, `${vpnDir}/${APP_TUNNEL_LOG_FILE}`], days, size)).finally(() => {
      this.logMaintenanceRunning = false;
    }).catch(() => {});
  }

  private buildVpnConfig(dnsCaptureIps: string[]): vpnExtension.VpnConfig {
    const routes: vpnExtension.RouteInfo[] = [];
    // Suppressing AAAA alone does not affect cached addresses or app DNS.
    // Don't advertise IPv6 reachability on an IPv4-only uplink. Preserve the
    // catch-all route when the user explicitly wants IPv6 intercepted and denied.
    const useV6 = !this.tunnelIpv4Only || this.blockIpv6Connections;
    if (this.appTunnelRules !== undefined) {
      routes.push(this.buildRoute('0.0.0.0', 0));
      if (useV6) {
        routes.push(this.buildRoute('::', 0));
      }
    } else {
      routes.push(this.buildRoute(IPV4_ROUTE, IPV4_PREFIX_LENGTH));
      if (this.blockIpv6Connections) {
        routes.push(this.buildRoute('::', 1), this.buildRoute('8000::', 1));
      } else {
        routes.push(this.buildRoute(IPV6_ROUTE, IPV6_PREFIX_LENGTH));
      }
      dnsCaptureIps.forEach((ip: string) => {
        routes.push(this.buildRoute(ip, ip.includes(':') ? IPV6_HOST_PREFIX_LENGTH : IPV4_HOST_PREFIX_LENGTH));
      });
    }

    const addresses: connection.LinkAddress[] = [{
      address: { address: TUN_ADDRESS_IP, family: 1 },
      prefixLength: IPV4_PREFIX_LENGTH,
    }];
    if (useV6) {
      addresses.push({
        address: { address: TUN_ADDRESS_IPV6, family: 2 },
        prefixLength: IPV6_PREFIX_LENGTH,
      });
    }
    const config: vpnExtension.VpnConfig = {
      addresses: addresses,
      routes: routes,
      mtu: 1400,
      dnsAddresses: !useV6 || this.blockIpv6Connections ? [DNS_SERVER_IP] : [DNS_SERVER_IP, DNS_SERVER_IPV6],
      isIPv4Accepted: true,
      isIPv6Accepted: useV6,
    };
    // Our own bundle must never route through the tun: the upstream forwarding
    // sockets would loop back into the filter. In 'only' mode it is excluded
    // implicitly (not in the trusted list); otherwise it is always blocked.
    if (this.appSplitMode === 'only') {
      config.trustedApplications = this.appSplitBundles;
    } else if (this.appSplitMode === 'bypass') {
      config.blockedApplications = [APP_BUNDLE_NAME].concat(this.appSplitBundles);
    } else {
      config.blockedApplications = [APP_BUNDLE_NAME];
    }
    return config;
  }

  // Initial per-app config: the UI's app_split.json when present (always
  // written before a start), else the Want params.
  private parseAppSplit(want: Want): void {
    this.lastAppSplitSignature = this.appSplitFileSignature();
    const content: string = this.readTextFile(this.appSplitFilePath);
    if (content.trim().length > 0) {
      this.loadAppSplitContent(content);
    } else {
      this.applyAppSplit(this.wantStringParam(want, WANT_APP_SPLIT_MODE),
        this.parseBundleList(this.wantStringParam(want, WANT_APP_SPLIT_BUNDLES)));
    }
  }

  private loadAppSplitContent(content: string): void {
    let mode: string = 'off';
    let bundles: string[] = [];
    let allowlist: string[] | undefined;
    let tunnelRules: string | undefined;
    let httpsPaths: string = '';
    try {
      const cfg = JSON.parse(content) as AppSplitFile;
      mode = typeof cfg?.mode === 'string' ? cfg.mode : 'off';
      bundles = this.sanitizeBundles(Array.isArray(cfg?.bundles) ? cfg.bundles as Object[] : []);
      if (Array.isArray(cfg?.dnsAllowlist) && cfg.dnsAllowlist.every((host: string) => typeof host === 'string')) {
        allowlist = parseAppSplitDnsAllowlist(cfg.dnsAllowlist.join('\n'));
      }
      tunnelRules = typeof cfg?.tunnelRules === 'string' ? cfg.tunnelRules : undefined;
      httpsPaths = typeof cfg?.httpsPaths === 'string' ? cfg.httpsPaths : '';
    } catch (_) {
    }
    this.applyAppSplit(mode, bundles, allowlist, tunnelRules, httpsPaths);
  }

  private parseBundleList(raw: string): string[] {
    try {
      const parsed: Object = raw.length > 0 ? JSON.parse(raw) as Object : [];
      return Array.isArray(parsed) ? this.sanitizeBundles(parsed as Object[]) : [];
    } catch (_) {
      return [];
    }
  }

  private sanitizeBundles(items: Object[]): string[] {
    const bundles: string[] = [];
    for (const item of items) {
      if (typeof item === 'string' && item.length > 0 && item !== APP_BUNDLE_NAME && !bundles.includes(item)) {
        bundles.push(item);
      }
    }
    return bundles.slice(0, APP_SPLIT_MAX_BUNDLES);
  }

  private applyAppSplit(mode: string, bundles: string[], allowlist?: string[], tunnelRules?: string,
    httpsPaths: string = ''): void {
    this.appSplitBundles = bundles;
    // An empty list can't express either mode — 'only' with nothing trusted would
    // be meaningless — so fall back to whole-device filtering.
    this.appSplitMode = (mode === 'bypass' || mode === 'only') && bundles.length > 0 ? mode : 'off';
    this.appSplitDnsAllowlist = this.appSplitMode === 'only' ? allowlist : undefined;
    this.appTunnelRules = this.appSplitMode === 'only' ? tunnelRules : undefined;
    this.httpsPaths = this.appTunnelRules === undefined ? '' : httpsPaths;
    hilog.info(DOMAIN, TAG, '==/vpn_ext/app_split/ mode=%{public}s count=%{public}d',
      this.appSplitMode, this.appSplitBundles.length);
  }

  private appSplitKey(): string {
    const config: AppSplitFile = {
      mode: this.appSplitMode, bundles: this.appSplitBundles, dnsAllowlist: this.appSplitDnsAllowlist,
      tunnelRules: this.appTunnelRules, httpsPaths: this.httpsPaths
    };
    return JSON.stringify(config);
  }

  private appSplitFileSignature(): string {
    try {
      const stat = fileIo.statSync(this.appSplitFilePath);
      return `${stat.ino}:${stat.mtimeNs ?? stat.mtime}:${stat.size}`;
    } catch (_) {
      return '';
    }
  }

  // Detect live per-app edits and rebuild the tun when the effective lists
  // changed. Goes through onNetworkChanged so it never races a network-change
  // rebuild.
  private checkAppSplitReload(): void {
    const signature: string = this.appSplitFileSignature();
    if (signature.length === 0 || signature === this.lastAppSplitSignature) {
      return;
    }
    this.lastAppSplitSignature = signature;
    const previous: string = this.appSplitKey();
    this.loadAppSplitContent(this.readTextFile(this.appSplitFilePath));
    if (this.appSplitKey() === previous || (this.tunFd < 0 && !this.reconfiguring)) {
      return;
    }
    this.appendDebugLog(`==/vpn_ext/app_split_changed/ mode=${this.appSplitMode} count=${this.appSplitBundles.length} allowlist=${this.appSplitDnsAllowlist?.length ?? 'off'}`);
    this.appSplitDirty = true;
    this.onNetworkChanged('appSplit').catch((err: BusinessError) => {
      this.appendDebugLog(`==/vpn_ext/app_split_reapply_error/ ${this.errorMessage(err)}`);
      if (!this.closing) {
        this.writeStatus('error', false, this.errorMessage(err));
      }
    });
  }

  private buildRoute(ip: string, prefixLength: number): vpnExtension.RouteInfo {
    const isV6: boolean = ip.includes(':');
    return {
      interface: 'vpn-tun',
      destination: {
        address: {
          address: ip,
          family: isV6 ? 2 : 1,
          port: 0,
        },
        prefixLength: prefixLength,
      },
      // HarmonyOS leaves IPv6 on the physical interface if the on-link
      // route specifies "::" as its gateway.
      gateway: isV6 ? { address: '' } : { address: '0.0.0.0', family: 1, port: 0 },
      hasGateway: false,
      isDefaultRoute: !isV6 && prefixLength === 0,
    };
  }

  // The full, de-duplicated list of resolver IPs to capture via host routes:
  // the built-in public resolvers plus the underlying network's current DNS
  // servers. Our own tun/DNS addresses and loopback are excluded.
  private dnsCaptureRouteIps(underlyingDnsIps: string[]): string[] {
    const skip: string[] = [DNS_SERVER_IP, DNS_SERVER_IPV6, TUN_ADDRESS_IP, TUN_ADDRESS_IPV6];
    const out: string[] = [];
    const consider = (raw: string): void => {
      const ip: string = raw.trim();
      if (ip.length === 0 || skip.includes(ip) || out.includes(ip)) {
        return;
      }
      if (ip.startsWith('127.') || ip === '::1' || ip === '0.0.0.0' || ip === '::') {
        return;
      }
      if (!plainResolver(ip)) {
        return;
      }
      if (this.blockIpv6Connections && ip.includes(':')) {
        return;
      }
      out.push(ip);
    };
    PUBLIC_DNS_RESOLVERS.forEach(consider);
    underlyingDnsIps.forEach(consider);
    return out;
  }

  // DNS address families alone do not indicate IPv6 availability.
  private isIpv4OnlyNetwork(props: connection.ConnectionProperties): boolean {
    const addresses: connection.LinkAddress[] = props.linkAddresses ?? [];
    const routes: connection.RouteInfo[] = props.routes ?? [];
    const hasV4 = addresses.some((link: connection.LinkAddress) => link.address.address.includes('.'));
    const hasV6 = addresses.some((link: connection.LinkAddress) => {
      const ip = link.address.address.toLowerCase();
      return ip.includes(':') && !/^fe[89ab][0-9a-f]:/.test(ip) && ip !== '::' && ip !== '::1';
    });
    const defaultV6 = routes.some((route: connection.RouteInfo) =>
      route.destination.prefixLength === 0 && route.destination.address.address.includes(':'));
    return hasV4 && !hasV6 && !defaultV6;
  }

  // Read the DNS servers of the current default (physical) network. Called just
  // before create(), while the underlying network is still the default, so on
  // Wi-Fi this returns the DHCP-pushed resolver(s) (e.g. the gateway). Best
  // effort: any failure (e.g. missing permission) degrades to public resolvers
  // only.
  private async queryUnderlyingNetwork(): Promise<UnderlyingNetwork> {
    const result: UnderlyingNetwork = { dns: [], netId: 0, ipv4Only: false };
    try {
      const netHandle: connection.NetHandle = await connection.getDefaultNet();
      if (netHandle.netId === 0) {
        return result;
      }
      const props: connection.ConnectionProperties = await connection.getConnectionProperties(netHandle);
      result.netId = netHandle.netId;
      result.ipv4Only = this.isIpv4OnlyNetwork(props);
      const servers: connection.NetAddress[] = props.dnses ?? [];
      servers.forEach((s: connection.NetAddress) => {
        const ip: string = (s.address ?? '').trim();
        if (ip.length > 0 && plainResolver(ip) && !result.dns.includes(ip)) {
          result.dns.push(ip);
        }
      });
    } catch (err) {
      this.appendDebugLog(`==/vpn_ext/underlying_dns_error/ ${this.errorMessage(err)}`);
    }
    return result;
  }

  private networkSignature(network: UnderlyingNetwork): string {
    const dns = this.dnsCaptureRouteIps(network.dns).join(',');
    return this.appTunnelRules === undefined ? dns : `${network.netId}:${network.ipv4Only}:${dns}`;
  }

  private logVpnConfig(): void {
    hilog.info(
      DOMAIN,
      TAG,
      '==/vpn_ext/config/ tun4=%{public}s dns4=%{public}s route4=%{public}s/%{public}d tun6=%{public}s dns6=%{public}s route6=%{public}s/%{public}d upstream=%{public}s',
      TUN_ADDRESS_IP,
      DNS_SERVER_IP,
      IPV4_ROUTE,
      IPV4_PREFIX_LENGTH,
      TUN_ADDRESS_IPV6,
      DNS_SERVER_IPV6,
      IPV6_ROUTE,
      IPV6_PREFIX_LENGTH,
      this.upstreamDnsIp
    );
    this.appendDebugLog(`==/vpn_ext/config/ tun4=${TUN_ADDRESS_IP} dns4=${DNS_SERVER_IP} route4=${IPV4_ROUTE}/${IPV4_PREFIX_LENGTH} tun6=${TUN_ADDRESS_IPV6} dns6=${DNS_SERVER_IPV6} route6=${IPV6_ROUTE}/${IPV6_PREFIX_LENGTH} upstream=${this.upstreamDnsIp} appSplit=${this.appSplitMode}:${this.appSplitBundles.length}`);
  }

  private async setupVpn(): Promise<void> {
    this.vpnConnection = vpnExtension.createVpnConnection(this.context);
    if (this.vpnConnection === undefined) {
      throw new Error('VpnConnection is not available');
    }

    await this.createTunAndStartFilter();
    if (this.closing) {
      return;
    }

    this.watchUiResume();
    this.sampleStartMs = Date.now();
    this.sampleCpuMs = this.processCpuMs();
    this.sampleTunCpuMs = vpnclientbridge.appTunnelCpuMillis();
    this.startStatusPump();
    // Re-pull the underlying DNS into the tun whenever the network changes
    // (e.g. Wi-Fi <-> cellular), so the capture host routes don't go stale.
    this.registerNetworkListener();
    this.writeStatus(
      'running',
      true,
      this.runningVpnNote()
    );
    // Show the persistent stats notification right away (if enabled) instead of
    // waiting for the first pump tick.
    this.updateStatsNotification(true);
    hilog.info(DOMAIN, TAG, '==/vpn_ext/running/ tun_fd=%{public}d', this.tunFd);
    this.appendDebugLog(`==/vpn_ext/running/ tun_fd=${this.tunFd} ${vpnclientbridge.runtimeHealth()}`);
  }

  // Create the tun and start the native DNS filter using routes computed from
  // the current network. Shared by initial setup and live network-change
  // reconfiguration. Throws on any failure.
  private async createTunAndStartFilter(keepAgh: boolean = false, observed?: UnderlyingNetwork): Promise<void> {
    if (this.vpnConnection === undefined) {
      throw new Error('VpnConnection is not available');
    }

    try {
      this.logVpnConfig();
      const tunnelRules: string | undefined = this.appTunnelRules;
      const httpsPaths: string = this.httpsPaths;
      if (tunnelRules !== undefined && !vpnclientbridge.appTunnelAvailable()) {
        throw new Error('The app tunnel core is unavailable in this build.');
      }
      this.writeStatus('creating', false, 'Creating VPN and preparing the local filter engine.');
      // Capture DNS sent to the underlying network's resolvers and common public
      // resolvers (not just our advertised 10.8.0.1) so filtering survives Wi-Fi.
      const network = networkForVpnCreation(await this.queryUnderlyingNetwork(), observed);
      if (this.closing) {
        return;
      }
      const underlyingDns = network.dns;
      const previousIpv4Only = this.tunnelIpv4Only;
      const previousUpstream = this.upstreamDnsIp;
      this.tunnelIpv4Only = tunnelRules !== undefined && network.ipv4Only;
      const dnsCaptureIps: string[] = this.dnsCaptureRouteIps(underlyingDns);
      this.appliedNetwork = network;
      this.lastDnsCaptureSignature = this.networkSignature(network);
      this.appendDebugLog(`==/vpn_ext/dns_capture_routes/ underlying=[${underlyingDns.join(',')}] captured=${dnsCaptureIps.length}`);
      this.appendDebugLog(`==/vpn_ext/ipv6_policy/ net=${network.netId} ipv4_only=${this.tunnelIpv4Only} block_aaaa=${this.blockAaaa || this.tunnelIpv4Only} block_connections=${this.blockIpv6Connections}`);
      hilog.info(DOMAIN, TAG, '==/vpn_ext/ipv6_policy/ block_aaaa=%{public}d block_connections=%{public}d',
        this.blockAaaa || this.tunnelIpv4Only ? 1 : 0, this.blockIpv6Connections ? 1 : 0);
      hilog.info(DOMAIN, TAG, '==/vpn_ext/dns_capture_routes/ underlying=%{public}s captured=%{public}d',
        underlyingDns.join(','), dnsCaptureIps.length);
      const fd = await this.vpnConnection.create(this.buildVpnConfig(dnsCaptureIps));
      if (this.closing) {
        await this.vpnConnection.destroy();
        return;
      }
      this.tunFd = fd;
      hilog.info(DOMAIN, TAG, '==/vpn_ext/tun_created/ fd=%{public}d', this.tunFd);
      this.appendDebugLog(`==/vpn_ext/tun_created/ fd=${this.tunFd}`);
      if (this.tunFd < 0) {
        throw new Error('VPN create returned an invalid tun fd (-1). Please check system VPN authorization state.');
      }
      let nativeError: string | undefined;
      // Bind the baseline to what this engine actually reads. A save during
      // create() must not silently mark a stale upstream as applied.
      const upstreamSnapshot = this.readUpstreamSnapshot();
      this.upstreamConfig = this.parseUpstreamConfig(upstreamSnapshot ?? '');
      this.upstreamDnsIp = this.computeEffectiveUpstream(underlyingDns);
      this.appendDebugLog(`==/vpn_ext/upstream_effective/ auto=${this.upstreamConfig.auto} upstream=${this.upstreamDnsIp.replace(/\n/g, ',')}`);
      if (keepAgh && previousIpv4Only === this.tunnelIpv4Only && previousUpstream === this.upstreamDnsIp &&
        upstreamSnapshot === this.lastUpstreamSnapshot &&
        this.aghInputsUnchanged()) {
        this.appendDebugLog('==/vpn_ext/agh_reused/');
      } else if (this.filterMode === FILTER_MODE_FULL) {
        // Full mode: hand all filtering to the embedded AdGuardHome engine.
        // Generate its config from the current rules/upstream, then start it and
        // relay TUN DNS to its loopback listener.
        if (keepAgh) {
          vpnclientbridge.stopDnsFilter();
        }
        this.lastRulesSignature = this.rulesFileSignature();
        this.writeAghConfig();
        try {
          fileIo.mkdirSync(this.aghWorkDirPath, true);
        } catch (_) {
        }
        nativeError = tunnelRules !== undefined ?
          vpnclientbridge.startAghServerOnly(this.aghConfigFilePath, this.aghWorkDirPath, this.aghLogFilePath,
            AGH_DNS_PORT, this.aghWebEnabled) : vpnclientbridge.startFullDnsFilter(
          this.tunFd,
          DNS_SERVER_IP,
          this.aghConfigFilePath,
          this.aghWorkDirPath,
          this.aghLogFilePath,
          AGH_DNS_PORT,
          this.queryLogFilePath,
          this.aghWebEnabled,
          this.blockIpv6Connections
        );
        hilog.info(
          DOMAIN,
          TAG,
          '==/vpn_ext/native_start_full/ fd=%{public}d dns4=%{public}s agh_cfg=%{public}s agh_dir=%{public}s agh_port=%{public}d query=%{public}s',
          this.tunFd,
          DNS_SERVER_IP,
          this.aghConfigFilePath,
          this.aghWorkDirPath,
          AGH_DNS_PORT,
          this.queryLogFilePath
        );
        this.appendDebugLog(`==/vpn_ext/native_start_full/ fd=${this.tunFd} dns4=${DNS_SERVER_IP} agh_cfg=${this.aghConfigFilePath} agh_dir=${this.aghWorkDirPath} agh_port=${AGH_DNS_PORT} query=${this.queryLogFilePath}`);
      } else {
        const allowlist: string[] | undefined = this.appSplitDnsAllowlist;
        let activeRulesPath: string = this.rulesFilePath;
        if (allowlist !== undefined) {
          activeRulesPath = `${this.context.filesDir}/${VPN_DIR_NAME}/${DNS_ALLOWLIST_RULES_FILE_NAME}`;
          if (!this.writeTextFile(activeRulesPath, appSplitDnsAllowlistRules(allowlist, '*').join('\n'))) {
            throw new Error('Failed to write the DNS allowlist rules.');
          }
        }
        // Snapshot before native index construction. A concurrent save during
        // a large list load must be noticed by the next watcher tick.
        this.lastRulesSignature = this.rulesFileSignature();
        nativeError = tunnelRules !== undefined ?
          vpnclientbridge.startLwDnsServer('127.0.0.1', AGH_DNS_PORT, this.upstreamDnsIp, activeRulesPath,
            this.queryLogFilePath, this.dnsCacheTtlSeconds, this.blockAaaa || this.tunnelIpv4Only, allowlist !== undefined, true) :
          vpnclientbridge.startDnsFilter(
          this.tunFd,
          DNS_SERVER_IP,
          this.upstreamDnsIp,
          activeRulesPath,
          this.queryLogFilePath,
          this.dnsCacheTtlSeconds,
          this.blockAaaa,
          this.blockIpv6Connections,
          allowlist !== undefined
        );
        hilog.info(
          DOMAIN,
          TAG,
          '==/vpn_ext/native_start/ fd=%{public}d dns4=%{public}s upstream=%{public}s rules=%{public}s query=%{public}s cache_ttl=%{public}d',
          this.tunFd,
          DNS_SERVER_IP,
          this.upstreamDnsIp,
          activeRulesPath,
          this.queryLogFilePath,
          this.dnsCacheTtlSeconds
        );
        this.appendDebugLog(`==/vpn_ext/native_start/ fd=${this.tunFd} dns4=${DNS_SERVER_IP} upstream=${this.upstreamDnsIp} rules=${activeRulesPath} query=${this.queryLogFilePath} cache_ttl=${this.dnsCacheTtlSeconds}`);
      }
      if (nativeError !== undefined) {
        throw new Error(nativeError);
      }
      this.lastUpstreamSnapshot = upstreamSnapshot;
      if (tunnelRules !== undefined) {
        const logPath = `${this.context.filesDir}/${VPN_DIR_NAME}/${APP_TUNNEL_LOG_FILE}`;
        const httpsRulesError = this.reloadHTTPSURLRules(true, httpsPaths);
        if (httpsRulesError !== undefined) {
          throw new Error(httpsRulesError);
        }
        nativeError = vpnclientbridge.startAppTunnel(this.tunFd, TUN_ADDRESS_IP, TUN_ADDRESS_IPV6,
          AGH_DNS_PORT, this.blockIpv6Connections, tunnelRules, logPath,
          this.appSplitDnsAllowlist === undefined ? this.rulesFilePath : '', httpsPaths,
          httpsPaths.length > 0 ? httpsSystemRootsPath() : '');
        if (nativeError !== undefined) {
          throw new Error(nativeError);
        }
        this.appendDebugLog(`==/vpn_ext/app_tunnel_started/ apps=${this.appSplitBundles.length} host_check=true https_proxy=${httpsPaths.length > 0} dns_allowlist=${this.appSplitDnsAllowlist !== undefined}`);
      }
    } catch (err) {
      throw new Error(this.errorMessage(err));
    }
  }

  private runningVpnNote(): string {
    return this.appTunnelRules !== undefined ? 'App tunnel is active. TCP, UDP and DNS are handled locally.' :
      'DNS-only VPN is active. DNS requests are visible, rule-matched, and forwarded or blocked locally.';
  }

  // Only a network event can reuse the standalone DNS server. App split
  // edits (including DNS allowlists) always rebuild both parts.
  private aghInputsUnchanged(): boolean {
    return this.filterMode === FILTER_MODE_FULL && this.appTunnelRules !== undefined &&
      !this.upstreamConfig.auto && this.lastRulesSignature.length > 0 &&
      this.lastRulesSignature === this.rulesFileSignature() &&
      this.lastUpstreamSnapshot !== undefined && this.lastUpstreamSnapshot === this.readUpstreamSnapshot();
  }

  private async reapplyVpnConfig(observed: UnderlyingNetwork, networkChange: boolean = false): Promise<void> {
    if (this.vpnConnection === undefined) {
      return;
    }
    this.appendDebugLog('==/vpn_ext/reapply_begin/');
    this.writeStatus('creating', false, 'Reconfiguring the VPN for the current network.');
    const keepAgh: boolean = networkChange && this.aghInputsUnchanged() && vpnclientbridge.detachAppTunnel();
    const nativeStopErr: string | undefined = keepAgh ? undefined : vpnclientbridge.stopDnsFilter();
    if (nativeStopErr !== undefined) {
      this.appendDebugLog(`==/vpn_ext/reapply_native_stop_error/ ${nativeStopErr}`);
    }
    const previousConnection = this.vpnConnection;
    this.vpnConnection = undefined;
    try {
      await previousConnection.destroy();
    } catch (err) {
      this.appendDebugLog(`==/vpn_ext/reapply_destroy_error/ ${this.errorMessage(err)}`);
    }
    this.tunFd = -1;
    if (this.closing) {
      return;
    }
    // Rebuild on a fresh VpnConnection instead of reusing the just-destroyed one,
    // so we never depend on create()-after-destroy being supported on the same
    // handle. createVpnConnection only allocates a lightweight JS handle; the
    // system VPN authorization for this extension persists across it.
    try {
      this.vpnConnection = vpnExtension.createVpnConnection(this.context);
      await this.createTunAndStartFilter(keepAgh, observed);
    } catch (err) {
      if (this.closing) {
        return;
      }
      this.exitReason = 'reconfigure_error';
      this.writeStatus('error', false, this.errorMessage(err));
      await this.destroyVpn();
      throw new Error(this.errorMessage(err));
    }
    if (this.closing) {
      return;
    }
    this.writeStatus(
      'running',
      true,
      this.runningVpnNote()
    );
    this.appendDebugLog(`==/vpn_ext/reapply_done/ tun_fd=${this.tunFd} ${vpnclientbridge.runtimeHealth()}`);
  }

  // Subscribe to default-network changes so we can refresh the capture routes
  // when the underlying network (and thus its DNS) switches. Best effort:
  // failure to register just means no live refresh (a manual restart still
  // re-reads the network).
  private registerNetworkListener(): void {
    if (this.netListenerActive) {
      return;
    }
    try {
      this.netConn = connection.createNetConnection();
      this.netConn.register((err: BusinessError) => {
        if (err) {
          this.appendDebugLog(`==/vpn_ext/net_register_error/ ${this.errorMessage(err)}`);
        }
      });
      this.netConn.on('netAvailable', (_data: connection.NetHandle) => {
        this.scheduleNetworkReconfigure('netAvailable');
      });
      this.netConn.on('netConnectionPropertiesChange', (data: connection.NetConnectionPropertyInfo) => {
        this.scheduleNetworkReconfigure('propertiesChange', data);
      });
      this.netConn.on('netLost', (_data: connection.NetHandle) => {
        this.scheduleNetworkReconfigure('netLost');
      });
      this.netListenerActive = true;
      this.appendDebugLog('==/vpn_ext/net_listener_registered/');
      // The uplink can change between the initial snapshot and registration.
      this.scheduleNetworkReconfigure('registered');
    } catch (err) {
      this.appendDebugLog(`==/vpn_ext/net_listener_register_exception/ ${this.errorMessage(err)}`);
    }
  }

  private unregisterNetworkListener(): void {
    if (this.netChangeDebounceTimer >= 0) {
      clearTimeout(this.netChangeDebounceTimer);
      this.netChangeDebounceTimer = -1;
    }
    if (this.netConn !== undefined) {
      try {
        this.netConn.unregister((err: BusinessError) => {
          if (err) {
            this.appendDebugLog(`==/vpn_ext/net_unregister_error/ ${this.errorMessage(err)}`);
          }
        });
      } catch (err) {
        this.appendDebugLog(`==/vpn_ext/net_unregister_exception/ ${this.errorMessage(err)}`);
      }
      this.netConn = undefined;
    }
    this.netListenerActive = false;
    this.networkEpoch++;
    this.pendingNetworkReason = '';
  }

  // A DNS notification can wake a pending check early. Always read the
  // default network again instead of installing addresses from the callback.
  private scheduleNetworkReconfigure(reason: string, props?: connection.NetConnectionPropertyInfo): void {
    if (this.closing) {
      return;
    }
    const wake = props !== undefined && ((props.connectionProperties.dnses?.length ?? 0) > 0 ||
      (this.appTunnelRules !== undefined && this.isIpv4OnlyNetwork(props.connectionProperties) !== this.tunnelIpv4Only));
    const delay = this.dnsRecovery.onChange(systemDateTime.getUptime(systemDateTime.TimeType.STARTUP),
      props?.netHandle.netId ?? -1, wake);
    if (delay < 0) {
      return;
    }
    this.networkEpoch++;
    this.pendingNetworkReason = '';
    this.armNetworkCheck(reason, delay);
  }

  private armNetworkCheck(reason: string, delay: number): void {
    if (this.netChangeDebounceTimer >= 0) {
      clearTimeout(this.netChangeDebounceTimer);
    }
    const timer = setTimeout(() => {
      if (this.closing || this.netChangeDebounceTimer !== timer) {
        return;
      }
      this.netChangeDebounceTimer = -1;
      this.onNetworkChanged(reason).catch((err: BusinessError) => {
        this.appendDebugLog(`==/vpn_ext/net_reconfigure_error/ ${this.errorMessage(err)}`);
        if (!this.closing) {
          this.writeStatus('error', false, this.errorMessage(err));
        }
      });
    }, delay);
    this.netChangeDebounceTimer = timer;
  }

  private finishNetworkCheck(reason: string, network: UnderlyingNetwork, rebuilt: boolean): void {
    const wasMissing = this.dnsRecovery.missing;
    if (this.netChangeDebounceTimer >= 0) {
      // A split-app edit can finish while a delayed DNS read is still queued.
      // Leave a fresh network event alone, cancel only a resolved DNS wait.
      if (!wasMissing || network.dns.length === 0) {
        return;
      }
      clearTimeout(this.netChangeDebounceTimer);
      this.netChangeDebounceTimer = -1;
    }
    const now = systemDateTime.getUptime(systemDateTime.TimeType.STARTUP);
    if (reason === 'appSplit' && !wasMissing) {
      this.dnsRecovery.onChange(now);
    }
    const delay = this.dnsRecovery.afterRead(now, network);
    if (delay >= 0) {
      this.armNetworkCheck('retry', delay);
      this.appendDebugLog(`==/vpn_ext/dns_retry/ net=${network.netId} delay_ms=${delay}`);
    } else if (this.dnsRecovery.missing) {
      this.appendDebugLog('==/vpn_ext/dns_retry_exhausted/');
    } else if (rebuilt && !wasMissing && reason !== 'verify') {
      this.armNetworkCheck('verify', NETWORK_SETTLE_MS);
    }
  }

  // Re-read the underlying DNS and, if the captured resolver set changed, rebuild
  // the tun. Keep the latest event's reason so a handover arriving during
  // a retry can still get its own follow-up check.
  private async onNetworkChanged(reason: string): Promise<void> {
    if (this.reconfiguring) {
      this.pendingNetworkReason = reason;
      return;
    }
    this.reconfiguring = true;
    try {
      for (;;) {
        this.pendingNetworkReason = '';
        if (this.tunFd < 0) {
          break;  // VPN not active; nothing to reconfigure
        }
        const epoch = this.networkEpoch;
        const network = await this.queryUnderlyingNetwork();
        if (this.closing) {
          break;
        }
        if (epoch !== this.networkEpoch) {
          if (!this.pendingNetworkReason) {
            break; // A newer event already has a timer.
          }
          reason = this.pendingNetworkReason;
          continue;
        }
        const underlyingDns = network.dns;
        const appSplitChanged: boolean = this.appSplitDirty;
        let rebuilt: boolean = false;
        this.appSplitDirty = false;
        if (appSplitChanged) {
          // Per-app lists are fixed at tun creation; rebuild regardless of DNS.
          this.appendDebugLog(`==/vpn_ext/app_split_reconfigure/ reason=${reason}`);
          await this.reapplyVpnConfig(network);
          rebuilt = true;
        } else if (underlyingDns.length === 0 && (this.appTunnelRules === undefined || network.netId === 0)) {
          // Keep the current routes across a transient loss. Some switches
          // deliver the last callback before the new default network is ready.
          this.appendDebugLog(`==/vpn_ext/net_change_skip_empty/ reason=${reason}`);
        } else {
          const signature = this.networkSignature(network);
          // Public resolvers already have capture routes, so a change of
          // automatic upstream can leave the captured address set identical.
          const upstreamChanged = this.upstreamConfig.auto && this.computeEffectiveUpstream(underlyingDns) !== this.upstreamDnsIp;
          if (signature === this.lastDnsCaptureSignature && !upstreamChanged) {
            this.appendDebugLog(`==/vpn_ext/net_change_noop/ reason=${reason} underlying=[${underlyingDns.join(',')}]`);
          } else {
            this.appendDebugLog(`==/vpn_ext/net_change_reconfigure/ reason=${reason} underlying=[${underlyingDns.join(',')}]`);
            await this.reapplyVpnConfig(network, true);
            rebuilt = true;
          }
        }
        if (!this.pendingNetworkReason) {
          if (!this.closing && epoch === this.networkEpoch) {
            // create() samples the network again during teardown.
            this.finishNetworkCheck(reason, rebuilt && this.appliedNetwork ? this.appliedNetwork : network, rebuilt);
          }
          break;
        }
        reason = this.pendingNetworkReason;
      }
    } finally {
      this.reconfiguring = false;
    }
  }

  // The UI writes this file in place on show. Watch just the marker, since
  // observing the entire VPN directory would also wake us on every log write.
  private watchUiResume(): void {
    try {
      const watcher = fileIo.createWatcher(this.uiWatchFilePath, CLOSE_WRITE_EVENT, () => {
        // Saving a URL rule also touches this marker. Keep the periodic
        // signature check as a fallback for missed events.
        if (!this.closing && !this.reconfiguring && this.tunFd >= 0 && this.httpsPaths.length > 0) {
          this.reloadHTTPSURLRules(false, this.httpsPaths);
        }
        if (!this.closing && this.pumpIntervalMs > 1000) {
          this.startStatusPump();
        }
      });
      watcher.start();
      this.uiWatcher = watcher;
    } catch (_) {
      this.appendDebugLog('==/vpn_ext/ui_watch_fallback/');
    }
  }

  private processCpuMs(): number {
    try {
      return process.getPastCpuTime();
    } catch (_) {
      return -1;
    }
  }

  // Piggyback on existing ticks and shutdown. Process CPU time is not a
  // battery reading, and UI marker visibility is not system foreground time.
  private samplePower(final: boolean): void {
    const now = Date.now();
    const elapsed = now - this.sampleStartMs;
    if (this.sampleStartMs === 0 || elapsed < (final ? 30000 : POWER_SAMPLE_MS)) {
      return;
    }
    const cpu = this.processCpuMs();
    const delta = this.sampleCpuMs >= 0 && cpu >= this.sampleCpuMs ? cpu - this.sampleCpuMs : -1;
    const tunCpu: number = vpnclientbridge.appTunnelCpuMillis();
    const tunDelta = this.sampleTunCpuMs >= 0 && tunCpu >= this.sampleTunCpuMs ? tunCpu - this.sampleTunCpuMs : -1;
    this.appendDebugLog(`==/vpn_ext/power_sample/ elapsed_ms=${elapsed} cpu_ms=${delta} ticks=${this.sampleTicks} ui_ticks=${this.sampleVisibleTicks} interval_ms=${this.pumpIntervalMs} tun_thread_cpu_ms=${tunDelta} ${vpnclientbridge.runtimeHealth()}`);
    this.sampleTunCpuMs = tunCpu;
    this.sampleStartMs = now;
    this.sampleCpuMs = cpu;
    this.sampleTicks = 0;
    this.sampleVisibleTicks = 0;
  }

  private startStatusPump(intervalMs: number = 1000): void {
    if (this.statusTimer >= 0) {
      clearInterval(this.statusTimer);
    }

    this.pumpIntervalMs = intervalMs;
    this.statusTimer = setInterval(() => {
      if (this.closing || this.reconfiguring || this.tunFd < 0) {
        return;
      }
      if (this.appTunnelRules !== undefined && !vpnclientbridge.appTunnelRunning()) {
        this.exitReason = 'app_tunnel_exited';
        this.appendDebugLog('==/vpn_ext/app_tunnel_exited/');
        this.writeStatus('error', false, 'The app tunnel stopped unexpectedly.');
        void this.destroyVpn();
        return;
      }
      this.checkRulesReload();
      const httpsRulesError = this.reloadHTTPSURLRules(false, this.httpsPaths);
      if (httpsRulesError !== undefined) {
        this.appendDebugLog(`==/vpn_ext/https_rules_reload_error/ ${httpsRulesError}`);
      }
      this.checkUpstreamReload();
      this.checkAppSplitReload();
      if (this.reconfiguring) {
        return;
      }
      this.checkLogMaintenance();
      // Pick up live notify.json edits (toggle / interval / language) and refresh
      // the persistent stats notification. Runs before the idle early-return
      // below so the notification stays live even while the UI isn't watching.
      this.checkNotifyConfigReload();
      if (this.notificationEnabled) {
        this.checkNotifyCountsReload();
        this.updateStatsNotification(false);
      }
      // Repeat the steady-state "running" stamp every second only while the UI
      // is actually watching; otherwise a slow heartbeat keeps the snapshot
      // alive for the watchdog without waking flash every second all day.
      // Phase transitions elsewhere still call writeStatus directly and are
      // never deferred.
      const watching = this.isUiWatching();
      this.sampleTicks++;
      if (watching) {
        this.sampleVisibleTicks++;
      }
      this.samplePower(false);
      // Without file events stay below the UI's 5 s launch grace.
      const idleInterval = this.uiWatcher === undefined ? 3000 : IDLE_PUMP_MS;
      const nextInterval = watching || this.notificationEnabled ? 1000 : idleInterval;
      if (intervalMs !== nextInterval) {
        this.startStatusPump(nextInterval);
      }
      // A reconfigure can write between ticks. Write early if waiting until
      // the following tick would miss the UI's stale-status deadline.
      if (!watching && Date.now() - this.lastStatusWriteMs + nextInterval < IDLE_STATUS_HEARTBEAT_MS + 1000) {
        return;
      }
      this.writeStatus(
        'running',
        true,
        this.runningVpnNote()
      );
    }, intervalMs);
  }

  // True while the UI marks itself visible by touching vpn/ui_watch (it stops
  // touching it when hidden, so staleness means nobody reads status.json).
  private isUiWatching(): boolean {
    try {
      const stat = fileIo.statSync(this.uiWatchFilePath);
      return Date.now() - stat.mtime * 1000 <= UI_WATCH_FRESH_MS;
    } catch (_) {
      return false;
    }
  }

  // ---- Persistent stats notification ---------------------------------------

  private notifyConfigSignature(): string {
    try {
      const stat = fileIo.statSync(this.notifyConfigFilePath);
      return `${stat.ino}:${stat.mtimeNs ?? stat.mtime}:${stat.size}`;
    } catch (_) {
      return '';
    }
  }

  // (Re)load vpn/notify.json into the notification config fields. A missing or
  // garbled file means "no stats notification" rather than a half-localized one.
  private loadNotifyConfig(): void {
    const content: string = this.readTextFile(this.notifyConfigFilePath);
    if (content.trim().length === 0) {
      this.notificationEnabled = false;
      return;
    }
    try {
      const cfg = JSON.parse(content) as NotifyConfig;
      this.notificationEnabled = cfg?.enabled === true;
      const secs: number = typeof cfg?.refreshSeconds === 'number' && cfg.refreshSeconds >= 1
        ? Math.min(MAX_NOTIFICATION_REFRESH_SECONDS, Math.floor(cfg.refreshSeconds))
        : DEFAULT_NOTIFICATION_REFRESH_SECONDS;
      this.notificationRefreshMs = secs * 1000;
      this.notificationTitle = typeof cfg?.title === 'string' && cfg.title.length > 0 ? cfg.title : 'DNS';
      this.notificationBlockedLabel = typeof cfg?.blockedLabel === 'string' && cfg.blockedLabel.length > 0
        ? cfg.blockedLabel : 'Blocked';
      this.notificationAllowedLabel = typeof cfg?.allowedLabel === 'string' && cfg.allowedLabel.length > 0
        ? cfg.allowedLabel : 'Allowed';
      this.notificationTotalLabel = typeof cfg?.totalLabel === 'string' && cfg.totalLabel.length > 0
        ? cfg.totalLabel : 'Total';
    } catch (_) {
      this.notificationEnabled = false;
    }
  }

  // Detect live edits to notify.json (toggle / interval / language) and apply
  // them: turning the feature off cancels the notification; any other change
  // forces an immediate refresh so new labels/interval show without a restart.
  private checkNotifyConfigReload(): void {
    const signature: string = this.notifyConfigSignature();
    if (signature === this.lastNotifyConfigSignature) {
      return;
    }
    this.lastNotifyConfigSignature = signature;
    this.loadNotifyConfig();
    this.appendDebugLog(`==/vpn_ext/notify_config_reload/ enabled=${this.notificationEnabled} refresh_ms=${this.notificationRefreshMs}`);
    if (!this.notificationEnabled) {
      if (this.notificationActive) {
        this.cancelStatsNotification();
      }
      return;
    }
    this.updateStatsNotification(true);
  }

  private notifyCountsSignature(): string {
    try {
      const stat = fileIo.statSync(this.notifyCountsFilePath);
      return `${stat.mtime}:${stat.size}`;
    } catch (_) {
      return '';
    }
  }

  // Load the cumulative baseline the UI captured. Absent file => all zeros, which
  // degrades to showing the pure native session counts.
  private loadNotifyCounts(): void {
    const content: string = this.readTextFile(this.notifyCountsFilePath);
    if (content.trim().length === 0) {
      return;
    }
    try {
      const c = JSON.parse(content) as NotifyCounts;
      this.notifyBaseCumAllowed = this.safeCount(c?.cumAllowed);
      this.notifyBaseCumBlocked = this.safeCount(c?.cumBlocked);
      this.notifyBaseNatAllowed = this.safeCount(c?.natAllowed);
      this.notifyBaseNatBlocked = this.safeCount(c?.natBlocked);
    } catch (_) {
    }
  }

  private safeCount(value: number): number {
    return typeof value === 'number' && Number.isFinite(value) && value >= 0 ? Math.floor(value) : 0;
  }

  // Pick up a fresh baseline from the UI and refresh the notification with it.
  private checkNotifyCountsReload(): void {
    const signature: string = this.notifyCountsSignature();
    if (signature === this.lastNotifyCountsSignature) {
      return;
    }
    this.lastNotifyCountsSignature = signature;
    this.loadNotifyCounts();
    this.updateStatsNotification(true);
  }

  // Recompute the notification text from the live native counters and republish
  // when it changed (and the refresh interval has elapsed). Dedup-on-text means
  // an idle device with no new queries causes no flash/CPU wakeups.
  private updateStatsNotification(force: boolean): void {
    if (this.tunFd < 0) {
      return;
    }
    if (!this.notificationEnabled) {
      if (this.notificationActive) {
        this.cancelStatsNotification();
      }
      return;
    }
    const now: number = Date.now();
    if (!force && now - this.lastNotificationPublishMs < this.notificationRefreshMs) {
      return;
    }
    // Cumulative (matches the home page) = UI baseline + the live native session
    // delta since that baseline was captured. The delta is clamped at 0 so a
    // native restart (counters reset to 0) can't make the total go backwards; the
    // UI re-baselines to the true cumulative on its next foreground refresh.
    const stats: NativeStats = this.parseNativeStats();
    const allowed: number =
      this.notifyBaseCumAllowed + Math.max(0, Math.max(0, stats.allowedQueries) - this.notifyBaseNatAllowed);
    const blocked: number =
      this.notifyBaseCumBlocked + Math.max(0, Math.max(0, stats.blockedQueries) - this.notifyBaseNatBlocked);
    const total: number = allowed + blocked;
    const text: string =
      `${this.notificationBlockedLabel} ${this.formatCount(blocked)}    ` +
      `${this.notificationAllowedLabel} ${this.formatCount(allowed)}    ` +
      `${this.notificationTotalLabel} ${this.formatCount(total)}`;
    if (!force && text === this.lastNotificationText) {
      return;
    }
    this.lastNotificationText = text;
    this.lastNotificationPublishMs = now;
    void this.publishStatsNotification(this.notificationTitle, text);
  }

  private async ensureNotificationWantAgent(): Promise<WantAgent | undefined> {
    if (this.notificationWantAgent !== undefined) {
      return this.notificationWantAgent;
    }
    try {
      const info: wantAgent.WantAgentInfo = {
        wants: [{ bundleName: APP_BUNDLE_NAME, moduleName: 'entry', abilityName: ENTRY_ABILITY_NAME }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG],
      };
      this.notificationWantAgent = await wantAgent.getWantAgent(info);
    } catch (err) {
      this.appendDebugLog(`==/vpn_ext/notify_wantagent_error/ ${this.errorMessage(err)}`);
    }
    return this.notificationWantAgent;
  }

  private async publishStatsNotification(title: string, text: string): Promise<void> {
    try {
      const agent: WantAgent | undefined = await this.ensureNotificationWantAgent();
      const request: notificationManager.NotificationRequest = {
        id: STATS_NOTIFICATION_ID,
        // CONTENT_INFORMATION defaults to a silent LEVEL_MIN slot, so the
        // every-N-seconds republish doesn't sound/vibrate. (SERVICE_INFORMATION
        // is LEVEL_HIGH and re-alerts on every update — the reported buzzing.)
        notificationSlotType: notificationManager.SlotType.CONTENT_INFORMATION,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: title,
            text: text,
          },
        },
        // Ongoing = sticky "running" notification the user can't casually swipe
        // away; cleared explicitly when the filter stops or the feature is off.
        isOngoing: true,
        isUnremovable: false,
        tapDismissed: false,
        wantAgent: agent,
      };
      await notificationManager.publish(request);
      this.notificationActive = true;
    } catch (err) {
      this.appendDebugLog(`==/vpn_ext/notify_publish_error/ ${this.errorMessage(err)}`);
    }
  }

  private cancelStatsNotification(): void {
    this.lastNotificationText = '';
    this.lastNotificationPublishMs = 0;
    if (!this.notificationActive) {
      return;
    }
    this.notificationActive = false;
    notificationManager.cancel(STATS_NOTIFICATION_ID).catch((err: BusinessError) => {
      this.appendDebugLog(`==/vpn_ext/notify_cancel_error/ ${this.errorMessage(err)}`);
    });
  }

  // Group digits with thin separators (e.g. 12,345) for the notification line.
  private formatCount(value: number): string {
    const digits: string = `${Math.max(0, Math.floor(value))}`;
    return digits.replace(/\B(?=(\d{3})+(?!\d))/g, ',');
  }

  // Parse upstream.txt into the auto flag + the manual/fallback resolver list. An
  // "__AUTO__" first line turns on auto mode; the rest is the fallback.
  private parseUpstreamConfig(content: string): UpstreamConfig {
    const lines: string[] = content.split(/[\r\n]+/).map((l: string) => l.trim()).filter((l: string) => l.length > 0);
    if (lines.length > 0 && lines[0] === UPSTREAM_AUTO_MARKER) {
      return { auto: true, manual: this.parseUpstreamList(lines.slice(1).join('\n')) };
    }
    return { auto: false, manual: this.parseUpstreamList(content) };
  }

  // Keep only valid, de-duplicated resolver entries. Full mode also allows
  // DoH/DoT/hostname forms; the lightweight engine is restricted to IP literals.
  private parseUpstreamList(content: string): string {
    return effectiveResolvers(content, this.filterMode === FILTER_MODE_FULL).join('\n');
  }

  // Filter the system/router resolvers down to ones usable as a plain upstream:
  // drop our own tun/dns addresses, loopback, and IPv6 link-local (no scope id).
  private upstreamFromUnderlyingDns(underlyingDns: string[]): string {
    const skip: string[] = [DNS_SERVER_IP, DNS_SERVER_IPV6, TUN_ADDRESS_IP, TUN_ADDRESS_IPV6];
    const out: string[] = [];
    underlyingDns.forEach((raw: string) => {
      const ip: string = raw.trim();
      if (ip.length === 0 || skip.includes(ip) || out.includes(ip)) {
        return;
      }
      if (ip.startsWith('127.') || ip === '::1' || ip === '0.0.0.0' || ip === '::') {
        return;
      }
      const lower: string = ip.toLowerCase();
      if (lower.startsWith('fe80') || lower.includes('%')) {
        return;  // IPv6 link-local / scoped — unusable as a bare upstream
      }
      if (!plainResolver(ip)) {
        return;
      }
      out.push(ip);
    });
    return out.join('\n');
  }

  // The resolver(s) actually used: in auto mode the live system/router DNS, with
  // the manual list as the fallback when none are usable.
  private computeEffectiveUpstream(underlyingDns: string[], config: UpstreamConfig = this.upstreamConfig): string {
    if (!config.auto) {
      return config.manual;
    }
    const fromSystem: string = this.upstreamFromUnderlyingDns(underlyingDns);
    return fromSystem.length > 0 ? fromSystem : config.manual;
  }

  // Full mode: (re)generate AdGuardHome.yaml from the current upstream resolvers
  // and rule set. AdGuardHome unmarshals this onto its built-in defaults, so we
  // only emit the mobile-specific overrides (loopback binds, our upstreams, the
  // user rules, and no remote filter lists).
  private writeAghConfig(): void {
    const upstreams: string[] = [];
    for (const raw of this.upstreamDnsIp.split(/[\s,;\n]+/)) {
      const ip: string = raw.trim();
      if (ip.length > 0 && !upstreams.includes(ip)) {
        upstreams.push(ip);
      }
    }
    if (upstreams.length === 0) {
      upstreams.push(UPSTREAM_DNS_IP);
    }

    const allowlist: string[] | undefined = this.appSplitDnsAllowlist;
    const rules: string[] = allowlist === undefined
      ? this.readTextFile(this.rulesFilePath).split('\n').map((line: string) => line.trim())
        .filter((line: string) => line.length > 0)
      : appSplitDnsAllowlistRules(allowlist, '/^.*$/');

    const filters: AghFilterEntry[] = allowlist === undefined ? this.parseAghFilters() : [];
    const vpnDir = `${this.context.filesDir}/${VPN_DIR_NAME}`;
    filters.forEach((filter: AghFilterEntry) => {
      if (filter.enabled) {
        seedAghSubscriptionCache(vpnDir, this.aghWorkDirPath, filter.url, filter.id);
      }
    });
    const yaml: string = this.buildAghConfigYaml(upstreams, rules, filters);
    if (!this.writeTextFile(this.aghConfigFilePath, yaml)) {
      throw new Error('Failed to write the full DNS engine configuration.');
    }
    const filterCount: number = filters.length;
    const rewriteCount: number = allowlist === undefined ? this.parseAghRewrites().length : 0;
    const adv: AghAdvancedConfig = this.parseAghAdvanced();
    hilog.info(DOMAIN, TAG,
      '==/vpn_ext/agh_config_written/ upstreams=%{public}d rules=%{public}d filters=%{public}d rewrites=%{public}d blocking=%{public}s upstream_mode=%{public}s',
      upstreams.length, rules.length, filterCount, rewriteCount, this.normalizeBlockingMode(adv.blockingMode),
      normalizeUpstreamMode(adv.upstreamMode));
    this.appendDebugLog(`==/vpn_ext/agh_config_written/ upstreams=${upstreams.length} rules=${rules.length} filters=${filterCount} rewrites=${rewriteCount} blocking=${this.normalizeBlockingMode(adv.blockingMode)} upstream_mode=${normalizeUpstreamMode(adv.upstreamMode)} dnssec=${adv.enableDnssec} cache=${adv.cacheEnabled} ratelimit=${Math.max(0, Math.floor(adv.ratelimit))}`);
  }

  private yamlQuote(value: string): string {
    return `"${value.replace(/\\/g, '\\\\').replace(/"/g, '\\"')}"`;
  }

  private buildAghConfigYaml(upstreams: string[], rules: string[], filters: AghFilterEntry[]): string {
    const upstreamLines: string = upstreams.map((u: string) => `    - ${this.yamlQuote(u)}`).join('\n');
    // bootstrap_dns must be plain IPs — it is what resolves DoH/DoT hostnames, so
    // feeding it a DoH URL would deadlock the bootstrap. Keep only IP upstreams and
    // fall back to the default resolver when every upstream is encrypted.
    const bootstrapIps: string[] = upstreams.filter((u: string) => plainResolver(u));
    if (bootstrapIps.length === 0) {
      bootstrapIps.push(UPSTREAM_DNS_IP);
    }
    const bootstrapLines: string = bootstrapIps.map((u: string) => `    - ${this.yamlQuote(u)}`).join('\n');
    const userRulesBlock: string = rules.length > 0
      ? `user_rules:\n${rules.map((r: string) => `  - ${this.yamlQuote(r)}`).join('\n')}`
      : 'user_rules: []';

    const rewrites: AghRewriteEntry[] = this.appSplitDnsAllowlist === undefined ? this.parseAghRewrites() : [];
    const adv: AghAdvancedConfig = this.parseAghAdvanced();

    // Advanced DNS settings (inline into the dns: block). Ratelimit defaults to
    // 0 (unlimited): the C++ relay funnels every query through the single
    // 127.0.0.1 source, so AdGuardHome's per-client rate limit would otherwise
    // throttle the whole device.
    const cacheSize: number = adv.cacheEnabled ? Math.max(0, Math.floor(adv.cacheSizeMb)) * 1024 * 1024 : 0;
    const cacheOptimistic: boolean = adv.cacheEnabled && adv.cacheOptimistic;
    const ratelimit: number = Math.max(0, Math.floor(adv.ratelimit));

    // Online filter subscriptions -> AdGuardHome remote filter lists. Empty list
    // keeps the device on user_rules only; AdGuardHome downloads enabled lists a
    // few seconds after start (default filters_update_interval).
    let filtersBlock: string;
    if (filters.length === 0) {
      filtersBlock = 'filters: []';
    } else {
      const entries: string[] = [];
      filters.forEach((f: AghFilterEntry) => {
        entries.push(`  - enabled: ${f.enabled ? 'true' : 'false'}`);
        entries.push(`    url: ${this.yamlQuote(f.url)}`);
        entries.push(`    name: ${this.yamlQuote(f.name)}`);
        entries.push(`    id: ${f.id}`);
      });
      filtersBlock = `filters:\n${entries.join('\n')}`;
    }

    // filtering: block carries the blocking mode and the DNS rewrites. Only the
    // keys we emit override AdGuardHome's defaults; the rest stay default.
    const blockingMode: string = this.appSplitDnsAllowlist === undefined
      ? this.normalizeBlockingMode(adv.blockingMode) : 'nxdomain';
    let rewritesBlock: string;
    if (rewrites.length === 0) {
      rewritesBlock = '  rewrites: []';
    } else {
      const rw: string[] = [];
      rewrites.forEach((r: AghRewriteEntry) => {
        rw.push(`    - domain: ${this.yamlQuote(r.domain)}`);
        rw.push(`      answer: ${this.yamlQuote(r.answer)}`);
      });
      rewritesBlock = `  rewrites:\n${rw.join('\n')}`;
    }
    const filteringBlock: string = `filtering:\n  blocking_mode: ${this.yamlQuote(blockingMode)}\n${rewritesBlock}`;

    const lines: string[] = [
      `schema_version: ${AGH_SCHEMA_VERSION}`,
      'http:',
      `  address: 127.0.0.1:${this.aghHttpPort}`,
      'dns:',
      '  bind_hosts:',
      '    - 127.0.0.1',
      `  port: ${AGH_DNS_PORT}`,
      `  aaaa_disabled: ${this.blockAaaa || this.tunnelIpv4Only}`,
      '  upstream_dns:',
      upstreamLines,
      '  bootstrap_dns:',
      bootstrapLines,
      upstreamModeYaml(adv.upstreamMode),
      `  enable_dnssec: ${adv.enableDnssec ? 'true' : 'false'}`,
      `  cache_size: ${cacheSize}`,
      `  cache_optimistic: ${cacheOptimistic ? 'true' : 'false'}`,
      `  ratelimit: ${ratelimit}`,
      // Embedded AGH flushes after 500 ms or half a ring, and again on shutdown.
      'querylog:',
      '  enabled: true',
      '  file_enabled: true',
      '  size_memory: 1024',
      '  interval: 24h',
      // The app keeps its own persistent counters (DnsStats); AdGuardHome's
      // statistics module would redundantly maintain stats.db on disk. Disabling
      // it saves that I/O — the web panel's dashboard charts go empty, but its
      // query log page still works.
      'statistics:',
      '  enabled: false',
      filtersBlock,
      filteringBlock,
      userRulesBlock,
      '',
    ];
    return lines.join('\n');
  }

  private normalizeBlockingMode(mode: string): string {
    if (mode === 'nxdomain' || mode === 'refused' || mode === 'null_ip' || mode === 'custom_ip'
      || mode === 'default') {
      return mode;
    }
    return 'default';
  }

  private parseAghFilters(): AghFilterEntry[] {
    const out: AghFilterEntry[] = [];
    try {
      const arr = JSON.parse(this.aghFiltersJson.length > 0 ? this.aghFiltersJson : '[]') as AghFilterEntry[];
      if (Array.isArray(arr)) {
        arr.forEach((f: AghFilterEntry) => {
          const url: string = typeof f?.url === 'string' ? f.url.trim() : '';
          if (url.length === 0) {
            return;
          }
          out.push({
            id: aghSubscriptionId(url),
            name: typeof f?.name === 'string' && f.name.length > 0 ? f.name : url,
            url: url,
            enabled: f?.enabled !== false,
          });
        });
      }
    } catch (_) {
    }
    return out;
  }

  private parseAghRewrites(): AghRewriteEntry[] {
    const out: AghRewriteEntry[] = [];
    try {
      const arr = JSON.parse(this.aghRewritesJson.length > 0 ? this.aghRewritesJson : '[]') as AghRewriteEntry[];
      if (Array.isArray(arr)) {
        arr.forEach((r: AghRewriteEntry) => {
          const domain: string = typeof r?.domain === 'string' ? r.domain.trim() : '';
          const answer: string = typeof r?.answer === 'string' ? r.answer.trim() : '';
          if (domain.length === 0 || answer.length === 0) {
            return;
          }
          out.push({ domain: domain, answer: answer });
        });
      }
    } catch (_) {
    }
    return out;
  }

  private parseAghAdvanced(): AghAdvancedConfig {
    const def: AghAdvancedConfig = {
      blockingMode: 'default',
      upstreamMode: 'load_balance',
      enableDnssec: false,
      cacheEnabled: true,
      cacheSizeMb: 4,
      // Default on: answering from an expired entry with a background refresh
      // avoids synchronous upstream round-trips (= radio wakeups). Must match
      // defaultAdvancedDnsConfig in Index.ets.
      cacheOptimistic: true,
      ratelimit: 0,
    };
    if (this.aghAdvancedJson.trim().length === 0) {
      return def;
    }
    try {
      const a = JSON.parse(this.aghAdvancedJson) as AghAdvancedConfig;
      return {
        blockingMode: typeof a?.blockingMode === 'string' ? a.blockingMode : def.blockingMode,
        upstreamMode: typeof a?.upstreamMode === 'string' ? a.upstreamMode : def.upstreamMode,
        enableDnssec: typeof a?.enableDnssec === 'boolean' ? a.enableDnssec : def.enableDnssec,
        cacheEnabled: typeof a?.cacheEnabled === 'boolean' ? a.cacheEnabled : def.cacheEnabled,
        cacheSizeMb: typeof a?.cacheSizeMb === 'number' && a.cacheSizeMb >= 0 ? a.cacheSizeMb : def.cacheSizeMb,
        cacheOptimistic: typeof a?.cacheOptimistic === 'boolean' ? a.cacheOptimistic : def.cacheOptimistic,
        ratelimit: typeof a?.ratelimit === 'number' && a.ratelimit >= 0 ? a.ratelimit : def.ratelimit,
      };
    } catch (_) {
      return def;
    }
  }

  private rulesFileSignature(): string {
    try {
      const stat = fileIo.statSync(this.rulesFilePath);
      return `${stat.ino}:${stat.mtimeNs ?? stat.mtime}:${stat.size}`;
    } catch (_) {
      return '';
    }
  }

  // Two atomic replacements can reuse the same inode, second and size.
  // Compare the small upstream list itself. Empty resets the default, while
  // an unreadable file must leave the live resolver unchanged.
  private readUpstreamSnapshot(): string | undefined {
    try {
      return fileIo.readTextSync(this.upstreamDnsFilePath);
    } catch (_) {
      return undefined;
    }
  }

  // Apply an upstream DNS change live: when the UI rewrites the upstream file,
  // switch the running filter's resolver (and flush its cache) without a
  // full VPN restart.
  private checkUpstreamReload(): void {
    // In full mode the embedded AdGuardHome owns the upstream; applying it to
    // the lightweight engine would corrupt the loopback relay. Upstream changes
    // take effect on the next filter restart.
    if (this.filterMode === FILTER_MODE_FULL || this.upstreamReloadPending) {
      return;
    }
    const snapshot = this.readUpstreamSnapshot();
    if (snapshot === undefined || snapshot === this.lastUpstreamSnapshot) {
      return;
    }
    // Auto mode needs the live underlying DNS (async); manual is immediate.
    void this.applyUpstreamLive(snapshot);
  }

  private async applyUpstreamLive(snapshot: string): Promise<void> {
    const owner = this.vpnConnection;
    this.upstreamReloadPending = true;
    try {
      const config = this.parseUpstreamConfig(snapshot);
      const underlyingDns: string[] = config.auto ? (await this.queryUnderlyingNetwork()).dns : [];
      if (this.closing || this.reconfiguring || owner !== this.vpnConnection || this.tunFd < 0 ||
        (config.auto && snapshot !== this.readUpstreamSnapshot())) {
        return;
      }
      const nextUpstream: string = this.computeEffectiveUpstream(underlyingDns, config);
      if (nextUpstream === this.upstreamDnsIp) {
        this.upstreamConfig = config;
        this.lastUpstreamSnapshot = snapshot;
        return;
      }
      const err: string | undefined = vpnclientbridge.setUpstreamDns(nextUpstream);
      if (err !== undefined) {
        hilog.error(DOMAIN, TAG, '==/vpn_ext/upstream_set_error/ %{public}s', err);
        this.appendDebugLog(`==/vpn_ext/upstream_set_error/ ${err}`);
      } else {
        this.upstreamConfig = config;
        this.upstreamDnsIp = nextUpstream;
        this.lastUpstreamSnapshot = snapshot;
        hilog.info(DOMAIN, TAG, '==/vpn_ext/upstream_set/ upstream=%{public}s', nextUpstream);
        this.appendDebugLog(`==/vpn_ext/upstream_set/ auto=${config.auto} upstream=${nextUpstream.replace(/\n/g, ',')}`);
      }
    } catch (err) {
      this.appendDebugLog(`==/vpn_ext/upstream_set_exception/ ${this.errorMessage(err)}`);
    } finally {
      this.upstreamReloadPending = false;
    }
  }

  // Apply rule edits live: when the UI rewrites the rules file, hot-swap the
  // running filter's rule set instead of forcing a full VPN restart.
  private reloadHTTPSURLRules(force: boolean, paths: string): string | undefined {
    if (paths.length === 0 && !force) {
      return undefined;
    }
    const signature = paths.length > 0 ? this.rulesFileSignature() : '';
    if (!force && signature === this.lastHTTPSRulesSignature) {
      return undefined;
    }
    const error: string | undefined = vpnclientbridge.reloadHTTPSURLRules(paths.length > 0 ? this.rulesFilePath : '');
    if (error === undefined) {
      this.lastHTTPSRulesSignature = signature;
      if (!force) {
        this.appendDebugLog('==/vpn_ext/https_rules_reloaded/');
      }
    }
    return error;
  }

  private checkRulesReload(): void {
    // In full mode rules are baked into AdGuardHome.yaml at start; AdGuardHome
    // is not hot-reloaded here. Rule changes take effect on the next restart.
    if (this.filterMode === FILTER_MODE_FULL || this.appSplitDnsAllowlist !== undefined) {
      return;
    }
    const signature: string = this.rulesFileSignature();
    if (signature.length === 0 || signature === this.lastRulesSignature) {
      return;
    }
    try {
      const err: string | undefined = vpnclientbridge.reloadDnsRules(this.rulesFilePath);
      if (err !== undefined) {
        hilog.error(DOMAIN, TAG, '==/vpn_ext/rules_reload_error/ %{public}s', err);
        this.appendDebugLog(`==/vpn_ext/rules_reload_error/ ${err}`);
      } else {
        this.lastRulesSignature = signature;
        hilog.info(DOMAIN, TAG, '==/vpn_ext/rules_reloaded/ rules=%{public}s', this.rulesFilePath);
        this.appendDebugLog(`==/vpn_ext/rules_reloaded/ rules=${this.rulesFilePath}`);
      }
    } catch (err) {
      this.appendDebugLog(`==/vpn_ext/rules_reload_exception/ ${this.errorMessage(err)}`);
    }
  }

  private async destroyVpn(): Promise<void> {
    if (this.closing) {
      return;
    }
    this.closing = true;
    this.appendDebugLog(`==/vpn_ext/teardown/ session=${this.sessionId} reason=${this.exitReason} phase=${this.lastPhase} ${vpnclientbridge.runtimeHealth()}`);
    this.samplePower(true);
    try {
      this.uiWatcher?.stop();
    } catch (_) {
    }
    this.uiWatcher = undefined;
    this.unregisterNetworkListener();
    this.cancelStatsNotification();
    if (this.statusTimer >= 0) {
      clearInterval(this.statusTimer);
      this.statusTimer = -1;
    }

    const nativeError: string | undefined = vpnclientbridge.stopDnsFilter();
    if (nativeError !== undefined) {
      hilog.error(DOMAIN, TAG, '==/vpn_ext/native_stop_error/ %{public}s', nativeError);
      this.appendDebugLog(`==/vpn_ext/native_stop_error/ ${nativeError}`);
    } else {
      hilog.info(DOMAIN, TAG, '%{public}s', '==/vpn_ext/native_stop_ok/');
      this.appendDebugLog('==/vpn_ext/native_stop_ok/');
    }

    if (this.vpnConnection !== undefined) {
      try {
        await this.vpnConnection.destroy();
      } catch (err) {
        hilog.error(DOMAIN, TAG, '==/vpn_ext/connection_destroy_error/ %{public}s', this.errorMessage(err));
        this.appendDebugLog(`==/vpn_ext/connection_destroy_error/ ${this.errorMessage(err)}`);
      }
    }

    const preserveFailure: boolean = this.lastPhase === 'error';
    this.teardownComplete = true;
    this.tunFd = -1;
    if (preserveFailure) {
      this.writeStatus('error', false, this.lastNote);
    } else {
      this.writeStatus('stopped', false, 'VPN has been stopped.');
    }
  }

  private parseNativeStats(): NativeStats {
    try {
      return JSON.parse(vpnclientbridge.getStats()) as NativeStats;
    } catch (err) {
      return {
        running: false,
        tunFd: this.tunFd,
        startedAtMs: 0,
        totalPackets: 0,
        totalBytes: 0,
        ipv4Packets: 0,
        ipv6Packets: 0,
        tcpPackets: 0,
        udpPackets: 0,
        dnsPackets: 0,
        allowedQueries: 0,
        blockedQueries: 0,
        loggedQueries: 0,
        dnsCacheHits: 0,
        dnsCacheMisses: 0,
        lastQueryDomain: '',
        lastMatchedRule: '',
        lastError: this.errorMessage(err),
      };
    }
  }

  // NOTE: `note` strings are fixed English (this process has no access to the
  // in-app language override); the UI localizes them by exact match in
  // Index.normalizeStatusSnapshot. When adding/changing a note here, add the
  // matching i18n mapping there too, or it will surface in English.
  private writeStatus(phase: string, running: boolean, note: string): void {
    this.lastPhase = phase;
    this.lastRunning = running;
    this.lastNote = note;
    this.lastStatusWriteMs = Date.now();
    const snapshot: StatusSnapshot = {
      sessionId: this.sessionId,
      extensionPid: process.pid,
      exitReason: this.exitReason,
      teardownComplete: this.teardownComplete,
      httpsRulesSignature: running && this.httpsPaths.length > 0 ? this.lastHTTPSRulesSignature : '',
      phase: phase,
      running: running,
      note: note,
      updatedAt: new Date().toISOString(),
      tunFd: this.tunFd,
      nativeStats: this.parseNativeStats(),
      effectiveUpstream: this.upstreamDnsIp,
      upstreamAuto: this.upstreamConfig.auto,
    };
    const loaded = snapshot.nativeStats.loadedSubscriptions;
    if (!running) {
      this.lastLoadedSubscriptions = -1;
    } else if (loaded !== undefined && loaded !== this.lastLoadedSubscriptions) {
      this.lastLoadedSubscriptions = loaded;
      this.appendDebugLog(`==/vpn_ext/subscriptions_loaded/ mode=${this.filterMode} count=${loaded}`);
    }
    // A reader must never see a truncated heartbeat during a concurrent write.
    const finishing = this.closing || phase === 'stopping';
    const pending = this.statusFilePath + (finishing ? '.ending.' + this.sessionId : '.pending');
    if (this.writeTextFile(pending, JSON.stringify(snapshot))) {
      try {
        if (finishing && !ownsVpnStatus(this.readTextFile(this.statusFilePath), this.sessionId)) {
          this.appendDebugLog(`==/vpn_ext/skip_late_status/ session=${this.sessionId} phase=${phase}`);
          fileIo.unlinkSync(pending);
          return;
        }
        fileIo.renameSync(pending, this.statusFilePath);
        publishHeartbeat(this.context.filesDir, phase);
      } catch (err) {
        this.appendDebugLog(`==/vpn_ext/status_rename_error/ ${this.errorMessage(err)}`);
      }
    }
  }

  private readTextFile(path: string): string {
    try {
      return fileIo.readTextSync(path);
    } catch (_) {
      return '';
    }
  }

  private writeTextFile(path: string, content: string): boolean {
    let f: fileIo.File | undefined = undefined;
    try {
      f = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      // TRUNC already produced the desired empty file. Some devices reject
      // a zero-length write when the last active rule is switched off.
      if (content.length > 0) {
        fileIo.writeSync(f.fd, content);
      }
      return true;
    } catch (err) {
      hilog.error(DOMAIN, TAG, '==/vpn_ext/write_file_error/ path=%{public}s err=%{public}s', path,
        this.errorMessage(err));
      this.appendDebugLog(`==/vpn_ext/write_file_error/ path=${path} err=${this.errorMessage(err)}`);
      return false;
    } finally {
      if (f !== undefined) {
        try {
          fileIo.closeSync(f);
        } catch (_) {
        }
      }
    }
  }

  private appendDebugLog(line: string): void {
    let f: fileIo.File | undefined = undefined;
    try {
      f = fileIo.openSync(this.debugLogFilePath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.APPEND);
      fileIo.writeSync(f.fd, `${new Date().toISOString()} ${line}\n`);
    } catch (_) {
    } finally {
      if (f !== undefined) {
        try {
          fileIo.closeSync(f);
        } catch (_) {
        }
      }
    }
  }

  private errorMessage(err: Object): string {
    try {
      const msg = (err as Error).message;
      if (msg.length > 0) {
        return msg;
      }
    } catch (_) {
    }

    try {
      return JSON.stringify(err);
    } catch (_) {
      return `${err}`;
    }
  }
}
