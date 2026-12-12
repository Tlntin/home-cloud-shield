import { parseAppSplitDnsAllowlist } from './AppSplit';

export type RuleQueryType = 'all' | 'A' | 'AAAA';
export type RuleMatchScope = 'exact' | 'domainAndSubdomains' | 'wildcard' | 'pattern';

export interface VisualDnsRule {
  domain: string;
  allow: boolean;
  scope: RuleMatchScope;
  queryType: RuleQueryType;
  imageOnly: boolean;
  important: boolean;
}

export interface RuleEditTemplate {
  field: 'domain' | 'pattern' | 'comment' | 'expression';
  value: string;
  prefix: string;
  suffix: string;
}

export interface RuleLineItem {
  line: string;
  index: number;
  domain: string;
  comment: boolean;
  disabled: boolean;
}

function isRuleComment(line: string): boolean {
  return line.startsWith('!') || line.startsWith('#');
}

// Keep disabled lines in the profile itself. Text export, sync and duplicate
// rules retain their individual states. Other AdGuard readers see a comment.
const DISABLED_PREFIX = '! hcs:disabled ';

export function ruleLineText(line: string): string {
  const text = line.trim();
  if (text.startsWith(DISABLED_PREFIX)) {
    const value = text.slice(DISABLED_PREFIX.length).trim();
    if (value && !isRuleComment(value)) {
      return value;
    }
  }
  return text;
}

export function setRuleLineEnabled(line: string, enabled: boolean): string {
  const text = line.trim();
  if (ruleLineText(line) !== text) {
    return enabled ? line.trimStart().slice(DISABLED_PREFIX.length) : line;
  }
  return enabled || !text || isRuleComment(text) ? line : DISABLED_PREFIX + line;
}

export interface RuleCounts {
  total: number;
  disabled: number;
}

export function countRuleLines(content: string): RuleCounts {
  const counts: RuleCounts = { total: 0, disabled: 0 };
  for (const raw of content.split('\n')) {
    const line = raw.trim();
    if (line && !isRuleComment(line)) {
      counts.total++;
    } else if (line && ruleLineText(line) !== line) {
      counts.total++;
      counts.disabled++;
    }
  }
  return counts;
}

export class RuleEditorLineSource implements IDataSource {
  private lines: string[] = [];
  private lineBreak: string = '\n';
  private indices: number[] = [];
  private comments: number = 0;
  private disabled: number = 0;
  private rules: number = 0;
  private firstRule: number = -1;
  private lastRule: number = -1;
  private listeners: Set<DataChangeListener> = new Set<DataChangeListener>();

  reload(content: string, search: string = ''): void {
    const query = search.trim().toLowerCase();
    this.lineBreak = content.includes('\r\n') ? '\r\n' : '\n';
    this.lines = content.split(/\r?\n/);
    this.indices = [];
    this.comments = 0;
    this.disabled = 0;
    this.rules = 0;
    this.firstRule = -1;
    this.lastRule = -1;
    for (let index = 0; index < this.lines.length; index++) {
      const line: string = this.lines[index].trim();
      if (line.length > 0) {
        const text = ruleLineText(line);
        if (isRuleComment(text)) {
          this.comments++;
        } else {
          if (this.rules === 0) {
            this.firstRule = index;
          }
          this.lastRule = index;
          this.rules++;
          if (text !== line) {
            this.disabled++;
          }
        }
        if (!query || text.toLowerCase().includes(query)) {
          this.indices.push(index);
        }
      }
    }
    this.listeners.forEach((listener: DataChangeListener) => listener.onDataReloaded());
  }

  totalCount(): number {
    return this.indices.length;
  }

  commentCount(): number {
    return this.comments;
  }

  ruleCount(): number {
    return this.rules;
  }

  disabledCount(): number {
    return this.disabled;
  }

  edgeIndex(first: boolean): number {
    return first ? this.firstRule : this.lastRule;
  }

  visiblePosition(index: number): number {
    return this.indices.indexOf(index);
  }

  moveVisibleRule(from: number, to: number): string | undefined {
    if (from < 0 || to < 0 || from >= this.indices.length || to >= this.indices.length) {
      return undefined;
    }
    return this.moveRule(this.indices[from], this.indices[to]);
  }

  // Move the original line, including its disabled marker. Keep file headers
  // and trailing comments outside the range even when dragging over them.
  moveRule(index: number, target: number): string | undefined {
    const raw = this.lines[index];
    if (!raw || !raw.trim() || isRuleComment(ruleLineText(raw)) || target < 0 || target >= this.lines.length) {
      return undefined;
    }
    const destination = Math.max(this.firstRule, Math.min(this.lastRule, target));
    if (index === destination) {
      return undefined;
    }
    const lines = this.lines.slice();
    lines.splice(index, 1);
    lines.splice(destination, 0, raw);
    return lines.join(this.lineBreak);
  }

  getData(position: number): RuleLineItem {
    const index: number = this.indices[position];
    const raw = this.lines[index].trim();
    const line = ruleLineText(raw);
    const comment = isRuleComment(line);
    const rule = comment ? undefined : parseVisualDnsRule(line);
    const domain = rule?.scope === 'wildcard' ? '*.' + rule.domain : (rule?.domain ?? '');
    return { line, index, domain, comment, disabled: raw !== line };
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    this.listeners.add(listener);
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners.delete(listener);
  }
}

export function normalizeRuleDomain(input: string): string {
  const value: string = input.trim();
  if (/[\s,，]/.test(value)) {
    return '';
  }
  return parseAppSplitDnsAllowlist(value)?.[0] ?? '';
}

export function normalizeDomainPattern(input: string): string {
  const value: string = input.trim().toLowerCase().replace(/\.$/, '');
  return value.includes('*') && normalizeRuleDomain(value.replace(/\*/g, 'a')) ? value : '';
}

function domainEditTemplate(parts: RegExpExecArray | null): RuleEditTemplate | undefined {
  if (parts === null || !normalizeRuleDomain(parts[2])) {
    return undefined;
  }
  return { field: 'domain', prefix: parts[1], value: parts[2], suffix: parts[3] };
}

export function ruleEditTemplate(line: string): RuleEditTemplate {
  const comment: RegExpExecArray | null = /^([!#][ \t]*)(.*)$/.exec(line);
  if (comment !== null) {
    return { field: 'comment', prefix: comment[1], value: comment[2], suffix: '' };
  }
  const pattern: RegExpExecArray | null = /^((?:@@)?\/)((?:\\.|[^/\\])*)(\/(?:\$.*)?)$/.exec(line);
  if (pattern !== null) {
    return { field: 'pattern', prefix: pattern[1], value: pattern[2], suffix: pattern[3] };
  }
  // Keep anchors, modifiers, hosts addresses, and inline comments outside the editable domain.
  return domainEditTemplate(/^((?:@@)?\|{1,2}(?:\*\.)?)([a-z0-9.-]+)([\^|]?(?:\$\S+)?)$/i.exec(line)) ??
    domainEditTemplate(/^((?:(?:\d{1,3}\.){3}\d{1,3}|[a-f0-9:]*:[a-f0-9:.]*)[ \t]+)([a-z0-9.-]+)((?:[ \t]+#.*)?)$/i.exec(line)) ??
    domainEditTemplate(/^()([a-z0-9.-]+)((?:[ \t]+#.*)?)$/i.exec(line)) ??
    { field: 'expression', prefix: '', value: line, suffix: '' };
}

export function formatRuleEditTemplate(template: RuleEditTemplate, value: string): string {
  if (template.field === 'domain') {
    const domain: string = normalizeRuleDomain(value);
    return domain ? `${template.prefix}${value === template.value ? value : domain}${template.suffix}` : '';
  }
  if (/[\r\n]/.test(value) || (template.field !== 'comment' && value.trim().length === 0)) {
    return '';
  }
  return `${template.prefix}${value}${template.suffix}`.trim();
}

export function formatVisualDnsRule(domain: string, allow: boolean, scope: RuleMatchScope,
  queryType: RuleQueryType, imageOnly: boolean = false, important: boolean = false): string {
  const host: string = scope === 'exact' ? `|${domain}|` : `${scope === 'wildcard' ? '||*.' : '||'}${domain}^`;
  const modifiers: string[] = [];
  if (imageOnly) {
    modifiers.push('image');
  }
  if (important) {
    modifiers.push('important');
  }
  if (queryType !== 'all') {
    modifiers.push(`dnstype=${queryType}`);
  }
  return `${allow ? '@@' : ''}${host}${modifiers.length > 0 ? `$${modifiers.join(',')}` : ''}`;
}

export function parseVisualDnsRule(line: string): VisualDnsRule | undefined {
  const parts: RegExpExecArray | null = /^(@@)?(\|\||\|)([a-z0-9.*-]+)(\^|\|)(?:\$([^\s]+))?$/i.exec(line);
  if (parts === null || (parts[2] !== '|' && parts[4] !== '^')) {
    return undefined;
  }
  const host: string = parts[3];
  const wildcard: boolean = host.startsWith('*.') && !host.slice(2).includes('*');
  const pattern: boolean = !wildcard && host.includes('*');
  if ((wildcard || pattern) && parts[2] === '|') {
    return undefined;
  }
  const domain: string = pattern ? normalizeDomainPattern(host) : normalizeRuleDomain(wildcard ? host.slice(2) : host);
  if (!domain) {
    return undefined;
  }
  const modifiers: string[] = parts[5]?.toLowerCase().split(',') ?? [];
  if (new Set<string>(modifiers).size !== modifiers.length ||
    (modifiers.includes('dnstype=a') && modifiers.includes('dnstype=aaaa')) ||
    modifiers.some((modifier: string) =>
      modifier !== 'image' && modifier !== 'important' && modifier !== 'dnstype=a' && modifier !== 'dnstype=aaaa')) {
    return undefined;
  }
  return {
    domain,
    allow: parts[1] === '@@',
    scope: pattern ? 'pattern' : (wildcard ? 'wildcard' : (parts[2] === '||' ? 'domainAndSubdomains' : 'exact')),
    queryType: modifiers.includes('dnstype=a') ? 'A' : (modifiers.includes('dnstype=aaaa') ? 'AAAA' : 'all'),
    imageOnly: modifiers.includes('image'),
    important: modifiers.includes('important'),
  };
}
