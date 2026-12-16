import vpnclientbridge from 'libvpnclientbridge.so';

@Concurrent
export function probeResolver(id: number, address: string, bootstrap: string): number {
  return vpnclientbridge.probeDns(id, address, bootstrap);
}
