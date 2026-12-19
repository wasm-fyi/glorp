#include "jxl_modular.h"
#include <wasm_simd128.h>

static inline int32_t iabs32(int32_t x) { return x < 0 ? -x : x; }
static inline int32_t imin32(int32_t a, int32_t b) { return a < b ? a : b; }
static inline int32_t imax32(int32_t a, int32_t b) { return a > b ? a : b; }
static inline int32_t iclamp32(int32_t v, int32_t lo, int32_t hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

/* ============================================================================
 * JPEG XL Self-Correcting Weighted Predictor (WP, ISO/IEC 18181-1 H.5)
 * ============================================================================ */
static void wp_init(WPState *wp, int32_t w) {
    wp->w = w;
    for (int k = 0; k < 4; k++) {
        wp->err_prev[k]  = (int32_t *)glorp_calloc((size_t)(w + 2), sizeof(int32_t));
        wp->err_curr[k]  = (int32_t *)glorp_calloc((size_t)(w + 2), sizeof(int32_t));
        wp->pred_prev[k] = (int32_t *)glorp_calloc((size_t)(w + 2), sizeof(int32_t));
        wp->pred_curr[k] = (int32_t *)glorp_calloc((size_t)(w + 2), sizeof(int32_t));
    }
}

static void wp_next_row(WPState *wp) {
    for (int k = 0; k < 4; k++) {
        int32_t *t = wp->err_prev[k];
        wp->err_prev[k] = wp->err_curr[k];
        wp->err_curr[k] = t;
        t = wp->pred_prev[k];
        wp->pred_prev[k] = wp->pred_curr[k];
        wp->pred_curr[k] = t;
        for (int32_t x = 0; x < wp->w + 2; x++) {
            wp->err_curr[k][x] = 0;
            wp->pred_curr[k][x] = 0;
        }
    }
}

/* Returns WP prediction (and outputs 4 sub-predictions + WP confidence error) */
static int32_t wp_predict(const WPState *wp, int32_t x, int32_t y,
                          int32_t W, int32_t N, int32_t NW, int32_t NE,
                          int32_t sub_p[4]) {
    /* 4 classic JPEG XL sub-predictors */
    sub_p[0] = W + NE - N;
    sub_p[1] = N - (((W - NW) * 3) >> 3);
    sub_p[2] = W - (((N - NW) * 3) >> 3);
    sub_p[3] = (W + N) >> 1;

    if (__builtin_expect(y == 0, 0)) {
        return (x > 0) ? W : 0;
    }

    int32_t sum_w = 0;
    int64_t sum_wp = 0;
    for (int k = 0; k < 4; k++) {
        int32_t e = wp->err_prev[k][x + 1];
        if (x > 0) e += wp->err_curr[k][x];
        if (x + 1 < wp->w) e += wp->err_prev[k][x + 2];
        /* Inverse-error weight in fixed-point [1..4096] */
        int32_t wt = 4096 / (e + 4);
        if (wt < 1) wt = 1;
        sum_w += wt;
        sum_wp += (int64_t)wt * (int64_t)sub_p[k];
    }
    return (int32_t)((sum_wp + (sum_w >> 1)) / sum_w);
}

static void wp_update(WPState *wp, int32_t x, int32_t true_val, const int32_t sub_p[4]) {
    for (int k = 0; k < 4; k++) {
        int32_t err = iabs32(true_val - sub_p[k]);
        if (err > 512) err = 512;
        wp->err_curr[k][x + 1] = err;
        wp->pred_curr[k][x + 1] = sub_p[k];
    }
}

/* ============================================================================
 * Neighborhood Extraction & 10 JPEG XL Modular Predictors
 * ============================================================================ */
typedef struct {
    int32_t W, N, NW, NE;
    int32_t grad;
    int32_t wp_val;
    int32_t sub_p[4];
} Neighbors;

static inline void get_neighbors(const int32_t *data, int32_t w, int32_t x, int32_t y,
                                 const WPState *wp, Neighbors *nb) {
    int32_t W  = (x > 0) ? data[(size_t)y * (size_t)w + (size_t)(x - 1)]
                         : ((y > 0) ? data[(size_t)(y - 1) * (size_t)w] : 0);
    int32_t N  = (y > 0) ? data[(size_t)(y - 1) * (size_t)w + (size_t)x] : W;
    int32_t NW = (x > 0 && y > 0) ? data[(size_t)(y - 1) * (size_t)w + (size_t)(x - 1)] : W;
    int32_t NE = (x + 1 < w && y > 0) ? data[(size_t)(y - 1) * (size_t)w + (size_t)(x + 1)] : N;

    nb->W = W; nb->N = N; nb->NW = NW; nb->NE = NE;
    int32_t lo = imin32(W, N);
    int32_t hi = imax32(W, N);
    nb->grad = iclamp32(W + N - NW, lo, hi);
    nb->wp_val = wp_predict(wp, x, y, W, N, NW, NE, nb->sub_p);
}

static inline int32_t eval_predictor(int32_t pred_id, const Neighbors *nb) {
    switch (pred_id) {
        case PRED_ZERO:     return 0;
        case PRED_LEFT:     return nb->W;
        case PRED_TOP:      return nb->N;
        case PRED_AVG0:     return (nb->W + nb->N) >> 1;
        case PRED_SELECT: {
            int32_t p = nb->W + nb->N - nb->NW;
            int32_t dW = iabs32(p - nb->W);
            int32_t dN = iabs32(p - nb->N);
            return (dW < dN) ? nb->W : nb->N;
        }
        case PRED_GRADIENT: return nb->grad;
        case PRED_WEIGHTED: return nb->wp_val;
        case PRED_TOPRIGHT: return nb->NE;
        case PRED_TOPLEFT:  return nb->NW;
        case PRED_AVG1:     return (nb->W + nb->NW) >> 1;
        default:            return nb->grad;
    }
}

static inline void compute_properties(int32_t ch_idx, int32_t level, int32_t x, int32_t y,
                                      const Neighbors *nb, int32_t props[PROP_COUNT]) {
    props[PROP_CHANNEL] = ch_idx;
    props[PROP_LEVEL]   = level;
    props[PROP_Y]       = y;
    props[PROP_X]       = x;
    props[PROP_ABS_W]   = iabs32(nb->W);
    props[PROP_W]       = nb->W;
    props[PROP_N]       = nb->N;
    props[PROP_GRAD]    = nb->grad;
    props[PROP_W_NW]    = nb->W - nb->NW;
    props[PROP_NW_N]    = nb->NW - nb->N;
    props[PROP_N_NE]    = nb->N - nb->NE;
    props[PROP_WP_ERR]  = iabs32(nb->wp_val - nb->grad);
}

/* ============================================================================
 * Data-Driven Meta-Adaptive (MA) Decision Tree Trainer
 * ============================================================================ */
typedef struct {
    int32_t props[PROP_COUNT];
    int32_t pred_err[PRED_COUNT];
} TrainSample;

static int32_t best_predictor_cost(const TrainSample *samples, const int32_t *idxs, int32_t count,
                                   uint8_t *out_pred) {
    int64_t best_cost = (int64_t)1 << 60;
    uint8_t best_p = PRED_GRADIENT;
    for (int p = 0; p < PRED_COUNT; p++) {
        int64_t cost = 0;
        for (int32_t i = 0; i < count; i++) {
            int32_t e = samples[idxs[i]].pred_err[p];
            /* Approximate bit-cost = log2(|e| + 1) * 16 + |e| */
            int32_t ae = iabs32(e);
            cost += (int64_t)ae + (int64_t)((ae > 0) ? (32 - __builtin_clz((uint32_t)ae)) * 6 : 0);
        }
        if (cost < best_cost) {
            best_cost = cost;
            best_p = (uint8_t)p;
        }
    }
    *out_pred = best_p;
    return (int32_t)(best_cost > 0x3FFFFFFF ? 0x3FFFFFFF : best_cost);
}

static int16_t build_ma_node(MATree *tree, const TrainSample *samples, int32_t *idxs,
                             int32_t count, int32_t depth, int32_t *tmp_left, int32_t *tmp_right) {
    int16_t node_id = (int16_t)(tree->num_nodes++);
    uint8_t best_p = PRED_GRADIENT;
    int32_t base_cost = best_predictor_cost(samples, idxs, count, &best_p);

    /* Stop splitting at depth 4 (up to 16 contexts) or small partition */
    if (depth >= 4 || count < 48 || tree->num_nodes + 2 >= JXL_MAX_TREE_NODES ||
        tree->num_contexts >= JXL_MAX_CONTEXTS) {
        MANode *nd = &tree->nodes[node_id];
        nd->property = -1;
        nd->split_val = 0;
        nd->left = -1;
        nd->right = -1;
        nd->ctx_id = (uint8_t)(tree->num_contexts < JXL_MAX_CONTEXTS
                               ? tree->num_contexts++ : (JXL_MAX_CONTEXTS - 1));
        nd->predictor = best_p;
        nd->offset = 0;
        return node_id;
    }

    /* Candidate properties to test for entropy reduction */
    static const int cand_props[] = {
        PROP_LEVEL, PROP_CHANNEL, PROP_ABS_W, PROP_W_NW, PROP_NW_N, PROP_N_NE, PROP_WP_ERR, PROP_GRAD
    };
    int32_t best_gain = 16;
    int16_t best_prop = -1;
    int32_t best_split = 0;

    for (size_t cp = 0; cp < sizeof(cand_props) / sizeof(cand_props[0]); cp++) {
        int prop = cand_props[cp];
        int32_t vmin = samples[idxs[0]].props[prop];
        int32_t vmax = vmin;
        int64_t sum = 0;
        for (int32_t i = 0; i < count; i++) {
            int32_t v = samples[idxs[i]].props[prop];
            if (v < vmin) vmin = v;
            if (v > vmax) vmax = v;
            sum += v;
        }
        if (vmin >= vmax) continue;

        /* Test 3 split thresholds: mean, midpoint, and zero (for signed gradients) */
        int32_t splits[3];
        splits[0] = (int32_t)(sum / count);
        splits[1] = (vmin + vmax) >> 1;
        splits[2] = (vmin < 0 && vmax > 0) ? 0 : ((vmin + splits[0]) >> 1);

        for (int s = 0; s < 3; s++) {
            int32_t sv = splits[s];
            int32_t nl = 0, nr = 0;
            for (int32_t i = 0; i < count; i++) {
                if (samples[idxs[i]].props[prop] > sv) tmp_left[nl++] = idxs[i];
                else tmp_right[nr++] = idxs[i];
            }
            if (nl < 16 || nr < 16) continue;
            uint8_t lp, rp;
            int32_t lc = best_predictor_cost(samples, tmp_left, nl, &lp);
            int32_t rc = best_predictor_cost(samples, tmp_right, nr, &rp);
            int32_t gain = base_cost - (lc + rc);
            if (gain > best_gain) {
                best_gain = gain;
                best_prop = (int16_t)prop;
                best_split = sv;
            }
        }
    }

    if (best_prop < 0) {
        MANode *nd = &tree->nodes[node_id];
        nd->property = -1;
        nd->split_val = 0;
        nd->left = -1;
        nd->right = -1;
        nd->ctx_id = (uint8_t)(tree->num_contexts < JXL_MAX_CONTEXTS
                               ? tree->num_contexts++ : (JXL_MAX_CONTEXTS - 1));
        nd->predictor = best_p;
        nd->offset = 0;
        return node_id;
    }

    /* Partition idxs in-place into [0..nl-1] (left: > split) and [nl..count-1] (right: <= split) */
    int32_t nl = 0, nr = 0;
    for (int32_t i = 0; i < count; i++) {
        if (samples[idxs[i]].props[best_prop] > best_split) tmp_left[nl++] = idxs[i];
        else tmp_right[nr++] = idxs[i];
    }
    for (int32_t i = 0; i < nl; i++) idxs[i] = tmp_left[i];
    for (int32_t i = 0; i < nr; i++) idxs[nl + i] = tmp_right[i];

    int16_t lchild = build_ma_node(tree, samples, idxs, nl, depth + 1, tmp_left, tmp_right);
    int16_t rchild = build_ma_node(tree, samples, idxs + nl, nr, depth + 1, tmp_left, tmp_right);

    MANode *nd = &tree->nodes[node_id];
    nd->property = best_prop;
    nd->split_val = best_split;
    nd->left = lchild;
    nd->right = rchild;
    nd->ctx_id = 0;
    nd->predictor = best_p;
    nd->offset = 0;
    return node_id;
}

void ma_tree_train(const JxlImage *img, MATree *tree) {
    const int32_t max_samples = 2048;
    TrainSample *samples = (TrainSample *)glorp_malloc((size_t)max_samples * sizeof(TrainSample));
    int32_t *idxs      = (int32_t *)glorp_malloc((size_t)max_samples * sizeof(int32_t));
    int32_t *tmp_left  = (int32_t *)glorp_malloc((size_t)max_samples * sizeof(int32_t));
    int32_t *tmp_right = (int32_t *)glorp_malloc((size_t)max_samples * sizeof(int32_t));
    int32_t n_samp = 0;

    /* Strided deterministic sampling across all squeezed channels */
    for (int32_t c = 0; c < img->num_ch && n_samp < max_samples; c++) {
        const JxlChannel *ch = &img->ch[c];
        WPState wp;
        wp_init(&wp, ch->w);
        int32_t stride = (ch->w * ch->h > 1024) ? 5 : 2;
        for (int32_t y = 0; y < ch->h; y++) {
            for (int32_t x = 0; x < ch->w; x++) {
                Neighbors nb;
                get_neighbors(ch->data, ch->w, x, y, &wp, &nb);
                int32_t val = ch->data[(size_t)y * (size_t)ch->w + (size_t)x];
                if (((x + y * 3) % stride == 0) && n_samp < max_samples) {
                    TrainSample *ts = &samples[n_samp];
                    compute_properties(c, ch->level, x, y, &nb, ts->props);
                    for (int p = 0; p < PRED_COUNT; p++) {
                        ts->pred_err[p] = val - eval_predictor(p, &nb);
                    }
                    idxs[n_samp] = n_samp;
                    n_samp++;
                }
                wp_update(&wp, x, val, nb.sub_p);
            }
            wp_next_row(&wp);
        }
    }

    tree->num_nodes = 0;
    tree->num_contexts = 0;
    build_ma_node(tree, samples, idxs, n_samp, 0, tmp_left, tmp_right);
}

static inline const MANode *ma_tree_lookup(const MATree *tree, const int32_t props[PROP_COUNT]) {
    int16_t cur = 0;
    while (__builtin_expect(tree->nodes[cur].property >= 0, 1)) {
        const MANode *nd = &tree->nodes[cur];
        cur = (props[nd->property] > nd->split_val) ? nd->left : nd->right;
    }
    return &tree->nodes[cur];
}

/* ============================================================================
 * MA Encode & Decode (Supports Lossless quant_step=1 & Near-Lossless >1)
 * ============================================================================ */
static inline int32_t quantize_res(int32_t res, int32_t q) {
    if (__builtin_expect(q <= 1, 1)) return res;
    int32_t half = q >> 1;
    return (res >= 0) ? ((res + half) / q) : -((-res + half) / q);
}

void ma_encode_image(const JxlImage *img, const MATree *tree, int32_t quant_step,
                     CodedSym *out_syms, size_t *out_count) {
    size_t pos = 0;
    for (int32_t c = 0; c < img->num_ch; c++) {
        const JxlChannel *ch = &img->ch[c];
        /* Keep low-pass DC/LL3 base channels (c < 3) lossless; quantize detail subbands */
        int32_t q = (c < 3) ? 1 : quant_step;
        /* For near-lossless sync, maintain reconstructed plane so encoder & decoder see identical neighbors */
        int32_t *recon = (q > 1)
            ? (int32_t *)glorp_malloc((size_t)ch->w * (size_t)ch->h * sizeof(int32_t))
            : ch->data;
        WPState wp;
        wp_init(&wp, ch->w);

        for (int32_t y = 0; y < ch->h; y++) {
            for (int32_t x = 0; x < ch->w; x++) {
                Neighbors nb;
                get_neighbors(recon, ch->w, x, y, &wp, &nb);
                int32_t props[PROP_COUNT];
                compute_properties(c, ch->level, x, y, &nb, props);
                const MANode *leaf = ma_tree_lookup(tree, props);

                int32_t pred = eval_predictor(leaf->predictor, &nb) + leaf->offset;
                int32_t val = ch->data[(size_t)y * (size_t)ch->w + (size_t)x];
                int32_t qres = quantize_res(val - pred, q);
                int32_t rec_val = pred + qres * q;
                if (q > 1) recon[(size_t)y * (size_t)ch->w + (size_t)x] = rec_val;
                wp_update(&wp, x, rec_val, nb.sub_p);

                HybridToken ht = jxl_hybrid_uint_encode(qres);
                out_syms[pos].ctx   = leaf->ctx_id;
                out_syms[pos].token = ht.token;
                out_syms[pos].nbits = ht.nbits;
                out_syms[pos].extra = ht.extra;
                pos++;
            }
            wp_next_row(&wp);
        }
    }
    *out_count = pos;
}

void ma_decode_image(JxlImage *img, const MATree *tree, int32_t quant_step,
                     const CodedSym *in_syms, size_t sym_count) {
    size_t pos = 0;
    for (int32_t c = 0; c < img->num_ch; c++) {
        JxlChannel *ch = &img->ch[c];
        int32_t q = (c < 3) ? 1 : quant_step;
        WPState wp;
        wp_init(&wp, ch->w);

        for (int32_t y = 0; y < ch->h; y++) {
            for (int32_t x = 0; x < ch->w; x++) {
                Neighbors nb;
                get_neighbors(ch->data, ch->w, x, y, &wp, &nb);
                int32_t props[PROP_COUNT];
                compute_properties(c, ch->level, x, y, &nb, props);
                const MANode *leaf = ma_tree_lookup(tree, props);

                int32_t pred = eval_predictor(leaf->predictor, &nb) + leaf->offset;
                int32_t qres = 0;
                if (__builtin_expect(pos < sym_count, 1)) {
                    qres = jxl_hybrid_uint_decode(in_syms[pos].token, in_syms[pos].nbits, in_syms[pos].extra);
                    pos++;
                }
                int32_t rec_val = pred + qres * q;
                ch->data[(size_t)y * (size_t)ch->w + (size_t)x] = rec_val;
                wp_update(&wp, x, rec_val, nb.sub_p);
            }
            wp_next_row(&wp);
        }
    }
}
