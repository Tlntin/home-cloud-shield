import { application } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { fileIo } from '@kit.CoreFileKit';
import { indexHistory, TunnelLogLabels, writeBatch } from './DebugLogFiles';

@Concurrent
export async function writeDebugHistory(debugPath: string, tunnelPath: string,
  cutoff: number, labels: TunnelLogLabels, outputPath: string, dbName: string): Promise<number> {
  const context = application.getApplicationContext();
  const config: relationalStore.StoreConfig = { name: dbName, securityLevel: relationalStore.SecurityLevel.S1 };
  const store = await relationalStore.getRdbStore(context, config);
  try {
    await store.executeSql('CREATE TABLE events (ts INTEGER, message TEXT)');
    indexHistory(debugPath, store, cutoff);
    indexHistory(tunnelPath, store, cutoff, labels);
    // SQLite orders the disk-backed snapshot, including equal-time records in
    // their insertion order, without loading the entire export into ArkTS.
    await store.executeSql('CREATE INDEX events_time ON events(ts)');
    const rs = store.querySqlSync('SELECT message FROM events ORDER BY ts, rowid');
    try {
      const file = fileIo.openSync(outputPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        let count = 0;
        let batch = '';
        while (rs.goToNextRow()) {
          batch += rs.getString(0) + '\n';
          count++;
          if (batch.length >= 65536) {
            writeBatch(file.fd, batch);
            batch = '';
          }
        }
        writeBatch(file.fd, batch);
        return count;
      } finally {
        fileIo.closeSync(file);
      }
    } finally {
      rs.close();
    }
  } finally {
    try {
      await store.close();
    } finally {
      await relationalStore.deleteRdbStore(context, config);
    }
  }
}
