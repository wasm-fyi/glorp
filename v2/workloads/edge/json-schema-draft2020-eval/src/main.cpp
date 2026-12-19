#include "arena.hpp"
#include "corpus.hpp"
#include "json_dom.hpp"
#include "schema_compiler.hpp"
#include "validator.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

using namespace js2020;

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    Arena arena;
    CompiledSchema schemas[kNumSchemas];

    uint64_t acc_words[64];
    uint32_t acc_pos = 0;
    auto mix_u64 = [&](uint64_t v) {
        if (acc_pos < 64) {
            acc_words[acc_pos++] = v;
        }
    };

    for (uint32_t i = 0; i < kNumSchemas; ++i) {
        StrView raw = get_schema_json(i);
        const JsonVal *doc = parse_json_dom(arena, raw.data, raw.len);
        if (!doc) return 0xDEAD0001ULL | i;
        SchemaCompiler compiler(arena);
        schemas[i] = compiler.compile(doc);
        if (schemas[i].root_id == kInvalidNode) return 0xDEAD0002ULL | i;
        mix_u64((static_cast<uint64_t>(schemas[i].nodes.len) << 32) | schemas[i].resolved_refs);
    }

    Vec<TestCase> cases = generate_corpus(arena);

    uint64_t total_valid = 0;
    uint64_t total_invalid = 0;
    uint64_t total_mismatches = 0;
    uint64_t total_nodes = 0;
    uint64_t total_ann = 0;
    uint64_t total_errors = 0;
    uint64_t rolling = 0xCBF29CE484222325ULL;
    uint32_t kw_hist[static_cast<uint32_t>(KeywordCode::Count)] = {};

    for (uint32_t i = 0; i < cases.size(); ++i) {
        const TestCase &tc = cases[i];
        const JsonVal *inst = parse_json_dom(arena, tc.json_text.data, tc.json_text.len);
        if (!inst) return 0xDEAD0010ULL | i;

        Validator validator(arena, schemas[tc.schema_idx]);
        EvalResult r = validator.validate(inst);

        if (r.valid) total_valid++;
        else total_invalid++;
        if (r.valid != tc.expected_valid) {
            total_mismatches++;
        }

        total_nodes += r.nodes_visited;
        total_ann += r.annotations_collected;
        total_errors += r.error_count;
        for (uint32_t k = 0; k < static_cast<uint32_t>(KeywordCode::Count); ++k) {
            kw_hist[k] += r.keyword_errors[k];
        }

        uint64_t rec = (static_cast<uint64_t>(tc.schema_idx) << 56) ^
                       (static_cast<uint64_t>(r.valid ? 1 : 0) << 48) ^
                       (static_cast<uint64_t>(r.first_error) << 40) ^
                       (static_cast<uint64_t>(r.error_count) << 24) ^
                       (static_cast<uint64_t>(r.nodes_visited) << 8) ^
                       static_cast<uint64_t>(r.max_depth);
        rolling = XXH64(&rec, sizeof(rec), rolling ^ inst->canonical_hash);
    }

    // Fail loudly if any schema/corpus expectation failed!
    if (total_mismatches != 0) {
        return 0xBAD0000000000000ULL | total_mismatches;
    }

    mix_u64(total_valid);
    mix_u64(total_invalid);
    mix_u64(total_nodes);
    mix_u64(total_ann);
    mix_u64(total_errors);
    mix_u64(rolling);
    for (uint32_t k = 0; k < static_cast<uint32_t>(KeywordCode::Count); ++k) {
        mix_u64(kw_hist[k]);
    }

    return XXH64(acc_words, sizeof(uint64_t) * acc_pos, 0x202012ULL);
}
