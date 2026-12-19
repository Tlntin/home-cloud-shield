#pragma once

#include <cstdint>
#include <string>

bool FullTunnelAvailable();
bool FullTunnelRunning();
int64_t FullTunnelCpuMillis();
std::string FullTunnelHealth();
std::string ValidateFullTunnelRules(const std::string &rules);
std::string ValidateHTTPSPaths(const std::string &rules, const std::string &logPath, const std::string &systemRoots);
std::string HTTPSPathsCertificate(const std::string &directory);
std::string StartFullTunnel(int fd, const std::string &ipv4, const std::string &ipv6,
    uint16_t dnsPort, bool blockIPv6, const std::string &rules, const std::string &logPath,
    const std::string &httpsPaths, const std::string &systemRoots);
void StopFullTunnel();
