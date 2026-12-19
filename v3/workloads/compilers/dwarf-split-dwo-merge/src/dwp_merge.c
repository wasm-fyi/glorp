#include "dwp_merge.h"
#include "glorp_shim.h"
#include "xxhash.h"

static uint32_t next_pow2_u32(uint32_t v) {
    uint32_t p = 1u;
    while (p < v) p <<= 1;
    return p;
}

static void build_dwp_index(DwpIndex *idx, uint32_t unit_count,
                            const uint64_t *unit_sigs,
                            const uint32_t *unit_offsets,
                            const uint32_t *unit_sizes) {
    idx->version = 5u;
    idx->padding = 0u;
    idx->section_count = DWP_NUM_COLS;
    idx->unit_count = unit_count;
    idx->slot_count = next_pow2_u32(unit_count * 2u + 1u);

    idx->signatures = (uint64_t *)glorp_calloc(idx->slot_count, sizeof(uint64_t));
    idx->indices = (uint32_t *)glorp_calloc(idx->slot_count, sizeof(uint32_t));
    idx->col_ids = (uint32_t *)glorp_calloc(DWP_NUM_COLS, sizeof(uint32_t));
    idx->offsets = (uint32_t *)glorp_calloc(unit_count * DWP_NUM_COLS, sizeof(uint32_t));
    idx->sizes = (uint32_t *)glorp_calloc(unit_count * DWP_NUM_COLS, sizeof(uint32_t));

    /* DWARF5 DW_SECT_* column IDs: INFO=1, ABBREV=3, LINE=4, STR_OFFSETS=6, TYPES=2 */
    idx->col_ids[DWP_SEC_INFO] = 1u;
    idx->col_ids[DWP_SEC_TYPES] = 2u;
    idx->col_ids[DWP_SEC_ABBREV] = 3u;
    idx->col_ids[DWP_SEC_STR_OFFSETS] = 6u;
    idx->col_ids[DWP_SEC_LINE] = 4u;

    uint32_t mask = idx->slot_count - 1u;
    for (uint32_t u = 0; u < unit_count; u++) {
        uint64_t sig = unit_sigs[u];
        uint32_t slot = (uint32_t)sig & mask;
        uint32_t step = (uint32_t)((sig >> 32) & mask) | 1u;
        while (idx->indices[slot] != 0u) {
            slot = (slot + step) & mask;
        }
        idx->signatures[slot] = sig;
        idx->indices[slot] = u + 1u; /* 1-based row index */

        for (uint32_t c = 0; c < DWP_NUM_COLS; c++) {
            idx->offsets[u * DWP_NUM_COLS + c] = unit_offsets[u * DWP_NUM_COLS + c];
            idx->sizes[u * DWP_NUM_COLS + c] = unit_sizes[u * DWP_NUM_COLS + c];
        }
    }
}

static uint32_t lookup_dwp_index(const DwpIndex *idx, uint64_t sig) {
    uint32_t mask = idx->slot_count - 1u;
    uint32_t slot = (uint32_t)sig & mask;
    uint32_t step = (uint32_t)((sig >> 32) & mask) | 1u;
    for (uint32_t probe = 0; probe < idx->slot_count; probe++) {
        uint32_t row = idx->indices[slot];
        if (row == 0u) return 0u;
        if (idx->signatures[slot] == sig) return row;
        slot = (slot + step) & mask;
    }
    return 0u;
}

uint32_t run_dwarf_dwp_merge(void) {
    enum { N_CUS = 12, TU_HT_SIZE = 128 };
    DwoUnitInput *cus = (DwoUnitInput *)glorp_calloc(N_CUS, sizeof(DwoUnitInput));
    TuDedupSlot *tu_ht = (TuDedupSlot *)glorp_calloc(TU_HT_SIZE, sizeof(TuDedupSlot));

    /* Shared canonical type signatures across C++/.dwo compilation units (e.g. std::vector, std::string) */
    uint64_t shared_sigs[10];
    uint64_t rng = 0x44574F354D455247ULL;
    for (uint32_t i = 0; i < 10u; i++) {
        shared_sigs[i] = glorp_splitmix64(&rng) | 1ULL;
    }

    uint32_t sec_cursors[DWP_NUM_COLS] = {0};
    uint64_t cu_sigs[N_CUS];
    uint32_t cu_offs[N_CUS * DWP_NUM_COLS] = {0};
    uint32_t cu_szs[N_CUS * DWP_NUM_COLS] = {0};

    uint32_t total_input_tus = 0u;
    uint32_t unique_tus = 0u;
    uint32_t dedup_saved_bytes = 0u;

    uint8_t *merged_types_buf = (uint8_t *)glorp_calloc(4096u, 1u);
    uint32_t merged_types_len = 0u;

    for (uint32_t c = 0; c < N_CUS; c++) {
        DwoUnitInput *cu = &cus[c];
        cu->dwo_id = glorp_splitmix64(&rng) | 1ULL;
        cu_sigs[c] = cu->dwo_id;

        uint32_t info_sz = 256u + (c * 37u);
        uint32_t abbrev_sz = 96u + (c * 13u);
        uint32_t str_sz = 128u + (c * 19u);
        uint32_t line_sz = 160u + (c * 23u);

        cu_offs[c * DWP_NUM_COLS + DWP_SEC_INFO] = sec_cursors[DWP_SEC_INFO];
        cu_szs[c * DWP_NUM_COLS + DWP_SEC_INFO] = info_sz;
        sec_cursors[DWP_SEC_INFO] += info_sz;

        cu_offs[c * DWP_NUM_COLS + DWP_SEC_ABBREV] = sec_cursors[DWP_SEC_ABBREV];
        cu_szs[c * DWP_NUM_COLS + DWP_SEC_ABBREV] = abbrev_sz;
        sec_cursors[DWP_SEC_ABBREV] += abbrev_sz;

        cu_offs[c * DWP_NUM_COLS + DWP_SEC_STR_OFFSETS] = sec_cursors[DWP_SEC_STR_OFFSETS];
        cu_szs[c * DWP_NUM_COLS + DWP_SEC_STR_OFFSETS] = str_sz;
        sec_cursors[DWP_SEC_STR_OFFSETS] += str_sz;

        cu_offs[c * DWP_NUM_COLS + DWP_SEC_LINE] = sec_cursors[DWP_SEC_LINE];
        cu_szs[c * DWP_NUM_COLS + DWP_SEC_LINE] = line_sz;
        sec_cursors[DWP_SEC_LINE] += line_sz;

        cu->n_tus = 5u;
        for (uint32_t t = 0; t < cu->n_tus; t++) {
            total_input_tus++;
            DwoTypeUnit *tu = &cu->tus[t];
            /* Mix shared cross-CU signatures (70%) and CU-unique signatures (30%) */
            uint64_t sig = (t < 3u) ? shared_sigs[(c + t * 2u) % 10u] : (glorp_splitmix64(&rng) | 1ULL);
            tu->type_sig = sig;
            tu->type_offset = 24u + (t * 4u);
            tu->length = 48u + (uint32_t)((sig & 7u) * 8u);
            for (uint32_t b = 0; b < 24u; b++) {
                tu->payload[b] = (uint8_t)((sig >> ((b & 7u) * 8u)) ^ (b * 11u));
            }

            /* 64-bit open-addressed type-signature deduplication table */
            uint32_t ht_mask = TU_HT_SIZE - 1u;
            uint32_t slot = (uint32_t)sig & ht_mask;
            uint32_t step = (uint32_t)((sig >> 32) & ht_mask) | 1u;
            while (tu_ht[slot].occupied && tu_ht[slot].sig != sig) {
                slot = (slot + step) & ht_mask;
            }
            if (!tu_ht[slot].occupied) {
                tu_ht[slot].occupied = 1u;
                tu_ht[slot].sig = sig;
                tu_ht[slot].merged_offset = merged_types_len;
                tu_ht[slot].length = tu->length;
                tu_ht[slot].type_offset = tu->type_offset;
                tu_ht[slot].ref_count = 1u;
                tu_ht[slot].abbrev_off = cu_offs[c * DWP_NUM_COLS + DWP_SEC_ABBREV];
                tu_ht[slot].abbrev_sz = abbrev_sz;

                if (merged_types_len + 24u <= 4096u) {
                    for (uint32_t b = 0; b < 24u; b++) {
                        merged_types_buf[merged_types_len + b] = tu->payload[b];
                    }
                }
                merged_types_len += tu->length;
                unique_tus++;
            } else {
                tu_ht[slot].ref_count++;
                dedup_saved_bytes += tu->length;
            }
        }
    }

    /* Collect deduplicated TUs for .debug_tu_index */
    uint64_t *tu_sigs = (uint64_t *)glorp_calloc(unique_tus, sizeof(uint64_t));
    uint32_t *tu_offs = (uint32_t *)glorp_calloc(unique_tus * DWP_NUM_COLS, sizeof(uint32_t));
    uint32_t *tu_szs = (uint32_t *)glorp_calloc(unique_tus * DWP_NUM_COLS, sizeof(uint32_t));
    uint32_t k = 0u;
    for (uint32_t s = 0; s < TU_HT_SIZE; s++) {
        if (!tu_ht[s].occupied) continue;
        tu_sigs[k] = tu_ht[s].sig;
        tu_offs[k * DWP_NUM_COLS + DWP_SEC_TYPES] = tu_ht[s].merged_offset;
        tu_szs[k * DWP_NUM_COLS + DWP_SEC_TYPES] = tu_ht[s].length;
        tu_offs[k * DWP_NUM_COLS + DWP_SEC_ABBREV] = tu_ht[s].abbrev_off;
        tu_szs[k * DWP_NUM_COLS + DWP_SEC_ABBREV] = tu_ht[s].abbrev_sz;
        k++;
    }

    DwpIndex cu_index = {0};
    DwpIndex tu_index = {0};
    build_dwp_index(&cu_index, N_CUS, cu_sigs, cu_offs, cu_szs);
    build_dwp_index(&tu_index, unique_tus, tu_sigs, tu_offs, tu_szs);

    uint32_t verified_hits = 0u;
    for (uint32_t i = 0; i < N_CUS; i++) {
        if (lookup_dwp_index(&cu_index, cu_sigs[i]) == i + 1u) verified_hits++;
    }
    for (uint32_t i = 0; i < unique_tus; i++) {
        if (lookup_dwp_index(&tu_index, tu_sigs[i]) == i + 1u) verified_hits++;
    }

    uint32_t h = XXH32(merged_types_buf, merged_types_len <= 4096u ? merged_types_len : 4096u, 0x44575035u);
    h = XXH32(cu_index.offsets, N_CUS * DWP_NUM_COLS * sizeof(uint32_t), h);
    h = XXH32(tu_index.offsets, unique_tus * DWP_NUM_COLS * sizeof(uint32_t), h);
    h ^= ec_dwp_layout_magic();
    h ^= (total_input_tus << 20) ^ (unique_tus << 12) ^ dedup_saved_bytes ^ (verified_hits * 2654435761u);
    return h;
}
