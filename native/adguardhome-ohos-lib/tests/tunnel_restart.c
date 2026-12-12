// Run against the patched Linux build, using a local socket pair as the TUN.
// Stop before sending any ACKs. No SOCKS client or real network is required.
// Link against libhev-socks5-tunnel.a and its dependencies with -pthread.
#include <poll.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>
extern int hev_socks5_tunnel_main_from_str(const unsigned char *, unsigned,
                                           int);
extern void hev_socks5_tunnel_quit(void);
extern void shield_tun_set_ready_callback(void (*)(void));
struct tcp_pcb;
extern struct tcp_pcb *tcp_active_pcbs, *tcp_tw_pcbs;
static atomic_int ready;
static void signal_ready(void) { ready = 1; }
static void *run(void *p) {
  const char *cfg =
      "tunnel:\n  mtu: 1400\n  ipv4: 10.8.0.2\n  ipv6: "
      "'fd00:ad00::2'\nsocks5:\n  address: 127.0.0.1\n  port: 35152\n  udp: "
      "udp\nmisc:\n  log-level: error\n  limit-nofile: 0\n";
  int r = hev_socks5_tunnel_main_from_str((const unsigned char *)cfg,
                                          strlen(cfg), *(int *)p);
  if (r)
    printf("failed %d\n", r);
  return 0;
}
int main() {
  shield_tun_set_ready_callback(signal_ready);
  for (int i = 0; i < 100; i++) {
    int s[2];
    if (socketpair(AF_UNIX, SOCK_DGRAM | SOCK_NONBLOCK, 0, s) != 0)
      return 1;
    ready = 0;
    pthread_t t;
    if (pthread_create(&t, 0, run, s) != 0)
      return 2;
    for (int j = 0; j < 1000 && !ready; j++)
      usleep(1000);
    if (!ready)
      return 11;
    unsigned char syn[40] = {0x45, 0, 0, 40, 0,   1, 0, 0, 64,   6, 0,   0,
                             10,   8, 0, 2,  192, 0, 2, 1, 0x80, 1, 1,   187,
                             0,    0, 0, 1,  0,   0, 0, 0, 0x50, 2, 0x20};
    for (int j = 0; j < 12; j++) {
      syn[21] = j + 1;
      write(s[1], syn, sizeof(syn));
      struct pollfd p = {s[1], POLLIN, 0};
      unsigned char resp[1500];
      if (poll(&p, 1, 500) <= 0 || read(s[1], resp, sizeof(resp)) < 40 ||
          resp[33] != 18) {
        printf("no SYN-ACK %d %d\n", i, j);
        return 12;
      }
    }
    hev_socks5_tunnel_quit();
    pthread_join(t, 0);
    close(s[0]);
    close(s[1]);
    if (tcp_active_pcbs || tcp_tw_pcbs) {
      printf("stale PCB at restart %d\n", i);
      return 13;
    }
  }
  puts("PASS 100 restarts with 1200 half-open connections, no stale PCB");
}
