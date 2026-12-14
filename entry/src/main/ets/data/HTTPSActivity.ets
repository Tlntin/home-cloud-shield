export interface NetworkRequestActivity {
  key: string;
  ts: number;
  url: string;
  method: string;
  blocked: boolean;
  rule: string; // Empty for older logs, "-" for a default decision.
  https: boolean;
  bytes: number; // -1 for older logs or opaque transfers
  count: number;
}

export interface HTTPSInspectionMigration {
  hosts: string[];
  rules: string[];
}

export function migrateHTTPSInspection(text: string): HTTPSInspectionMigration | undefined {
  const hosts: Set<string> = new Set<string>();
  const rules: Set<string> = new Set<string>();
  for (const raw of text.split('\n')) {
    const line: string = raw.trim();
    if (line.length === 0) {
      continue;
    }
    const slash: number = line.indexOf('/');
    const host: string = (slash < 0 ? line : line.slice(0, slash)).toLowerCase();
    const rule: string = formatHTTPSURLRule(`https://${slash < 0 ? host + '/' : line}`, false);
    if (rule.length === 0) {
      return undefined;
    }
    hosts.add(host);
    if (slash >= 0) {
      rules.add(rule);
    }
  }
  return { hosts: Array.from(hosts), rules: Array.from(rules) };
}

export function parseNetworkRequest(line: string, cutoff: number): NetworkRequestActivity | undefined {
  const fields: string[] = line.split('\t');
  if (fields.length < 5 || fields.length > 7 || (fields[1] !== 'HTTP' && fields[1] !== 'HTTPS') ||
    (fields[2] !== 'allowed' && fields[2] !== 'blocked')) {
    return undefined;
  }
  const ts: number = Date.parse(fields[0]);
  const request: RegExpMatchArray | null = fields[4].match(/^([!-~]+) ((?:[a-z0-9.-]+|\[[a-z0-9:.%_-]+\])(?::[0-9]+)?\/[^?#\s]*)$/);
  if (!Number.isFinite(ts) || ts < cutoff || request === null) {
    return undefined;
  }
  const bytes = fields.length >= 6 && /^\d+$/.test(fields[5]) ? Number(fields[5]) : -1;
  if (fields.length >= 6 && !(fields.length === 7 && fields[5] === '-') && (!Number.isSafeInteger(bytes) || bytes < 0)) {
    return undefined;
  }
  const https = fields[1] === 'HTTPS';
  return { key: line, ts: ts, url: `${https ? 'https' : 'http'}://${request[2]}`, method: request[1],
    blocked: fields[2] === 'blocked', https: https, bytes: bytes, count: 1, rule: fields[6] ?? '' };
}

export function readNetworkActivity(lines: string[], cutoff: number, limit: number): NetworkRequestActivity[] {
  const entries: NetworkRequestActivity[] = [];
  const repetitions: Map<string, number> = new Map<string, number>();
  for (let i = lines.length - 1; i >= 0; i--) {
    const item = parseNetworkRequest(lines[i], cutoff);
    if (item !== undefined) {
      const repetition = repetitions.get(lines[i]) ?? 0;
      repetitions.set(lines[i], repetition + 1);
      item.key = `${repetition}:${lines[i]}`;
      entries.push(item);
    }
  }
  return entries.sort((a, b) => b.ts - a.ts).slice(0, limit);
}

export const REQUEST_PAGE_SIZE = 100;

export function requestPageCount(total: number): number {
  return Math.max(1, Math.ceil(total / REQUEST_PAGE_SIZE));
}

export function requestPageIndex(page: number, total: number): number {
  return Math.min(Math.max(0, page), requestPageCount(total) - 1);
}

export type RequestSort = 'time' | 'traffic' | 'count';

export function formatTraffic(bytes: number): string {
  if (bytes < 0) {
    return '—';
  }
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  let i = 0;
  while (bytes >= 1024 && i < units.length - 1) {
    bytes /= 1024;
    i++;
  }
  return `${Number(bytes.toFixed(i === 0 ? 0 : 2))} ${units[i]}`;
}

export function trafficTotal(items: NetworkRequestActivity[]): string {
  let bytes = 0;
  let known = 0;
  for (const item of items) {
    if (item.bytes >= 0) {
      bytes += item.bytes;
      known++;
    }
  }
  if (known === 0 && items.length > 0) {
    return '—';
  }
  return (known < items.length ? '≥ ' : '') + formatTraffic(bytes);
}

export function sortRequests(items: NetworkRequestActivity[], sort: RequestSort): NetworkRequestActivity[] {
  if (sort === 'time') {
    return items;
  }
  if (sort === 'traffic') {
    return items.slice().sort((a, b) => b.bytes - a.bytes || b.ts - a.ts);
  }
  // Keep allow/block decisions separate so each path action remains unambiguous.
  const groups = new Map<string, NetworkRequestActivity>();
  for (const item of items) {
    const id = `${item.blocked} ${item.method} ${item.url} ${item.rule}`;
    const previous = groups.get(id);
    if (previous === undefined) {
      groups.set(id, { key: item.key, ts: item.ts, method: item.method, url: item.url, https: item.https,
        blocked: item.blocked, bytes: item.bytes, count: 1, rule: item.rule });
    } else {
      previous.count++;
      previous.bytes = previous.bytes < 0 || item.bytes < 0 ? -1 : previous.bytes + item.bytes;
    }
  }
  return Array.from(groups.values()).sort((a, b) => b.count - a.count || b.ts - a.ts);
}

const HTTPS_URL: RegExp = /^https:\/\/([a-z0-9.-]+)(\/[a-z0-9%._~!$&'()*+,;=:@/\[\]-]*)$/i;

export function formatHTTPSURLRule(value: string, allow: boolean): string {
  const parts: RegExpMatchArray | null = value.trim().match(HTTPS_URL);
  if (parts === null || parts[1].length > 253 || !parts[1].includes('.') || /^(\d+\.)+\d+$/.test(parts[1]) ||
    !parts[1].split('.').every((label: string) => /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/i.test(label)) ||
    parts[2].length > 2048 || /%(?![0-9a-f]{2})/i.test(parts[2])) {
    return '';
  }
  return `${allow ? '@@' : ''}|https://${parts[1].toLowerCase()}${parts[2]}|`;
}

export function withoutHTTPSURLRules(text: string): string {
  const lines: string[] = text.split('\n').map((line: string) => line.trim()).filter((line: string) => {
    const rule: string = line.startsWith('@@') ? line.slice(2) : line;
    return line.length > 0 && !(rule.startsWith('|https://') && rule.endsWith('|') &&
      formatHTTPSURLRule(rule.slice(1, -1), false).length > 0);
  });
  if (lines[lines.length - 1] === '! hcs:custom') {
    lines.pop();
  }
  return lines.join('\n');
}
