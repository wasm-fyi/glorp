#include "index.h"
#include "xxhash.h"
#include "lz4.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

typedef struct {
    uint32_t doc_id;
    uint16_t tf;
    float    impact;
} RawPosting;

uint32_t simd_find_doc_ge(const uint32_t *docs, uint32_t count, uint32_t start_pos, uint32_t target) {
    v128_t vtarget = wasm_u32x4_splat(target);
    uint32_t i = start_pos;
    while (i + 4u <= count) {
        v128_t v = wasm_v128_load(docs + i);
        v128_t lt = wasm_u32x4_lt(v, vtarget);
        uint32_t mask = (uint32_t)wasm_i32x4_bitmask(lt);
        if (mask != 0xFu) {
            uint32_t ge_mask = (~mask) & 0xFu;
            return i + (uint32_t)__builtin_ctz(ge_mask);
        }
        i += 4u;
    }
    while (i < count && docs[i] < target) {
        i++;
    }
    return i;
}

float simd_max_f32(const float *vals, uint32_t count) {
    v128_t vmax = wasm_f32x4_splat(0.0f);
    uint32_t i = 0;
    while (i + 4u <= count) {
        v128_t v = wasm_v128_load(vals + i);
        vmax = wasm_f32x4_pmax(vmax, v);
        i += 4u;
    }
    float m0 = wasm_f32x4_extract_lane(vmax, 0);
    float m1 = wasm_f32x4_extract_lane(vmax, 1);
    float m2 = wasm_f32x4_extract_lane(vmax, 2);
    float m3 = wasm_f32x4_extract_lane(vmax, 3);
    float m = (m0 > m1) ? m0 : m1;
    if (m2 > m) m = m2;
    if (m3 > m) m = m3;
    while (i < count) {
        if (vals[i] > m) m = vals[i];
        i++;
    }
    return m;
}

static uint32_t xorshift32(uint32_t *s) {
    uint32_t x = *s;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *s = x;
    return x;
}

static inline float bm25_impact(float idf, uint16_t tf, uint16_t doc_len, float avg_dl) {
    const float k1 = 1.2f;
    const float b = 0.75f;
    float norm = 1.0f - b + b * ((float)doc_len / avg_dl);
    float ftf = (float)tf;
    return idf * ((ftf * (k1 + 1.0f)) / (ftf + k1 * norm));
}

InvertedIndex *build_synthetic_index(uint32_t seed) {
    InvertedIndex *idx = (InvertedIndex *)glorp_calloc(1, sizeof(InvertedIndex));
    idx->num_docs = NUM_DOCS;
    idx->num_terms = NUM_TERMS;
    idx->doc_lens = (uint16_t *)glorp_malloc(NUM_DOCS * sizeof(uint16_t));
    idx->lists = (PostingList *)glorp_calloc(NUM_TERMS, sizeof(PostingList));

    uint32_t rng = seed;
    uint32_t total_len = 0;
    for (uint32_t d = 0; d < NUM_DOCS; d++) {
        uint16_t dl = (uint16_t)(24u + (xorshift32(&rng) % 180u));
        idx->doc_lens[d] = dl;
        total_len += dl;
    }
    idx->avg_doc_len = (float)total_len / (float)NUM_DOCS;

    RawPosting *scratch = (RawPosting *)glorp_malloc(NUM_DOCS * sizeof(RawPosting));
    void *lz4_state = glorp_malloc((size_t)LZ4_sizeofState());
    uint8_t raw_block[BLOCK_SIZE * 8u];
    uint8_t comp_tmp[LZ4_COMPRESSBOUND(BLOCK_SIZE * 8u)];

    for (uint32_t t = 0; t < NUM_TERMS; t++) {
        char term_name[32];
        for (int k = 0; k < 32; k++) term_name[k] = 0;
        term_name[0] = 't';
        term_name[1] = 'e';
        term_name[2] = 'r';
        term_name[3] = 'm';
        term_name[4] = '_';
        term_name[5] = (char)('0' + (t / 100u) % 10u);
        term_name[6] = (char)('0' + (t / 10u) % 10u);
        term_name[7] = (char)('0' + (t % 10u));
        idx->lists[t].term_hash = XXH64(term_name, 8, 0x9E3779B97F4A7C15ULL);

        /* Zipfian document frequency: head terms appear frequently, tail terms sparsely */
        uint32_t stride = 2u + (t * t) / 140u;
        if (stride > 80u) stride = 80u;
        uint32_t df = 0;
        uint32_t doc = xorshift32(&rng) % stride;
        while (doc < NUM_DOCS) {
            uint32_t r = xorshift32(&rng);
            uint16_t tf = (uint16_t)(1u + ((r & 31u) == 0u ? (1u + (r >> 8) % 9u) : (r % 3u)));
            scratch[df].doc_id = doc;
            scratch[df].tf = tf;
            scratch[df].impact = 0.0f;
            df++;
            uint32_t step = 1u + (xorshift32(&rng) % (stride * 2u - 1u));
            doc += step;
        }
        if (df == 0) {
            scratch[0].doc_id = t % NUM_DOCS;
            scratch[0].tf = 1u;
            df = 1u;
        }

        float idf = logf(1.0f + ((float)NUM_DOCS - (float)df + 0.5f) / ((float)df + 0.5f));
        idx->lists[t].doc_freq = df;
        idx->lists[t].idf = idf;

        float list_max = 0.0f;
        for (uint32_t i = 0; i < df; i++) {
            float sc = bm25_impact(idf, scratch[i].tf, idx->doc_lens[scratch[i].doc_id], idx->avg_doc_len);
            scratch[i].impact = sc;
            if (sc > list_max) list_max = sc;
        }
        idx->lists[t].max_score = list_max;

        uint32_t nblocks = (df + BLOCK_SIZE - 1u) / BLOCK_SIZE;
        idx->lists[t].num_blocks = nblocks;
        idx->lists[t].blocks = (SkipBlock *)glorp_malloc(nblocks * sizeof(SkipBlock));

        for (uint32_t b = 0; b < nblocks; b++) {
            uint32_t start = b * BLOCK_SIZE;
            uint32_t cnt = df - start;
            if (cnt > BLOCK_SIZE) cnt = BLOCK_SIZE;

            float blk_impacts[BLOCK_SIZE];
            uint32_t *out_docs = (uint32_t *)raw_block;
            float *out_imps = (float *)(raw_block + cnt * 4u);
            for (uint32_t j = 0; j < cnt; j++) {
                out_docs[j] = scratch[start + j].doc_id;
                out_imps[j] = scratch[start + j].impact;
                blk_impacts[j] = scratch[start + j].impact;
            }
            uint32_t raw_bytes = cnt * 8u;
            int comp_sz = LZ4_compress_fast_extState(lz4_state, (const char *)raw_block, (char *)comp_tmp, (int)raw_bytes, (int)sizeof(comp_tmp), 1);
            if (comp_sz <= 0) {
                return NULL;
            }
            SkipBlock *sb = &idx->lists[t].blocks[b];
            sb->max_doc_id = scratch[start + cnt - 1u].doc_id;
            sb->count = cnt;
            sb->max_impact = simd_max_f32(blk_impacts, cnt);
            sb->comp_bytes = (uint32_t)comp_sz;
            sb->comp_data = (uint8_t *)glorp_malloc((size_t)comp_sz);
            memcpy(sb->comp_data, comp_tmp, (size_t)comp_sz);
        }
    }

    glorp_free(lz4_state);
    glorp_free(scratch);
    return idx;
}

uint32_t lookup_term_by_hash(const InvertedIndex *idx, uint64_t h) {
    for (uint32_t t = 0; t < idx->num_terms; t++) {
        if (idx->lists[t].term_hash == h) return t;
    }
    return 0xFFFFFFFFu;
}
