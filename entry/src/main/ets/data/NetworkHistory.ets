import { application } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { fileIo } from '@kit.CoreFileKit';
import { writeBatch } from './DebugLogFiles';
import { formatTraffic, NetworkRequestActivity, REQUEST_PAGE_SIZE, requestPageIndex, RequestSort } from './HTTPSActivity';
import { syncHistory, countRows, historyConfig, RequestIndex, RequestQuery, requestWhere, searchArgs } from './NetworkHistoryDb';

export interface RequestPage {
  total: number;
  groups: number;
  page: number;
  rows: NetworkRequestActivity[];
}

export interface RequestResult {
  index: RequestIndex;
  data: RequestPage;
}

@Concurrent
export async function readRequestPage(path: string, cutoff: number, query: RequestQuery,
  previous?: RequestIndex): Promise<RequestResult> {
  const store = await relationalStore.getRdbStore(application.getApplicationContext(), historyConfig());
  try {
    // Page through a stable set until the user refreshes or returns to the top.
    const index = query.refresh || previous === undefined ? await syncHistory(store, path, cutoff, previous) : previous;
    const where = requestWhere(query);
    const args = searchArgs(query);
    const total = args.length > 0 ? countRows(store, 'SELECT COUNT(*) FROM requests' + where, args) :
      query.filter === 'all' ? index.total : query.filter === 'blocked' ? index.blocked : index.total - index.blocked;
    let groups = total;
    let sql = 'SELECT id, ts, method, url, blocked, bytes, 1, rule FROM requests' + where;
    if (query.sort === 'count') {
      const grouped = ' FROM requests' + where + ' GROUP BY method, url, blocked, rule';
      groups = countRows(store, 'SELECT COUNT(*) FROM (SELECT 1' + grouped + ')', args);
      sql = 'SELECT MAX(id), MAX(ts), method, url, blocked, CASE WHEN MIN(bytes)<0 THEN -1 ELSE SUM(bytes) END,' +
        ' COUNT(*), rule' + grouped + ' ORDER BY 7 DESC, 2 DESC, 1 DESC';
    } else if (query.sort === 'traffic') {
      await store.executeSql('CREATE INDEX IF NOT EXISTS request_bytes ON requests(bytes, ts, id)');
      sql += ' ORDER BY bytes DESC, ts DESC, id DESC';
    } else {
      sql += ' ORDER BY ts DESC, id DESC';
    }
    const current = requestPageIndex(query.page, groups);
    const limit = query.preview ? 1 : REQUEST_PAGE_SIZE;
    const result = store.querySqlSync(sql + ` LIMIT ${limit} OFFSET ${current * REQUEST_PAGE_SIZE}`, args);
    const rows: NetworkRequestActivity[] = [];
    try {
      while (result.goToNextRow()) {
        const url = result.getString(3);
        rows.push({ key: String(result.getLong(0)), ts: result.getLong(1), method: result.getString(2), url: url,
          https: url.startsWith('https://'), blocked: result.getLong(4) === 1, rule: result.getString(7),
          bytes: result.getLong(5), count: result.getLong(6) });
      }
    } finally {
      result.close();
    }
    return { index: index, data: { total: total, groups: groups, page: current, rows: rows } };
  } finally {
    await store.close();
  }
}

@Concurrent
export async function exportRequestHistory(path: string, allowed: string, blocked: string, query: RequestQuery): Promise<void> {
  const store = await relationalStore.getRdbStore(application.getApplicationContext(), historyConfig());
  try {
    const result = store.querySqlSync('SELECT ts, method, url, blocked, bytes, rule FROM requests' +
      requestWhere(query) + ' ORDER BY ts DESC, id DESC', searchArgs(query));
    try {
      const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        let batch = '';
        while (result.goToNextRow()) {
          const time = new Date(result.getLong(0));
          const local = new Date(time.getTime() - time.getTimezoneOffset() * 60000).toISOString().slice(0, 19).replace('T', ' ');
          const action = result.getLong(3) === 1 ? blocked : allowed;
          batch += `${local}\t${action}\t${result.getString(1)}\t${result.getString(2)}\t${formatTraffic(result.getLong(4))}\t${result.getString(5)}\n`;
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
