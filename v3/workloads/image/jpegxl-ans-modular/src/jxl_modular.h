#ifndef JXL_MODULAR_H
#define JXL_MODULAR_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include "glorp_shim.h"

#define JXL_IMG_W 128
#define JXL_IMG_H 128
#define JXL_MAX_CHANNELS 48
#define JXL_MAX_TREE_NODES 63
#define JXL_MAX_CONTEXTS 16
#define JXL_MAX_TOKENS 64

/* 12-bit rANS with 64-bucket Vose Alias Table (64 * 64 = 4096) */
#define RANS_LOG_M 12
#define RANS_M (1u << RANS_LOG_M)
#define RANS_BUCKETS 64
#define RANS_BUCKET_SHIFT 6
#define RANS_BUCKET_SIZE 64
#define RANS_BUCKET_MASK 63
#define RANS_L (1u << 16)

/* JPEG XL Modular Predictor IDs (ISO/IEC 18181-1 Table H.3) */
enum {
    PRED_ZERO     = 0,
    PRED_LEFT     = 1,
    PRED_TOP      = 2,
    PRED_AVG0     = 3,  /* (W + N) / 2 */
    PRED_SELECT   = 4,  /* Paeth-like gradient select */
    PRED_GRADIENT = 5,  /* clamped W + N - NW */
    PRED_WEIGHTED = 6,  /* Self-correcting Weighted Predictor (WP) */
    PRED_TOPRIGHT = 7,  /* NE */
    PRED_TOPLEFT  = 8,  /* NW */
    PRED_AVG1     = 9,  /* (W + NW) / 2 */
    PRED_COUNT    = 10
};

/* MA Tree Pixel Properties */
enum {
    PROP_CHANNEL  = 0,
    PROP_LEVEL    = 1,
    PROP_Y        = 2,
    PROP_X        = 3,
    PROP_ABS_W    = 4,
    PROP_W        = 5,
    PROP_N        = 6,
    PROP_GRAD     = 7,  /* W + N - NW */
    PROP_W_NW     = 8,  /* W - NW */
    PROP_NW_N     = 9,  /* NW - N */
    PROP_N_NE     = 10, /* N - NE */
    PROP_WP_ERR   = 11, /* |WP - Gradient| */
    PROP_COUNT    = 12
};

typedef struct {
    int32_t *data;
    int32_t w;
    int32_t h;
    int32_t level;
    int32_t orig_c;
} JxlChannel;

typedef struct {
    int32_t horizontal; /* 1 = horizontal squeeze, 0 = vertical squeeze */
    int32_t src_ch;     /* channel index squeezed in-place -> avg stays at src_ch */
    int32_t dst_ch;     /* newly created high-pass residual channel index */
    int32_t orig_w;
    int32_t orig_h;
} SqueezeStep;

typedef struct {
    JxlChannel ch[JXL_MAX_CHANNELS];
    int32_t num_ch;
    SqueezeStep steps[JXL_MAX_CHANNELS];
    int32_t num_steps;
} JxlImage;

/* Meta-Adaptive Decision Tree Node */
typedef struct {
    int16_t property;   /* -1 for leaf, otherwise 0..PROP_COUNT-1 */
    int32_t split_val;  /* if prop > split_val -> left, else right */
    int16_t left;
    int16_t right;
    uint8_t ctx_id;     /* leaf: rANS context index 0..JXL_MAX_CONTEXTS-1 */
    uint8_t predictor;  /* leaf: PRED_* */
    int16_t offset;     /* leaf: constant residual bias */
} MANode;

typedef struct {
    MANode nodes[JXL_MAX_TREE_NODES];
    int32_t num_nodes;
    int32_t num_contexts;
} MATree;

/* Weighted Self-Correcting Predictor (WP) per-channel row state */
typedef struct {
    int32_t w;
    int32_t *err_prev[4];
    int32_t *err_curr[4];
    int32_t *pred_prev[4];
    int32_t *pred_curr[4];
} WPState;

/* Hybrid-Uint token representation (ISO/IEC 18181-1) */
typedef struct {
    uint8_t token;
    uint8_t nbits;
    uint32_t extra;
} HybridToken;

/* Per-context 12-bit rANS + Vose Alias Table */
typedef struct {
    uint16_t freq[JXL_MAX_TOKENS];
    uint16_t cum_freq[JXL_MAX_TOKENS];
    /* O(1) Vose Alias Table for 64 buckets of width 64 */
    uint8_t  sym_lo[RANS_BUCKETS];
    uint8_t  sym_hi[RANS_BUCKETS];
    uint8_t  cutoff[RANS_BUCKETS];
    uint16_t off_lo[RANS_BUCKETS];
    uint16_t off_hi[RANS_BUCKETS];
    uint16_t freq_lo[RANS_BUCKETS];
    uint16_t freq_hi[RANS_BUCKETS];
} RansContext;

typedef struct {
    uint8_t ctx;
    uint8_t token;
    uint8_t nbits;
    uint32_t extra;
} CodedSym;

typedef struct {
    uint16_t *rans_words;
    size_t rans_word_len;
    uint32_t rans_final_state;
    uint8_t *raw_bits;
    size_t raw_byte_len;
    size_t num_symbols;
    RansContext ctxs[JXL_MAX_CONTEXTS];
    int32_t num_ctxs;
    uint32_t simd_analytics;
} JxlBitstream;

/* rct_squeeze.c */
void jxl_image_init_rgb(JxlImage *img, const uint8_t *rgb, int32_t w, int32_t h);
void jxl_image_extract_rgb(const JxlImage *img, uint8_t *rgb_out);
void jxl_rct_ycocg_forward(JxlImage *img);
void jxl_rct_ycocg_inverse(JxlImage *img);
void jxl_squeeze_pyramid_forward(JxlImage *img, int32_t levels);
void jxl_squeeze_pyramid_inverse(JxlImage *img);
uint32_t jxl_channel_simd_checksum(const JxlImage *img);

/* ma_tree.c */
void ma_tree_train(const JxlImage *img, MATree *tree);
void ma_encode_image(const JxlImage *img, const MATree *tree, int32_t quant_step,
                     CodedSym *out_syms, size_t *out_count);
void ma_decode_image(JxlImage *img, const MATree *tree, int32_t quant_step,
                     const CodedSym *in_syms, size_t sym_count);

/* rans_alias.c */
HybridToken jxl_hybrid_uint_encode(int32_t signed_res);
int32_t jxl_hybrid_uint_decode(uint8_t token, uint8_t nbits, uint32_t extra);
void jxl_rans_encode(const CodedSym *syms, size_t count, int32_t num_ctxs, JxlBitstream *bs);
void jxl_rans_decode(const JxlBitstream *bs, CodedSym *out_syms);

#endif /* JXL_MODULAR_H */
