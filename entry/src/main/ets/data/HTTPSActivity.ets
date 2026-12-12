export interface NetworkRequestActivity {
  key: string;
  ts: number;
  url: string;
  method: string;
  blocked: boolean;
  https: boolean;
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

export function readNetworkActivity(lines: string[], cutoff: number, limit: number): NetworkRequestActivity[] {
  const entries: NetworkRequestActivity[] = [];
  const repetitions: Map<string, number> = new Map<string, number>();
  for (let i = lines.length - 1; i >= 0 && entries.length < limit; i--) {
    const fields: string[] = lines[i].split('\t');
    if (fields.length !== 5 || (fields[1] !== 'HTTP' && fields[1] !== 'HTTPS') ||
      (fields[2] !== 'allowed' && fields[2] !== 'blocked')) {
      continue;
    }
    const ts: number = Date.parse(fields[0]);
    const request: RegExpMatchArray | null = fields[4].match(/^([!-~]+) ((?:[a-z0-9.-]+|\[[a-z0-9:.%_-]+\])(?::[0-9]+)?\/[^?#\s]*)$/);
    if (!Number.isFinite(ts) || ts < cutoff || request === null) {
      continue;
    }
    const repetition: number = repetitions.get(lines[i]) ?? 0;
    repetitions.set(lines[i], repetition + 1);
    const https: boolean = fields[1] === 'HTTPS';
    entries.push({ key: `${repetition}:${lines[i]}`, ts: ts, url: `${https ? 'https' : 'http'}://${request[2]}`,
      method: request[1], blocked: fields[2] === 'blocked', https: https });
  }
  return entries;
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
