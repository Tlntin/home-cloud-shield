#include "full_tunnel.h"

#include <condition_variable>
#include <dlfcn.h>
#include <fcntl.h>
#include <mutex>
#include <pthread.h>
#include <thread>
#include <time.h>
#include <unistd.h>

#include "libadguardhome_ohos.h"

#ifdef HAVE_APP_TUNNEL
extern "C" int hev_socks5_tunnel_main_from_str(const unsigned char *, unsigned int, int);
extern "C" void hev_socks5_tunnel_quit();
extern "C" void shield_tun_set_ready_callback(void (*)());
extern "C" void shield_tun_health(unsigned *, size_t *, size_t *, unsigned *, unsigned *, unsigned *, unsigned *, unsigned *);
#endif

namespace {
struct TunnelCore {
    void *relay = dlopen("libadguardhome_ohos.so", RTLD_NOW | RTLD_LOCAL);
#ifdef HAVE_APP_TUNNEL
    decltype(&hev_socks5_tunnel_main_from_str) run = hev_socks5_tunnel_main_from_str;
    decltype(&hev_socks5_tunnel_quit) quit = hev_socks5_tunnel_quit;
    decltype(&shield_tun_set_ready_callback) setReady = shield_tun_set_ready_callback;
#else
    int (*run)(const unsigned char *, unsigned int, int) = nullptr;
    void (*quit)() = nullptr;
    void (*setReady)(void (*)()) = nullptr;
#endif
    char *(*startRelay)(char *, char *, int, int) =
        relay ? reinterpret_cast<decltype(startRelay)>(dlsym(relay, "ShieldTunnelStart")) : nullptr;
    void (*stopRelay)() =
        relay ? reinterpret_cast<decltype(stopRelay)>(dlsym(relay, "ShieldTunnelStop")) : nullptr;
    char *(*validateRules)(char *) =
        relay ? reinterpret_cast<decltype(validateRules)>(dlsym(relay, "ShieldTunnelValidateRules")) : nullptr;
    char *(*startHTTPSRelay)(char *, char *, int, int, char *, char *) =
        relay ? reinterpret_cast<decltype(startHTTPSRelay)>(dlsym(relay, "ShieldTunnelStartHTTPS")) : nullptr;
    char *(*validateHTTPS)(char *, char *, char *) =
        relay ? reinterpret_cast<decltype(validateHTTPS)>(dlsym(relay, "ShieldTunnelValidateHTTPS")) : nullptr;
    char *(*httpsCertificate)(char *) =
        relay ? reinterpret_cast<decltype(httpsCertificate)>(dlsym(relay, "ShieldTunnelHTTPSCertificate")) : nullptr;
};

const TunnelCore &Core()
{
    static const TunnelCore core;
    return core;
}

std::mutex controlMutex;
std::mutex stateMutex;
std::condition_variable stateChanged;
std::thread worker;
bool ready = false;
bool exited = false;
int exitCode = 0;
int64_t finishedCpuMs = 0;
#ifdef HAVE_APP_TUNNEL
unsigned lastPollState = 0;
size_t lastPacketCount = 0;
int64_t lastCheckMs = -1;
#endif

int64_t ClockMillis(clockid_t clock)
{
    timespec ts {};
    return clock_gettime(clock, &ts) == 0 ? ts.tv_sec * 1000LL + ts.tv_nsec / 1000000 : -1;
}

void OnReady()
{
    std::lock_guard<std::mutex> lock(stateMutex);
    ready = true;
    stateChanged.notify_all();
}

std::string TakeGoString(char *raw)
{
    if (!raw) {
        return {};
    }
    const std::string value(raw);
    AdGuardHomeFreeCString(raw);
    return value;
}
}

bool FullTunnelAvailable()
{
    const auto &core = Core();
    return core.run && core.quit && core.setReady && core.startRelay && core.stopRelay && core.validateRules;
}

bool FullTunnelRunning()
{
    std::lock_guard<std::mutex> lock(stateMutex);
    return ready && !exited;
}

std::string FullTunnelHealth()
{
#ifdef HAVE_APP_TUNNEL
    std::lock_guard<std::mutex> lock(stateMutex);
    if (!ready && !exited) {
        return " tun=inactive";
    }
    unsigned sessions, backoffs, errors, lastError, pollState, pollError;
    size_t tx, rx;
    shield_tun_health(&sessions, &tx, &rx, &backoffs, &errors, &lastError, &pollState, &pollError);
    const auto now = ClockMillis(CLOCK_MONOTONIC);
    const bool comparable = lastCheckMs >= 0 && now - lastCheckMs >= 30000;
    const bool noPackets = comparable && tx + rx == lastPacketCount;
    const char *loop = exited ? "exited" : (pollState & 1) ? "waiting" :
        noPackets && pollState == lastPollState ? "stall_suspected" : "active";
    if (lastCheckMs < 0 || comparable) {
        lastCheckMs = now;
        lastPacketCount = tx + rx;
        lastPollState = pollState;
    }
    return (exited ? " tun_exit_code=" + std::to_string(exitCode) : std::string(" tun=running")) +
        " tun_loop=" + loop + " tun_polls=" + std::to_string(pollState >> 1) +
        " tun_poll_errno=" + std::to_string(pollError) +
        " tun_sessions=" + std::to_string(sessions) + " tun_tx_packets=" + std::to_string(tx) +
        " tun_rx_packets=" + std::to_string(rx) + " tun_backoffs=" + std::to_string(backoffs) +
        " tun_read_errors=" + std::to_string(errors) + " tun_last_errno=" + std::to_string(lastError);
#else
    return " tun=unavailable";
#endif
}

// Cumulative across TUN replacements. Only sampled alongside process CPU.
int64_t FullTunnelCpuMillis()
{
    std::lock_guard<std::mutex> control(controlMutex);
    std::lock_guard<std::mutex> lock(stateMutex);
    if (!worker.joinable() || exited) {
        return finishedCpuMs;
    }
    clockid_t clock;
    if (pthread_getcpuclockid(worker.native_handle(), &clock) != 0) {
        return -1;
    }
    const auto current = ClockMillis(clock);
    return current < 0 ? -1 : finishedCpuMs + current;
}

std::string ValidateFullTunnelRules(const std::string &rules)
{
    if (!Core().validateRules) {
        return "The app tunnel relay is unavailable.";
    }
    return TakeGoString(Core().validateRules(const_cast<char *>(rules.c_str())));
}

std::string ValidateHTTPSPaths(const std::string &rules, const std::string &logPath, const std::string &systemRoots)
{
    const auto &core = Core();
    return core.validateHTTPS ? TakeGoString(core.validateHTTPS(const_cast<char *>(rules.c_str()),
        const_cast<char *>(logPath.c_str()), const_cast<char *>(systemRoots.c_str()))) :
        "HTTPS inspection is unavailable in this build.";
}

std::string HTTPSPathsCertificate(const std::string &directory)
{
    const auto &core = Core();
    return core.httpsCertificate ? TakeGoString(core.httpsCertificate(const_cast<char *>(directory.c_str()))) :
        "HTTPS inspection is unavailable in this build.";
}

std::string StartFullTunnel(int fd, const std::string &ipv4, const std::string &ipv6,
    uint16_t dnsPort, bool blockIPv6, const std::string &rules, const std::string &logPath,
    const std::string &httpsPaths, const std::string &systemRoots)
{
    std::lock_guard<std::mutex> control(controlMutex);
    if (!FullTunnelAvailable() || worker.joinable()) {
        return "The app tunnel core is unavailable or already running.";
    }
    const auto &core = Core();
    if (!httpsPaths.empty() && !core.startHTTPSRelay) {
        return "HTTPS inspection is unavailable in this build.";
    }
    const int ownedFd = dup(fd);
    if (ownedFd < 0) {
        return "Could not duplicate the app tunnel file descriptor.";
    }
    // The cooperative scheduler only gets control back when read returns EAGAIN.
    const int flags = fcntl(ownedFd, F_GETFL);
    if (flags < 0 || fcntl(ownedFd, F_SETFL, flags | O_NONBLOCK) < 0) {
        close(ownedFd);
        return "Could not enable nonblocking TUN I/O.";
    }
    char *relayRules = const_cast<char *>(rules.c_str());
    char *relayLog = const_cast<char *>(logPath.c_str());
    const int block = blockIPv6 ? 1 : 0;
    const std::string relay = TakeGoString(httpsPaths.empty() ? core.startRelay(relayRules, relayLog, dnsPort, block) :
        core.startHTTPSRelay(relayRules, relayLog, dnsPort, block, const_cast<char *>(httpsPaths.c_str()),
            const_cast<char *>(systemRoots.c_str())));
    const auto separator = relay.find('\n');
    if (separator == std::string::npos) {
        close(ownedFd);
        return relay.empty() ? "Could not start the app tunnel relay." : relay;
    }
    const std::string config = "tunnel:\n  mtu: 1400\n  ipv4: " + ipv4 + "\n  ipv6: '" + ipv6 +
        "'\nsocks5:\n  address: 127.0.0.1\n  port: " + relay.substr(0, separator) +
        "\n  udp: udp\n  username: shield\n  password: '" + relay.substr(separator + 1) +
        "'\nmisc:\n  log-level: error\n  connect-timeout: 5000\n  read-write-timeout: 600000\n  limit-nofile: 0\n";
    std::unique_lock<std::mutex> lock(stateMutex);
    ready = false;
    exited = false;
#ifdef HAVE_APP_TUNNEL
    lastCheckMs = -1;
#endif
    core.setReady(OnReady);
    try {
        worker = std::thread([config, ownedFd]() {
            const int result = Core().run(reinterpret_cast<const unsigned char *>(config.data()),
                static_cast<unsigned int>(config.size()), ownedFd);
            close(ownedFd);
            std::lock_guard<std::mutex> guard(stateMutex);
            const auto elapsed = ClockMillis(CLOCK_THREAD_CPUTIME_ID);
            if (elapsed >= 0) {
                finishedCpuMs += elapsed;
            }
            exitCode = result;
            exited = true;
            stateChanged.notify_all();
        });
    } catch (...) {
        close(ownedFd);
        core.setReady(nullptr);
        core.stopRelay();
        return "Could not start the app tunnel worker.";
    }
    stateChanged.wait(lock, [] { return ready || exited; });
    if (!exited) {
        return {};
    }
    const int result = exitCode;
    lock.unlock();
    worker.join();
    core.setReady(nullptr);
    core.stopRelay();
    return "App tunnel core exited with code " + std::to_string(result) + ".";
}

void StopFullTunnel()
{
    std::lock_guard<std::mutex> control(controlMutex);
    if (!worker.joinable()) {
        return;
    }
    const auto &core = Core();
    if (FullTunnelRunning()) {
        core.quit();
    }
    worker.join();
    core.setReady(nullptr);
    core.stopRelay();
}
