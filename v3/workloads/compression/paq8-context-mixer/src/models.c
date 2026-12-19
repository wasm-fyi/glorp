#include "paq8.h"
#include <string.h>

static inline uint32_t hash_mix32(uint32_t h) {
    h ^= h >> 16;
    h *= 0x85EBCA6BU;
    h ^= h >> 13;
    h *= 0xC2B2AE35U;
    h ^= h >> 16;
    return h;
}

static inline void statemap_reset(StateMap *sm) {
    for (int i = 0; i < 256; i++) {
        sm->t[i] = 1U << 31; /* p = 0.5 (2048 << 20), count = 0 */
    }
    sm->last_state = 0;
}

static inline uint32_t statemap_predict(StateMap *sm, uint8_t st) {
    sm->last_state = st;
    uint32_t p = sm->t[st] >> 20;
    if (p < 1U) p = 1U;
    if (p > 4095U) p = 4095U;
    return p;
}

static inline void statemap_update(StateMap *sm, const PaqTables *tbl, uint32_t y) {
    uint32_t entry = sm->t[sm->last_state];
    uint32_t n = entry & 1023U;
    uint32_t p = entry >> 10; /* 22-bit probability */
    if (n < 1023U) n++;
    int32_t err = ((int32_t)y << 22) - (int32_t)p;
    int32_t delta = (int32_t)(((int64_t)err * (int64_t)tbl->dt[n]) >> 14);
    int32_t new_p = (int32_t)p + delta;
    if (new_p < 1024) new_p = 1024;
    if (new_p > ((4095 << 10) + 1023)) new_p = (4095 << 10) + 1023;
    sm->t[sm->last_state] = ((uint32_t)new_p << 10) | n;
}

/* 4-way set-associative ContextMap lookup & update */
static uint32_t cmap_predict(ContextMap *cm, uint32_t ctx_hash) {
    uint32_t h = hash_mix32(ctx_hash);
    uint32_t bidx = h & PAQ_CMAP_MASK;
    uint8_t tag = (uint8_t)((h >> 16) ^ (h >> 24));
    if (tag == 0) tag = 1;

    CMapBucket *b = &cm->buckets[bidx];
    uint8_t way = 0;
    uint8_t oldest_way = 0;
    uint8_t max_age = 0;
    bool found = false;

    for (uint8_t w = 0; w < PAQ_CMAP_WAYS; w++) {
        if (b->tag[w] == tag) {
            way = w;
            found = true;
            break;
        }
        if (b->tag[w] == 0) {
            oldest_way = w;
            max_age = 255;
        } else if (b->age[w] >= max_age) {
            max_age = b->age[w];
            oldest_way = w;
        }
    }

    if (!found) {
        way = oldest_way;
        b->tag[way] = tag;
        b->state[way] = 0;
        b->age[way] = 0;
    }

    for (uint8_t w = 0; w < PAQ_CMAP_WAYS; w++) {
        if (w == way) {
            b->age[w] = 0;
        } else if (b->age[w] < 250) {
            b->age[w]++;
        }
    }

    cm->last_bucket = bidx;
    cm->last_way = way;
    return statemap_predict(&cm->sm, b->state[way]);
}

static inline void cmap_update(ContextMap *cm, const PaqTables *tbl, uint32_t y) {
    statemap_update(&cm->sm, tbl, y);
    CMapBucket *b = &cm->buckets[cm->last_bucket];
    uint8_t st = b->state[cm->last_way];
    b->state[cm->last_way] = tbl->state_next[st][y];
}

static inline uint8_t classify_char(uint8_t c) {
    if (c >= 'a' && c <= 'z') return 1;
    if (c >= 'A' && c <= 'Z') return 2;
    if (c >= '0' && c <= '9') return 3;
    if (c == ' ' || c == '\t' || c == '\n' || c == '\r') return 4;
    if (c == '{' || c == '}' || c == '[' || c == ']' || c == '(' || c == ')') return 5;
    if (c == '"' || c == '\'' || c == ':' || c == ',' || c == ';') return 6;
    return (c < 128) ? 7 : 8;
}

bool paq_engine_alloc(Paq8Engine *e) {
    for (int i = 0; i < PAQ_NUM_ORDER_CTX; i++) {
        e->order_maps[i].buckets = (CMapBucket *)glorp_calloc(PAQ_CMAP_BUCKETS, sizeof(CMapBucket));
        if (!e->order_maps[i].buckets) return false;
    }
    for (int i = 0; i < PAQ_NUM_SPARSE_CTX; i++) {
        e->sparse_maps[i].buckets = (CMapBucket *)glorp_calloc(PAQ_CMAP_BUCKETS, sizeof(CMapBucket));
        if (!e->sparse_maps[i].buckets) return false;
    }
    e->match_mod.hash_head = (uint32_t *)glorp_calloc(PAQ_MATCH_HASH_SIZE, sizeof(uint32_t));
    e->record_mod.ctx_states = (uint8_t *)glorp_calloc(4096, sizeof(uint8_t));
    e->word_mod.ctx_states = (uint8_t *)glorp_calloc(8192, sizeof(uint8_t));
    e->indirect_mod.t1 = (uint8_t *)glorp_calloc(4096, sizeof(uint8_t));
    e->indirect_mod.t2 = (uint8_t *)glorp_calloc(4096, sizeof(uint8_t));
    if (!e->match_mod.hash_head || !e->record_mod.ctx_states ||
        !e->word_mod.ctx_states || !e->indirect_mod.t1 || !e->indirect_mod.t2) {
        return false;
    }
    paq_tables_init(&e->tables);
    return true;
}

void paq_engine_reset(Paq8Engine *e) {
    memset(e->history, 0, sizeof(e->history));
    e->pos = 0;
    e->c0 = 1;
    e->c4 = 0;
    e->c8_hi = 0;
    e->bpos = 0;
    e->total_bits_coded = 0;
    e->total_norm_bytes = 0;

    for (int i = 0; i < PAQ_NUM_ORDER_CTX; i++) {
        memset(e->order_maps[i].buckets, 0, PAQ_CMAP_BUCKETS * sizeof(CMapBucket));
        statemap_reset(&e->order_maps[i].sm);
    }
    for (int i = 0; i < PAQ_NUM_SPARSE_CTX; i++) {
        memset(e->sparse_maps[i].buckets, 0, PAQ_CMAP_BUCKETS * sizeof(CMapBucket));
        statemap_reset(&e->sparse_maps[i].sm);
    }

    e->run_stat.run_len = 0;
    e->run_stat.run_byte = 0;
    statemap_reset(&e->run_stat.sm_run);
    statemap_reset(&e->run_stat.sm_stat);
    memset(e->run_stat.stat_states, 0, sizeof(e->run_stat.stat_states));
    e->run_stat.last_stat_idx = 0;

    memset(e->match_mod.hash_head, 0, PAQ_MATCH_HASH_SIZE * sizeof(uint32_t));
    e->match_mod.match_pos = 0;
    e->match_mod.match_len = 0;
    e->match_mod.expected_byte = 0;
    e->match_mod.active = 0;
    statemap_reset(&e->match_mod.sm);

    e->record_mod.stride = 32;
    memset(e->record_mod.stride_hits, 0, sizeof(e->record_mod.stride_hits));
    memset(e->record_mod.last_pos_by_byte, 0, sizeof(e->record_mod.last_pos_by_byte));
    memset(e->record_mod.ctx_states, 0, 4096);
    statemap_reset(&e->record_mod.sm);
    e->record_mod.last_idx = 0;

    e->word_mod.word_hash = 2166136261U;
    e->word_mod.prev_word_hash = 0;
    e->word_mod.word_len = 0;
    e->word_mod.char_class = 0;
    memset(e->word_mod.ctx_states, 0, 8192);
    statemap_reset(&e->word_mod.sm);
    e->word_mod.last_idx = 0;

    memset(e->indirect_mod.t1, 0, 4096);
    memset(e->indirect_mod.t2, 0, 4096);
    statemap_reset(&e->indirect_mod.sm);
    e->indirect_mod.last_idx1 = 0;
    e->indirect_mod.last_idx2 = 0;

    paq_mixer_reset(&e->mixer);
}

static inline int8_t clamp_tx8(int16_t s) {
    int32_t q = s >> 4; /* [-2047..2047] -> [-128..127] */
    if (q < -127) q = -127;
    if (q > 127) q = 127;
    return (int8_t)q;
}

void paq_models_predict(Paq8Engine *e) {
    const uint32_t c0 = e->c0;
    const uint32_t c1 = e->c4 & 0xFFU;
    const uint32_t c2 = (e->c4 >> 8) & 0xFFU;
    const uint32_t c3 = (e->c4 >> 16) & 0xFFU;
    const uint32_t c4 = (e->c4 >> 24) & 0xFFU;
    const uint32_t c5 = e->c8_hi & 0xFFU;
    const uint32_t c6 = (e->c8_hi >> 8) & 0xFFU;
    const uint32_t bpos = e->bpos;

    uint32_t probs[PAQ_NUM_INPUTS];

    /* 0..5: Multi-order ContextMaps (Order 0, 1, 2, 3, 4, 6) */
    uint32_t h0 = c0 ^ 0x101U;
    uint32_t h1 = (c1 << 9) | c0;
    uint32_t h2 = ((c2 << 16) | (c1 << 8) | c0) ^ 0x20001U;
    uint32_t h3 = hash_mix32((c3 << 16) | (c2 << 8) | c1) ^ (c0 * 2654435761U);
    uint32_t h4 = hash_mix32(e->c4) ^ (c0 * 2246822519U);
    uint32_t h6 = hash_mix32(e->c4 ^ ((c6 << 16) | (c5 << 8))) ^ (c0 * 3266489917U);

    probs[0] = cmap_predict(&e->order_maps[0], h0);
    probs[1] = cmap_predict(&e->order_maps[1], h1);
    probs[2] = cmap_predict(&e->order_maps[2], h2);
    probs[3] = cmap_predict(&e->order_maps[3], h3);
    probs[4] = cmap_predict(&e->order_maps[4], h4);
    probs[5] = cmap_predict(&e->order_maps[5], h6);

    /* 6..8: Sparse ContextMaps */
    uint32_t hs0 = ((c4 << 16) | (c2 << 8) | c0) ^ 0x71A23U;
    uint32_t hs1 = ((c3 << 16) | (c1 << 8) | c0) ^ 0x93C45U;
    uint32_t hs2 = (((c3 & 0xF0U) << 12) | ((c2 & 0xF0U) << 8) | ((c1 & 0xF0U) << 4) | c0) ^ 0xB5E67U;

    probs[6] = cmap_predict(&e->sparse_maps[0], hs0);
    probs[7] = cmap_predict(&e->sparse_maps[1], hs1);
    probs[8] = cmap_predict(&e->sparse_maps[2], hs2);

    /* 9: Stationary partial-byte predictor */
    uint16_t sidx = (uint16_t)((c0 & 0xFFU) | ((c1 & 1U) << 8));
    e->run_stat.last_stat_idx = sidx;
    probs[9] = statemap_predict(&e->run_stat.sm_stat, e->run_stat.stat_states[sidx]);

    /* 10: RunContextModel */
    {
        uint32_t rlen = e->run_stat.run_len;
        uint8_t rbyte = e->run_stat.run_byte;
        uint32_t expected_bit = (rbyte >> (7U - bpos)) & 1U;
        uint32_t prefix_ok = ((rbyte >> (8U - bpos)) == (c0 & ((1U << bpos) - 1U))) ? 1U : 0U;
        uint32_t rb = (rlen > 15U) ? 15U : rlen;
        uint8_t rstate = (uint8_t)((rb << 4) | (prefix_ok << 3) | (expected_bit << 2) | (bpos >> 1));
        uint32_t p_sm = statemap_predict(&e->run_stat.sm_run, rstate);
        if (prefix_ok && rlen >= 2U) {
            /* Analytical run confidence blended with StateMap */
            uint32_t boost = (rlen > 32U) ? 32U : rlen;
            uint32_t p_ana = expected_bit ? (2048U + boost * 56U) : (2048U - boost * 56U);
            probs[10] = (p_sm + p_ana) >> 1;
        } else {
            probs[10] = p_sm;
        }
    }

    /* 11..12: MatchModel (Exact stretched confidence + StateMap Delta) */
    {
        MatchModel *mm = &e->match_mod;
        uint32_t p_exact = 2048U;
        uint8_t mstate = (uint8_t)(bpos << 4);
        if (mm->active && mm->match_len > 0U) {
            uint32_t exp_b = mm->expected_byte;
            uint32_t prefix_mask = (1U << bpos) - 1U;
            if (((exp_b >> (8U - bpos)) & prefix_mask) == (c0 & prefix_mask)) {
                uint32_t mbit = (exp_b >> (7U - bpos)) & 1U;
                uint32_t mlen = mm->match_len;
                uint32_t strength = (mlen > 64U) ? 64U : mlen;
                int32_t d = (int32_t)(280 + strength * 22U);
                p_exact = paq_squash(&e->tables, mbit ? d : -d);
                uint32_t lb = (mlen >= 16U) ? 3U : (mlen >= 6U ? 2U : 1U);
                mstate = (uint8_t)((lb << 5) | (mbit << 4) | bpos);
            } else {
                mm->active = 0;
            }
        }
        probs[11] = p_exact;
        probs[12] = statemap_predict(&mm->sm, mstate);
    }

    /* 13: RecordModel (periodic stride column context) */
    {
        RecordModel *rm = &e->record_mod;
        uint32_t st = rm->stride;
        uint8_t prev_row = (e->pos >= st) ? e->history[(e->pos - st) & PAQ_HIST_MASK] : 0;
        uint32_t col = e->pos % st;
        uint32_t ridx = ((prev_row ^ (col * 37U)) << 4) ^ (c0 * 17U);
        ridx &= 4095U;
        rm->last_idx = ridx;
        probs[13] = statemap_predict(&rm->sm, rm->ctx_states[ridx]);
    }

    /* 14: WordModel (ASCII word stem + character class) */
    {
        WordModel *wm = &e->word_mod;
        uint32_t widx = (wm->word_hash ^ (wm->prev_word_hash >> 5) ^ ((uint32_t)wm->char_class << 9) ^ (c0 * 29U)) & 8191U;
        wm->last_idx = widx;
        probs[14] = statemap_predict(&wm->sm, wm->ctx_states[widx]);
    }

    /* 15: IndirectModel (2-level state history) */
    {
        IndirectModel *im = &e->indirect_mod;
        uint32_t idx1 = (((c2 & 0x0FU) << 8) | c1) & 4095U;
        uint8_t hist_st = im->t1[idx1];
        uint32_t idx2 = (((uint32_t)hist_st << 4) ^ (c0 * 13U)) & 4095U;
        im->last_idx1 = idx1;
        im->last_idx2 = idx2;
        probs[15] = statemap_predict(&im->sm, im->t2[idx2]);
    }

    /* Stretch all 16 probabilities into log-odds space for Relaxed-SIMD neural mixing */
    for (int i = 0; i < PAQ_NUM_INPUTS; i++) {
        int16_t s = paq_stretch(&e->tables, probs[i]);
        e->pred_tx[i] = s;
        e->pred_tx8[i] = clamp_tx8(s);
    }
}

void paq_models_update_bit(Paq8Engine *e, uint32_t y) {
    const PaqTables *tbl = &e->tables;

    for (int i = 0; i < PAQ_NUM_ORDER_CTX; i++) {
        cmap_update(&e->order_maps[i], tbl, y);
    }
    for (int i = 0; i < PAQ_NUM_SPARSE_CTX; i++) {
        cmap_update(&e->sparse_maps[i], tbl, y);
    }

    /* Update stationary & run models */
    statemap_update(&e->run_stat.sm_stat, tbl, y);
    e->run_stat.stat_states[e->run_stat.last_stat_idx] =
        tbl->state_next[e->run_stat.stat_states[e->run_stat.last_stat_idx]][y];
    statemap_update(&e->run_stat.sm_run, tbl, y);

    /* Update MatchModel */
    statemap_update(&e->match_mod.sm, tbl, y);

    /* Update RecordModel */
    statemap_update(&e->record_mod.sm, tbl, y);
    uint8_t rst = e->record_mod.ctx_states[e->record_mod.last_idx];
    e->record_mod.ctx_states[e->record_mod.last_idx] = tbl->state_next[rst][y];

    /* Update WordModel */
    statemap_update(&e->word_mod.sm, tbl, y);
    uint8_t wst = e->word_mod.ctx_states[e->word_mod.last_idx];
    e->word_mod.ctx_states[e->word_mod.last_idx] = tbl->state_next[wst][y];

    /* Update IndirectModel */
    statemap_update(&e->indirect_mod.sm, tbl, y);
    uint8_t ist = e->indirect_mod.t2[e->indirect_mod.last_idx2];
    e->indirect_mod.t2[e->indirect_mod.last_idx2] = tbl->state_next[ist][y];
    e->indirect_mod.t1[e->indirect_mod.last_idx1] =
        (uint8_t)(((e->indirect_mod.t1[e->indirect_mod.last_idx1] << 1) | (uint8_t)y) & 0xFFU);

    /* Advance bit position and partial byte */
    e->c0 = (e->c0 << 1) | y;
    e->bpos++;
    e->total_bits_coded++;
}

void paq_models_finish_byte(Paq8Engine *e, uint8_t byte_val) {
    /* Update sliding history ring */
    uint32_t cur_pos = e->pos;
    e->history[cur_pos & PAQ_HIST_MASK] = byte_val;

    /* Update RunModel */
    if (cur_pos > 0 && byte_val == e->run_stat.run_byte) {
        if (e->run_stat.run_len < 255U) e->run_stat.run_len++;
    } else {
        e->run_stat.run_byte = byte_val;
        e->run_stat.run_len = 1U;
    }

    /* Update WordModel */
    uint8_t cls = classify_char(byte_val);
    if (cls == 1 || cls == 2 || cls == 3 || byte_val == '_') {
        uint8_t lower = (byte_val >= 'A' && byte_val <= 'Z') ? (uint8_t)(byte_val + 32) : byte_val;
        e->word_mod.word_hash = (e->word_mod.word_hash ^ lower) * 16777619U;
        if (e->word_mod.word_len < 64U) e->word_mod.word_len++;
    } else {
        if (e->word_mod.word_len > 0U) {
            e->word_mod.prev_word_hash = e->word_mod.word_hash;
            e->word_mod.word_hash = 2166136261U;
            e->word_mod.word_len = 0U;
        }
    }
    e->word_mod.char_class = cls;

    /* Update RecordModel stride detector */
    static const uint32_t kCandidateStrides[8] = { 4, 8, 12, 16, 24, 32, 48, 64 };
    uint32_t prev_p = e->record_mod.last_pos_by_byte[byte_val];
    if (cur_pos > prev_p && prev_p > 0U) {
        uint32_t diff = cur_pos - prev_p;
        for (int s = 0; s < 8; s++) {
            if (diff == kCandidateStrides[s]) {
                e->record_mod.stride_hits[s]++;
                if (e->record_mod.stride_hits[s] > 8U) {
                    /* Select highest-scoring periodic stride */
                    uint32_t best_s = 0;
                    for (int k = 1; k < 8; k++) {
                        if (e->record_mod.stride_hits[k] > e->record_mod.stride_hits[best_s]) {
                            best_s = (uint32_t)k;
                        }
                    }
                    e->record_mod.stride = kCandidateStrides[best_s];
                }
                break;
            }
        }
    }
    e->record_mod.last_pos_by_byte[byte_val] = cur_pos;

    /* Shift c8_hi / c4 history registers */
    e->c8_hi = (e->c8_hi << 8) | (e->c4 >> 24);
    e->c4 = (e->c4 << 8) | (uint32_t)byte_val;
    e->pos = cur_pos + 1U;
    e->c0 = 1U;
    e->bpos = 0U;

    /* Update MatchModel for next byte */
    MatchModel *mm = &e->match_mod;
    if (mm->active && mm->match_len > 0U) {
        mm->match_pos++;
        if (mm->match_pos < e->pos && (e->pos - mm->match_pos) < PAQ_HIST_SIZE - 4U) {
            if (mm->match_len < 255U) mm->match_len++;
            mm->expected_byte = e->history[mm->match_pos & PAQ_HIST_MASK];
        } else {
            mm->active = 0;
            mm->match_len = 0;
        }
    }

    /* Probe 4-byte suffix hash to start a new match if not active */
    if (e->pos >= 4U) {
        uint32_t h = hash_mix32(e->c4) & PAQ_MATCH_HASH_MASK;
        uint32_t cand = mm->hash_head[h];
        mm->hash_head[h] = e->pos;
        if (!mm->active && cand >= 4U && cand < e->pos && (e->pos - cand) < PAQ_HIST_SIZE - 8U) {
            /* Verify 4-byte suffix match */
            uint32_t c_pos = cand;
            if (e->history[(c_pos - 1U) & PAQ_HIST_MASK] == e->history[(e->pos - 1U) & PAQ_HIST_MASK] &&
                e->history[(c_pos - 2U) & PAQ_HIST_MASK] == e->history[(e->pos - 2U) & PAQ_HIST_MASK] &&
                e->history[(c_pos - 3U) & PAQ_HIST_MASK] == e->history[(e->pos - 3U) & PAQ_HIST_MASK] &&
                e->history[(c_pos - 4U) & PAQ_HIST_MASK] == e->history[(e->pos - 4U) & PAQ_HIST_MASK]) {
                mm->match_pos = c_pos;
                mm->match_len = 4U;
                mm->expected_byte = e->history[c_pos & PAQ_HIST_MASK];
                mm->active = 1U;
            }
        }
    }
}
