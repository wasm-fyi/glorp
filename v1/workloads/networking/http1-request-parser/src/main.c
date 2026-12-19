#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include "glorp_shim.h"
#include "picohttpparser.h"
#include "http_dfa.h"

static const char REQ_GET[] =
    "GET /v1/users/42/profile?expand=roles,prefs HTTP/1.1\r\n"
    "Host: api.example.com\r\n"
    "User-Agent: glorp-client/1.0\r\n"
    "Accept: application/json\r\n"
    "Accept-Encoding: gzip, br\r\n"
    "X-Request-Id: req-9f8e7d6c\r\n"
    "Connection: keep-alive\r\n"
    "\r\n";

static const char REQ_POST_CL[] =
    "POST /v1/orders HTTP/1.1\r\n"
    "Host: checkout.example.com\r\n"
    "Content-Type: application/json\r\n"
    "Content-Length: 43\r\n"
    "Authorization: Bearer tok_0123456789abcdef\r\n"
    "\r\n"
    "{\"sku\":\"wasm-pro\",\"qty\":3,\"currency\":\"USD\"}";

static const char REQ_CHUNKED[] =
    "POST /v1/events/ingest HTTP/1.1\r\n"
    "Host: telemetry.example.com\r\n"
    "Transfer-Encoding: chunked\r\n"
    "Trailer: X-Checksum\r\n"
    "\r\n"
    "11;ext=alpha\r\n"
    "{\"event\":\"boot\"}\n\r\n"
    "1c\r\n"
    "{\"event\":\"ready\",\"ok\":true}\n\r\n"
    "0\r\n"
    "X-Checksum: 0xdeadbeef\r\n"
    "\r\n";

static const char BAD_OBS_FOLD[] =
    "GET /admin HTTP/1.1\r\n"
    "Host: example.com\r\n"
    " folded-header: bad\r\n"
    "\r\n";

static const char BAD_SMUGGLE[] =
    "POST /transfer HTTP/1.1\r\n"
    "Host: bank.example.com\r\n"
    "Content-Length: 10\r\n"
    "Transfer-Encoding: chunked\r\n"
    "\r\n"
    "0\r\n\r\n";

static const char BAD_METHOD[] =
    "G@T / HTTP/1.1\r\n"
    "Host: example.com\r\n"
    "\r\n";

static uint64_t stream_and_cross_check(
    HttpRingBuf *rb,
    HttpParser *p,
    const char *raw,
    size_t raw_len,
    size_t feed_step
) {
    ring_init(rb);
    http_parser_init(p);

    size_t sent = 0;
    while (sent < raw_len) {
        size_t take = raw_len - sent;
        if (take > feed_step) take = feed_step;
        size_t pushed = ring_push(rb, (const uint8_t *)(raw + sent), take);
        sent += pushed;
        http_parser_feed(p, rb);
    }

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, (uint64_t)p->state);
    h = glorp_fnv1a64_u64(h, (uint64_t)p->err);
    if (p->state != DFA_DONE) {
        return h;
    }

    /* Cross-verify header parsing with picohttpparser */
    const char *pmethod = NULL;
    const char *ppath = NULL;
    size_t pmethod_len = 0, ppath_len = 0;
    int minor = -1;
    struct phr_header phdrs[HTTP_MAX_HEADERS];
    size_t num_phdrs = HTTP_MAX_HEADERS;

    int pret = phr_parse_request(
        (const char *)p->linear, p->hdr_end_pos,
        &pmethod, &pmethod_len, &ppath, &ppath_len,
        &minor, phdrs, &num_phdrs, 0
    );
    if (pret <= 0) return 0;
    if (pmethod_len != p->method.len || ppath_len != p->target.len) return 0;
    if ((uint8_t)minor != p->minor_version || num_phdrs != p->num_headers) return 0;

    h = glorp_fnv1a64_bytes(h, pmethod, pmethod_len);
    h = glorp_fnv1a64_bytes(h, ppath, ppath_len);
    h = glorp_fnv1a64_u64(h, (uint64_t)num_phdrs);

    for (size_t i = 0; i < num_phdrs; i++) {
        h = glorp_fnv1a64_bytes(h, phdrs[i].name, phdrs[i].name_len);
        h = glorp_fnv1a64_bytes(h, phdrs[i].value, phdrs[i].value_len);
    }

    if (p->has_chunked) {
        /* Verify chunked body via picohttpparser's phr_decode_chunked */
        size_t chunk_len = p->lin_len - p->hdr_end_pos;
        char *cbuf = (char *)glorp_malloc(chunk_len + 1);
        if (!cbuf) return 0;
        memcpy(cbuf, p->linear + p->hdr_end_pos, chunk_len);
        struct phr_chunked_decoder dec;
        memset(&dec, 0, sizeof(dec));
        dec.consume_trailer = 1;
        size_t bufsz = chunk_len;
        ssize_t rem = phr_decode_chunked(&dec, cbuf, &bufsz);
        if (rem < 0 || bufsz != (size_t)p->body_bytes_decoded) return 0;
        uint64_t pico_body_hash = glorp_fnv1a64_bytes(glorp_fnv1a64_init(), cbuf, bufsz);
        if (pico_body_hash != p->body_hash) return 0;
        h = glorp_fnv1a64_u64(h, pico_body_hash);
    } else {
        h = glorp_fnv1a64_u64(h, p->body_hash);
        h = glorp_fnv1a64_u64(h, p->body_bytes_decoded);
    }
    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    HttpRingBuf *rb = (HttpRingBuf *)glorp_malloc(sizeof(HttpRingBuf));
    HttpParser *p = (HttpParser *)glorp_malloc(sizeof(HttpParser));
    if (!rb || !p) return 0;

    uint64_t checksum = glorp_fnv1a64_init();
    const size_t steps[4] = { 3, 7, 13, 29 };

    for (int round = 0; round < 120; round++) {
        size_t step = steps[round & 3];

        uint64_t h1 = stream_and_cross_check(rb, p, REQ_GET, sizeof(REQ_GET) - 1, step);
        if (h1 == 0 || p->state != DFA_DONE) return 0;
        checksum = glorp_fnv1a64_u64(checksum, h1);

        uint64_t h2 = stream_and_cross_check(rb, p, REQ_POST_CL, sizeof(REQ_POST_CL) - 1, step);
        if (h2 == 0 || p->state != DFA_DONE) return 0;
        checksum = glorp_fnv1a64_u64(checksum, h2);

        uint64_t h3 = stream_and_cross_check(rb, p, REQ_CHUNKED, sizeof(REQ_CHUNKED) - 1, step);
        if (h3 == 0 || p->state != DFA_DONE) return 0;
        checksum = glorp_fnv1a64_u64(checksum, h3);

        if ((round & 7) == 0) {
            uint64_t b1 = stream_and_cross_check(rb, p, BAD_OBS_FOLD, sizeof(BAD_OBS_FOLD) - 1, 5);
            if (p->state != DFA_ERROR || p->err != HTTP_ERR_OBS_FOLD) return 0;
            checksum = glorp_fnv1a64_u64(checksum, b1);

            uint64_t b2 = stream_and_cross_check(rb, p, BAD_SMUGGLE, sizeof(BAD_SMUGGLE) - 1, 5);
            if (p->state != DFA_ERROR || p->err != HTTP_ERR_SMUGGLE_CL_TE) return 0;
            checksum = glorp_fnv1a64_u64(checksum, b2);

            uint64_t b3 = stream_and_cross_check(rb, p, BAD_METHOD, sizeof(BAD_METHOD) - 1, 5);
            if (p->state != DFA_ERROR || p->err != HTTP_ERR_INVALID_TOKEN) return 0;
            checksum = glorp_fnv1a64_u64(checksum, b3);
        }
    }

    return checksum;
}
