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
