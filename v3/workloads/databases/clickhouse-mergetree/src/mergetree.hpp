#ifndef GLORP_MERGETREE_HPP
#define GLORP_MERGETREE_HPP

#include <stddef.h>
#include <stdint.h>
#include "glorp_shim.h"

namespace ch_mt {

static constexpr uint32_t INDEX_GRANULARITY = 8192u;
static constexpr uint32_t COMP_BLOCK_GRANULES = 2u; // 16384 rows per LZ4 compressed frame
static constexpr uint32_t NUM_COLUMNS = 6u;

enum class PartFormat : uint8_t {
    Compact = 0,
    Wide    = 1,
};

struct PrimaryKey {
    uint32_t tenant_id;
    uint32_t event_ts;
    uint64_t user_id;
};

inline int cmp_pk(const PrimaryKey &a, const PrimaryKey &b) {
    if (a.tenant_id != b.tenant_id) return a.tenant_id < b.tenant_id ? -1 : 1;
    if (a.event_ts  != b.event_ts)  return a.event_ts  < b.event_ts  ? -1 : 1;
    if (a.user_id   != b.user_id)   return a.user_id   < b.user_id   ? -1 : 1;
    return 0;
}

struct EventRow {
    uint32_t tenant_id;
    uint32_t event_ts;
    uint64_t user_id;
    int64_t  revenue_cents;
    uint32_t status_code;
    uint32_t region_id;
};

struct GranuleMark {
    uint32_t compressed_offset;   // Byte offset of LZ4 frame inside .bin stream
    uint32_t decompressed_offset; // Byte offset inside the decompressed LZ4 frame
    uint32_t rows_in_granule;     // <= INDEX_GRANULARITY (8192)
};

// Compressed binary stream (.bin) holding back-to-back LZ4 frames with XXH64 checksums:
// Frame layout: [u64 xxh64_checksum][u32 raw_bytes][u32 comp_bytes][u8 payload[comp_bytes]]
struct CompressedStream {
    uint8_t *data;
    uint32_t byte_len;
    uint32_t byte_cap;
};

// Columnar buffer for a single granule (up to 8192 rows) or full decoded range
struct ColumnBatch {
    uint32_t *tenant_id;
    uint32_t *event_ts;
    uint64_t *user_id;
    int64_t  *revenue_cents;
    uint32_t *status_code;
    uint32_t *region_id;
    uint32_t  count;
    uint32_t  capacity;
};

struct DataPart {
    uint32_t    part_id;
    PartFormat  format;
    uint32_t    total_rows;
    uint32_t    num_granules;
    PrimaryKey *primary_idx; // num_granules sparse primary key marks
    PrimaryKey  max_pk;      // max primary key in the entire part

    // MinMax skipping index per granule on event_ts
    uint32_t   *granule_ts_min;
    uint32_t   *granule_ts_max;

    // Compact format uses streams[0] + marks[0]; Wide format uses streams[0..5] + marks[0..5]
    CompressedStream streams[NUM_COLUMNS];
    GranuleMark     *marks[NUM_COLUMNS];
    uint64_t         part_xxh64;
};

struct QuerySpec {
    uint32_t tenant_lo;
    uint32_t tenant_hi;
    uint32_t ts_lo;
    uint32_t ts_hi;
    uint32_t region_mask; // bitmask of allowed region_ids (0..15), 0xFFFF = all
    uint32_t min_status;
};

struct QueryResult {
    uint64_t matched_rows;
    int64_t  sum_revenue;
    uint64_t weighted_digest;
    uint32_t granules_total;
    uint32_t granules_scanned;
    uint32_t granules_pruned;
    uint32_t checksum_verified_frames;
};

// part_codec.cpp
ColumnBatch alloc_column_batch(uint32_t cap);
void        free_column_batch(ColumnBatch &b);
void        generate_sorted_part_rows(uint32_t part_id, uint32_t num_rows, uint64_t seed, EventRow *out_rows);
DataPart   *write_mergetree_part(uint32_t part_id, PartFormat fmt, const EventRow *rows, uint32_t num_rows);
void        read_part_granule(const DataPart *part, uint32_t granule_idx, ColumnBatch &dst, uint32_t &frames_checked);
void        free_data_part(DataPart *part);

// part_merge.cpp
DataPart   *merge_parts_kway(const DataPart *const *parts, uint32_t num_parts, uint32_t new_part_id, PartFormat out_fmt, bool replacing_dedup);

// query_exec.cpp
QueryResult execute_query_on_parts(const DataPart *const *parts, uint32_t num_parts, const QuerySpec &q);
uint32_t    relaxed_simd_checksum_batch(const ColumnBatch &b);

} // namespace ch_mt

#endif // GLORP_MERGETREE_HPP
