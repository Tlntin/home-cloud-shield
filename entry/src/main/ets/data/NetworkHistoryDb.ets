import { relationalStore } from '@kit.ArkData';
import { fileIo } from '@kit.CoreFileKit';
import { visitLines, visitLogFiles } from './DebugLogFiles';
import { parseNetworkRequest, RequestSort } from './HTTPSActivity';

export function historyConfig(): relationalStore.StoreConfig {
  return { name: 'http_activity_snapshot.db', securityLevel: relationalStore.SecurityLevel.S1 };
}

interface SourcePosition {
  inode: string;
  offset: number;
}

// The UI owns this cursor only while the matching database is current.
// A new session, an interrupted update or a shorter retention window can
// always recover from the original tunnel logs.
export interface RequestIndex {
  files: SourcePosition[];
  total: number;
  blocked: number;
  bytes: number;
  known: number;
  cutoff: number;
}

export async function syncHistory(store: relationalStore.RdbStore, path: string, cutoff: number,
  previous?: RequestIndex): Promise<RequestIndex> {
  if (previous === undefined || cutoff < previous.cutoff) {
    await store.executeSql('DROP TABLE IF EXISTS grouped');
    await store.executeSql('DROP TABLE IF EXISTS requests');
    await store.executeSql('CREATE TABLE requests (id INTEGER PRIMARY KEY, ts INTEGER, method TEXT, url TEXT, blocked INTEGER, bytes INTEGER, rule TEXT)');
    await store.executeSql('CREATE INDEX request_time ON requests(ts, id)');
    previous = { files: [], total: 0, blocked: 0, bytes: 0, known: 0, cutoff: cutoff };
  }
  const index = previous;
  const files: SourcePosition[] = [];
  const rows: relationalStore.ValuesBucket[] = [];
  const flush = (): void => {
    if (rows.length > 0 && store.batchInsertSync('requests', rows) !== rows.length) {
      throw new Error('Incomplete request history');
    }
    rows.length = 0;
  };
  visitLogFiles(path, (file: fileIo.File, size: number) => {
    const inode = String(fileIo.statSync(file.fd).ino);
    const start = index.files.find((source: SourcePosition) => source.inode === inode)?.offset ?? 0;
    if (start > size) {
      return;
    }
    const offset = start === size ? start : visitLines(file, size, (line: string) => {
      const item = parseNetworkRequest(line, cutoff);
      if (item === undefined) {
        return;
      }
      rows.push({ ts: item.ts, method: item.method, url: item.url, blocked: item.blocked ? 1 : 0,
        bytes: item.bytes, rule: item.rule });
      index.total++;
      if (item.blocked) {
        index.blocked++;
      }
      if (item.bytes >= 0) {
        index.bytes += item.bytes;
        index.known++;
      }
      if (rows.length >= 512) {
        flush();
      }
    }, start);
    files.push({ inode: inode, offset: offset });
  });
  // Rotation preserves the inode. Truncation, trimming and deletion require
  // replacing the index so removed archives cannot inflate the totals.
  if (index.files.some((old: SourcePosition) => !files.some((f: SourcePosition) => f.inode === old.inode))) {
    return syncHistory(store, path, cutoff);
  }
  flush();
  index.files = files;
  if (cutoff > index.cutoff) {
    const expired = store.querySqlSync('SELECT COUNT(*), SUM(blocked), SUM(MAX(bytes,0)), SUM(bytes>=0) FROM requests WHERE ts < ?', [cutoff]);
    let count = 0;
    try {
      if (expired.goToNextRow()) {
        count = expired.getLong(0);
        if (count > 0) {
          index.total -= count;
          index.blocked -= expired.getLong(1);
          index.bytes -= expired.getLong(2);
          index.known -= expired.getLong(3);
        }
      }
    } finally {
      expired.close();
    }
    if (count > 0) {
      await store.executeSql('DELETE FROM requests WHERE ts < ?', [cutoff]);
    }
    index.cutoff = cutoff;
  }
  return index;
}

export function countRows(store: relationalStore.RdbStore, sql: string, args: string[]): number {
  const result = store.querySqlSync(sql, args);
  try {
    return result.goToNextRow() ? result.getLong(0) : 0;
  } finally {
    result.close();
  }
}

export interface RequestQuery {
  refresh: boolean;
  filter: string;
  search: string;
  sort: RequestSort;
  page: number;
  preview: boolean;
}

export function requestWhere(query: RequestQuery): string {
  let where = query.filter === 'all' ? ' WHERE 1' : query.filter === 'blocked' ? ' WHERE blocked=1' : ' WHERE blocked=0';
  if (query.search.length > 0) {
    where += ' AND (instr(lower(url), ?) > 0 OR instr(lower(rule), ?) > 0)';
  }
  return where;
}

export function searchArgs(query: RequestQuery): string[] {
  const term = query.search.toLowerCase();
  return term.length > 0 ? [term, term] : [];
}
