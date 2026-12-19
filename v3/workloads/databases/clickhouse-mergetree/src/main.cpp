#include "mergetree.hpp"

using namespace ch_mt;

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    // Build 4 immutable sorted MergeTree parts of 4 * 8192 = 32,768 rows each (131,072 rows total)
    // Mixing Compact and Wide column part formats just like ClickHouse MergeTree!
    static constexpr uint32_t ROWS_PER_PART = 4u * INDEX_GRANULARITY;
    static constexpr uint32_t NUM_PARTS = 4u;

    EventRow *scratch_rows = (EventRow *)glorp_malloc((size_t)ROWS_PER_PART * sizeof(EventRow));
    DataPart *parts[NUM_PARTS];

    for (uint32_t p = 0; p < NUM_PARTS; p++) {
        generate_sorted_part_rows(p, ROWS_PER_PART, 0xC11C405E2026ULL, scratch_rows);
        PartFormat fmt = (p % 2u == 0u) ? PartFormat::Compact : PartFormat::Wide;
        parts[p] = write_mergetree_part(p, fmt, scratch_rows, ROWS_PER_PART);
    }
    glorp_free(scratch_rows);

    static const QuerySpec queries[6] = {
        // Selective single-tenant + narrow time window (prunes most granules via primary.idx!)
        { 5u,  5u, 1700001000u, 1700005000u, 0xFFFFu, 200u },
        // Multi-tenant slice + region mask
        { 10u, 14u, 1700002000u, 1700008000u, 0x0F0Fu, 300u },
        // High-tenant tail slice
        { 28u, 32u, 1700000000u, 1700015000u, 0x5555u, 400u },
        // Non-matching timestamp window (minmax index prunes granules)
        { 2u,  8u, 1800000000u, 1800001000u, 0xFFFFu, 200u },
        // Point tenant 19 full window
        { 19u, 19u, 1700000000u, 1700020000u, 0x00FFu, 200u },
        // Broad scan across half the tenants
        { 1u,  16u, 1700003000u, 1700009000u, 0xAAAAu, 500u },
    };

    QueryResult pre_merge[6];
    const DataPart *part_ptrs[NUM_PARTS] = { parts[0], parts[1], parts[2], parts[3] };
    for (uint32_t q = 0; q < 6; q++) {
        pre_merge[q] = execute_query_on_parts(part_ptrs, NUM_PARTS, queries[q]);
    }

    // Verify sparse primary-key index actually pruned granules on selective query #0!
    if (pre_merge[0].granules_pruned == 0 || pre_merge[0].matched_rows == 0) {
        return 0xDEAD0001ULL;
    }

    // K-way merge all 4 Compact+Wide parts into a single sorted Wide Part #4
    DataPart *merged_wide = merge_parts_kway(part_ptrs, NUM_PARTS, 4u, PartFormat::Wide, false);

    // Execute identical 6 queries on merged part and verify 100% exact equivalence!
    const DataPart *merged_ptr[1] = { merged_wide };
    uint64_t h = glorp_fnv1a64_init();
    for (uint32_t q = 0; q < 6; q++) {
        QueryResult post = execute_query_on_parts(merged_ptr, 1u, queries[q]);
        if (post.matched_rows != pre_merge[q].matched_rows ||
            post.sum_revenue  != pre_merge[q].sum_revenue) {
            return 0xDEAD000200000000ULL | q;
        }
        h = glorp_fnv1a64_u64(h, post.matched_rows);
        h = glorp_fnv1a64_u64(h, (uint64_t)post.sum_revenue);
        h = glorp_fnv1a64_u64(h, pre_merge[q].granules_pruned);
        h = glorp_fnv1a64_u64(h, post.granules_pruned);
        h = glorp_fnv1a64_u64(h, post.weighted_digest);
        h = glorp_fnv1a64_u64(h, post.checksum_verified_frames);
    }

    // Also run a ReplacingMergeTree deduplicating merge into Compact Part #5
    DataPart *merged_replacing = merge_parts_kway(part_ptrs, NUM_PARTS, 5u, PartFormat::Compact, true);
    if (merged_replacing->total_rows > merged_wide->total_rows || merged_replacing->total_rows == 0) {
        return 0xDEAD0003ULL;
    }

    h = glorp_fnv1a64_u64(h, merged_wide->part_xxh64);
    h = glorp_fnv1a64_u64(h, merged_replacing->part_xxh64);
    h = glorp_fnv1a64_u64(h, merged_wide->total_rows);
    h = glorp_fnv1a64_u64(h, merged_replacing->total_rows);

    free_data_part(merged_wide);
    free_data_part(merged_replacing);
    for (uint32_t p = 0; p < NUM_PARTS; p++) {
        free_data_part(parts[p]);
    }

    return h;
}
