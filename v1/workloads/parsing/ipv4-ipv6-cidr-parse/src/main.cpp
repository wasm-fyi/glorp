#include "glorp_shim.h"
#include "ip_cidr.hpp"
#include <string.h>

namespace {

struct ProbePair {
    const char *net;
    const char *addr;
};

static const char *const kAddressCorpus[] = {
    "192.0.2.1",
    "10.20.30.40/24",
    "0.0.0.0/0",
    "255.255.255.255/32",
    "172.16.254.1/12",
    "2001:0db8:0000:0000:0000:0000:0000:0001",
    "2001:db8:0:0:1:0:0:1",          // tie-break: leftmost :: wins -> 2001:db8::1:0:0:1
    "2001:0db8:0:1:0:0:0:1/64",      // longest run is 3 zeros -> 2001:db8:0:1::1/64
    "2001:DB8::1/48",
    "::1",
    "::/0",
    "fe80::202:b3ff:fe1e:8329/64",
    "::ffff:192.0.2.128",
    "::ffff:10.0.0.1/104",
    "64:ff9b::198.51.100.7/96",
    "2001:db8:85a3::8a2e:370:7334",
    "0:0:0:0:0:0:0:0",
    "0:0:0:0:0:0:0:1/128",
    "1:0:0:2:0:0:0:3",
    // Invalid / rejected inputs
    "192.168.01.1",
    "256.1.1.1",
    "1.2.3",
    "1.2.3.4/33",
    "2001::db8::1",
    "2001:db8:::1",
    "1:2:3:4:5:6:7:8:9",
    "1:2:3:4:5:6:7",
    "::ffff:192.0.2.300",
    "2001:db8::1/129",
    "2001:db8::1/01",
    "1:2:3:4:5:6:192.0.2.1:7",
    "2001:db8:12345::1",
    ":1",
    "1:",
};

static const ProbePair kSubnetChecks[] = {
    { "192.168.10.0/24", "192.168.10.42" },
    { "192.168.10.0/24", "192.168.11.42" },
    { "10.0.0.0/8", "10.255.255.254" },
    { "172.16.0.0/12", "172.31.255.1" },
    { "172.16.0.0/12", "172.32.0.1" },
    { "2001:db8:abcd::/48", "2001:db8:abcd:0012::99" },
    { "2001:db8:abcd::/48", "2001:db8:abce::1" },
    { "::ffff:192.0.2.0/120", "::ffff:192.0.2.255" },
    { "fe80::/10", "febf::1" },
    { "fe80::/10", "fec0::1" },
};

} // namespace

extern "C" uint64_t benchmark(void) {
    uint64_t h = glorp_fnv1a64_init();
    char fmt_buf[96];

    for (int iter = 0; iter < 300; iter++) {
        for (size_t i = 0; i < sizeof(kAddressCorpus) / sizeof(kAddressCorpus[0]); i++) {
            const char *s = kAddressCorpus[i];
            IpCidr parsed = parseIpOrCidr(s, strlen(s));
            h = glorp_fnv1a64_u64(h, parsed.valid ? 1u : 0u);
            h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(parsed.version));
            h = glorp_fnv1a64_u64(h, parsed.prefix_len);
            if (parsed.valid) {
                size_t byte_n = (parsed.version == IpVersion::V4) ? 4 : 16;
                h = glorp_fnv1a64_bytes(h, parsed.bytes, byte_n);

                size_t flen = formatCanonicalRfc5952(parsed, fmt_buf, sizeof(fmt_buf));
                h = glorp_fnv1a64_bytes(h, fmt_buf, flen);

                // Roundtrip invariance check
                IpCidr reparsed = parseIpOrCidr(fmt_buf, flen);
                if (!reparsed.valid || reparsed.version != parsed.version ||
                    reparsed.prefix_len != parsed.prefix_len ||
                    memcmp(reparsed.bytes, parsed.bytes, byte_n) != 0) {
                    return 0xDEAD0001ULL;
                }

                if (parsed.has_cidr) {
                    IpCidr net = maskToNetwork(parsed);
                    h = glorp_fnv1a64_bytes(h, net.bytes, byte_n);
                }
            }
        }

        for (size_t i = 0; i < sizeof(kSubnetChecks) / sizeof(kSubnetChecks[0]); i++) {
            IpCidr net = maskToNetwork(parseIpOrCidr(kSubnetChecks[i].net, strlen(kSubnetChecks[i].net)));
            IpCidr addr = parseIpOrCidr(kSubnetChecks[i].addr, strlen(kSubnetChecks[i].addr));
            bool inside = cidrContains(net, addr);
            h = glorp_fnv1a64_u64(h, inside ? 1u : 0u);
        }
    }
    return h;
}
