#include "chunk.hpp"
#include "scanner.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

using namespace simd_scan;

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    ColumnChunk* chunk = static_cast<ColumnChunk*>(glorp_malloc(sizeof(ColumnChunk)));
    SelectionVector* sel_simd = static_cast<SelectionVector*>(glorp_malloc(sizeof(SelectionVector)));
    SelectionVector* sel_ref  = static_cast<SelectionVector*>(glorp_malloc(sizeof(SelectionVector)));

    const RangePredicate predicates[4] = {
        { -200, 1800, -400, 4200, 3, 17, 12.5f },
        {  100, 2600,  200, 5800, 5, 22, 45.0f },
        { -450,  900, -900, 2400, 0, 11, -10.0f },
        {  500, 3400,  800, 6900, 7, 29, 100.0f }
    };

    ScanSummary summary{};
    summary.digest = 0x517cc1b727220a95ULL;

    constexpr uint32_t NUM_CHUNKS = 48;
    for (uint32_t c = 0; c < NUM_CHUNKS; ++c) {
        populate_chunk(*chunk, 0x1000200030004000ULL + c * 1315423911ULL);
        const RangePredicate& pred = predicates[c & 3u];

        filter_chunk_simd(*chunk, pred, *sel_simd);
        if (c < 4) {
            filter_chunk_scalar(*chunk, pred, *sel_ref);
            if (sel_simd->count != sel_ref->count) return 0xDEAD0001ULL;
            for (uint16_t i = 0; i < sel_simd->count; ++i) {
                if (sel_simd->indices[i] != sel_ref->indices[i]) return 0xDEAD0002ULL;
            }
        }
        refine_and_project(*chunk, pred, *sel_simd, summary);
    }

    uint64_t out[4] = {
        summary.matched_rows,
        static_cast<uint64_t>(summary.sum_val),
        static_cast<uint64_t>(summary.sum_key),
        summary.digest
    };
    return XXH64(out, sizeof(out), 0x9e3779b97f4a7c15ULL);
}
