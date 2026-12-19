#include "simd_http_scanner.hpp"
#include "glorp_shim.h"
#include "picohttpparser.h"
#include "xxhash.h"
#include <stddef.h>
#include <stdint.h>
#include <string.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

namespace {

static const char *kMethods[] = {"GET", "POST", "PUT", "DELETE", "PATCH", "HEAD"};
static const char *kPaths[] = {
    "/v2/telemetry/ingest?region=us-west-2&shard=14",
    "/api/v1/clusters/prod-eu/nodes/worker-089/metrics",
    "/static/assets/bundles/app.7f8a91c4.wasm",
    "/graphql?operationName=QueryServiceMeshTopology",
    "/healthz/ready?verbose=1&timeout_ms=250",
    "/v1/storage/buckets/logs-2026/objects/chunk_0042.zst"
};
static const char *kHeaderNames[] = {
    "Host", "User-Agent", "Accept", "Accept-Encoding", "Content-Type",
    "Content-Length", "Authorization", "X-Request-ID", "X-Forwarded-For",
    "Cache-Control", "Connection", "X-Trace-B3-SpanId", "If-None-Match",
    "Origin", "X-RateLimit-Remaining", "Strict-Transport-Security"
};

static size_t append_str(uint8_t *dst, size_t pos, size_t cap, const char *s) {
    while (*s && pos < cap) {
        dst[pos++] = static_cast<uint8_t>(*s++);
    }
    return pos;
}

static size_t append_u32(uint8_t *dst, size_t pos, size_t cap, uint32_t v) {
    char tmp[16];
    int n = 0;
    if (v == 0) {
        tmp[n++] = '0';
    } else {
        while (v > 0) {
            tmp[n++] = static_cast<char>('0' + (v % 10u));
            v /= 10u;
        }
    }
    while (n > 0 && pos < cap) {
        dst[pos++] = static_cast<uint8_t>(tmp[--n]);
    }
    return pos;
}

static size_t append_hex64(uint8_t *dst, size_t pos, size_t cap, uint64_t v) {
    static const char kHex[] = "0123456789abcdef";
    for (int shift = 60; shift >= 0 && pos < cap; shift -= 4) {
        dst[pos++] = static_cast<uint8_t>(kHex[(v >> shift) & 0xFu]);
    }
    return pos;
}

static size_t build_http_request(uint8_t *buf, size_t cap, uint64_t *rng, uint32_t idx) {
    size_t pos = 0;
    uint64_t r0 = glorp_splitmix64(rng);
    const char *method = kMethods[r0 % 6];
    const char *path = kPaths[(r0 >> 8) % 6];

    pos = append_str(buf, pos, cap, method);
    pos = append_str(buf, pos, cap, " ");
    pos = append_str(buf, pos, cap, path);
    pos = append_str(buf, pos, cap, " HTTP/1.1\r\n");

    uint32_t num_hdrs = 8u + static_cast<uint32_t>((r0 >> 16) % 9u);
    for (uint32_t h = 0; h < num_hdrs; ++h) {
        uint64_t rh = glorp_splitmix64(rng);
        const char *hname = kHeaderNames[(h + static_cast<uint32_t>(rh)) % 16];
        pos = append_str(buf, pos, cap, hname);
        pos = append_str(buf, pos, cap, ": ");
        if (h % 3 == 0) {
            pos = append_str(buf, pos, cap, "node-");
            pos = append_u32(buf, pos, cap, idx * 31u + h);
            pos = append_str(buf, pos, cap, ".edge.internal; trace=");
            pos = append_hex64(buf, pos, cap, rh);
        } else if (h % 3 == 1) {
            pos = append_str(buf, pos, cap, "gzip, zstd, br; q=0.95, id=");
            pos = append_u32(buf, pos, cap, static_cast<uint32_t>(rh & 0xFFFFu));
        } else {
            pos = append_str(buf, pos, cap, "Bearer tok_");
            pos = append_hex64(buf, pos, cap, rh ^ 0xA5A55A5A12345678ULL);
        }
        pos = append_str(buf, pos, cap, "\r\n");
    }

    // Inject occasional adversarial control char or invalid header name on every 19th message.
    if (idx % 19u == 18u && pos > 48) {
        buf[pos - 10] = 0x07; // BEL control character
    }

    pos = append_str(buf, pos, cap, "\r\n");
    return pos;
}

static size_t build_http_response(uint8_t *buf, size_t cap, uint64_t *rng, uint32_t idx) {
    static const uint32_t kCodes[] = {200, 201, 204, 304, 429, 503};
    static const char *kReasons[] = {"OK", "Created", "No Content", "Not Modified", "Too Many Requests", "Service Unavailable"};
    uint64_t r = glorp_splitmix64(rng);
    uint32_t ci = static_cast<uint32_t>(r % 6u);

    size_t pos = 0;
    pos = append_str(buf, pos, cap, "HTTP/1.1 ");
    pos = append_u32(buf, pos, cap, kCodes[ci]);
    pos = append_str(buf, pos, cap, " ");
    pos = append_str(buf, pos, cap, kReasons[ci]);
    pos = append_str(buf, pos, cap, "\r\n");
    pos = append_str(buf, pos, cap, "Server: glorp-edge/2.4\r\n");
    pos = append_str(buf, pos, cap, "Transfer-Encoding: chunked\r\n");
    pos = append_str(buf, pos, cap, "ETag: \"");
    pos = append_hex64(buf, pos, cap, r);
    pos = append_str(buf, pos, cap, "\"\r\n");
    pos = append_str(buf, pos, cap, "X-Hop-Seq: ");
    pos = append_u32(buf, pos, cap, idx);
    pos = append_str(buf, pos, cap, "\r\n\r\n");
    return pos;
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    constexpr size_t kBufCap = 4096;
    constexpr size_t kMaxHeaders = 32;
    constexpr uint32_t kNumMessages = 160;

    uint8_t *msg_buf = static_cast<uint8_t *>(glorp_malloc(kBufCap));
    HttpHeaderSlice *slices = static_cast<HttpHeaderSlice *>(
        glorp_malloc(sizeof(HttpHeaderSlice) * kMaxHeaders));
    struct phr_header *phr_hdrs = static_cast<struct phr_header *>(
        glorp_malloc(sizeof(struct phr_header) * kMaxHeaders));
    char *chunk_buf = static_cast<char *>(glorp_malloc(512));

    uint64_t rng = 0x4854545031315349ULL;
    uint64_t checksum = glorp_fnv1a64_init();

    for (uint32_t iter = 0; iter < 12; ++iter) {
        for (uint32_t i = 0; i < kNumMessages; ++i) {
            bool is_req = (i % 3u) != 2u;
            size_t msg_len = is_req
                ? build_http_request(msg_buf, kBufCap, &rng, i + iter * kNumMessages)
                : build_http_response(msg_buf, kBufCap, &rng, i + iter * kNumMessages);

            HttpScanResult sr = simd_scan_http_message(msg_buf, msg_len, slices, kMaxHeaders);

            size_t num_phr = kMaxHeaders;
            int minor_ver = 0;
            int phr_rc = 0;
            if (is_req) {
                const char *method = nullptr;
                const char *path = nullptr;
                size_t mlen = 0, plen = 0;
                phr_rc = phr_parse_request(reinterpret_cast<const char *>(msg_buf), msg_len,
                                           &method, &mlen, &path, &plen, &minor_ver,
                                           phr_hdrs, &num_phr, 0);
                if (phr_rc > 0 && sr.status > 0) {
                    checksum ^= XXH64(method, mlen, 0x11u);
                    checksum ^= XXH64(path, plen, 0x22u);
                }
            } else {
                int status = 0;
                const char *msg = nullptr;
                size_t msglen = 0;
                phr_rc = phr_parse_response(reinterpret_cast<const char *>(msg_buf), msg_len,
                                            &minor_ver, &status, &msg, &msglen,
                                            phr_hdrs, &num_phr, 0);
                if (phr_rc > 0) {
                    checksum = glorp_fnv1a64_u64(checksum, static_cast<uint64_t>(status));
                }
            }

            checksum = glorp_fnv1a64_u64(checksum, static_cast<uint64_t>(static_cast<uint32_t>(sr.status)));
            checksum = glorp_fnv1a64_u64(checksum, static_cast<uint64_t>(static_cast<uint32_t>(phr_rc)));
            checksum = glorp_fnv1a64_u64(checksum, sr.header_count);
            checksum = glorp_fnv1a64_u64(checksum, sr.ctl_violations);
            checksum ^= sr.slice_digest;
            if (sr.status > 0 && phr_rc > 0) {
                checksum = glorp_fnv1a64_u64(checksum, static_cast<uint64_t>(num_phr));
            }
        }

        // Exercise picohttpparser chunked decoder on synthesized chunked payload
        static const char kChunkTemplate[] = "7\r\nhttp1.1\r\na\r\n-simd-scan\r\n5\r\n-done\r\n0\r\n\r\n";
        memcpy(chunk_buf, kChunkTemplate, sizeof(kChunkTemplate) - 1);
        struct phr_chunked_decoder dec{};
        size_t csz = sizeof(kChunkTemplate) - 1;
        ssize_t rem = phr_decode_chunked(&dec, chunk_buf, &csz);
        checksum = glorp_fnv1a64_u64(checksum, static_cast<uint64_t>(rem));
        checksum ^= XXH64(chunk_buf, csz, iter);
    }

    return checksum;
}
