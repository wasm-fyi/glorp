#include "waf.hpp"
#include "picohttpparser.h"
#include "xxhash.h"
#include <string.h>

static int hex_val(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static uint32_t url_decode_into(const char *in, uint32_t len, char *out, uint32_t max_out) {
    uint32_t j = 0;
    for (uint32_t i = 0; i < len && j + 1 < max_out; i++) {
        if (in[i] == '%' && i + 2 < len) {
            int h1 = hex_val(in[i + 1]);
            int h2 = hex_val(in[i + 2]);
            if (h1 >= 0 && h2 >= 0) {
                char dec = (char)((h1 << 4) | h2);
                // Keep lowercase %2e traversal visible for both raw & decoded scanning if needed,
                // or scan decoded canonical string (note: %2e -> '.')
                out[j++] = dec;
                i += 2;
                continue;
            }
        }
        out[j++] = (in[i] == '+') ? ' ' : in[i];
    }
    out[j] = '\0';
    return j;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    waf_arenas_reset();

    const WafRule *rules = nullptr;
    uint32_t num_rules = get_waf_rules(&rules);

    NfaProgram *prog = (NfaProgram *)glorp_malloc(sizeof(NfaProgram));
    if (!compile_waf_rules(*prog, rules, num_rules)) {
        __builtin_trap();
    }

    uint32_t probe_nfa[6] = {};
    waf_nfa_read_state(0u, probe_nfa);

    DfaCache *cache = (DfaCache *)glorp_malloc(sizeof(DfaCache));
    dfa_cache_init(*cache, *prog);

    const char **reqs = nullptr;
    const uint32_t *lens = nullptr;
    uint32_t num_reqs = get_http_corpus(&reqs, &lens);

    uint64_t acc = glorp_fnv1a64_init();
    uint32_t clean_reqs = 0;
    uint32_t blocked_reqs = 0;
    uint32_t total_rule_hits = 0;
    char dec_buf[512];

    for (uint32_t wave = 0; wave < 8u; wave++) {
        for (uint32_t i = 0; i < num_reqs; i++) {
            const char *method = nullptr, *path = nullptr;
            size_t mlen = 0, plen = 0;
            int minor = 0;
            struct phr_header hdrs[16];
            size_t nhdrs = 16;
            int hdr_end = phr_parse_request(reqs[i], lens[i], &method, &mlen, &path, &plen,
                                            &minor, hdrs, &nhdrs, 0);
            if (hdr_end < 0) __builtin_trap();

            uint32_t combined_mask = 0;
            // Scan raw target path AND canonical URL-decoded path
            WafMatchResult res_path = dfa_scan_buffer(*prog, *cache, path, (uint32_t)plen);
            combined_mask |= res_path.matched_rule_mask;
            uint32_t dlen = url_decode_into(path, (uint32_t)plen, dec_buf, sizeof(dec_buf));
            WafMatchResult res_dpath = dfa_scan_buffer(*prog, *cache, dec_buf, dlen);
            combined_mask |= res_dpath.matched_rule_mask;

            for (size_t h = 0; h < nhdrs; h++) {
                WafMatchResult res_h = dfa_scan_buffer(*prog, *cache, hdrs[h].value, (uint32_t)hdrs[h].value_len);
                combined_mask |= res_h.matched_rule_mask;
            }
            if ((uint32_t)hdr_end < lens[i]) {
                const char *body = reqs[i] + hdr_end;
                uint32_t blen = lens[i] - (uint32_t)hdr_end;
                WafMatchResult res_b = dfa_scan_buffer(*prog, *cache, body, blen);
                combined_mask |= res_b.matched_rule_mask;
            }

            if (combined_mask == 0) {
                clean_reqs++;
            } else {
                blocked_reqs++;
                total_rule_hits += (uint32_t)__builtin_popcount(combined_mask);
            }
            acc = glorp_fnv1a64_u64(acc, ((uint64_t)combined_mask << 32) ^ (i + wave * 31u));
        }
    }

    if (clean_reqs != 40u || blocked_reqs != 72u || cache->hits < 5000u || cache->misses < 50u) {
        __builtin_trap();
    }

    acc = glorp_fnv1a64_u64(acc, clean_reqs);
    acc = glorp_fnv1a64_u64(acc, blocked_reqs);
    acc = glorp_fnv1a64_u64(acc, total_rule_hits);
    acc = glorp_fnv1a64_u64(acc, cache->state_count);
    acc = glorp_fnv1a64_u64(acc, cache->hits);
    acc = glorp_fnv1a64_u64(acc, cache->misses);
    acc = glorp_fnv1a64_u64(acc, probe_nfa[0]);
    return acc;
}
