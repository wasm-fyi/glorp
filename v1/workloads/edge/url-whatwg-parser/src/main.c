#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "string.h"
#include "url_parser.h"
#include "url_tables.h"

typedef struct {
    const char *input;
    const char *base;
} UrlCase;

static const UrlCase URL_CASES[] = {
    { "  HTTPS://User:Pass@Example.COM:443/a/b/../c/%2e/d/%2e%2e/e?q=hello world&x='1'#frag<>`  ", NULL },
    { "http://0x7f.0.0.1:80/api/v1/health", NULL },
    { "http://0177.0.0.1:8080/status", NULL },
    { "http://2130706433/metrics", NULL },
    { "http://192.168.0x10.010/admin", NULL },
    { "http://[2001:0db8:0000:0000:0000:ff00:0042:8329]:8080/v1", NULL },
    { "https://[::ffff:192.0.2.128]/dual-stack", NULL },
    { "ws://[::1]:80/socket?token=abc%20def", NULL },
    { "wss://[fe80:0:0:0:202:b3ff:fe1e:8329]:443/stream", NULL },
    { "ftp://anonymous:guest@ftp.example.org:21/pub/./../pub/rfc.txt", NULL },
    { "file:///C|/Users/Work/./Code/../Docs/spec.html", NULL },
    { "file://localhost/etc/hosts", NULL },
    { "file://server/share/dir/../file.bin", NULL },
    { "data:text/plain;base64,SGVsbG8sIFdvcmxkIQ==#ref", NULL },
    { "mailto:security@example.com?subject=Test%20Alert", NULL },
    { "custom+scheme://opaque_host!$&'()*+,;=/p?a=1#b", NULL },
    { "https://a:b@c@example.com/path\\sub\\..\\leaf", NULL },
    { "http://example.com\t/\npath\r/segment", NULL },
    { "https://example.com:0000443/a/b/c/%2E%2E/d", NULL },
    { "../sibling/item?k=v#h", "https://cdn.example.org/assets/v2/js/app.js?ver=1#old" },
    { "//other.cdn.net:8443/img/logo.png", "https://cdn.example.org/assets/index.html" },
    { "?page=2&sort=desc", "https://api.example.com/v2/items?page=1#top" },
    { "#section-4", "https://docs.example.com/guide/intro.html?lang=en" },
    { "/root-rel/a/./b/../c", "http://10.0.0.1:9000/deep/nested/page" },
    { "\\\\win\\path\\item", "https://intranet.corp/portal/home" },
    { "http://[1:0:0:0:0:0:0:8]/compress-left", NULL },
    { "http://[0:0:0:1:0:0:0:0]/compress-tie", NULL },
    { "http://256.0.0.1/invalid-ipv4", NULL },
    { "http://example.com:70000/invalid-port", NULL },
    { "https://user%3Aname:pa%20ss@sub.domain.org/p%7B1%7D/q?k='v'", NULL },
};

static uint64_t hash_parsed(const UrlRecord *u, uint64_t acc) {
    char serial[URL_BUF_CAP];
    UrlOffsets off;
    size_t slen = url_serialize(u, serial, sizeof(serial), &off);
    acc = XXH64(serial, slen, acc);
    acc = XXH64(&off, sizeof(off), acc);
    return acc;
}

static size_t fmt_dec(uint32_t v, char *dst) {
    char tmp[12];
    size_t n = 0;
    do { tmp[n++] = (char)('0' + (v % 10u)); v /= 10u; } while (v > 0);
    for (size_t i = 0; i < n; i++) dst[i] = tmp[n - 1 - i];
    return n;
}

static size_t fmt_hex(uint32_t v, char *dst) {
    static const char hx[] = "0123456789abcdef";
    char tmp[8];
    size_t n = 0;
    do { tmp[n++] = hx[v & 0xFu]; v >>= 4; } while (v > 0);
    for (size_t i = 0; i < n; i++) dst[i] = tmp[n - 1 - i];
    return n;
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t acc = 0x9E3779B97F4A7C15ULL;

    /* 1. Run curated WHATWG spec corner cases across 6 passes */
    size_t n_cases = sizeof(URL_CASES) / sizeof(URL_CASES[0]);
    for (int pass = 0; pass < 6; pass++) {
        for (size_t i = 0; i < n_cases; i++) {
            UrlRecord base_rec;
            const UrlRecord *base_ptr = NULL;
            if (URL_CASES[i].base) {
                if (url_parse(URL_CASES[i].base, strlen(URL_CASES[i].base), NULL, &base_rec)) {
                    base_ptr = &base_rec;
                }
            }
            UrlRecord rec;
            if (url_parse(URL_CASES[i].input, strlen(URL_CASES[i].input), base_ptr, &rec)) {
                acc = hash_parsed(&rec, acc);
            } else {
                acc = glorp_fnv1a64_u64(acc, (uint64_t)(i + 1000u));
            }
        }
    }

    /* 2. Procedurally generate 400 diverse URLs exercising IPv4/IPv6/dots/ports/percent-encoding */
    uint64_t rng = 0x123456789ABCDEF0ULL;
    static const char *schemes[6] = { "http", "https", "ws", "wss", "ftp", "file" };
    static const char *dots[5] = { "seg", ".", "..", "%2e", "%2e%2E" };
    char gen[512];

    for (uint32_t k = 0; k < 400; k++) {
        uint64_t r = glorp_splitmix64(&rng);
        size_t w = 0;
        uint32_t sc = (uint32_t)(r % 6u);
        const char *sch = schemes[sc];
        size_t sl = strlen(sch);
        memcpy(gen + w, sch, sl); w += sl;
        gen[w++] = ':'; gen[w++] = '/'; gen[w++] = '/';

        if ((r & 8u) && sc != 5) {
            memcpy(gen + w, "usr:p@ss@", 9);
            /* purposefully add extra '@' or space to test userinfo encoding */
            w += 9;
        }

        uint32_t hmode = (uint32_t)((r >> 4) % 4u);
        if (sc == 5) {
            memcpy(gen + w, "localhost", 9); w += 9;
        } else if (hmode == 0) {
            /* IPv4 mixed octal/hex/decimal */
            gen[w++] = '0'; gen[w++] = 'x';
            w += fmt_hex((uint32_t)((r >> 8) & 0xFFu), gen + w);
            gen[w++] = '.';
            w += fmt_dec((uint32_t)((r >> 16) & 0xFFu), gen + w);
            gen[w++] = '.';
            gen[w++] = '0';
            w += fmt_dec((uint32_t)((r >> 24) & 7u), gen + w);
            gen[w++] = '.';
            w += fmt_dec((uint32_t)((r >> 28) & 0xFFu), gen + w);
        } else if (hmode == 1) {
            /* IPv6 with zero compression */
            memcpy(gen + w, "[2001:db8:0:0::", 15); w += 15;
            w += fmt_hex((uint32_t)((r >> 12) & 0xFFFFu), gen + w);
            gen[w++] = ']';
        } else {
            memcpy(gen + w, "Edge-", 5); w += 5;
            w += fmt_hex((uint32_t)(r & 0xFFFu), gen + w);
            memcpy(gen + w, ".Example.COM", 12); w += 12;
        }

        if (sc != 5 && (r & 0x40u)) {
            gen[w++] = ':';
            uint32_t port = (r & 0x80u) ? (uint32_t)url_special_scheme_port(sch, sl) : (uint32_t)(1000u + (r % 8000u));
            w += fmt_dec(port, gen + w);
        }

        uint32_t nseg = 2u + (uint32_t)((r >> 20) % 5u);
        for (uint32_t s = 0; s < nseg; s++) {
            gen[w++] = '/';
            const char *d = dots[(r >> (24u + s)) % 5u];
            size_t dl = strlen(d);
            memcpy(gen + w, d, dl); w += dl;
            if (d[0] == 's') {
                w += fmt_dec(s + (k & 7u), gen + w);
            }
        }
        if (r & 0x100u) {
            memcpy(gen + w, "?q='a b'&id=", 11); w += 11;
            w += fmt_dec(k, gen + w);
        }
        if (r & 0x200u) {
            memcpy(gen + w, "#h<1>", 5); w += 5;
        }

        UrlRecord rec;
        if (url_parse(gen, w, NULL, &rec)) {
            acc = hash_parsed(&rec, acc);
        } else {
            acc = glorp_fnv1a64_u64(acc, k ^ 0xDEADu);
        }
    }

    return acc;
}
