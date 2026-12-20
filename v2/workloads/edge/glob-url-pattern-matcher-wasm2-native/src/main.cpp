#include "glob_compiler.hpp"
#include "glorp_shim.h"

#include <string.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

using namespace glorp_glob;

namespace {

struct RouteSpec {
    const char *host_pat;
    const char *path_pat;
    uint16_t route_id;
    uint8_t action; // 0=origin, 1=cache, 2=waf-block, 3=redirect
};

struct CompiledRoute {
    CompiledGlob host;
    CompiledGlob path;
    uint16_t route_id;
    uint8_t action;
};

static const RouteSpec kRoutes[] = {
    {"*.{us,eu}-west-[12].cdn.edge.net", "/assets/**/*.{js,css,woff2}", 101, 1},
    {"api-v[1-3].{prod,stage}.edge.net", "/v{1,2}/users/[0-9]*/profile", 102, 0},
    {"api-v[1-3].{prod,stage}.edge.net", "/v{1,2}/{orders,invoices}/**/item-[a-f0-9][a-f0-9]", 103, 0},
    {"media-[0-9]?.{us,ap}.edge.net", "/img/?/thumb-[!0-9]*.{png,webp,avif}", 104, 1},
    {"**.internal.edge.net", "/**/{.env,.git,wp-admin}/**", 105, 2},
    {"**.edge.net", "/healthz", 106, 1},
    {"{auth,sso}.*.edge.net", "/oauth2/{authorize,token,userinfo}", 107, 0},
    {"shop-[a-z][a-z].edge.net", "/catalog/{men,women,kids}/**/sku-[0-9][0-9][0-9]", 108, 1},
    {"docs.edge.net", "/v[12].?/guide/**/*.html", 109, 1},
    {"ws-*.edge.net", "/stream/{live,replay}/room-[0-9]*", 110, 0},
    {"legacy-*.edge.net", "/old-api/**", 111, 3},
    {"**", "/.well-known/{acme-challenge,openid-configuration}*", 112, 0},
    {"ingest-{east,west}.edge.net", "/v1/events/{click,view,err}/batch", 113, 0},
    {"admin-*.edge.net", "/admin/**/audit-[0-9][0-9][0-9][0-9]", 114, 2},
    {"search.{us,eu}.edge.net", "/query/{fts,vec}/[a-z]*", 115, 0},
    {"**", "/static/{v1,v2}/**/*.map", 116, 2},
    {"cdn-?.edge.net", "/bundles/**/{main,vendor}.[a-f0-9]*.js", 117, 1},
    {"webhooks.edge.net", "/hooks/{stripe,github,slack}/v[12]", 118, 0},
    {"preview-[0-9]*.dev.edge.net", "/**", 119, 0},
    {"**", "/api/**", 120, 0},
};

constexpr int kNumRoutes = sizeof(kRoutes) / sizeof(kRoutes[0]);

bool run_kats() {
    CompiledGlob g;
    // 1. Adversarial non-backtracking globstar stress test
    const char *adv_pat = "/**/**/**/**/**/target";
    if (!compile_glob(adv_pat, strlen(adv_pat), '/', g)) return false;
    const char *adv_hit = "/a/bb/ccc/dddd/eeeee/target";
    const char *adv_miss = "/a/a/a/a/a/a/a/a/a/a/a/a/a/a/a/a/a/a/a/a/a/miss";
    if (!match_glob(g, adv_hit, strlen(adv_hit))) return false;
    if (match_glob(g, adv_miss, strlen(adv_miss))) return false;

    // 2. Hostname wildcard does not cross '.' with single '*'
    const char *host_pat = "*.{us,eu}-west-[12].cdn.edge.net";
    if (!compile_glob(host_pat, strlen(host_pat), '.', g)) return false;
    if (!match_glob(g, "img01.us-west-2.cdn.edge.net", 28)) return false;
    if (match_glob(g, "a.b.us-west-2.cdn.edge.net", 26)) return false;

    // 3. Negated character class must not cross '/'
    const char *neg_pat = "/img/?/thumb-[!0-9]*.{png,webp}";
    if (!compile_glob(neg_pat, strlen(neg_pat), '/', g)) return false;
    if (!match_glob(g, "/img/a/thumb-hero.webp", 22)) return false;
    if (match_glob(g, "/img/a/thumb-9hero.webp", 23)) return false;
    if (match_glob(g, "/img/ab/thumb-hero.webp", 23)) return false;

    return true;
}

size_t append_str(char *dst, size_t pos, size_t cap, const char *s) {
    while (*s && pos < cap) {
        dst[pos++] = *s++;
    }
    return pos;
}

size_t append_u32(char *dst, size_t pos, size_t cap, uint32_t v) {
    char tmp[16];
    int n = 0;
    if (v == 0) {
        tmp[n++] = '0';
    } else {
        while (v > 0) {
            tmp[n++] = static_cast<char>('0' + (v % 10));
            v /= 10;
        }
    }
    while (n > 0 && pos < cap) {
        dst[pos++] = tmp[--n];
    }
    return pos;
}

size_t append_hex2(char *dst, size_t pos, size_t cap, uint8_t v) {
    const char *hx = "0123456789abcdef";
    if (pos < cap) dst[pos++] = hx[(v >> 4) & 0xF];
    if (pos < cap) dst[pos++] = hx[v & 0xF];
    return pos;
}

} // namespace

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    if (!run_kats()) {
        return 0xDEAD0001ULL;
    }

    CompiledRoute *routes = new CompiledRoute[kNumRoutes];
    for (int i = 0; i < kNumRoutes; ++i) {
        if (!compile_glob(kRoutes[i].host_pat, strlen(kRoutes[i].host_pat), '.', routes[i].host) ||
            !compile_glob(kRoutes[i].path_pat, strlen(kRoutes[i].path_pat), '/', routes[i].path)) {
            return 0xDEAD0002ULL;
        }
        routes[i].route_id = kRoutes[i].route_id;
        routes[i].action = kRoutes[i].action;
    }

    static const char *kRegions[] = {"us", "eu", "ap"};
    static const char *kEnvs[] = {"prod", "stage"};
    static const char *kExts[] = {"js", "css", "woff2", "png", "webp", "html", "map"};
    static const char *kRes[] = {"orders", "invoices", "users", "events"};

    uint64_t rng = 0x9e3779b97f4a7c15ULL;
    uint64_t hash = glorp_fnv1a64_init();

    char host_buf[128];
    char path_buf[192];

    for (uint32_t i = 0; i < 400; ++i) {
        uint64_t r = glorp_splitmix64(&rng);
        size_t hlen = 0;
        size_t plen = 0;

        switch (i % 6) {
            case 0: {
                hlen = append_str(host_buf, 0, 127, "pop");
                hlen = append_u32(host_buf, hlen, 127, (r % 9) + 1);
                hlen = append_str(host_buf, hlen, 127, ".");
                hlen = append_str(host_buf, hlen, 127, kRegions[r & 1]);
                hlen = append_str(host_buf, hlen, 127, "-west-");
                hlen = append_u32(host_buf, hlen, 127, ((r >> 4) % 2) + 1);
                hlen = append_str(host_buf, hlen, 127, ".cdn.edge.net");

                plen = append_str(path_buf, 0, 191, "/assets/app/chunk-");
                plen = append_hex2(path_buf, plen, 191, static_cast<uint8_t>(r));
                plen = append_str(path_buf, plen, 191, ".");
                plen = append_str(path_buf, plen, 191, kExts[(r >> 8) % 7]);
                break;
            }
            case 1: {
                hlen = append_str(host_buf, 0, 127, "api-v");
                hlen = append_u32(host_buf, hlen, 127, (r % 3) + 1);
                hlen = append_str(host_buf, hlen, 127, ".");
                hlen = append_str(host_buf, hlen, 127, kEnvs[(r >> 3) & 1]);
                hlen = append_str(host_buf, hlen, 127, ".edge.net");

                plen = append_str(path_buf, 0, 191, "/v");
                plen = append_u32(path_buf, plen, 191, ((r >> 5) & 1) + 1);
                plen = append_str(path_buf, plen, 191, "/");
                plen = append_str(path_buf, plen, 191, kRes[(r >> 8) & 3]);
                plen = append_str(path_buf, plen, 191, "/");
                plen = append_u32(path_buf, plen, 191, static_cast<uint32_t>((r >> 12) % 9000));
                plen = append_str(path_buf, plen, 191, "/item-");
                plen = append_hex2(path_buf, plen, 191, static_cast<uint8_t>(r >> 20));
                break;
            }
            case 2: {
                hlen = append_str(host_buf, 0, 127, "media-");
                hlen = append_u32(host_buf, hlen, 127, r % 10);
                host_buf[hlen++] = static_cast<char>('a' + ((r >> 4) % 4));
                hlen = append_str(host_buf, hlen, 127, ".");
                hlen = append_str(host_buf, hlen, 127, (r & 8) ? "us" : "ap");
                hlen = append_str(host_buf, hlen, 127, ".edge.net");

                plen = append_str(path_buf, 0, 191, "/img/x/thumb-");
                if ((r & 16) == 0) path_buf[plen++] = '7';
                plen = append_str(path_buf, plen, 191, "banner.");
                plen = append_str(path_buf, plen, 191, kExts[3 + ((r >> 6) % 2)]);
                break;
            }
            case 3: {
                hlen = append_str(host_buf, 0, 127, "db01.internal.edge.net");
                plen = append_str(path_buf, 0, 191, "/api/v1/");
                plen = append_str(path_buf, plen, 191, (r & 1) ? ".env" : "public");
                plen = append_str(path_buf, plen, 191, "/dump");
                break;
            }
            case 4: {
                hlen = append_str(host_buf, 0, 127, "shop-");
                host_buf[hlen++] = static_cast<char>('a' + (r % 26));
                host_buf[hlen++] = static_cast<char>('a' + ((r >> 5) % 26));
                hlen = append_str(host_buf, hlen, 127, ".edge.net");

                plen = append_str(path_buf, 0, 191, "/catalog/women/shoes/sku-");
                uint32_t sku = 100 + static_cast<uint32_t>((r >> 10) % 900);
                plen = append_u32(path_buf, plen, 191, sku);
                break;
            }
            default: {
                hlen = append_str(host_buf, 0, 127, "preview-");
                hlen = append_u32(host_buf, hlen, 127, static_cast<uint32_t>(r % 500));
                hlen = append_str(host_buf, hlen, 127, ".dev.edge.net");

                plen = append_str(path_buf, 0, 191, "/static/v2/app/bundle.map");
                break;
            }
        }

        uint16_t first_route = 0;
        uint8_t first_action = 255;
        uint32_t hit_mask = 0;
        for (int r_idx = 0; r_idx < kNumRoutes; ++r_idx) {
            if (match_glob(routes[r_idx].host, host_buf, hlen) &&
                match_glob(routes[r_idx].path, path_buf, plen)) {
                hit_mask |= (1U << r_idx);
                if (first_route == 0) {
                    first_route = routes[r_idx].route_id;
                    first_action = routes[r_idx].action;
                }
            }
        }

        hash = glorp_fnv1a64_u64(hash, first_route);
        hash = glorp_fnv1a64_u64(hash, first_action);
        hash = glorp_fnv1a64_u64(hash, hit_mask);
    }

    return hash;
}
