import { application } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { fileIo } from '@kit.CoreFileKit';
import { writeBatch } from './DebugLogFiles';
import { formatTraffic, NetworkRequestActivity, REQUEST_PAGE_SIZE, requestPageIndex, RequestSort } from './HTTPSActivity';
import { buildSnapshot, countRows, historyConfig } from './NetworkHistoryDb';

export interface RequestPage {
  total: number;
  groups: number;
  page: number;
  rows: NetworkRequestActivity[];
}

@Concurrent
export async function readRequestPage(path: string, cutoff: number, sort: RequestSort,
  page: number, rebuild: boolean): Promise<RequestPage> {
  const store = await relationalStore.getRdbStore(application.getApplicationContext(), historyConfig());
  try {
    if (rebuild) {
      await buildSnapshot(store, path, cutoff);
    }
    const total = countRows(store, 'requests');
    let groups = total;
    let sql = 'SELECT id, ts, method, url, blocked, bytes, 1 FROM requests ORDER BY ts DESC, id DESC';
    if (sort === 'count') {
      // Keep opposite actions separate. A partly unknown group has no exact size.
      await store.executeSql(`CREATE TABLE IF NOT EXISTS grouped AS
        SELECT MAX(id) AS id, MAX(ts) AS ts, method, url, blocked,
          CASE WHEN MIN(bytes) < 0 THEN -1 ELSE SUM(bytes) END AS bytes, COUNT(*) AS hits
        FROM requests GROUP BY method, url, blocked`);
      await store.executeSql('CREATE INDEX IF NOT EXISTS request_hits ON grouped(hits, ts, id)');
      groups = countRows(store, 'grouped');
      sql = 'SELECT id, ts, method, url, blocked, bytes, hits FROM grouped ORDER BY hits DESC, ts DESC, id DESC';
    } else if (sort === 'traffic') {
      await store.executeSql('CREATE INDEX IF NOT EXISTS request_bytes ON requests(bytes, ts, id)');
      sql = 'SELECT id, ts, method, url, blocked, bytes, 1 FROM requests ORDER BY bytes DESC, ts DESC, id DESC';
    }
    const current = requestPageIndex(page, groups);
    const result = store.querySqlSync(sql + ' LIMIT ? OFFSET ?', [REQUEST_PAGE_SIZE, current * REQUEST_PAGE_SIZE]);
    const rows: NetworkRequestActivity[] = [];
    try {
      while (result.goToNextRow()) {
        const url = result.getString(3);
        rows.push({ key: String(result.getLong(0)), ts: result.getLong(1), method: result.getString(2), url: url,
          https: url.startsWith('https://'), blocked: result.getLong(4) === 1,
          bytes: result.getLong(5), count: result.getLong(6) });
      }
    } finally {
      result.close();
    }
    return { total: total, groups: groups, page: current, rows: rows };
  } finally {
    await store.close();
  }
}

@Concurrent
export async function discardRequestHistory(): Promise<void> {
  await relationalStore.deleteRdbStore(application.getApplicationContext(), historyConfig());
}

@Concurrent
export async function exportRequestHistory(path: string, allowed: string, blocked: string): Promise<void> {
  const store = await relationalStore.getRdbStore(application.getApplicationContext(), historyConfig());
  try {
    const result = store.querySqlSync('SELECT ts, method, url, blocked, bytes FROM requests ORDER BY ts DESC, id DESC');
    try {
      const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        let batch = '';
        while (result.goToNextRow()) {
          const time = new Date(result.getLong(0));
          const local = new Date(time.getTime() - time.getTimezoneOffset() * 60000).toISOString().slice(0, 19).replace('T', ' ');
          const action = result.getLong(3) === 1 ? blocked : allowed;
          batch += `${local}\t${action}\t${result.getString(1)}\t${result.getString(2)}\t${formatTraffic(result.getLong(4))}\n`;
          if (batch.length >= 65536) {
            writeBatch(file.fd, batch);
            batch = '';
          }
        }
        writeBatch(file.fd, batch);
      } finally {
        fileIo.closeSync(file);
      }
    } finally {
      result.close();
    }
  } finally {
    await store.close();
  }
}
