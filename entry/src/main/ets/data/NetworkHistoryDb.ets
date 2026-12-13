import { relationalStore } from '@kit.ArkData';
import { visitHistoryLines } from './DebugLogFiles';
import { parseNetworkRequest } from './HTTPSActivity';

// A sheet owns one snapshot. Rebuilding, paging, exporting and disposal run in
// sequence so neither a concurrent append nor a rotation shifts the next page.
export function historyConfig(): relationalStore.StoreConfig {
  return { name: 'http_activity_snapshot.db', securityLevel: relationalStore.SecurityLevel.S1 };
}

export async function buildSnapshot(store: relationalStore.RdbStore, path: string, cutoff: number): Promise<void> {
  await store.executeSql('DROP TABLE IF EXISTS grouped');
  await store.executeSql('DROP TABLE IF EXISTS requests');
  await store.executeSql('CREATE TABLE requests (id INTEGER PRIMARY KEY, ts INTEGER, method TEXT, url TEXT, blocked INTEGER, bytes INTEGER)');
  const rows: relationalStore.ValuesBucket[] = [];
  const flush = (): void => {
    if (rows.length > 0 && store.batchInsertSync('requests', rows) !== rows.length) {
      throw new Error('Incomplete request history');
    }
    rows.length = 0;
  };
  visitHistoryLines(path, (line: string) => {
    const item = parseNetworkRequest(line, cutoff);
    if (item === undefined) {
      return;
    }
    rows.push({ ts: item.ts, method: item.method, url: item.url, blocked: item.blocked ? 1 : 0, bytes: item.bytes });
    if (rows.length >= 512) {
      flush();
    }
  });
  flush();
  await store.executeSql('CREATE INDEX request_time ON requests(ts, id)');
}

export function countRows(store: relationalStore.RdbStore, table: string): number {
  const result = store.querySqlSync(`SELECT COUNT(*) FROM ${table}`);
  try {
    return result.goToNextRow() ? result.getLong(0) : 0;
  } finally {
    result.close();
  }
}
