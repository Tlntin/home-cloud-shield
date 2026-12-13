import { relationalStore } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { archivedLogPaths } from './LogRetention';

export interface TunnelLogLabels {
  allowed: string;
  blocked: string;
  failed: string;
}

export function formatTunnelLine(line: string, labels: TunnelLogLabels): string {
  const fields = line.split('\t');
  const sized = fields.length === 6 && (fields[1] === 'HTTP' || fields[1] === 'HTTPS') && /^\d+$/.test(fields[5]);
  if ((fields.length !== 4 && fields.length !== 5 && !sized) || fields[2] === 'dns') {
    return '';
  }
  const action = fields[2] === 'blocked' ? labels.blocked : fields[2] === 'failed' ? labels.failed : labels.allowed;
  const reason = sized ? ` (${fields[4]}, ${fields[5]} B)` : fields.length === 5 ? ` (${fields[4]})` : '';
  return `${fields[0]} [TUN] ${fields[1].toUpperCase()} ${action} ${fields[3]}${reason}`;
}

// Index in bounded batches. Runtime records may span several lines, and the
// UI and extension can append timestamps out of order to the same file.
function indexFile(file: fileIo.File, size: number, store: relationalStore.RdbStore, cutoff: number,
  labels?: TunnelLogLabels): void {
  const rows: relationalStore.ValuesBucket[] = [];
  const writeRows = (): void => {
    if (rows.length > 0 && store.batchInsertSync('events', rows) !== rows.length) {
      throw new Error('Could not index debug log history');
    }
    rows.length = 0;
  };
  let timestamp = -1;
  let message = '';
  const flushRecord = (): void => {
    if (timestamp >= cutoff && message.length > 0) {
      rows.push({ ts: timestamp, message: message });
      if (rows.length >= 512) {
        writeRows();
      }
    }
  };
  const decoder = util.TextDecoder.create('utf-8');
  const buffer = new ArrayBuffer(64 * 1024);
  let tail = '';
  let offset = 0;
  while (offset < size) {
    const count = fileIo.readSync(file.fd, buffer, { offset: offset, length: Math.min(buffer.byteLength, size - offset) });
    if (count === 0) {
      break;
    }
    offset += count;
    const lines = (tail + decoder.decodeToString(new Uint8Array(buffer, 0, count), { stream: offset < size })).split('\n');
    tail = lines.pop() ?? '';
    for (const raw of lines) {
      const line = raw.endsWith('\r') ? raw.slice(0, -1) : raw;
      const match = /^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z)[ \t]/.exec(line);
      if (match === null) {
        if (labels === undefined && timestamp >= cutoff) {
          message += '\n' + line;
        }
        continue;
      }
      flushRecord();
      timestamp = Date.parse(match[1]);
      message = labels === undefined ? line : formatTunnelLine(line, labels);
    }
  }
  // Both writers terminate each record with LF. Discard an unfinished last line.
  flushRecord();
  writeRows();
}

function openLog(path: string): fileIo.File | undefined {
  try {
    return fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
  } catch (err) {
    if ((err as BusinessError).code === 13900002) {
      return undefined; // Rotated or expired during enumeration.
    }
    throw err as Error;
  }
}

export function indexHistory(path: string, store: relationalStore.RdbStore, cutoff: number, labels?: TunnelLogLabels): void {
  // Pin the active inode and its byte count before listing archives. A concurrent
  // rename can expose it under both names, and a busy writer can keep appending.
  const active = openLog(path);
  try {
    const snapshot = active ? fileIo.statSync(active.fd) : undefined;
    for (const archive of archivedLogPaths(path)) {
      const file = openLog(archive);
      if (file) {
        try {
          const stat = fileIo.statSync(file.fd);
          if (stat.ino !== snapshot?.ino) {
            indexFile(file, stat.size, store, cutoff, labels);
          }
        } finally {
          fileIo.closeSync(file);
        }
      }
    }
    if (active && snapshot) {
      indexFile(active, snapshot.size, store, cutoff, labels);
    }
  } finally {
    if (active) {
      fileIo.closeSync(active);
    }
  }
}

export function writeBatch(fd: number, text: string): void {
  let bytes = new util.TextEncoder().encodeInto(text);
  while (bytes.byteLength > 0) {
    const n = fileIo.writeSync(fd, bytes.buffer as ArrayBuffer);
    if (n <= 0) {
      throw new Error('Could not write debug log export');
    }
    if (n === bytes.byteLength) {
      break;
    }
    bytes = bytes.slice(n);
  }
}
