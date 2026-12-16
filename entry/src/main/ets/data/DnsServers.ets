export const DEFAULT_RESOLVER = '119.29.29.29';

export interface DnsServer {
  value: string;
  name: string;
  protocol: string;
  custom: boolean;
  advanced: boolean;
  position: number;
}

interface Preset {
  value: string;
  name: string;
}

const PRESETS: Preset[] = [
  { value: DEFAULT_RESOLVER, name: 'DNSPod' },
  { value: '223.5.5.5', name: 'AliDNS' },
  { value: '180.76.76.76', name: 'Baidu' },
  { value: '94.140.14.14', name: 'AdGuard' },
  { value: 'https://dns.alidns.com/dns-query', name: 'AliDNS' },
  { value: 'https://doh.pub/dns-query', name: 'DNSPod' },
  { value: 'https://dns.adguard-dns.com/dns-query', name: 'AdGuard' },
  { value: 'tls://dns.alidns.com', name: 'AliDNS' }
];

export function resolverList(raw: string): string[] {
  return Array.from(new Set<string>(raw.split(/[\s,;]+/).filter((v: string) => v.length > 0)));
}

function ipv4(value: string): boolean {
  const parts = value.split('.');
  return parts.length === 4 && parts.every((part: string) => /^(0|[1-9]\d{0,2})$/.test(part) && Number(part) <= 255);
}

export function plainResolver(value: string): boolean {
  if (!value.includes(':')) {
    return ipv4(value);
  }
  let ip = value;
  if (ip.includes('.')) {
    const start = ip.lastIndexOf(':') + 1;
    if (!ipv4(ip.slice(start))) {
      return false;
    }
    ip = ip.slice(0, start) + '0:0';
  }
  const halves = ip.split('::');
  if (halves.length > 2) {
    return false;
  }
  let groups = 0;
  for (const half of halves) {
    if (half.length === 0) {
      continue;
    }
    for (const part of half.split(':')) {
      if (!/^[0-9a-fA-F]{1,4}$/.test(part)) {
        return false;
      }
      groups++;
    }
  }
  return halves.length === 2 ? groups < 8 : groups === 8;
}

export function advancedResolver(value: string): boolean {
  if (value.startsWith('[/')) {
    const end = value.indexOf('/]', 2);
    if (end < 0) {
      return false;
    }
    const target = value.slice(end + 2);
    return target === '#' || plainResolver(target) || advancedTarget(target);
  }
  return advancedTarget(value);
}

function advancedTarget(value: string): boolean {
  if (/^sdns:\/\/[a-zA-Z0-9_-]+=*$/i.test(value)) {
    return true;
  }
  const scheme = /^(udp|tcp|tls|https|h3|quic):\/\//i.exec(value);
  const target = scheme ? value.slice(scheme[0].length).split(/[/?#]/)[0] : value;
  const parts = /^(\[[a-fA-F0-9:.]+\]|[A-Za-z0-9.-]+)(?::(\d{1,5}))?$/.exec(target);
  if (!parts || (parts[2] && (Number(parts[2]) === 0 || Number(parts[2]) > 65535))) {
    return false;
  }
  const host = parts[1];
  if (host.startsWith('[')) {
    return host.includes(':') && plainResolver(host.slice(1, -1));
  }
  if (/^[0-9.]+$/.test(host)) {
    return (scheme !== null || !!parts[2]) && ipv4(host);
  }
  return (scheme !== null || host.includes('.')) &&
    /^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*\.?$/.test(host);
}

// Keep the implicit default out of the saved selection. Adding an encrypted
// server to an empty list must not silently enable a plain server alongside it.
export function selectedResolvers(raw: string, full: boolean): string[] {
  return resolverList(raw).filter((v: string) => plainResolver(v) || (full && advancedResolver(v)));
}

export function effectiveResolvers(raw: string, full: boolean): string[] {
  const selected = selectedResolvers(raw, full);
  return selected.length > 0 ? selected : [DEFAULT_RESOLVER];
}

export interface ResolverLatency {
  value: string;
  ms: number;
}

// Domain routes only apply to their matching names. Never send a generic
// test question to them or treat them as general-purpose fallbacks.
export function probeTargets(raw: string, full: boolean): string[] {
  return effectiveResolvers(raw, full).filter((value: string) => !value.startsWith('[/'));
}

export function probeBootstrap(raw: string): string {
  const ips = selectedResolvers(raw, false);
  return ips.length > 0 ? ips.join('\n') : DEFAULT_RESOLVER;
}

// Only reorder measured slots. Keep ties stable and failures last. A failed
// batch must not rewrite the upstream file or materialize implicit defaults.
export function rankResolvers(raw: string, full: boolean, results: ResolverLatency[]): string[] {
  const values = resolverList(raw);
  const targets = probeTargets(raw, full);
  const latency = new Map<string, number>();
  for (const result of results) {
    latency.set(result.value, result.ms > 0 ? result.ms : Number.MAX_VALUE);
  }
  if (targets.length < 2 || targets.some((value: string) => !latency.has(value))) {
    return values;
  }
  const ranked = targets.slice().sort((a: string, b: string) =>
    (latency.get(a) ?? 0) - (latency.get(b) ?? 0) || targets.indexOf(a) - targets.indexOf(b));
  let index = 0;
  return values.map((value: string) => targets.includes(value) ? ranked[index++] : value);
}

function protocol(value: string): string {
  if (plainResolver(value)) {
    return value.includes(':') ? 'IPv6' : 'IPv4';
  }
  switch (value.split('://')[0].toLowerCase()) {
    case 'https': return 'DoH';
    case 'tls': return 'DoT';
    case 'quic': return 'DoQ';
    case 'h3': return 'DoH3';
    case 'sdns': return 'SDNS';
    case 'tcp': return 'TCP';
    case 'udp': return 'UDP';
    default: return 'DNS';
  }
}

// The serialized upstream string stays the source of truth for both engines.
// Only disabled custom addresses need separate storage.
export function dnsCards(raw: string, saved: string[], full: boolean, displayOrder: string[] = []): DnsServer[] {
  const selected = resolverList(raw);
  const active = selectedResolvers(raw, full);
  const values = new Set<string>(active.concat(PRESETS.map((item: Preset) => item.value), selected, saved));
  // Keep the tapped cards in place during multi-select. Removed entries
  // cannot reappear from an earlier view of the list.
  const pinned = displayOrder.filter((value: string) => values.delete(value));
  return pinned.concat(Array.from(values)).map((value: string): DnsServer => {
    const preset = PRESETS.find((item: Preset) => item.value === value);
    return { value, name: preset?.name ?? '', protocol: protocol(value), custom: !preset,
      advanced: !plainResolver(value), position: active.indexOf(value) + 1 };
  });
}

// A lite edit must leave full-only entries in the list for the next engine switch.
export function moveResolverUp(values: string[], value: string, full: boolean): string[] {
  const next = values.slice();
  const index = next.indexOf(value);
  if (index < 1 || (!full && !plainResolver(value))) {
    return next;
  }
  for (let i = index - 1; i >= 0; i--) {
    if (plainResolver(next[i]) || (full && advancedResolver(next[i]))) {
      next[index] = next[i];
      next[i] = value;
      break;
    }
  }
  return next;
}
