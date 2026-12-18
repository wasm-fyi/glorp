#ifndef IP_CIDR_HPP
#define IP_CIDR_HPP

#include <stddef.h>
#include <stdint.h>

enum class IpVersion : uint8_t {
    None = 0,
    V4 = 4,
    V6 = 6,
};

struct IpCidr {
    IpVersion version = IpVersion::None;
    uint8_t prefix_len = 0;
    bool has_cidr = false;
    bool valid = false;
    uint8_t bytes[16] = {};
};

IpCidr parseIpOrCidr(const char *s, size_t len);
size_t formatCanonicalRfc5952(const IpCidr &ip, char *out, size_t out_cap);
IpCidr maskToNetwork(const IpCidr &cidr);
bool cidrContains(const IpCidr &net, const IpCidr &addr);

#endif
