module main;

import cc_types;
import cc_parser;
import freshness_fsm;

fn ulong fnv1a64_u32(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (ulong)((v >> s) & 0xFF);
        h *= 1099511628211;
    }
    return h;
}

fn uint str_len(char* s) {
    uint n = 0;
    while (s[n] != 0) n++;
    return n;
}

fn bool verify_rfc9111_invariants() {
    CacheDirectives req;
    CacheDirectives resp;
    cc_parser::directives_init(&req);
    cc_parser::directives_init(&resp);

    // 1. Surrogate-Control overrides s-maxage which overrides max-age
    char* cc = "public, max-age=60, s-maxage=300, stale-while-revalidate=120, stale-if-error=600";
    char* sc = "max-age=3600, stale-while-revalidate=300";
    cc_parser::parse_cache_control(cc, str_len(cc), &resp);
    cc_parser::parse_surrogate_control(sc, str_len(sc), &resp);

    OriginMeta meta;
    meta.date_ts = 1000;
    meta.request_time = 1000;
    meta.response_time = 1002;
    meta.age_header = 10;
    meta.status_code = 200;
    meta.has_auth_header = false;
    meta.has_expires = false;
    meta.has_last_modified = false;
    meta.has_etag = true;

    // At now=1100: response_delay=2, corrected_age=12, resident=98, current_age=110 < 3600 -> HIT_FRESH
    CacheDecision d1 = freshness_fsm::evaluate_cache_fsm(&req, &resp, &meta, 1100, true, false);
    if (d1.state != CacheState.HIT_FRESH || d1.age.current_age != 110 || d1.cdn_ttl_remaining != 3490) {
        return false;
    }
    if (d1.downstream_max_age != 60) return false;

    // At now=4700: current_age = 12 + (4700 - 1002) = 3710, staleness = 110 <= surr_swr(300) -> HIT_STALE_REVALIDATE
    CacheDecision d2 = freshness_fsm::evaluate_cache_fsm(&req, &resp, &meta, 4700, true, false);
    if (d2.state != CacheState.HIT_STALE_REVALIDATE || !d2.async_revalidate) {
        return false;
    }

    // At now=5000 with origin 5xx error: current_age = 4010, staleness = 410 <= sie(600) -> HIT_STALE_IF_ERROR
    CacheDecision d3 = freshness_fsm::evaluate_cache_fsm(&req, &resp, &meta, 5000, true, true);
    if (d3.state != CacheState.HIT_STALE_IF_ERROR) {
        return false;
    }

    // Private directive must never be cached at CDN
    cc_parser::directives_init(&resp);
    char* priv = "private, max-age=3600";
    cc_parser::parse_cache_control(priv, str_len(priv), &resp);
    CacheDecision d4 = freshness_fsm::evaluate_cache_fsm(&req, &resp, &meta, 1050, true, false);
    if (d4.state != CacheState.PASS_PRIVATE || d4.cacheable_at_cdn) {
        return false;
    }

    return true;
}

fn ulong benchmark() @export("benchmark") {
    if (!verify_rfc9111_invariants()) {
        return 0xDEAD0001;
    }

    char*[8] resp_ccs = {
        "public, max-age=60, s-maxage=600, stale-while-revalidate=120, stale-if-error=1800",
        "max-age=300, must-revalidate, stale-if-error=900",
        "public, max-age=31536000, immutable",
        "no-cache, max-age=0, must-revalidate",
        "private, no-store, max-age=0",
        "public, max-age=120, s-maxage=1800, proxy-revalidate",
        "max-age=30, stale-while-revalidate=90, stale-if-error=300",
        "public, no-transform, max-age=900"
    };

    char*[6] surr_ctrls = {
        "",
        "max-age=3600, stale-while-revalidate=300, stale-if-error=7200",
        "max-age=1200",
        "no-store",
        "max-age=60, stale-while-revalidate=180",
        "max-age=7200, stale-if-error=86400"
    };

    char*[6] req_ccs = {
        "",
        "max-age=600",
        "min-fresh=120",
        "max-stale=240",
        "no-cache",
        "only-if-cached, max-stale=600"
    };

    ulong h = 14695981039346656037;
    uint[8] state_counts = { 0, 0, 0, 0, 0, 0, 0, 0 };

    uint rng = 0x13579BDF;
    for (uint i = 0; i < 640; i++) {
        rng = rng * 1664525 + 1013904223;

        CacheDirectives req;
        CacheDirectives resp;
        cc_parser::directives_init(&req);
        cc_parser::directives_init(&resp);

        char* r_hdr = req_ccs[(i + (rng >> 24)) % 6];
        char* p_hdr = resp_ccs[i % 8];
        char* s_hdr = surr_ctrls[(i * 3 + (rng >> 16)) % 6];

        cc_parser::parse_cache_control(r_hdr, str_len(r_hdr), &req);
        cc_parser::parse_cache_control(p_hdr, str_len(p_hdr), &resp);
        cc_parser::parse_surrogate_control(s_hdr, str_len(s_hdr), &resp);

        OriginMeta meta;
        meta.date_ts = 1700000000;
        meta.request_time = meta.date_ts + (ulong)((rng >> 2) & 3);
        meta.response_time = meta.request_time + 1 + (ulong)((rng >> 4) & 7);
        meta.expires_ts = meta.date_ts + 450;
        meta.last_modified_ts = meta.date_ts - 86400 * (ulong)(1 + (i % 10));
        meta.age_header = (rng >> 8) % 240;
        meta.status_code = (i % 11 == 10) ? 404 : 200;
        meta.has_auth_header = (i % 17) == 0;
        meta.has_expires = (i % 3) == 0;
        meta.has_last_modified = true;
        meta.has_etag = (i % 4) != 0;

        ulong elapsed = (ulong)((rng >> 12) % 4500);
        ulong now_ts = meta.response_time + elapsed;
        bool has_cached = (i % 9) != 0;
        bool origin_5xx = (i % 7) == 0;

        CacheDecision dec = freshness_fsm::evaluate_cache_fsm(&req, &resp, &meta, now_ts, has_cached, origin_5xx);
        state_counts[(uint)dec.state]++;

        h = fnv1a64_u32(h, ((uint)dec.state) |
                           ((dec.cacheable_at_cdn ? 1 : 0) << 4) |
                           ((dec.async_revalidate ? 1 : 0) << 5) |
                           (((uint)dec.downstream_max_age & 0xFFFF) << 8));
        h = fnv1a64_u32(h, (uint)(dec.cdn_ttl_remaining ^ dec.age.current_age ^ dec.age.freshness_lifetime));
    }

    for (uint s = 0; s < 8; s++) {
        h = fnv1a64_u32(h, state_counts[s]);
    }
    return h;
}
