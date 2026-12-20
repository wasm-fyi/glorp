module cc_parser;

import cc_types;

fn char to_lower(char c) {
    if (c >= 'A' && c <= 'Z') return (char)(c + 32);
    return c;
}

fn bool is_space(char c) {
    return c == ' ' || c == '\t';
}

fn bool tok_eq_ci(char* s, uint len, char* lit, uint lit_len) {
    if (len != lit_len) return false;
    for (uint i = 0; i < len; i++) {
        if (to_lower(s[i]) != to_lower(lit[i])) return false;
    }
    return true;
}

fn bool parse_delta_seconds(char* s, uint len, uint* out_val) {
    if (len == 0) return false;
    uint start = 0;
    uint end = len;
    if (s[0] == '"' && len >= 2 && s[len - 1] == '"') {
        start = 1;
        end = len - 1;
    }
    if (start >= end) return false;
    ulong acc = 0;
    for (uint i = start; i < end; i++) {
        char c = s[i];
        if (c < '0' || c > '9') return false;
        acc = acc * 10 + (ulong)(c - '0');
        if (acc > 0x7FFFFFFF) {
            acc = 0x7FFFFFFF;
            break;
        }
    }
    *out_val = (uint)acc;
    return true;
}

fn void directives_init(CacheDirectives* d) {
    d.flags = 0;
    d.has_mask = 0;
    d.max_age = 0;
    d.s_maxage = 0;
    d.stale_while_revalidate = 0;
    d.stale_if_error = 0;
    d.min_fresh = 0;
    d.max_stale = 0;
    d.surr_max_age = 0;
    d.surr_swr = 0;
    d.surr_sie = 0;
}

fn void parse_cache_control(char* hdr, uint len, CacheDirectives* d) {
    uint pos = 0;
    while (pos < len) {
        while (pos < len && (is_space(hdr[pos]) || hdr[pos] == ',')) pos++;
        if (pos >= len) break;

        uint k_start = pos;
        while (pos < len && hdr[pos] != '=' && hdr[pos] != ',' && !is_space(hdr[pos])) {
            pos++;
        }
        uint k_len = pos - k_start;

        while (pos < len && is_space(hdr[pos])) pos++;

        bool has_val = false;
        uint v_start = 0;
        uint v_len = 0;
        if (pos < len && hdr[pos] == '=') {
            pos++;
            while (pos < len && is_space(hdr[pos])) pos++;
            has_val = true;
            if (pos < len && hdr[pos] == '"') {
                v_start = pos;
                pos++;
                while (pos < len && hdr[pos] != '"') pos++;
                if (pos < len && hdr[pos] == '"') pos++;
                v_len = pos - v_start;
            } else {
                v_start = pos;
                while (pos < len && hdr[pos] != ',' && !is_space(hdr[pos])) pos++;
                v_len = pos - v_start;
            }
        }
        while (pos < len && hdr[pos] != ',') pos++;

        char* kp = hdr + k_start;
        uint num = 0;
        if (tok_eq_ci(kp, k_len, "no-cache", 8)) {
            d.flags |= cc_types::DIR_NO_CACHE;
        } else if (tok_eq_ci(kp, k_len, "no-store", 8)) {
            d.flags |= cc_types::DIR_NO_STORE;
        } else if (tok_eq_ci(kp, k_len, "private", 7)) {
            d.flags |= cc_types::DIR_PRIVATE;
        } else if (tok_eq_ci(kp, k_len, "public", 6)) {
            d.flags |= cc_types::DIR_PUBLIC;
        } else if (tok_eq_ci(kp, k_len, "must-revalidate", 15)) {
            d.flags |= cc_types::DIR_MUST_REVALIDATE;
        } else if (tok_eq_ci(kp, k_len, "proxy-revalidate", 16)) {
            d.flags |= cc_types::DIR_PROXY_REVALIDATE;
        } else if (tok_eq_ci(kp, k_len, "immutable", 9)) {
            d.flags |= cc_types::DIR_IMMUTABLE;
        } else if (tok_eq_ci(kp, k_len, "only-if-cached", 14)) {
            d.flags |= cc_types::DIR_ONLY_IF_CACHED;
        } else if (tok_eq_ci(kp, k_len, "no-transform", 12)) {
            d.flags |= cc_types::DIR_NO_TRANSFORM;
        } else if (tok_eq_ci(kp, k_len, "max-age", 7) && has_val) {
            if (parse_delta_seconds(hdr + v_start, v_len, &num)) {
                d.has_mask |= cc_types::HAS_MAX_AGE;
                d.max_age = num;
            }
        } else if (tok_eq_ci(kp, k_len, "s-maxage", 8) && has_val) {
            if (parse_delta_seconds(hdr + v_start, v_len, &num)) {
                d.has_mask |= cc_types::HAS_S_MAXAGE;
                d.s_maxage = num;
            }
        } else if (tok_eq_ci(kp, k_len, "stale-while-revalidate", 22) && has_val) {
            if (parse_delta_seconds(hdr + v_start, v_len, &num)) {
                d.has_mask |= cc_types::HAS_SWR;
                d.stale_while_revalidate = num;
            }
        } else if (tok_eq_ci(kp, k_len, "stale-if-error", 14) && has_val) {
            if (parse_delta_seconds(hdr + v_start, v_len, &num)) {
                d.has_mask |= cc_types::HAS_SIE;
                d.stale_if_error = num;
            }
        } else if (tok_eq_ci(kp, k_len, "min-fresh", 9) && has_val) {
            if (parse_delta_seconds(hdr + v_start, v_len, &num)) {
                d.has_mask |= cc_types::HAS_MIN_FRESH;
                d.min_fresh = num;
            }
        } else if (tok_eq_ci(kp, k_len, "max-stale", 9)) {
            if (!has_val) {
                d.flags |= cc_types::DIR_MAX_STALE_ANY;
            } else if (parse_delta_seconds(hdr + v_start, v_len, &num)) {
                d.has_mask |= cc_types::HAS_MAX_STALE;
                d.max_stale = num;
            }
        }
    }
}

fn void parse_surrogate_control(char* hdr, uint len, CacheDirectives* d) {
    // Surrogate-Control uses space- or comma-separated tokens (e.g., "max-age=3600, stale-while-revalidate=60")
    uint pos = 0;
    while (pos < len) {
        while (pos < len && (is_space(hdr[pos]) || hdr[pos] == ',')) pos++;
        if (pos >= len) break;

        uint k_start = pos;
        while (pos < len && hdr[pos] != '=' && hdr[pos] != ',' && !is_space(hdr[pos])) {
            pos++;
        }
        uint k_len = pos - k_start;

        bool has_val = false;
        uint v_start = 0;
        uint v_len = 0;
        if (pos < len && hdr[pos] == '=') {
            pos++;
            has_val = true;
            if (pos < len && hdr[pos] == '"') {
                v_start = pos;
                pos++;
                while (pos < len && hdr[pos] != '"') pos++;
                if (pos < len && hdr[pos] == '"') pos++;
                v_len = pos - v_start;
            } else {
                v_start = pos;
                while (pos < len && hdr[pos] != ',' && !is_space(hdr[pos])) pos++;
                v_len = pos - v_start;
            }
        }

        char* kp = hdr + k_start;
        uint num = 0;
        if (tok_eq_ci(kp, k_len, "no-store", 8) || tok_eq_ci(kp, k_len, "bypass", 6)) {
            d.has_mask |= cc_types::HAS_SURR_NO_STORE;
        } else if (tok_eq_ci(kp, k_len, "max-age", 7) && has_val) {
            if (parse_delta_seconds(hdr + v_start, v_len, &num)) {
                d.has_mask |= cc_types::HAS_SURR_MAX_AGE;
                d.surr_max_age = num;
            }
        } else if (tok_eq_ci(kp, k_len, "stale-while-revalidate", 22) && has_val) {
            if (parse_delta_seconds(hdr + v_start, v_len, &num)) {
                d.has_mask |= cc_types::HAS_SURR_SWR;
                d.surr_swr = num;
            }
        } else if (tok_eq_ci(kp, k_len, "stale-if-error", 14) && has_val) {
            if (parse_delta_seconds(hdr + v_start, v_len, &num)) {
                d.has_mask |= cc_types::HAS_SURR_SIE;
                d.surr_sie = num;
            }
        }
    }
}
