#ifndef KCF_HPP
#define KCF_HPP

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"
#include "kiss_fftnd.h"

static constexpr int VIDEO_W = 240;
static constexpr int VIDEO_H = 180;
static constexpr int VIDEO_PIXELS = VIDEO_W * VIDEO_H;
static constexpr int NUM_FRAMES = 24;

static constexpr int KCF_N = 32;
static constexpr int KCF_AREA = KCF_N * KCF_N; /* 1024 */
static constexpr int KCF_CHANNELS = 9;         /* 1 normalized luma + 8 gradient orientations */
static constexpr int KCF_FEAT_LEN = KCF_AREA * KCF_CHANNELS;

struct BBox {
    float cx;
    float cy;
    float w;
    float h;
};

struct Fft2DPlan {
    kiss_fftnd_cfg fwd;
    kiss_fftnd_cfg inv;
    kiss_fft_cpx *tmp_in;
    kiss_fft_cpx *tmp_out;
};

struct KcfTracker {
    float padding;
    float lambda;
    float sigma;
    float interp_factor;
    float output_sigma_factor;
    BBox roi;
    float *hann_2d;         /* [KCF_AREA] */
    float *x_model;         /* [KCF_FEAT_LEN] spatial appearance template */
    kiss_fft_cpx *x_hat;    /* [KCF_FEAT_LEN] frequency-domain template */
    kiss_fft_cpx *y_hat;    /* [KCF_AREA] Gaussian label spectrum */
    kiss_fft_cpx *alpha_hat;/* [KCF_AREA] dual ridge coefficients */
    float *scratch_patch;   /* [KCF_AREA] */
    float *scratch_feat;    /* [KCF_FEAT_LEN] */
    kiss_fft_cpx *z_hat;    /* [KCF_FEAT_LEN] */
    kiss_fft_cpx *k_hat;    /* [KCF_AREA] */
    kiss_fft_cpx *resp_cpx; /* [KCF_AREA] */
    float *resp_real;       /* [KCF_AREA] */
};

/* scene.cpp */
void synth_video_frame(int frame_idx, float *luma_out, BBox *gt1_out, BBox *gt2_out);

/* hog_features.cpp */
void build_hann_window_2d(float *hann_out);
void extract_windowed_features(const float *frame, const BBox &roi, float padding,
                               const float *hann_2d, float *patch_buf, float *feat_out);

/* fft2d.cpp */
void fft2d_init(Fft2DPlan *plan);
void fft2d_forward_channels(Fft2DPlan *plan, const float *spatial, int channels, kiss_fft_cpx *freq_out);
void gaussian_correlation_fft(Fft2DPlan *plan,
                              const float *x_spatial, const kiss_fft_cpx *x_hat,
                              const float *z_spatial, const kiss_fft_cpx *z_hat,
                              float sigma, kiss_fft_cpx *k_hat_out,
                              kiss_fft_cpx *accum_buf);

/* kcf_tracker.cpp */
void kcf_init(KcfTracker *tr, Fft2DPlan *plan, const float *frame0, const BBox &init_box);
float kcf_update(KcfTracker *tr, Fft2DPlan *plan, const float *frame, float *psr_out);
float compute_bbox_iou(const BBox &a, const BBox &b);

#endif /* KCF_HPP */
