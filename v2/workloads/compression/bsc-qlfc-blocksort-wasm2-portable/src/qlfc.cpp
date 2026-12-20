#include "qlfc.hpp"
#include "range_coder.hpp"
#include "glorp_shim.h"

extern "C" {
#include "bzlib_private.h"
}

#include <string.h>

extern "C" void bz_internal_error(int errcode) {
    (void)errcode;
    __builtin_trap();
}

namespace bsc {

namespace {

// 16 rank classes:
//   0: rank == 0
//   1: rank == 1
//   2: rank == 2
//   3: rank == 3
//   4: rank in 4..5
//   5: rank in 6..7
//   6: rank in 8..11
//   7: rank in 12..15
//   8: rank in 16..23
//   9: rank in 24..31
//  10: rank in 32..47
//  11: rank in 48..63
//  12: rank in 64..95
//  13: rank in 96..127
//  14: rank in 128..191
//  15: rank in 192..255
static constexpr uint32_t NUM_CLASSES = 16;

struct ClassDesc {
    uint8_t base;
    uint8_t extra_bits;
};

static constexpr ClassDesc kClassDesc[NUM_CLASSES] = {
    {0, 0}, {1, 0}, {2, 0}, {3, 0},
    {4, 1}, {6, 1}, {8, 2}, {12, 2},
    {16, 3}, {24, 3}, {32, 4}, {48, 4},
    {64, 5}, {96, 5}, {128, 6}, {192, 6},
};

inline uint8_t rank_to_class(uint8_t r, uint8_t* out_extra, uint8_t* out_bits) {
    if (r < 4) {
        *out_extra = 0;
        *out_bits = 0;
        return r;
    }
    uint32_t msb = 31u - static_cast<uint32_t>(__builtin_clz(static_cast<uint32_t>(r)));
    uint32_t sub = (static_cast<uint32_t>(r) >> (msb - 1)) & 1u;
    uint8_t cls = static_cast<uint8_t>(msb * 2u + sub);
    *out_bits = kClassDesc[cls].extra_bits;
    *out_extra = static_cast<uint8_t>(r - kClassDesc[cls].base);
    return cls;
}

// Static probability cumulative frequency tables (sum = RC_PROB_TOT = 16384)
// Indexed by quantized exponential recency-rank context ctx in [0..7]
// Lower ctx = strong recency locality (heavy mass on class 0..2); higher ctx = flatter distribution.
struct StaticModel {
    uint16_t cum_freq[8][NUM_CLASSES + 1];
    uint16_t bit_cum[3]; // uniform 50/50 for mantissa bits: {0, 8192, 16384}
};

StaticModel build_static_model() {
    StaticModel m{};
    m.bit_cum[0] = 0;
    m.bit_cum[1] = RC_PROB_TOT / 2;
    m.bit_cum[2] = RC_PROB_TOT;

    // Static weights per context (scaled & normalized exactly to RC_PROB_TOT)
    static constexpr uint32_t base_weights[8][NUM_CLASSES] = {
        // ctx 0: strong zero-run locality after rank 0
        {10400, 2200, 1100, 650, 560, 380, 290, 210, 160, 120, 95, 75, 55, 40, 30, 19},
        // ctx 1: very recent ranks (ema_q == 1)
        {7400, 2900, 1600, 980, 860, 620, 480, 360, 280, 210, 165, 130, 100, 80, 65, 54},
        // ctx 2: moderate locality
        {5200, 2600, 1800, 1250, 1150, 900, 740, 580, 450, 350, 290, 240, 200, 170, 150, 124},
        // ctx 3: mid-recency
        {3600, 2100, 1650, 1300, 1280, 1100, 960, 810, 680, 560, 480, 410, 360, 320, 290, 284},
        // ctx 4: mixed
        {2400, 1600, 1400, 1250, 1300, 1200, 1120, 1020, 910, 810, 730, 670, 610, 570, 540, 554},
        // ctx 5: diffuse
        {1600, 1200, 1120, 1080, 1160, 1140, 1120, 1090, 1050, 1010, 980, 960, 940, 930, 920, 984},
        // ctx 6: dispersed
        {1150, 960, 940, 940, 1040, 1060, 1080, 1090, 1100, 1100, 1100, 1100, 1100, 1100, 1110, 1114},
        // ctx 7: near-uniform tail
        {900, 850, 860, 880, 980, 1020, 1050, 1080, 1100, 1120, 1130, 1140, 1150, 1160, 1180, 1184},
    };

    for (int c = 0; c < 8; c++) {
        uint32_t sum = 0;
        for (uint32_t k = 0; k < NUM_CLASSES; k++) sum += base_weights[c][k];
        uint32_t running = 0;
        m.cum_freq[c][0] = 0;
        for (uint32_t k = 0; k < NUM_CLASSES; k++) {
            running += base_weights[c][k];
            m.cum_freq[c][k + 1] = static_cast<uint16_t>((running * RC_PROB_TOT) / sum);
        }
        m.cum_freq[c][NUM_CLASSES] = RC_PROB_TOT;
    }
    return m;
}

struct QlfcState {
    uint8_t mtf[256];
    uint16_t ema_rank[256]; // Q8 exponential recency rank
    uint32_t global_ema;    // Q8 exponential global rank estimator
    uint8_t prev_cls;

    void init() {
        for (int i = 0; i < 256; i++) {
            mtf[i] = static_cast<uint8_t>(i);
            ema_rank[i] = 16u << 8;
        }
        global_ema = 4u << 8;
        prev_cls = 0;
    }

    uint32_t context_index(uint8_t sym) const {
        uint32_t blended = (global_ema * 3u + static_cast<uint32_t>(ema_rank[sym])) >> 2;
        uint32_t r = blended >> 8;
        if (r == 0 && prev_cls == 0) return 0;
        if (r <= 1) return 1;
        if (r <= 3) return 2;
        if (r <= 7) return 3;
        if (r <= 15) return 4;
        if (r <= 31) return 5;
        if (r <= 63) return 6;
        return 7;
    }

    uint8_t encode_step(uint8_t sym) {
        uint8_t r = 0;
        while (mtf[r] != sym) r++;
        if (r > 0) {
            uint8_t tmp = mtf[r];
            for (int k = r; k > 0; k--) mtf[k] = mtf[k - 1];
            mtf[0] = tmp;
        }
        update_estimators(sym, r);
        return r;
    }

    uint8_t decode_step(uint8_t r, uint32_t ctx_sym_hint) {
        (void)ctx_sym_hint;
        uint8_t sym = mtf[r];
        if (r > 0) {
            for (int k = r; k > 0; k--) mtf[k] = mtf[k - 1];
            mtf[0] = sym;
        }
        update_estimators(sym, r);
        return sym;
    }

    void update_estimators(uint8_t sym, uint8_t r) {
        uint32_t r_q8 = static_cast<uint32_t>(r) << 8;
        ema_rank[sym] = static_cast<uint16_t>(ema_rank[sym] - (ema_rank[sym] >> 3) + (r_q8 >> 3));
        global_ema = global_ema - (global_ema >> 2) + (r_q8 >> 2);
        uint8_t extra = 0, bits = 0;
        prev_cls = rank_to_class(r, &extra, &bits);
    }
};

} // namespace

bool bwt_forward_bz2(const uint8_t* input, uint32_t len, uint8_t* out_last_col, uint32_t* out_orig_ptr) {
    if (len == 0) return false;
    uint32_t* arr1 = static_cast<uint32_t*>(glorp_malloc(sizeof(uint32_t) * len));
    // Allocate arr2 large enough for block + BZ_N_OVERSHOOT + quadrant (2 bytes per nblock+overshoot)
    size_t arr2_bytes = static_cast<size_t>(len) * 3u + static_cast<size_t>(BZ_N_OVERSHOOT) * 3u + 64u;
    uint32_t* arr2 = static_cast<uint32_t*>(glorp_malloc(arr2_bytes));
    uint32_t* ftab = static_cast<uint32_t*>(glorp_malloc(sizeof(uint32_t) * 65537u));
    if (!arr1 || !arr2 || !ftab) {
        glorp_free(arr1);
        glorp_free(arr2);
        glorp_free(ftab);
        return false;
    }

    EState estate;
    memset(&estate, 0, sizeof(estate));
    estate.arr1 = arr1;
    estate.arr2 = arr2;
    estate.ftab = ftab;
    estate.ptr = arr1;
    estate.block = reinterpret_cast<UChar*>(arr2);
    estate.nblock = static_cast<Int32>(len);
    estate.verbosity = 0;
    estate.workFactor = 30;

    memcpy(estate.block, input, len);
    BZ2_blockSort(&estate);

    for (uint32_t i = 0; i < len; i++) {
        uint32_t idx = estate.ptr[i];
        uint32_t prev = (idx == 0) ? (len - 1) : (idx - 1);
        out_last_col[i] = input[prev];
    }
    *out_orig_ptr = static_cast<uint32_t>(estate.origPtr);

    glorp_free(ftab);
    glorp_free(arr2);
    glorp_free(arr1);
    return true;
}

void bwt_inverse(const uint8_t* last_col, uint32_t len, uint32_t orig_ptr, uint8_t* out_orig) {
    if (len == 0) return;
    uint32_t counts[256] = {0};
    for (uint32_t i = 0; i < len; i++) {
        counts[last_col[i]]++;
    }
    uint32_t cumul[256];
    uint32_t sum = 0;
    for (int c = 0; c < 256; c++) {
        cumul[c] = sum;
        sum += counts[c];
    }

    uint32_t* lf = static_cast<uint32_t*>(glorp_malloc(sizeof(uint32_t) * len));
    for (uint32_t i = 0; i < len; i++) {
        uint8_t ch = last_col[i];
        lf[i] = cumul[ch]++;
    }

    uint32_t pos = orig_ptr;
    for (uint32_t i = len; i > 0; i--) {
        uint8_t ch = last_col[pos];
        out_orig[i - 1] = ch;
        pos = lf[pos];
    }
    glorp_free(lf);
}

size_t qlfc_encode(const uint8_t* bwt_in, uint32_t len, uint8_t* out_buf, size_t out_cap, QlfcStats* stats) {
    const StaticModel model = build_static_model();
    QlfcState st;
    st.init();

    RangeEncoder rc(out_buf, out_cap);
    for (uint32_t i = 0; i < len; i++) {
        uint8_t sym = bwt_in[i];
        // Context uses only past state (prev_cls & global_ema) so decoder matches identically
        uint32_t ctx = st.context_index(st.mtf[0]);
        uint8_t rank = st.encode_step(sym);

        uint8_t extra = 0, extra_bits = 0;
        uint8_t cls = rank_to_class(rank, &extra, &extra_bits);
        uint32_t c_lo = model.cum_freq[ctx][cls];
        uint32_t c_hi = model.cum_freq[ctx][cls + 1];
        rc.encode_symbol(c_lo, c_hi - c_lo);

        for (int b = static_cast<int>(extra_bits) - 1; b >= 0; b--) {
            uint32_t bit = (extra >> b) & 1u;
            uint32_t b_lo = model.bit_cum[bit];
            uint32_t b_hi = model.bit_cum[bit + 1];
            rc.encode_symbol(b_lo, b_hi - b_lo);
        }

        if (stats) {
            if (rank == 0) stats->zero_ranks++;
            else stats->nonzero_ranks++;
            stats->ema_sum += st.global_ema;
        }
    }
    size_t nbytes = rc.finish();
    if (stats) stats->total_bits_approx += nbytes * 8u;
    return nbytes;
}

bool qlfc_decode(const uint8_t* comp_in, size_t comp_len, uint32_t expected_len, uint8_t* out_bwt) {
    const StaticModel model = build_static_model();
    QlfcState st;
    st.init();

    RangeDecoder rc(comp_in, comp_len);
    for (uint32_t i = 0; i < expected_len; i++) {
        uint32_t ctx = st.context_index(st.mtf[0]);
        uint32_t cls = rc.decode_symbol(model.cum_freq[ctx], NUM_CLASSES);
        uint8_t extra = 0;
        for (uint8_t b = 0; b < kClassDesc[cls].extra_bits; b++) {
            uint32_t bit = rc.decode_symbol(model.bit_cum, 2);
            extra = static_cast<uint8_t>((extra << 1) | bit);
        }
        uint8_t rank = static_cast<uint8_t>(kClassDesc[cls].base + extra);
        out_bwt[i] = st.decode_step(rank, 0);
    }
    return true;
}

} // namespace bsc
