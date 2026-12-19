#ifndef BANYAN_H
#define BANYAN_H

#include <stdint.h>
#include <stddef.h>

#define BANYAN_TOPK_SLOTS    16
#define BANYAN_ASN_BUCKETS   64
#define BANYAN_LAT_BINS      32
#define BANYAN_BATCH_SIZE    16

typedef struct {
    uint64_t route_hash;
    uint32_t count;
    uint32_t error;
    uint16_t last_status;
    char sample_route[30];
} SpaceSavingSlot;

typedef struct {
    uint32_t asn;
    uint32_t total_reqs;
    uint32_t cache_hits;
    float ewma_rtt_us;
    uint32_t bins[BANYAN_LAT_BINS];
} AsnMetrics;

typedef struct {
    uint32_t status_2xx;
    uint32_t status_3xx;
    uint32_t status_4xx;
    uint32_t status_5xx;
    uint32_t cache_hit;
    uint32_t cache_miss;
    uint32_t cache_stale;
    uint32_t cache_bypass;
    uint32_t total_bytes;
    uint32_t quic_0rtt;
    SpaceSavingSlot topk_5xx[BANYAN_TOPK_SLOTS];
    AsnMetrics asns[BANYAN_ASN_BUCKETS];
    float global_ewma[4]; /* [rtt_us, ttfb_us, payload_kb, loss_pct] */
} BanyanPopState;

typedef struct {
    uint16_t status;
    uint8_t cache_code; /* 0=HIT, 1=MISS, 2=STALE, 3=BYPASS */
    uint8_t quic_0rtt;
    uint32_t asn;
    uint32_t rtt_us;
    uint32_t ttfb_us;
    uint32_t bytes;
    uint64_t route_hash;
    const char *path;
    size_t path_len;
} ParsedAccessEvent;

void banyan_state_init(BanyanPopState *st);
int banyan_parse_http_log(const char *raw, size_t len, ParsedAccessEvent *ev);
void banyan_ingest_batch(BanyanPopState *st, const ParsedAccessEvent *evs, size_t n);
uint32_t banyan_asn_quantile_us(const AsnMetrics *m, uint32_t pct);

#endif
