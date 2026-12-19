#include "mergetree.hpp"
#include <string.h>
#include "lz4.h"
#include "xxhash.h"

namespace ch_mt {

static inline void write_u32_le(uint8_t *p, uint32_t v) {
    memcpy(p, &v, 4);
}
static inline void write_u64_le(uint8_t *p, uint64_t v) {
    memcpy(p, &v, 8);
}
static inline uint32_t read_u32_le(const uint8_t *p) {
    uint32_t v;
    memcpy(&v, p, 4);
    return v;
}
static inline uint64_t read_u64_le(const uint8_t *p) {
    uint64_t v;
    memcpy(&v, p, 8);
    return v;
}

ColumnBatch alloc_column_batch(uint32_t cap) {
    ColumnBatch b;
    b.tenant_id     = (uint32_t *)glorp_malloc((size_t)cap * sizeof(uint32_t));
    b.event_ts      = (uint32_t *)glorp_malloc((size_t)cap * sizeof(uint32_t));
    b.user_id       = (uint64_t *)glorp_malloc((size_t)cap * sizeof(uint64_t));
    b.revenue_cents = (int64_t *)glorp_malloc((size_t)cap * sizeof(int64_t));
    b.status_code   = (uint32_t *)glorp_malloc((size_t)cap * sizeof(uint32_t));
    b.region_id     = (uint32_t *)glorp_malloc((size_t)cap * sizeof(uint32_t));
    b.count = 0;
    b.capacity = cap;
    return b;
}

void free_column_batch(ColumnBatch &b) {
    glorp_free(b.tenant_id);
    glorp_free(b.event_ts);
    glorp_free(b.user_id);
    glorp_free(b.revenue_cents);
    glorp_free(b.status_code);
    glorp_free(b.region_id);
    b.tenant_id = nullptr;
    b.event_ts = nullptr;
    b.user_id = nullptr;
    b.revenue_cents = nullptr;
    b.status_code = nullptr;
    b.region_id = nullptr;
    b.count = 0;
    b.capacity = 0;
}

static void stream_reserve(CompressedStream &s, uint32_t extra) {
    uint32_t need = s.byte_len + extra;
    if (need <= s.byte_cap) return;
    uint32_t new_cap = s.byte_cap == 0 ? 4096u : s.byte_cap;
    while (new_cap < need) new_cap *= 2u;
    s.data = (uint8_t *)glorp_realloc(s.data, new_cap);
    s.byte_cap = new_cap;
}

// Appends one LZ4-compressed frame with XXH64 checksum header; returns compressed frame offset.
static uint32_t append_lz4_frame(CompressedStream &s, const uint8_t *raw, uint32_t raw_len) {
    int max_comp = LZ4_compressBound((int)raw_len);
    stream_reserve(s, 16u + (uint32_t)max_comp);
    uint32_t frame_off = s.byte_len;
    uint8_t *frame = s.data + frame_off;

    int comp_len = LZ4_compress_default((const char *)raw, (char *)(frame + 16), (int)raw_len, max_comp);
    if (comp_len <= 0) {
        // Fallback uncompressed shouldn't occur within LZ4_compressBound, trap safely
        __builtin_trap();
    }
    write_u32_le(frame + 8, raw_len);
    write_u32_le(frame + 12, (uint32_t)comp_len);
    uint64_t cksum = XXH64(frame + 8, 8u + (size_t)comp_len, 0x43484D5432303236ULL);
    write_u64_le(frame + 0, cksum);

    s.byte_len += 16u + (uint32_t)comp_len;
    return frame_off;
}

static uint32_t decode_lz4_frame(const CompressedStream &s, uint32_t frame_off, uint8_t *dst, uint32_t dst_cap) {
    const uint8_t *frame = s.data + frame_off;
    uint64_t expected_cksum = read_u64_le(frame + 0);
    uint32_t raw_len = read_u32_le(frame + 8);
    uint32_t comp_len = read_u32_le(frame + 12);
    uint64_t actual_cksum = XXH64(frame + 8, 8u + (size_t)comp_len, 0x43484D5432303236ULL);
    if (actual_cksum != expected_cksum || raw_len > dst_cap) {
        __builtin_trap();
    }
    int dec = LZ4_decompress_safe((const char *)(frame + 16), (char *)dst, (int)comp_len, (int)dst_cap);
    if (dec != (int)raw_len) {
        __builtin_trap();
    }
    return raw_len;
}

static void quicksort_rows(EventRow *arr, int32_t lo, int32_t hi) {
    while (lo < hi) {
        int32_t i = lo, j = hi;
        EventRow piv = arr[lo + ((hi - lo) >> 1)];
        PrimaryKey pkp{piv.tenant_id, piv.event_ts, piv.user_id};
        while (i <= j) {
            while (cmp_pk({arr[i].tenant_id, arr[i].event_ts, arr[i].user_id}, pkp) < 0) i++;
            while (cmp_pk({arr[j].tenant_id, arr[j].event_ts, arr[j].user_id}, pkp) > 0) j--;
            if (i <= j) {
                EventRow tmp = arr[i];
                arr[i] = arr[j];
                arr[j] = tmp;
                i++;
                j--;
            }
        }
        if (j - lo < hi - i) {
            if (lo < j) quicksort_rows(arr, lo, j);
            lo = i;
        } else {
            if (i < hi) quicksort_rows(arr, i, hi);
            hi = j;
        }
    }
}

void generate_sorted_part_rows(uint32_t part_id, uint32_t num_rows, uint64_t seed, EventRow *out_rows) {
    uint64_t rng = seed ^ ((uint64_t)(part_id + 1u) * 0x9E3779B97F4A7C15ULL);
    for (uint32_t i = 0; i < num_rows; i++) {
        uint64_t r1 = glorp_splitmix64(&rng);
        uint64_t r2 = glorp_splitmix64(&rng);
        // 32 tenants, overlapping timestamp windows across parts + some duplicate PKs for ReplacingMergeTree
        uint32_t tenant = (uint32_t)(r1 % 32u) + 1u;
        uint32_t base_ts = 1700000000u + part_id * 1800u;
        uint32_t ts = base_ts + (uint32_t)((r1 >> 16) % 7200u);
        uint64_t uid = (r2 & 0x3FFULL) + 1000ULL;
        int64_t rev = (int64_t)((r2 >> 16) % 50000ULL) - 2500;
        uint32_t status = (uint32_t)((r2 >> 40) % 5u) * 100u + 200u; // 200,300,400,500,600
        uint32_t region = (uint32_t)((r2 >> 48) & 15u);

        out_rows[i] = EventRow{tenant, ts, uid, rev, status, region};
    }
    if (num_rows > 1) {
        quicksort_rows(out_rows, 0, (int32_t)num_rows - 1);
    }
}

static size_t granule_compact_bytes(uint32_t rows) {
    // 4B tenant + 4B ts + 8B user + 8B rev + 4B status + 4B region = 32B/row
    return (size_t)rows * 32u;
}

static void pack_compact_granule(const EventRow *rows, uint32_t n, uint8_t *dst) {
    uint8_t *p = dst;
    for (uint32_t i = 0; i < n; i++) { memcpy(p, &rows[i].tenant_id, 4); p += 4; }
    for (uint32_t i = 0; i < n; i++) { memcpy(p, &rows[i].event_ts, 4); p += 4; }
    for (uint32_t i = 0; i < n; i++) { memcpy(p, &rows[i].user_id, 8); p += 8; }
    for (uint32_t i = 0; i < n; i++) { memcpy(p, &rows[i].revenue_cents, 8); p += 8; }
    for (uint32_t i = 0; i < n; i++) { memcpy(p, &rows[i].status_code, 4); p += 4; }
    for (uint32_t i = 0; i < n; i++) { memcpy(p, &rows[i].region_id, 4); p += 4; }
}

static void unpack_compact_granule(const uint8_t *src, uint32_t n, ColumnBatch &dst) {
    const uint8_t *p = src;
    memcpy(dst.tenant_id,     p, (size_t)n * 4u); p += (size_t)n * 4u;
    memcpy(dst.event_ts,      p, (size_t)n * 4u); p += (size_t)n * 4u;
    memcpy(dst.user_id,       p, (size_t)n * 8u); p += (size_t)n * 8u;
    memcpy(dst.revenue_cents, p, (size_t)n * 8u); p += (size_t)n * 8u;
    memcpy(dst.status_code,   p, (size_t)n * 4u); p += (size_t)n * 4u;
    memcpy(dst.region_id,     p, (size_t)n * 4u);
    dst.count = n;
}

DataPart *write_mergetree_part(uint32_t part_id, PartFormat fmt, const EventRow *rows, uint32_t num_rows) {
    DataPart *part = (DataPart *)glorp_calloc(1, sizeof(DataPart));
    part->part_id = part_id;
    part->format = fmt;
    part->total_rows = num_rows;

    uint32_t ng = (num_rows + INDEX_GRANULARITY - 1u) / INDEX_GRANULARITY;
    if (ng == 0) ng = 1;
    part->num_granules = ng;
    part->primary_idx = (PrimaryKey *)glorp_malloc((size_t)ng * sizeof(PrimaryKey));
    part->granule_ts_min = (uint32_t *)glorp_malloc((size_t)ng * sizeof(uint32_t));
    part->granule_ts_max = (uint32_t *)glorp_malloc((size_t)ng * sizeof(uint32_t));

    if (num_rows > 0) {
        const EventRow &last = rows[num_rows - 1u];
        part->max_pk = PrimaryKey{last.tenant_id, last.event_ts, last.user_id};
    }

    for (uint32_t g = 0; g < ng; g++) {
        uint32_t r0 = g * INDEX_GRANULARITY;
        uint32_t r1 = r0 + INDEX_GRANULARITY;
        if (r1 > num_rows) r1 = num_rows;
        part->primary_idx[g] = PrimaryKey{rows[r0].tenant_id, rows[r0].event_ts, rows[r0].user_id};
        uint32_t mn = UINT32_MAX, mx = 0;
        for (uint32_t r = r0; r < r1; r++) {
            if (rows[r].event_ts < mn) mn = rows[r].event_ts;
            if (rows[r].event_ts > mx) mx = rows[r].event_ts;
        }
        part->granule_ts_min[g] = mn;
        part->granule_ts_max[g] = mx;
    }

    if (fmt == PartFormat::Compact) {
        part->marks[0] = (GranuleMark *)glorp_malloc((size_t)ng * sizeof(GranuleMark));
        uint32_t scratch_cap = (uint32_t)granule_compact_bytes(COMP_BLOCK_GRANULES * INDEX_GRANULARITY);
        uint8_t *scratch = (uint8_t *)glorp_malloc(scratch_cap);

        uint32_t g = 0;
        while (g < ng) {
            uint32_t g_end = g + COMP_BLOCK_GRANULES;
            if (g_end > ng) g_end = ng;

            uint32_t block_raw_bytes = 0;
            uint32_t gran_offs[COMP_BLOCK_GRANULES];
            uint32_t gran_rows[COMP_BLOCK_GRANULES];
            for (uint32_t k = g; k < g_end; k++) {
                uint32_t r0 = k * INDEX_GRANULARITY;
                uint32_t r1 = r0 + INDEX_GRANULARITY;
                if (r1 > num_rows) r1 = num_rows;
                uint32_t rn = r1 - r0;
                gran_offs[k - g] = block_raw_bytes;
                gran_rows[k - g] = rn;
                pack_compact_granule(rows + r0, rn, scratch + block_raw_bytes);
                block_raw_bytes += (uint32_t)granule_compact_bytes(rn);
            }
            uint32_t comp_off = append_lz4_frame(part->streams[0], scratch, block_raw_bytes);
            for (uint32_t k = g; k < g_end; k++) {
                part->marks[0][k] = GranuleMark{comp_off, gran_offs[k - g], gran_rows[k - g]};
            }
            g = g_end;
        }
        glorp_free(scratch);
    } else {
        // Wide format: separate compressed stream + mark array per column
        static const uint32_t col_elem_sz[NUM_COLUMNS] = {4u, 4u, 8u, 8u, 4u, 4u};
        for (uint32_t c = 0; c < NUM_COLUMNS; c++) {
            part->marks[c] = (GranuleMark *)glorp_malloc((size_t)ng * sizeof(GranuleMark));
        }
        uint32_t scratch_cap = COMP_BLOCK_GRANULES * INDEX_GRANULARITY * 8u;
        uint8_t *scratch = (uint8_t *)glorp_malloc(scratch_cap);

        for (uint32_t c = 0; c < NUM_COLUMNS; c++) {
            uint32_t esz = col_elem_sz[c];
            uint32_t g = 0;
            while (g < ng) {
                uint32_t g_end = g + COMP_BLOCK_GRANULES;
                if (g_end > ng) g_end = ng;
                uint32_t block_raw = 0;
                uint32_t gran_offs[COMP_BLOCK_GRANULES];
                uint32_t gran_rows[COMP_BLOCK_GRANULES];

                for (uint32_t k = g; k < g_end; k++) {
                    uint32_t r0 = k * INDEX_GRANULARITY;
                    uint32_t r1 = r0 + INDEX_GRANULARITY;
                    if (r1 > num_rows) r1 = num_rows;
                    uint32_t rn = r1 - r0;
                    gran_offs[k - g] = block_raw;
                    gran_rows[k - g] = rn;

                    uint8_t *dst = scratch + block_raw;
                    for (uint32_t i = 0; i < rn; i++) {
                        const EventRow &er = rows[r0 + i];
                        switch (c) {
                            case 0: memcpy(dst + i * 4u, &er.tenant_id, 4); break;
                            case 1: memcpy(dst + i * 4u, &er.event_ts, 4); break;
                            case 2: memcpy(dst + i * 8u, &er.user_id, 8); break;
                            case 3: memcpy(dst + i * 8u, &er.revenue_cents, 8); break;
                            case 4: memcpy(dst + i * 4u, &er.status_code, 4); break;
                            default: memcpy(dst + i * 4u, &er.region_id, 4); break;
                        }
                    }
                    block_raw += rn * esz;
                }

                uint32_t comp_off = append_lz4_frame(part->streams[c], scratch, block_raw);
                for (uint32_t k = g; k < g_end; k++) {
                    part->marks[c][k] = GranuleMark{comp_off, gran_offs[k - g], gran_rows[k - g]};
                }
                g = g_end;
            }
        }
        glorp_free(scratch);
    }

    uint64_t ph = 14695981039346656037ULL;
    for (uint32_t c = 0; c < NUM_COLUMNS; c++) {
        if (part->streams[c].byte_len > 0) {
            ph ^= XXH64(part->streams[c].data, part->streams[c].byte_len, c + 1u);
        }
    }
    part->part_xxh64 = ph;
    return part;
}

void read_part_granule(const DataPart *part, uint32_t granule_idx, ColumnBatch &dst, uint32_t &frames_checked) {
    if (part->format == PartFormat::Compact) {
        const GranuleMark &m = part->marks[0][granule_idx];
        uint32_t scratch_cap = (uint32_t)granule_compact_bytes(COMP_BLOCK_GRANULES * INDEX_GRANULARITY);
        uint8_t *scratch = (uint8_t *)glorp_malloc(scratch_cap);
        decode_lz4_frame(part->streams[0], m.compressed_offset, scratch, scratch_cap);
        frames_checked++;
        unpack_compact_granule(scratch + m.decompressed_offset, m.rows_in_granule, dst);
        glorp_free(scratch);
    } else {
        uint32_t scratch_cap = COMP_BLOCK_GRANULES * INDEX_GRANULARITY * 8u;
        uint8_t *scratch = (uint8_t *)glorp_malloc(scratch_cap);
        uint32_t rn = part->marks[0][granule_idx].rows_in_granule;
        for (uint32_t c = 0; c < NUM_COLUMNS; c++) {
            const GranuleMark &m = part->marks[c][granule_idx];
            decode_lz4_frame(part->streams[c], m.compressed_offset, scratch, scratch_cap);
            frames_checked++;
            const uint8_t *src = scratch + m.decompressed_offset;
            switch (c) {
                case 0: memcpy(dst.tenant_id,     src, (size_t)rn * 4u); break;
                case 1: memcpy(dst.event_ts,      src, (size_t)rn * 4u); break;
                case 2: memcpy(dst.user_id,       src, (size_t)rn * 8u); break;
                case 3: memcpy(dst.revenue_cents, src, (size_t)rn * 8u); break;
                case 4: memcpy(dst.status_code,   src, (size_t)rn * 4u); break;
                default: memcpy(dst.region_id,    src, (size_t)rn * 4u); break;
            }
        }
        dst.count = rn;
        glorp_free(scratch);
    }
}

void free_data_part(DataPart *part) {
    if (!part) return;
    glorp_free(part->primary_idx);
    glorp_free(part->granule_ts_min);
    glorp_free(part->granule_ts_max);
    for (uint32_t c = 0; c < NUM_COLUMNS; c++) {
        glorp_free(part->streams[c].data);
        glorp_free(part->marks[c]);
    }
    glorp_free(part);
}

} // namespace ch_mt
