// The extension outlives an Index page. Keep system requests and their
// timestamps together so a newly created page sees the same startup.
export class VpnLaunchState {
  requestedAt: number = 0;
  pendingStart: Promise<void> | undefined;
  probeStop: Promise<void> | undefined;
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

  async trackProbeStop(request: Promise<void>): Promise<void> {
    this.probeStop = request;
    try {
      await request;
    } finally {
      if (this.probeStop === request) {
        this.probeStop = undefined;
      }
    }
  }
}
