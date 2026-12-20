#include "lzfse.h"

void fse_normalize_freq(const uint32_t *counts, uint32_t num_syms, uint16_t *norm_out) {
    uint32_t total = 0;
    uint32_t active = 0;
    uint32_t max_sym = 0;
    uint32_t max_cnt = 0;

    memset(norm_out, 0, num_syms * sizeof(uint16_t));
    for (uint32_t s = 0; s < num_syms; s++) {
        if (counts[s] > 0) {
            total += counts[s];
            active++;
            if (counts[s] > max_cnt) {
                max_cnt = counts[s];
                max_sym = s;
            }
        }
    }
    if (active == 0) {
        norm_out[0] = (uint16_t)FSE_TAB_SIZE;
        return;
    }

    uint32_t assigned = 0;
    for (uint32_t s = 0; s < num_syms; s++) {
        if (counts[s] > 0) {
            uint32_t f = (counts[s] * FSE_TAB_SIZE) / total;
            if (f == 0) f = 1u;
            norm_out[s] = (uint16_t)f;
            assigned += f;
        }
    }

    if (assigned < FSE_TAB_SIZE) {
        norm_out[max_sym] += (uint16_t)(FSE_TAB_SIZE - assigned);
    } else if (assigned > FSE_TAB_SIZE) {
        uint32_t excess = assigned - FSE_TAB_SIZE;
        while (excess > 0) {
            uint32_t best_s = max_sym;
            uint16_t best_f = norm_out[max_sym];
            for (uint32_t s = 0; s < num_syms; s++) {
                if (norm_out[s] > best_f) {
                    best_f = norm_out[s];
                    best_s = s;
                }
            }
            if (norm_out[best_s] <= 1u) break;
            uint32_t take = norm_out[best_s] - 1u;
            if (take > excess) take = excess;
            norm_out[best_s] -= (uint16_t)take;
            excess -= take;
        }
    }
}

void fse_build_table(FseTable *tbl, const uint16_t *norm_freq, uint32_t num_syms) {
    tbl->num_syms = num_syms;
    memcpy(tbl->norm_freq, norm_freq, num_syms * sizeof(uint16_t));

    uint16_t sym_spread[FSE_TAB_SIZE];
    uint32_t step = (FSE_TAB_SIZE >> 1) + (FSE_TAB_SIZE >> 3) + 3u;
    uint32_t mask = FSE_TAB_SIZE - 1u;
    uint32_t pos = 0;

    for (uint32_t s = 0; s < num_syms; s++) {
        uint16_t f = norm_freq[s];
        for (uint16_t k = 0; k < f; k++) {
            sym_spread[pos] = (uint16_t)s;
            pos = (pos + step) & mask;
        }
    }

    uint16_t occ[FSE_MAX_SYMS];
    uint32_t acc = 0;
    for (uint32_t s = 0; s < num_syms; s++) {
        tbl->cum_freq[s] = (uint16_t)acc;
        occ[s] = norm_freq[s];
        acc += norm_freq[s];
    }
    tbl->cum_freq[num_syms] = (uint16_t)acc;

    uint16_t cur_occ[FSE_MAX_SYMS];
    memcpy(cur_occ, tbl->cum_freq, num_syms * sizeof(uint16_t));

    for (uint32_t u = 0; u < FSE_TAB_SIZE; u++) {
        uint16_t s = sym_spread[u];
        tbl->state_table[cur_occ[s]++] = (uint16_t)(FSE_TAB_SIZE + u);

        uint16_t next_st = occ[s]++;
        uint8_t nb = 0;
        uint32_t v = next_st;
        while ((v << nb) < FSE_TAB_SIZE) {
            nb++;
        }
        tbl->dec[u].symbol = s;
        tbl->dec[u].nbits = nb;
        tbl->dec[u].new_state_base = (uint16_t)((next_st << nb) - FSE_TAB_SIZE);
    }
}

void bitstack_init(BitStack *bs, uint32_t cap) {
    bs->bits = (uint8_t *)glorp_malloc(cap);
    bs->len = 0;
    bs->cap = cap;
}

void bitstack_push_bits(BitStack *bs, uint32_t val, uint32_t nbits) {
    for (int32_t i = (int32_t)nbits - 1; i >= 0; i--) {
        if (bs->len < bs->cap) {
            bs->bits[bs->len++] = (uint8_t)((val >> i) & 1u);
        }
    }
}

uint32_t bitstack_pack_lsb(const BitStack *bs, uint8_t *out) {
    uint32_t byte_pos = 0;
    uint8_t cur = 0;
    uint32_t bpos = 0;
    for (int32_t i = (int32_t)bs->len - 1; i >= 0; i--) {
        cur |= (uint8_t)(bs->bits[i] << bpos);
        bpos++;
        if (bpos == 8u) {
            out[byte_pos++] = cur;
            cur = 0;
            bpos = 0;
        }
    }
    if (bpos > 0u) {
        out[byte_pos++] = cur;
    }
    return byte_pos;
}

uint32_t fse_read_bits(FseBitReader *br, uint32_t nbits) {
    if (nbits == 0u) return 0u;
    fse_hint_refill_lsb(br);
    uint32_t val = (uint32_t)(br->accum & ((1ULL << nbits) - 1ULL));
    br->accum >>= nbits;
    br->nbits -= nbits;
    return val;
}

static inline uint16_t fse_encode_sym(const FseTable *tbl, BitStack *bs, uint16_t state, uint8_t sym) {
    uint16_t freq = tbl->norm_freq[sym];
    uint16_t s_cur = state;
    uint32_t nb = 0;
    while ((s_cur >> nb) >= (uint32_t)(2u * freq)) {
        nb++;
    }
    if (nb > 0u) {
        bitstack_push_bits(bs, s_cur & ((1u << nb) - 1u), nb);
    }
    uint32_t sub = (s_cur >> nb) - freq;
    return tbl->state_table[tbl->cum_freq[sym] + sub];
}

static inline uint8_t fse_decode_sym(const FseTable *tbl, FseBitReader *br, uint16_t *state) {
    FseDecEntry e = tbl->dec[*state];
    uint32_t add = fse_read_bits(br, e.nbits);
    *state = (uint16_t)(e.new_state_base + add);
    return (uint8_t)e.symbol;
}

static inline void write_u32_le(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
    p[2] = (uint8_t)((v >> 16) & 0xFFu);
    p[3] = (uint8_t)((v >> 24) & 0xFFu);
}

static inline uint32_t read_u32_le(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static inline void write_u16_le(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
}

static inline uint16_t read_u16_le(const uint8_t *p) {
    return (uint16_t)((uint16_t)p[0] | ((uint16_t)p[1] << 8));
}

uint32_t fse_encode_literals_4way(const uint8_t *lits, uint32_t n_lits, uint8_t *out) {
    uint32_t counts[256];
    memset(counts, 0, sizeof(counts));
    for (uint32_t i = 0; i < n_lits; i++) counts[lits[i]]++;

    uint16_t norm[256];
    fse_normalize_freq(counts, 256u, norm);
    FseTable tbl;
    fse_build_table(&tbl, norm, 256u);

    /* Store normalized frequencies compactly: count of active + (sym, u16 freq) */
    uint32_t pos = 0;
    uint16_t active = 0;
    for (uint32_t s = 0; s < 256u; s++) {
        if (norm[s] > 0u) active++;
    }
    write_u16_le(out + pos, active);
    pos += 2u;
    for (uint32_t s = 0; s < 256u; s++) {
        if (norm[s] > 0u) {
            out[pos++] = (uint8_t)s;
            write_u16_le(out + pos, norm[s]);
            pos += 2u;
        }
    }

    uint16_t st[4] = { (uint16_t)FSE_TAB_SIZE, (uint16_t)FSE_TAB_SIZE, (uint16_t)FSE_TAB_SIZE, (uint16_t)FSE_TAB_SIZE };
    BitStack bs;
    bitstack_init(&bs, n_lits * 12u + 128u);

    for (int32_t i = (int32_t)n_lits - 1; i >= 0; i--) {
        uint32_t lane = (uint32_t)i & 3u;
        st[lane] = fse_encode_sym(&tbl, &bs, st[lane], lits[i]);
    }

    for (uint32_t lane = 0; lane < 4u; lane++) {
        write_u16_le(out + pos, (uint16_t)(st[lane] - FSE_TAB_SIZE));
        pos += 2u;
    }

    uint32_t stream_bytes = bitstack_pack_lsb(&bs, out + pos + 4u);
    write_u32_le(out + pos, stream_bytes);
    pos += 4u + stream_bytes;
    return pos;
}

uint32_t fse_decode_literals_4way(const uint8_t *in, uint32_t in_len, uint8_t *out, uint32_t n_lits) {
    (void)in_len;
    uint32_t pos = 0;
    uint16_t active = read_u16_le(in + pos);
    pos += 2u;
    uint16_t norm[256];
    memset(norm, 0, sizeof(norm));
    for (uint16_t k = 0; k < active; k++) {
        uint8_t sym = in[pos++];
        uint16_t f = read_u16_le(in + pos);
        pos += 2u;
        norm[sym] = f;
    }

    FseTable tbl;
    fse_build_table(&tbl, norm, 256u);

    uint16_t st[4];
    for (uint32_t lane = 0; lane < 4u; lane++) {
        st[lane] = read_u16_le(in + pos);
        pos += 2u;
    }

    uint32_t stream_bytes = read_u32_le(in + pos);
    pos += 4u;

    FseBitReader br;
    br.accum = 0;
    br.nbits = 0;
    br.byte_pos = 0;
    br.byte_len = stream_bytes;
    br.buf = in + pos;

    for (uint32_t i = 0; i < n_lits; i++) {
        uint32_t lane = i & 3u;
        out[i] = fse_decode_sym(&tbl, &br, &st[lane]);
    }
    return pos + stream_bytes;
}

/* L, M, D symbol quantization (Apple LZFSE-style base + extra bits) */
static const uint16_t L_BASE[20] = { 0,1,2,3,4,5,6,7,8,10,12,14,16,20,24,28,32,40,48,64 };
static const uint8_t  L_BITS[20] = { 0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,4,10 };
static const uint16_t M_BASE[20] = { 0,1,2,3,4,5,6,7,8,10,12,14,16,20,24,28,32,40,48,64 };
static const uint8_t  M_BITS[20] = { 0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,4,10 };
static const uint32_t D_BASE[32] = {
    1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,
    257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577,32769,49153
};
static const uint8_t D_BITS[32] = {
    0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,
    7,7,8,8,9,9,10,10,11,11,12,12,13,13,14,15
};

static void quantize_val(uint32_t v, const uint16_t *base, const uint8_t *bits, uint32_t n,
                         uint8_t *sym_out, uint8_t *ebits_out, uint32_t *eval_out) {
    for (int32_t i = (int32_t)n - 1; i >= 0; i--) {
        if (v >= base[i]) {
            *sym_out = (uint8_t)i;
            *ebits_out = bits[i];
            *eval_out = v - base[i];
            return;
        }
    }
    *sym_out = 0; *ebits_out = 0; *eval_out = 0;
}

static void quantize_dist(uint32_t d, uint8_t *sym_out, uint8_t *ebits_out, uint32_t *eval_out) {
    for (int32_t i = 31; i >= 0; i--) {
        if (d >= D_BASE[i]) {
            *sym_out = (uint8_t)i;
            *ebits_out = D_BITS[i];
            *eval_out = d - D_BASE[i];
            return;
        }
    }
    *sym_out = 0; *ebits_out = 0; *eval_out = 0;
}

static void write_sparse_norm(uint8_t *out, uint32_t *pos, const uint16_t *norm, uint32_t n) {
    uint16_t act = 0;
    for (uint32_t s = 0; s < n; s++) if (norm[s] > 0u) act++;
    write_u16_le(out + *pos, act);
    *pos += 2u;
    for (uint32_t s = 0; s < n; s++) {
        if (norm[s] > 0u) {
            out[(*pos)++] = (uint8_t)s;
            write_u16_le(out + *pos, norm[s]);
            *pos += 2u;
        }
    }
}

static void read_sparse_norm(const uint8_t *in, uint32_t *pos, uint16_t *norm, uint32_t n) {
    memset(norm, 0, n * sizeof(uint16_t));
    uint16_t act = read_u16_le(in + *pos);
    *pos += 2u;
    for (uint16_t k = 0; k < act; k++) {
        uint8_t s = in[(*pos)++];
        uint16_t f = read_u16_le(in + *pos);
        *pos += 2u;
        norm[s] = f;
    }
}

uint32_t fse_encode_lmd_stream(const LzfseLmd *lmds, uint32_t n_lmds, uint8_t *out) {
    uint32_t lc[20] = {0}, mc[20] = {0}, dc[32] = {0};
    for (uint32_t i = 0; i < n_lmds; i++) {
        uint8_t ls, ms, ds, eb;
        uint32_t ev;
        quantize_val(lmds[i].l, L_BASE, L_BITS, 20u, &ls, &eb, &ev);
        quantize_val(lmds[i].m, M_BASE, M_BITS, 20u, &ms, &eb, &ev);
        quantize_dist(lmds[i].d, &ds, &eb, &ev);
        lc[ls]++; mc[ms]++; dc[ds]++;
    }

    uint16_t l_norm[20], m_norm[20], d_norm[32];
    fse_normalize_freq(lc, 20u, l_norm);
    fse_normalize_freq(mc, 20u, m_norm);
    fse_normalize_freq(dc, 32u, d_norm);

    FseTable l_tbl, m_tbl, d_tbl;
    fse_build_table(&l_tbl, l_norm, 20u);
    fse_build_table(&m_tbl, m_norm, 20u);
    fse_build_table(&d_tbl, d_norm, 32u);

    uint32_t pos = 0;
    write_sparse_norm(out, &pos, l_norm, 20u);
    write_sparse_norm(out, &pos, m_norm, 20u);
    write_sparse_norm(out, &pos, d_norm, 32u);

    uint16_t l_st = (uint16_t)FSE_TAB_SIZE;
    uint16_t m_st = (uint16_t)FSE_TAB_SIZE;
    uint16_t d_st = (uint16_t)FSE_TAB_SIZE;
    BitStack bs;
    bitstack_init(&bs, n_lmds * 48u + 128u);

    for (int32_t i = (int32_t)n_lmds - 1; i >= 0; i--) {
        uint8_t ls, ms, ds, leb, meb, deb;
        uint32_t lev, mev, dev;
        quantize_val(lmds[i].l, L_BASE, L_BITS, 20u, &ls, &leb, &lev);
        quantize_val(lmds[i].m, M_BASE, M_BITS, 20u, &ms, &meb, &mev);
        quantize_dist(lmds[i].d, &ds, &deb, &dev);

        /* Push extra bits in reverse of decode order (decode reads L, M, D symbols then L, M, D extra) */
        if (deb > 0u) bitstack_push_bits(&bs, dev, deb);
        if (meb > 0u) bitstack_push_bits(&bs, mev, meb);
        if (leb > 0u) bitstack_push_bits(&bs, lev, leb);

        d_st = fse_encode_sym(&d_tbl, &bs, d_st, ds);
        m_st = fse_encode_sym(&m_tbl, &bs, m_st, ms);
        l_st = fse_encode_sym(&l_tbl, &bs, l_st, ls);
    }

    write_u16_le(out + pos, (uint16_t)(l_st - FSE_TAB_SIZE)); pos += 2u;
    write_u16_le(out + pos, (uint16_t)(m_st - FSE_TAB_SIZE)); pos += 2u;
    write_u16_le(out + pos, (uint16_t)(d_st - FSE_TAB_SIZE)); pos += 2u;

    uint32_t stream_bytes = bitstack_pack_lsb(&bs, out + pos + 4u);
    write_u32_le(out + pos, stream_bytes);
    pos += 4u + stream_bytes;
    return pos;
}

uint32_t fse_decode_lmd_stream(const uint8_t *in, uint32_t in_len, LzfseLmd *lmds, uint32_t n_lmds) {
    (void)in_len;
    uint32_t pos = 0;
    uint16_t l_norm[20], m_norm[20], d_norm[32];
    read_sparse_norm(in, &pos, l_norm, 20u);
    read_sparse_norm(in, &pos, m_norm, 20u);
    read_sparse_norm(in, &pos, d_norm, 32u);

    FseTable l_tbl, m_tbl, d_tbl;
    fse_build_table(&l_tbl, l_norm, 20u);
    fse_build_table(&m_tbl, m_norm, 20u);
    fse_build_table(&d_tbl, d_norm, 32u);

    uint16_t l_st = read_u16_le(in + pos); pos += 2u;
    uint16_t m_st = read_u16_le(in + pos); pos += 2u;
    uint16_t d_st = read_u16_le(in + pos); pos += 2u;

    uint32_t stream_bytes = read_u32_le(in + pos); pos += 4u;

    FseBitReader br;
    br.accum = 0;
    br.nbits = 0;
    br.byte_pos = 0;
    br.byte_len = stream_bytes;
    br.buf = in + pos;

    for (uint32_t i = 0; i < n_lmds; i++) {
        uint8_t ls = fse_decode_sym(&l_tbl, &br, &l_st);
        uint8_t ms = fse_decode_sym(&m_tbl, &br, &m_st);
        uint8_t ds = fse_decode_sym(&d_tbl, &br, &d_st);

        uint32_t l_val = L_BASE[ls] + fse_read_bits(&br, L_BITS[ls]);
        uint32_t m_val = M_BASE[ms] + fse_read_bits(&br, M_BITS[ms]);
        uint32_t d_val = D_BASE[ds] + fse_read_bits(&br, D_BITS[ds]);

        lmds[i].l = (uint16_t)l_val;
        lmds[i].m = (uint16_t)m_val;
        lmds[i].d = d_val;
    }
    return pos + stream_bytes;
}

uint32_t lzfse_lz77_match(const uint8_t *src, uint32_t len, uint8_t *lit_out, uint32_t *n_lits_out,
                          LzfseLmd *lmd_out, uint32_t *n_lmds_out) {
    uint32_t hash_head[4096];
    for (uint32_t i = 0; i < 4096u; i++) hash_head[i] = 0xFFFFFFFFu;

    uint32_t n_lits = 0;
    uint32_t n_lmds = 0;
    uint32_t lit_start = 0;
    uint32_t pos = 0;
    uint32_t prev_d = 1;

    while (pos < len) {
        uint32_t best_m = 0;
        uint32_t best_d = 0;
        if (pos + 4u <= len) {
            uint32_t h = ((uint32_t)src[pos] * 0x9E37u ^ ((uint32_t)src[pos + 1] << 4) ^
                          ((uint32_t)src[pos + 2] << 8) ^ ((uint32_t)src[pos + 3] << 12)) & 4095u;
            uint32_t cand = hash_head[h];
            hash_head[h] = pos;
            if (cand != 0xFFFFFFFFu && pos - cand <= 32768u && pos - cand >= 1u) {
                uint32_t lim = len - pos;
                if (lim > 512u) lim = 512u;
                uint32_t m = lzvn_hint_match_len(src + cand, src + pos, lim);
                if (m >= 4u) {
                    best_m = m;
                    best_d = pos - cand;
                }
            }
        }
        if (best_m >= 4u) {
            uint32_t lit_cnt = pos - lit_start;
            while (lit_cnt > 900u) {
                memcpy(lit_out + n_lits, src + lit_start, 900u);
                n_lits += 900u;
                lmd_out[n_lmds].l = 900u;
                lmd_out[n_lmds].m = 0u;
                lmd_out[n_lmds].d = prev_d;
                n_lmds++;
                lit_start += 900u;
                lit_cnt -= 900u;
            }
            if (lit_cnt > 0u) {
                memcpy(lit_out + n_lits, src + lit_start, lit_cnt);
                n_lits += lit_cnt;
            }
            lmd_out[n_lmds].l = (uint16_t)lit_cnt;
            lmd_out[n_lmds].m = (uint16_t)best_m;
            lmd_out[n_lmds].d = best_d;
            prev_d = best_d;
            n_lmds++;

            for (uint32_t k = 1; k < best_m && pos + k + 4u <= len; k++) {
                uint32_t h2 = ((uint32_t)src[pos + k] * 0x9E37u ^ ((uint32_t)src[pos + k + 1] << 4) ^
                               ((uint32_t)src[pos + k + 2] << 8) ^ ((uint32_t)src[pos + k + 3] << 12)) & 4095u;
                hash_head[h2] = pos + k;
            }
            pos += best_m;
            lit_start = pos;
        } else {
            pos++;
        }
    }

    uint32_t rem_lit = len - lit_start;
    while (rem_lit > 0u) {
        uint32_t chunk = (rem_lit > 900u) ? 900u : rem_lit;
        memcpy(lit_out + n_lits, src + lit_start, chunk);
        n_lits += chunk;
        lmd_out[n_lmds].l = (uint16_t)chunk;
        lmd_out[n_lmds].m = 0u;
        lmd_out[n_lmds].d = prev_d;
        n_lmds++;
        lit_start += chunk;
        rem_lit -= chunk;
    }

    *n_lits_out = n_lits;
    *n_lmds_out = n_lmds;
    return n_lmds;
}
