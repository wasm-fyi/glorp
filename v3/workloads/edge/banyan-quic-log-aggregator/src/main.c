#include "banyan.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdio.h>
#include <string.h>

static const char *ROUTES[16] = {
    "/api/v2/stream/manifest.mpd",
    "/cdn-cgi/trace",
    "/v1/edge/graphql",
    "/static/bundle.9f2a.js",
    "/api/v2/checkout/confirm",
    "/v1/auth/token/refresh",
    "/media/hls/chunk_042.m4s",
    "/api/v2/inventory/search",
    "/v1/telemetry/ingest",
    "/api/v1/legacy/report",
    "/img/hero_webp/1280.webp",
    "/v1/webhook/stripe",
    "/api/v2/billing/invoice",
    "/ws/edge-presence",
    "/v1/flags/evaluate",
    "/healthz"
};

static const char *CACHE_STATES[4] = { "HIT", "MISS", "STALE", "BYPASS" };

static size_t format_http_access_record(uint32_t idx, char *buf, size_t cap) {
    uint64_t rng = 0x515549434c4f47ULL ^ ((uint64_t)idx * 0x9e3779b97f4a7c15ULL);
    uint32_t route_idx = (uint32_t)(glorp_splitmix64(&rng) & 15u);

    /* Skew 5xx errors onto /api/v2/checkout/confirm (4), /v1/auth/token/refresh (5), /api/v2/billing/invoice (12) */
    uint32_t r100 = (uint32_t)(glorp_splitmix64(&rng) % 100u);
    uint16_t status = 200u;
    if (r100 >= 93u) {
        status = (r100 == 99u) ? 504u : ((r100 >= 96u) ? 502u : 503u);
        uint32_t hot = (uint32_t)(glorp_splitmix64(&rng) % 10u);
        route_idx = (hot < 5u) ? 4u : ((hot < 8u) ? 5u : 12u);
    } else if (r100 >= 86u) {
        status = (r100 == 92u) ? 429u : 404u;
    } else if (r100 >= 78u) {
        status = 304u;
    }

    uint32_t cache_idx = (route_idx == 3u || route_idx == 6u || route_idx == 10u)
                             ? (uint32_t)((glorp_splitmix64(&rng) % 10u) < 8u ? 0u : 2u)
                             : (uint32_t)(glorp_splitmix64(&rng) & 3u);
    uint32_t asn = (uint32_t)(glorp_splitmix64(&rng) % 64u);
    uint32_t base_rtt = 3500u + (asn % 11u) * 2800u;
    uint32_t rtt_us = base_rtt + (uint32_t)(glorp_splitmix64(&rng) % 18000u) + (status >= 500u ? 95000u : 0u);
    uint32_t ttfb_us = rtt_us / 3u + (cache_idx == 0u ? 450u : 6500u);
    uint32_t bytes = (status >= 500u) ? 512u : (1024u + (uint32_t)(glorp_splitmix64(&rng) % 32768u));
    uint32_t quic_0rtt = (uint32_t)((glorp_splitmix64(&rng) % 3u) == 0u);

    int n = snprintf(buf, cap,
        "GET %s?pop=sjc02&seq=%u HTTP/1.1\r\n"
        "Host: edge.banyan.net\r\n"
        "X-Status: %u\r\n"
        "X-Cache: %s\r\n"
        "X-ASN: %u\r\n"
        "X-RTT-Us: %u\r\n"
        "X-TTFB-Us: %u\r\n"
        "X-Bytes: %u\r\n"
        "X-QUIC-0RTT: %u\r\n\r\n",
        ROUTES[route_idx], idx, status, CACHE_STATES[cache_idx],
        asn, rtt_us, ttfb_us, bytes, quic_0rtt);
    return (n > 0) ? (size_t)n : 0u;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    BanyanPopState *st = (BanyanPopState *)glorp_malloc(sizeof(BanyanPopState));
    ParsedAccessEvent *batch = (ParsedAccessEvent *)glorp_malloc(sizeof(ParsedAccessEvent) * BANYAN_BATCH_SIZE);
    banyan_state_init(st);

    char raw_buf[384];
    size_t bcount = 0;

    for (uint32_t i = 0; i < 1536u; i++) {
        size_t len = format_http_access_record(i, raw_buf, sizeof(raw_buf));
        if (banyan_parse_http_log(raw_buf, len, &batch[bcount]) == 0) {
            bcount++;
            if (bcount == BANYAN_BATCH_SIZE) {
                banyan_ingest_batch(st, batch, bcount);
                bcount = 0;
            }
        }
    }
    if (bcount > 0) {
        banyan_ingest_batch(st, batch, bcount);
    }

    uint64_t acc = glorp_fnv1a64_init();
    acc = glorp_fnv1a64_u64(acc, ((uint64_t)st->status_2xx << 32) | st->status_3xx);
    acc = glorp_fnv1a64_u64(acc, ((uint64_t)st->status_4xx << 32) | st->status_5xx);
    acc = glorp_fnv1a64_u64(acc, ((uint64_t)st->cache_hit << 32) | st->cache_miss);
    acc = glorp_fnv1a64_u64(acc, ((uint64_t)st->cache_stale << 32) | st->quic_0rtt);
    acc = glorp_fnv1a64_u64(acc, st->total_bytes);

    for (int k = 0; k < BANYAN_TOPK_SLOTS; k++) {
        acc = glorp_fnv1a64_u64(acc, st->topk_5xx[k].route_hash ^
                                     (((uint64_t)st->topk_5xx[k].count << 32) | st->topk_5xx[k].error));
    }

    for (uint32_t a = 0; a < BANYAN_ASN_BUCKETS; a++) {
        uint32_t p50 = banyan_asn_quantile_us(&st->asns[a], 50u);
        uint32_t p95 = banyan_asn_quantile_us(&st->asns[a], 95u);
        uint32_t p99 = banyan_asn_quantile_us(&st->asns[a], 99u);
        acc = glorp_fnv1a64_u64(acc, ((uint64_t)p50 << 40) | ((uint64_t)p95 << 20) | p99);
    }

    for (int g = 0; g < 4; g++) {
        uint32_t q = (uint32_t)(st->global_ewma[g] * 100.0f);
        acc = glorp_fnv1a64_u64(acc, q);
    }

    return XXH64(&acc, sizeof(acc), 0x42414e59ULL);
}
