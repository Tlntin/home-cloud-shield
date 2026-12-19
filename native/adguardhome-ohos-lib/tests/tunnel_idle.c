// Linux regression test. See build_tun_ohos.sh --test-linux.
#include <errno.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

extern int hev_socks5_tunnel_main_from_str(const unsigned char *, unsigned, int);
extern void hev_socks5_tunnel_quit(void);
extern void shield_tun_set_ready_callback(void (*)(void));
extern void shield_tun_health(unsigned *, size_t *, size_t *, unsigned *, unsigned *,
                              unsigned *, unsigned *, unsigned *);
extern int __real_epoll_wait(int, struct epoll_event *, int, int);
extern ssize_t __real_read(int, void *, size_t);
static atomic_int ready, finished;
static int flood_fd = -1, churn, poll_error;
static long cpu_ms;

ssize_t __wrap_read(int fd, void *buf, size_t count) {
  if (fd == flood_fd && count >= 40) {
    memset(buf, 0, 40);
    return 40;
  }
  return __real_read(fd, buf, count);
}

int __wrap_epoll_wait(int fd, struct epoll_event *events, int n, int timeout) {
  if (poll_error) {
    errno = EIO;
    return -1;
  }
  if (churn)
    return 0;
  return __real_epoll_wait(fd, events, n, timeout);
}

static long millis(clockid_t id) {
  struct timespec t = {0};
  clock_gettime(id, &t);
  return 1000L * t.tv_sec + t.tv_nsec / 1000000;
}

static void signal_ready(void) { ready = 1; }
static void *run(void *p) {
  const char *cfg =
      "tunnel:\n  mtu: 1400\n  ipv4: 10.8.0.2\n  ipv6: 'fd00:ad00::2'\n"
      "socks5:\n  address: 127.0.0.1\n  port: 35152\n  udp: udp\n"
      "misc:\n  log-level: error\n  limit-nofile: 0\n";
  hev_socks5_tunnel_main_from_str((const unsigned char *)cfg, strlen(cfg), *(int *)p);
  cpu_ms = millis(CLOCK_THREAD_CPUTIME_ID);
  finished = 1;
  return NULL;
}

int main(int argc, char **argv) {
  int s[2], eof = argc > 1 && !strcmp(argv[1], "eof");
  int transient = argc > 1 && !strcmp(argv[1], "transient");
  int flood = argc > 1 && !strcmp(argv[1], "flood");
  pthread_t thread;
  clockid_t clock;
  alarm(5);
  int type = transient ? SOCK_DGRAM : SOCK_STREAM;
  if (socketpair(AF_UNIX, type | SOCK_NONBLOCK, 0, s))
    return 1;
  shield_tun_set_ready_callback(signal_ready);
  churn = argc > 1 && !strcmp(argv[1], "churn");
  poll_error = argc > 1 && !strcmp(argv[1], "poll");
  if (flood)
    flood_fd = s[0];
  if (pthread_create(&thread, NULL, run, s) || pthread_getcpuclockid(thread, &clock))
    return 2;
  while (!ready)
    usleep(1000);
  if (eof)
    shutdown(s[1], SHUT_WR);
  if (transient) {
    // An isolated empty read must not tear down a working tunnel.
    unsigned char packet[40] = {0x45, 0, 0, 40, 0, 1, 0, 0, 64, 6};
    if (send(s[1], "", 0, 0) != 0 || send(s[1], packet, sizeof(packet), 0) != sizeof(packet))
      return 5;
  }
  usleep(400000);
  long cpu = finished ? cpu_ms : millis(clock);
  printf("%s: worker CPU %ld ms in 400 ms, exited=%d\n", argc > 1 ? argv[1] : "idle", cpu, finished);
  if ((eof || poll_error) != finished)
    return 3;
  {
    unsigned active, waits, errors, err, state, reactor_error;
    size_t tx, rx;
    shield_tun_health(&active, &tx, &rx, &waits, &errors, &err, &state, &reactor_error);
    printf("tx=%zu rx=%zu waits=%u errors=%u polls=%u\n", tx, rx, waits, errors, state >> 1);
    if ((eof && (errors != 5 || err)) || (churn && !waits) ||
        (poll_error && reactor_error != EIO) || (flood && (tx < 128 || waits)) ||
        (transient && (tx != 1 || errors != 1 || waits)))
      return 6;
  }
  // Keep injecting the fault during quit. Repeated quit must be harmless.
  hev_socks5_tunnel_quit();
  hev_socks5_tunnel_quit();
  pthread_join(thread, NULL);
  close(s[0]);
  close(s[1]);
  return !flood && cpu > 80 ? 4 : 0;
}
