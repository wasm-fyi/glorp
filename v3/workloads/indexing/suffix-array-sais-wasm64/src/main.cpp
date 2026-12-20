#include "sais.hpp"
#include "lcp.hpp"
#include "glorp_shim.h"

static bool verify_text_kat(const char* str, const char* pat, int32_t expected_cnt, int32_t expected_lrs) {
    int32_t len = 0;
    while (str[len] != '\0') len++;
    int32_t pat_len = 0;
    while (pat[pat_len] != '\0') pat_len++;

    const uint8_t* text = reinterpret_cast<const uint8_t*>(str);
    int32_t* sa = static_cast<int32_t*>(glorp_malloc(static_cast<size_t>(len) * sizeof(int32_t)));
    int32_t* isa = static_cast<int32_t*>(glorp_malloc(static_cast<size_t>(len) * sizeof(int32_t)));
    int32_t* lcp = static_cast<int32_t*>(glorp_malloc(static_cast<size_t>(len) * sizeof(int32_t)));

    sais::build_bytes(text, len, sa);
    sais::build_kasai_lcp(text, len, sa, isa, lcp);

    // Check SA is a valid permutation and strictly sorted
    uint8_t* seen = static_cast<uint8_t*>(glorp_calloc(static_cast<size_t>(len), 1));
    bool ok = true;
    for (int32_t i = 0; i < len; i++) {
        if (sa[i] < 0 || sa[i] >= len || seen[sa[i]]) {
            ok = false;
            break;
        }
        seen[sa[i]] = 1;
        if (i > 0) {
            int32_t a = sa[i - 1], b = sa[i];
            int32_t k = 0;
            while (a + k < len && b + k < len && text[a + k] == text[b + k]) k++;
            if (lcp[i] != k) {
                ok = false;
                break;
            }
            uint8_t ca = (a + k < len) ? text[a + k] : 0;
            uint8_t cb = (b + k < len) ? text[b + k] : 0;
            if (ca >= cb) {
                ok = false;
                break;
            }
        }
    }

    int32_t got_cnt = sais::count_pattern(text, len, sa, reinterpret_cast<const uint8_t*>(pat), pat_len);
    if (got_cnt != expected_cnt) ok = false;

    int32_t lrs_pos = 0, lrs_len = 0;
    sais::longest_repeated_substring(sa, lcp, len, &lrs_pos, &lrs_len);
    if (lrs_len != expected_lrs) ok = false;

    glorp_free(seen);
    glorp_free(lcp);
    glorp_free(isa);
    glorp_free(sa);
    return ok;
}

static bool verify_kats() {
    if (!verify_text_kat("banana", "ana", 2, 3)) return false;
    if (!verify_text_kat("mississippi", "issi", 2, 4)) return false;
    if (!verify_text_kat("abracadabra", "abra", 2, 4)) return false;
    if (!verify_text_kat("aaaaaa", "aa", 5, 5)) return false;
    if (!verify_text_kat("abcabcabc", "abc", 3, 6)) return false;
    return true;
}

static void generate_corpus(int mode, uint8_t* buf, int32_t len, uint64_t* rng) {
    if (mode == 0) {
        // DNA with seeded motifs and repeats
        static const char bases[4] = {'A', 'C', 'G', 'T'};
        static const char* motifs[4] = {"ACGTACGT", "TTAGGGTTAGGG", "GATTACA", "CGATCGAT"};
        int32_t i = 0;
        while (i < len) {
            uint64_t r = glorp_splitmix64(rng);
            if ((r & 7ULL) == 0 && i + 12 < len) {
                const char* m = motifs[(r >> 3) & 3ULL];
                for (int k = 0; m[k] != '\0' && i < len; k++) {
                    buf[i++] = static_cast<uint8_t>(m[k]);
                }
            } else {
                buf[i++] = static_cast<uint8_t>(bases[r & 3ULL]);
            }
        }
    } else if (mode == 1) {
        // Structured HTTP/key-value log text
        static const char* tokens[8] = {
            "GET /api/v1/index?q=", "POST /v1/search ", "200 OK ", "404 NotFound ",
            "host=wasm.fyi ", "len=1024 ", "cache=hit ", "region=us-west\n"
        };
        int32_t i = 0;
        while (i < len) {
            const char* tok = tokens[glorp_splitmix64(rng) & 7ULL];
            for (int k = 0; tok[k] != '\0' && i < len; k++) {
                buf[i++] = static_cast<uint8_t>(tok[k]);
            }
        }
    } else {
        // Thue-Morse + Fibonacci-like high-LCP sequence
        buf[0] = 'a';
        for (int32_t i = 1; i < len; i++) {
            uint32_t pc = static_cast<uint32_t>(__builtin_popcount(static_cast<unsigned>(i)));
            buf[i] = static_cast<uint8_t>('a' + (pc & 1U) + ((i % 17 == 0) ? 2 : 0));
        }
    }
}

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    if (!verify_kats()) return 0xDEAD0001ULL;

    uint64_t acc = glorp_fnv1a64_init();
    uint64_t rng = 0x5A1520261218ULL;

    static const int32_t LENS[3] = {8192, 8192, 4096};

    for (int mode = 0; mode < 3; mode++) {
        int32_t len = LENS[mode];
        uint8_t* text = static_cast<uint8_t*>(glorp_malloc(static_cast<size_t>(len)));
        int32_t* sa = static_cast<int32_t*>(glorp_malloc(static_cast<size_t>(len) * sizeof(int32_t)));
        int32_t* isa = static_cast<int32_t*>(glorp_malloc(static_cast<size_t>(len) * sizeof(int32_t)));
        int32_t* lcp = static_cast<int32_t*>(glorp_malloc(static_cast<size_t>(len) * sizeof(int32_t)));

        generate_corpus(mode, text, len, &rng);
        sais::build_bytes(text, len, sa);
        sais::build_kasai_lcp(text, len, sa, isa, lcp);

        uint64_t distinct = sais::count_distinct_substrings(len, lcp);
        int32_t lrs_pos = 0, lrs_len = 0;
        sais::longest_repeated_substring(sa, lcp, len, &lrs_pos, &lrs_len);

        acc = glorp_fnv1a64_u64(acc, distinct);
        acc = glorp_fnv1a64_u64(acc, static_cast<uint64_t>(lrs_pos));
        acc = glorp_fnv1a64_u64(acc, static_cast<uint64_t>(lrs_len));

        // Sample SA & LCP values
        for (int32_t i = 0; i < len; i += 17) {
            acc = glorp_fnv1a64_u64(acc, (static_cast<uint64_t>(sa[i]) << 16) ^ static_cast<uint64_t>(lcp[i]));
        }

        // Run 256 pattern-count queries (substrings extracted from text + perturbed misses)
        uint8_t pat[16];
        for (int q = 0; q < 256; q++) {
            uint64_t r = glorp_splitmix64(&rng);
            int32_t plen = 3 + static_cast<int32_t>(r % 9ULL);
            int32_t start = static_cast<int32_t>((r >> 8) % static_cast<uint64_t>(len - plen));
            for (int32_t k = 0; k < plen; k++) pat[k] = text[start + k];
            if ((q & 3) == 3) {
                pat[plen / 2] ^= 0x07;
            }
            int32_t cnt = sais::count_pattern(text, len, sa, pat, plen);
            acc = glorp_fnv1a64_u64(acc, static_cast<uint64_t>(cnt));
        }

        glorp_free(lcp);
        glorp_free(isa);
        glorp_free(sa);
        glorp_free(text);
    }

    return acc;
}
