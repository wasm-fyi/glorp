module freshness_fsm;

import cc_types;

fn bool status_heuristically_cacheable(uint code) {
    return code == 200 || code == 203 || code == 204 || code == 206 ||
           code == 300 || code == 301 || code == 404 || code == 405 ||
           code == 410 || code == 414 || code == 501;
}

fn ulong compute_freshness_lifetime(CacheDirectives* resp, OriginMeta* meta) {
    // Shared CDN cache precedence: Surrogate-Control > s-maxage > max-age > Expires-Date > heuristic
    if ((resp.has_mask & cc_types::HAS_SURR_MAX_AGE) != 0) {
        return (ulong)resp.surr_max_age;
    }
    if ((resp.has_mask & cc_types::HAS_S_MAXAGE) != 0) {
        return (ulong)resp.s_maxage;
    }
    if ((resp.has_mask & cc_types::HAS_MAX_AGE) != 0) {
        return (ulong)resp.max_age;
    }
    if (meta.has_expires && meta.expires_ts > meta.date_ts) {
        return meta.expires_ts - meta.date_ts;
    }
    // RFC 9111 §4.2.2 heuristic freshness: 10% of (Date - Last-Modified)
    if (meta.has_last_modified && meta.date_ts > meta.last_modified_ts &&
        status_heuristically_cacheable(meta.status_code)) {
        ulong age_since_mod = meta.date_ts - meta.last_modified_ts;
        ulong heur = age_since_mod / 10;
        if (heur > 86400) heur = 86400; // cap heuristic at 24h
        return heur;
    }
    return 0;
}

fn AgeCalc compute_age(CacheDirectives* resp, OriginMeta* meta, ulong now_ts) {
    AgeCalc a;
    a.apparent_age = meta.response_time > meta.date_ts ? (meta.response_time - meta.date_ts) : 0;
    a.response_delay = meta.response_time > meta.request_time ? (meta.response_time - meta.request_time) : 0;
    a.corrected_age_value = (ulong)meta.age_header + a.response_delay;
    a.initial_age = a.apparent_age > a.corrected_age_value ? a.apparent_age : a.corrected_age_value;
    a.resident_time = now_ts > meta.response_time ? (now_ts - meta.response_time) : 0;
    a.current_age = a.initial_age + a.resident_time;
    a.freshness_lifetime = compute_freshness_lifetime(resp, meta);
    a.staleness = (long)a.current_age - (long)a.freshness_lifetime;
    return a;
}

fn CacheDecision evaluate_cache_fsm(
    CacheDirectives* req,
    CacheDirectives* resp,
    OriginMeta* meta,
    ulong now_ts,
    bool has_cached_entry,
    bool origin_5xx_error
) {
    CacheDecision dec;
    dec.age = compute_age(resp, meta, now_ts);
    dec.async_revalidate = false;
    dec.cdn_ttl_remaining = 0;
    dec.downstream_max_age = (resp.has_mask & cc_types::HAS_MAX_AGE) != 0 ? (ulong)resp.max_age : 0;

    // 1. Check storeability at shared CDN
    bool no_store = ((resp.flags & cc_types::DIR_NO_STORE) != 0) ||
                    ((req.flags & cc_types::DIR_NO_STORE) != 0) ||
                    ((resp.has_mask & cc_types::HAS_SURR_NO_STORE) != 0);
    if (no_store) {
        dec.cacheable_at_cdn = false;
        dec.state = CacheState.BYPASS_NO_STORE;
        return dec;
    }

    bool is_private = (resp.flags & cc_types::DIR_PRIVATE) != 0;
    bool auth_blocked = meta.has_auth_header &&
                        ((resp.flags & cc_types::DIR_PUBLIC) == 0) &&
                        ((resp.has_mask & (cc_types::HAS_S_MAXAGE | cc_types::HAS_SURR_MAX_AGE)) == 0);
    if (is_private || auth_blocked) {
        dec.cacheable_at_cdn = false;
        dec.state = CacheState.PASS_PRIVATE;
        return dec;
    }

    dec.cacheable_at_cdn = true;

    if (!has_cached_entry) {
        if ((req.flags & cc_types::DIR_ONLY_IF_CACHED) != 0) {
            dec.state = CacheState.GATEWAY_TIMEOUT_504;
        } else {
            dec.state = CacheState.MISS_EXPIRED;
        }
        return dec;
    }

    // 2. Request forces revalidation (no-cache / max-age=0) unless immutable on non-reload
    if ((req.flags & cc_types::DIR_NO_CACHE) != 0 ||
        ((req.has_mask & cc_types::HAS_MAX_AGE) != 0 && req.max_age == 0)) {
        dec.state = CacheState.REVALIDATE_REQUIRED;
        return dec;
    }

    // Response no-cache requires conditional validation before serving
    if ((resp.flags & cc_types::DIR_NO_CACHE) != 0) {
        dec.state = CacheState.REVALIDATE_REQUIRED;
        return dec;
    }

    // 3. Apply request max-age and min-fresh constraints
    long effective_fresh_rem = -dec.age.staleness; // > 0 means fresh remaining
    if ((req.has_mask & cc_types::HAS_MAX_AGE) != 0) {
        long req_rem = (long)req.max_age - (long)dec.age.current_age;
        if (req_rem < effective_fresh_rem) effective_fresh_rem = req_rem;
    }
    if ((req.has_mask & cc_types::HAS_MIN_FRESH) != 0) {
        effective_fresh_rem -= (long)req.min_fresh;
    }

    if (effective_fresh_rem > 0) {
        dec.state = CacheState.HIT_FRESH;
        dec.cdn_ttl_remaining = (ulong)effective_fresh_rem;
        return dec;
    }

    // 4. Stale handling (staleness >= 0)
    ulong stale_sec = dec.age.staleness > 0 ? (ulong)dec.age.staleness : 0;
    bool must_reval = (resp.flags & (cc_types::DIR_MUST_REVALIDATE | cc_types::DIR_PROXY_REVALIDATE)) != 0;

    // Effective SWR / SIE windows (Surrogate-Control overrides Cache-Control)
    ulong swr_win = (resp.has_mask & cc_types::HAS_SURR_SWR) != 0 ? (ulong)resp.surr_swr
                  : ((resp.has_mask & cc_types::HAS_SWR) != 0 ? (ulong)resp.stale_while_revalidate : 0);
    ulong sie_win = (resp.has_mask & cc_types::HAS_SURR_SIE) != 0 ? (ulong)resp.surr_sie
                  : ((resp.has_mask & cc_types::HAS_SIE) != 0 ? (ulong)resp.stale_if_error : 0);
    if ((req.has_mask & cc_types::HAS_SIE) != 0 && (ulong)req.stale_if_error > sie_win) {
        sie_win = (ulong)req.stale_if_error;
    }

    // 4a. Origin 5xx failure -> stale-if-error (RFC 5861 §4)
    if (origin_5xx_error && sie_win > 0 && stale_sec <= sie_win) {
        dec.state = CacheState.HIT_STALE_IF_ERROR;
        return dec;
    }

    // 4b. Background stale-while-revalidate (RFC 5861 §3)
    if (!must_reval && swr_win > 0 && stale_sec <= swr_win) {
        dec.state = CacheState.HIT_STALE_REVALIDATE;
        dec.async_revalidate = true;
        return dec;
    }

    // 4c. Client max-stale tolerance when must-revalidate is not set
    if (!must_reval && !origin_5xx_error) {
        if ((req.flags & cc_types::DIR_MAX_STALE_ANY) != 0) {
            dec.state = CacheState.HIT_FRESH;
            return dec;
        }
        if ((req.has_mask & cc_types::HAS_MAX_STALE) != 0 && stale_sec <= (ulong)req.max_stale) {
            dec.state = CacheState.HIT_FRESH;
            return dec;
        }
    }

    if ((req.flags & cc_types::DIR_ONLY_IF_CACHED) != 0) {
        dec.state = CacheState.GATEWAY_TIMEOUT_504;
        return dec;
    }

    dec.state = meta.has_etag ? CacheState.REVALIDATE_REQUIRED : CacheState.MISS_EXPIRED;
    return dec;
}
