#include "banyan.h"
#include "picohttpparser.h"
#include "xxhash.h"
#include <wasm_simd128.h>
#include <stdlib.h>
#include <string.h>

void banyan_state_init(BanyanPopState *st) {
    memset(st, 0, sizeof(*st));
    for (uint32_t i = 0; i < BANYAN_ASN_BUCKETS; i++) {
        st->asns[i].asn = 13335u + i * 719u;
        st->asns[i].ewma_rtt_us = 18000.0f;
    }
    st->global_ewma[0] = 18000.0f;
    st->global_ewma[1] = 4200.0f;
    st->global_ewma[2] = 24.0f;
    st->global_ewma[3] = 0.01f;
}

static int hdr_eq(const char *a, size_t alen, const char *b) {
    size_t blen = strlen(b);
    if (alen != blen) return 0;
    for (size_t i = 0; i < alen; i++) {
        char ca = a[i];
        char cb = b[i];
        if (ca >= 'A' && ca <= 'Z') ca += 32;
        if (cb >= 'A' && cb <= 'Z') cb += 32;
        if (ca != cb) return 0;
    }
    return 1;
}

static uint32_t parse_u32_n(const char *s, size_t len) {
    uint32_t v = 0;
    for (size_t i = 0; i < len; i++) {
        char c = s[i];
        if (c < '0' || c > '9') break;
        v = v * 10u + (uint32_t)(c - '0');
    }
    return v;
}

int banyan_parse_http_log(const char *raw, size_t len, ParsedAccessEvent *ev) {
    const char *method = NULL, *path = NULL;
    size_t method_len = 0, path_len = 0;
    int minor_version = 0;
    struct phr_header headers[12];
    size_t num_headers = 12;

    int rc = phr_parse_request(raw, len, &method, &method_len, &path, &path_len,
                               &minor_version, headers, &num_headers, 0);
    if (rc <= 0) return -1;

    memset(ev, 0, sizeof(*ev));
    ev->path = path;
    ev->path_len = path_len;
    ev->route_hash = XXH64(path, path_len, 0x42414e59414eULL);
    ev->status = 200;

    for (size_t i = 0; i < num_headers; i++) {
        const char *hn = headers[i].name;
        size_t nl = headers[i].name_len;
        const char *hv = headers[i].value;
        size_t vl = headers[i].value_len;

        if (hdr_eq(hn, nl, "x-status")) {
            ev->status = (uint16_t)parse_u32_n(hv, vl);
        } else if (hdr_eq(hn, nl, "x-cache")) {
            if (vl >= 3 && hv[0] == 'H') ev->cache_code = 0;
            else if (vl >= 4 && hv[0] == 'M') ev->cache_code = 1;
            else if (vl >= 5 && hv[0] == 'S') ev->cache_code = 2;
            else ev->cache_code = 3;
        } else if (hdr_eq(hn, nl, "x-asn")) {
            ev->asn = parse_u32_n(hv, vl);
        } else if (hdr_eq(hn, nl, "x-rtt-us")) {
            ev->rtt_us = parse_u32_n(hv, vl);
        } else if (hdr_eq(hn, nl, "x-ttfb-us")) {
            ev->ttfb_us = parse_u32_n(hv, vl);
        } else if (hdr_eq(hn, nl, "x-bytes")) {
            ev->bytes = parse_u32_n(hv, vl);
        } else if (hdr_eq(hn, nl, "x-quic-0rtt")) {
            ev->quic_0rtt = (uint8_t)(parse_u32_n(hv, vl) != 0);
        }
    }
    return 0;
}

static void space_saving_update_5xx(BanyanPopState *st, const ParsedAccessEvent *ev) {
    /* 1. Hit existing slot */
    int free_idx = -1;
    int min_idx = 0;
    uint32_t min_cnt = 0xFFFFFFFFu;

    for (int i = 0; i < BANYAN_TOPK_SLOTS; i++) {
        SpaceSavingSlot *s = &st->topk_5xx[i];
        if (s->count == 0) {
            if (free_idx < 0) free_idx = i;
        } else if (s->route_hash == ev->route_hash) {
            s->count++;
            s->last_status = ev->status;
            return;
        }
        if (s->count < min_cnt) {
            min_cnt = s->count;
            min_idx = i;
        }
    }

    int target = (free_idx >= 0) ? free_idx : min_idx;
    SpaceSavingSlot *slot = &st->topk_5xx[target];
    uint32_t prev = (free_idx >= 0) ? 0u : min_cnt;
    slot->route_hash = ev->route_hash;
    slot->error = prev;
    slot->count = prev + 1u;
    slot->last_status = ev->status;
    size_t copy_len = ev->path_len < 29 ? ev->path_len : 29;
    memcpy(slot->sample_route, ev->path, copy_len);
    slot->sample_route[copy_len] = '\0';
}

/* Map RTT microseconds into 32 logarithmic bins: bin k covers [100 * 2^(k/2), ...) */
static inline uint32_t rtt_to_bin(uint32_t rtt_us) {
    if (rtt_us <= 100u) return 0u;
    uint32_t scaled = rtt_us / 100u;
    uint32_t lz = (uint32_t)__builtin_clz(scaled);
    uint32_t b = (31u - lz) * 2u;
    if (b + 1u < BANYAN_LAT_BINS && scaled > ((3u << (31u - lz)) >> 1)) {
        b++;
    }
    return (b >= BANYAN_LAT_BINS) ? (BANYAN_LAT_BINS - 1u) : b;
}

void banyan_ingest_batch(BanyanPopState *st, const ParsedAccessEvent *evs, size_t n) {
    /* Vectorized 16-event classification using relaxed-SIMD dot product & laneselect */
    size_t i = 0;
    for (; i + 16u <= n; i += 16u) {
        int8_t cls2[16], cls3[16], cls4[16], cls5[16];
        int8_t hit_mask[16], miss_mask[16], stale_mask[16], q0_mask[16];
        for (size_t k = 0; k < 16u; k++) {
            uint16_t s = evs[i + k].status;
            cls2[k] = (s >= 200u && s < 300u) ? 1 : 0;
            cls3[k] = (s >= 300u && s < 400u) ? 1 : 0;
            cls4[k] = (s >= 400u && s < 500u) ? 1 : 0;
            cls5[k] = (s >= 500u) ? 1 : 0;

            uint8_t cc = evs[i + k].cache_code;
            hit_mask[k]   = (cc == 0u) ? 1 : 0;
            miss_mask[k]  = (cc == 1u) ? 1 : 0;
            stale_mask[k] = (cc == 2u) ? 1 : 0;
            q0_mask[k]    = evs[i + k].quic_0rtt ? 1 : 0;
        }

        const v128_t ones = wasm_i8x16_splat(1);
        const v128_t zero = wasm_i32x4_splat(0);

        v128_t d2 = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(wasm_v128_load(cls2), ones, zero);
        v128_t d3 = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(wasm_v128_load(cls3), ones, zero);
        v128_t d4 = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(wasm_v128_load(cls4), ones, zero);
        v128_t d5 = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(wasm_v128_load(cls5), ones, zero);

        st->status_2xx += (uint32_t)(wasm_i32x4_extract_lane(d2, 0) + wasm_i32x4_extract_lane(d2, 1) +
                                     wasm_i32x4_extract_lane(d2, 2) + wasm_i32x4_extract_lane(d2, 3));
        st->status_3xx += (uint32_t)(wasm_i32x4_extract_lane(d3, 0) + wasm_i32x4_extract_lane(d3, 1) +
                                     wasm_i32x4_extract_lane(d3, 2) + wasm_i32x4_extract_lane(d3, 3));
        st->status_4xx += (uint32_t)(wasm_i32x4_extract_lane(d4, 0) + wasm_i32x4_extract_lane(d4, 1) +
                                     wasm_i32x4_extract_lane(d4, 2) + wasm_i32x4_extract_lane(d4, 3));
        st->status_5xx += (uint32_t)(wasm_i32x4_extract_lane(d5, 0) + wasm_i32x4_extract_lane(d5, 1) +
                                     wasm_i32x4_extract_lane(d5, 2) + wasm_i32x4_extract_lane(d5, 3));

        v128_t dh = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(wasm_v128_load(hit_mask), ones, zero);
        v128_t dm = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(wasm_v128_load(miss_mask), ones, zero);
        v128_t ds = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(wasm_v128_load(stale_mask), ones, zero);
        v128_t dq = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(wasm_v128_load(q0_mask), ones, zero);

        uint32_t nh = (uint32_t)(wasm_i32x4_extract_lane(dh, 0) + wasm_i32x4_extract_lane(dh, 1) +
                                 wasm_i32x4_extract_lane(dh, 2) + wasm_i32x4_extract_lane(dh, 3));
        uint32_t nm = (uint32_t)(wasm_i32x4_extract_lane(dm, 0) + wasm_i32x4_extract_lane(dm, 1) +
                                 wasm_i32x4_extract_lane(dm, 2) + wasm_i32x4_extract_lane(dm, 3));
        uint32_t ns = (uint32_t)(wasm_i32x4_extract_lane(ds, 0) + wasm_i32x4_extract_lane(ds, 1) +
                                 wasm_i32x4_extract_lane(ds, 2) + wasm_i32x4_extract_lane(ds, 3));
        uint32_t nq = (uint32_t)(wasm_i32x4_extract_lane(dq, 0) + wasm_i32x4_extract_lane(dq, 1) +
                                 wasm_i32x4_extract_lane(dq, 2) + wasm_i32x4_extract_lane(dq, 3));
        st->cache_hit    += nh;
        st->cache_miss   += nm;
        st->cache_stale  += ns;
        st->cache_bypass += 16u - (nh + nm + ns);
        st->quic_0rtt    += nq;

        /* Update per-event ASN sketch, Space-Saving 5xx top-K, and relaxed-FMA global EWMA */
        float sum_rtt = 0.0f, sum_ttfb = 0.0f, sum_kb = 0.0f, sum_err = 0.0f;
        for (size_t k = 0; k < 16u; k++) {
            const ParsedAccessEvent *ev = &evs[i + k];
            st->total_bytes += ev->bytes;
            if (ev->status >= 500u) {
                space_saving_update_5xx(st, ev);
            }
            AsnMetrics *am = &st->asns[ev->asn & (BANYAN_ASN_BUCKETS - 1u)];
            am->total_reqs++;
            if (ev->cache_code == 0u) am->cache_hits++;
            am->bins[rtt_to_bin(ev->rtt_us)]++;
            am->ewma_rtt_us = 0.9f * am->ewma_rtt_us + 0.1f * (float)ev->rtt_us;

            sum_rtt  += (float)ev->rtt_us;
            sum_ttfb += (float)ev->ttfb_us;
            sum_kb   += (float)ev->bytes * 0.0009765625f;
            if (ev->status >= 500u) sum_err += 1.0f;
        }

        const v128_t obs = wasm_f32x4_make(sum_rtt * 0.0625f, sum_ttfb * 0.0625f,
                                           sum_kb * 0.0625f, sum_err * 0.0625f);
        const v128_t prev = wasm_v128_load(st->global_ewma);
        const v128_t decayed = wasm_f32x4_mul(prev, wasm_f32x4_splat(0.9375f));
        const v128_t updated = wasm_f32x4_relaxed_madd(obs, wasm_f32x4_splat(0.0625f), decayed);
        wasm_v128_store(st->global_ewma, updated);
    }

    for (; i < n; i++) {
        const ParsedAccessEvent *ev = &evs[i];
        if (ev->status < 300u) st->status_2xx++;
        else if (ev->status < 400u) st->status_3xx++;
        else if (ev->status < 500u) st->status_4xx++;
        else { st->status_5xx++; space_saving_update_5xx(st, ev); }
        if (ev->cache_code == 0u) st->cache_hit++;
        else if (ev->cache_code == 1u) st->cache_miss++;
        else if (ev->cache_code == 2u) st->cache_stale++;
        else st->cache_bypass++;
        if (ev->quic_0rtt) st->quic_0rtt++;
        st->total_bytes += ev->bytes;
        AsnMetrics *am = &st->asns[ev->asn & (BANYAN_ASN_BUCKETS - 1u)];
        am->total_reqs++;
        if (ev->cache_code == 0u) am->cache_hits++;
        am->bins[rtt_to_bin(ev->rtt_us)]++;
    }
}

uint32_t banyan_asn_quantile_us(const AsnMetrics *m, uint32_t pct) {
    if (m->total_reqs == 0u) return 0u;
    uint32_t target = (m->total_reqs * pct + 99u) / 100u;
    uint32_t cum = 0u;
    for (uint32_t b = 0; b < BANYAN_LAT_BINS; b++) {
        cum += m->bins[b];
        if (cum >= target) {
            uint32_t lo = 100u << (b >> 1);
            if (b & 1u) lo = lo + (lo >> 1);
            return lo;
        }
    }
    return 100u << 15;
}
