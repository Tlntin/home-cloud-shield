export interface DnsRewriteRule {
  domain: string;
  answer: string;
}

export interface ConfigRedirect {
  host: string;
  redirect: string;
  enabled: boolean;
}

// Manual entry, file import and device sync all allow multiple answers per name.
export function mergeDnsRewrites(current: DnsRewriteRule[], incoming: ConfigRedirect[]): DnsRewriteRule[] {
  const merged = current.slice();
  for (const rule of incoming) {
    if (rule?.enabled === false) {
      continue;
    }
    const domain = typeof rule?.host === 'string' ? rule.host.trim().toLowerCase() : '';
    const answer = typeof rule?.redirect === 'string' ? rule.redirect.trim() : '';
    if (domain && answer && !merged.some((item: DnsRewriteRule) =>
      item.domain.toLowerCase() === domain && item.answer === answer)) {
      merged.push({ domain, answer });
    }
  }
  return merged;
}
