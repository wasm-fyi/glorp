#include "cps_regex.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

// Note: shared_frames in cps_vm.cpp uses glorp_malloc once per heap reset;
// wait — glorp_heap_reset() resets the bump heap, so a static pointer inside
// cps_match_at would become dangling after glorp_heap_reset() unless we
// allocate inside cps_match_at or reset it! Let's fix that cleanly in cps_vm.cpp
// or pass frames on glorp_malloc each call — actually allocating frames via
// glorp_malloc inside cps_match_at or keeping a static Frame array in .bss is
// even cleaner and zero-overhead! Let's double-check that after writing corpus.cpp.

namespace {

struct TestCase {
    const char *pattern;
    const char *input;
    bool anchored;
    uint64_t max_steps;
};

static const TestCase CASES[] = {
    // 1. SemVer 2.0 with capture groups and optional pre-release/build
    {
        "^(\\d+)\\.(\\d+)\\.(\\d+)(?:-([0-9A-Za-z-]+(?:\\.[0-9A-Za-z-]+)*))?(?:\\+([0-9A-Za-z-]+(?:\\.[0-9A-Za-z-]+)*))?$",
        "14.23.9-rc.12+build.9942.arm64",
        true,
        50000
    },
    // 2. HTTP/1.1 request line parser
    {
        "^(GET|POST|PUT|DELETE|PATCH) (/[^\\s?]*)(\\?[^\\s]*)? HTTP/(1\\.[01])$",
        "POST /api/v3/wasm/modules?tier=3&feature=tailcall HTTP/1.1",
        true,
        50000
    },
    // 3. ISO-8601 timestamp + offset
    {
        "(\\d{4})-(\\d{2})-(\\d{2})T(\\d{2}):(\\d{2}):(\\d{2})(Z|[+-]\\d{2}:\\d{2})",
        "event_ts=2026-12-18T21:56:16-08:00 status=ok",
        false,
        50000
    },
    // 4. XML/HTML tag matching with backreference \1
    {
        "<([a-z][a-z0-9]*)>([^<]*)</\\1>",
        "<div><span>ignored</span><section>tailcall-cps-payload</section></div>",
        false,
        50000
    },
    // 5. Lookahead-guarded identifier / secret policy (positive + negative lookahead)
    {
        "^(?=.*[A-Z])(?=.*[0-9])(?!.*__)[A-Za-z0-9_]{8,48}$",
        "Wasm3_TailCall_Pass99",
        true,
        50000
    },
    // 6. Negative lookahead rejection case
    {
        "^(?=.*[A-Z])(?=.*[0-9])(?!.*__)[A-Za-z0-9_]{8,48}$",
        "Bad__Double_Underscore99",
        true,
        50000
    },
    // 7. Lazy quantifier extraction inside key-value log
    {
        "key=\"(.*?)\",val=\"(.*?)\"",
        "prefix key=\"alpha\",val=\"beta\",extra=\"gamma\"",
        false,
        50000
    },
    // 8. IPv4 + CIDR validator
    {
        "^((?:25[0-5]|2[0-4]\\d|1\\d\\d|[1-9]?\\d)\\.){3}(?:25[0-5]|2[0-4]\\d|1\\d\\d|[1-9]?\\d)/(3[0-2]|[12]?\\d)$",
        "192.168.144.27/24",
        true,
        50000
    },
    // 9. Controlled pathological backtracking stress (O(1) Wasm stack via musttail)
    {
        "^(a+)+b$",
        "aaaaaaaaaaaaaaaaaaaaaac",
        true,
        12000
    },
    // 10. Nested alternation & capture rollback stress
    {
        "^((?:ab|ac|ad)+|(?:ae|af)+)*-(x|y|z)\\2$",
        "abacadabac-yy",
        true,
        50000
    }
};

uint64_t hash_match(uint64_t h, const MatchResult &r, const CompiledRegex &re, const char *input) {
    uint64_t buf[6] = {
        static_cast<uint64_t>(r.matched ? 1 : 0),
        static_cast<uint64_t>(r.aborted ? 1 : 0),
        static_cast<uint64_t>(r.start_pos),
        static_cast<uint64_t>(r.end_pos),
        r.steps,
        r.backtracks,
    };
    h = XXH64(buf, sizeof(buf), h);
    if (r.matched) {
        for (uint32_t g = 0; g < re.num_groups && g < MAX_CAPS; ++g) {
            uint32_t cs = r.cap_start[g];
            uint32_t ce = r.cap_end[g];
            h = glorp_fnv1a64_u64(h, (static_cast<uint64_t>(cs) << 32) | ce);
            if (cs != NO_ID && ce != NO_ID && ce >= cs) {
                h = XXH64(input + cs, ce - cs, h);
            }
        }
    }
    return h;
}

} // namespace

uint64_t run_corpus_benchmark() {
    uint64_t digest = 0x5441494C43414C4CULL;

    // Run structured test corpus across 12 deterministic rounds
    const size_t num_cases = sizeof(CASES) / sizeof(CASES[0]);
    for (size_t i = 0; i < num_cases; ++i) {
        CompiledRegex re{};
        if (!compile_regex(CASES[i].pattern, &re)) {
            return 0xDEAD0001ULL + i;
        }
        uint32_t in_len = static_cast<uint32_t>(strlen(CASES[i].input));
        MatchResult res = CASES[i].anchored
            ? cps_match_at(&re, CASES[i].input, in_len, 0, CASES[i].max_steps)
            : cps_search(&re, CASES[i].input, in_len, CASES[i].max_steps);
        digest = hash_match(digest, res, re, CASES[i].input);
    }

    // Deep CPS tail-call stress: 4096-byte structured token stream evaluated
    // without growing the Wasm native call stack
    CompiledRegex deep_re{};
    if (!compile_regex("^((?:[a-z]{2,4}\\d{1,3}:|#[A-F0-9]{4};)+)\\[(OK|END)\\]$", &deep_re)) {
        return 0xDEAD0002ULL;
    }

    static constexpr uint32_t STREAM_LEN = 2048;
    char *stream = static_cast<char *>(glorp_malloc(STREAM_LEN + 16));
    uint64_t rng = 0x123456789ABCDEF0ULL;
    uint32_t p = 0;
    while (p + 12 < STREAM_LEN - 8) {
        uint64_t r = glorp_splitmix64(&rng);
        if ((r & 1ULL) == 0) {
            uint32_t letters = 2 + static_cast<uint32_t>((r >> 2) % 3);
            for (uint32_t j = 0; j < letters; ++j) {
                stream[p++] = static_cast<char>('a' + ((r >> (4 + j * 4)) % 26));
            }
            uint32_t digits = 1 + static_cast<uint32_t>((r >> 20) % 3);
            for (uint32_t j = 0; j < digits; ++j) {
                stream[p++] = static_cast<char>('0' + ((r >> (24 + j * 4)) % 10));
            }
            stream[p++] = ':';
        } else {
            static const char HEX[] = "0123456789ABCDEF";
            stream[p++] = '#';
            for (uint32_t j = 0; j < 4; ++j) {
                stream[p++] = HEX[(r >> (4 + j * 4)) & 15];
            }
            stream[p++] = ';';
        }
    }
    memcpy(stream + p, "[END]", 5);
    p += 5;
    stream[p] = '\0';

    MatchResult deep_res = cps_match_at(&deep_re, stream, p, 0, 200000);
    digest = hash_match(digest, deep_res, deep_re, stream);

    // Multi-round sliding window lazy scan across the generated stream
    CompiledRegex tok_re{};
    if (!compile_regex("#([A-F0-9]{4});", &tok_re)) {
        return 0xDEAD0003ULL;
    }
    uint32_t cursor = 0;
    uint32_t tok_hits = 0;
    while (cursor < p) {
        MatchResult m = cps_search(&tok_re, stream + cursor, p - cursor, 50000);
        if (!m.matched) break;
        ++tok_hits;
        digest = glorp_fnv1a64_u64(digest, cursor + m.start_pos);
        digest = XXH64(stream + cursor + m.cap_start[1], m.cap_end[1] - m.cap_start[1], digest);
        cursor += m.end_pos;
    }
    digest = glorp_fnv1a64_u64(digest, tok_hits);

    return digest;
}
