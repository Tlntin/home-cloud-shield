// The extension outlives an Index page. Keep system requests and their
// timestamps together so a newly created page sees the same startup.
export class VpnLaunchState {
  requestedAt: number = 0;
  pendingStart: Promise<void> | undefined;
  pendingStop: Promise<void> | undefined;
  manualStopPending: boolean = false;
  private sequence: number = 0;

  claim(): number {
    return ++this.sequence;
  }

  owns(seq: number): boolean {
    return seq === this.sequence;
  }

  trackStart(request: Promise<void>): void {
    this.requestedAt = Date.now();
    this.pendingStart = request;
    const clear = () => {
      if (this.pendingStart === request) {
        this.pendingStart = undefined;
      }
    };
    void request.then(clear, clear);
  }

  async trackStop(request: Promise<void>, manual: boolean = false): Promise<void> {
    this.pendingStop = request;
    this.manualStopPending = manual;
    try {
      await request;
    } finally {
      if (this.pendingStop === request) {
        this.pendingStop = undefined;
        this.manualStopPending = false;
      }
    }
  }
}

// After a start request the extension takes a while to come up and transiently
// reports intermediate phases ('creating', even 'stopped' during a restart).
// Within this window the watchdog must not declare the service dead (it fired a
// duplicate start one tick after the first), and the home banner keeps showing
// "starting" instead of flashing "stopped".
export const START_SETTLE_GRACE_MS = 15000;
export const vpnLaunch = new VpnLaunchState();

export async function waitForVpnRequest(request: Promise<void>): Promise<boolean> {
  let timer = -1;
  try {
    return await Promise.race([
      request.then(() => true),
      new Promise<boolean>((resolve) => {
        timer = setTimeout(() => resolve(false), START_SETTLE_GRACE_MS);
      })
    ]);
  } finally {
    clearTimeout(timer);
  }
}
