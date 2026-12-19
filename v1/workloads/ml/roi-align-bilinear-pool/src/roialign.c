#include "roialign.h"
#include "glorp_shim.h"
#include <math.h>

static void bilinear_interpolate_coeff(uint32_t height, uint32_t width, float y, float x,
                                       BilinearSample *out) {
    if (y < -1.0f || y > (float)height || x < -1.0f || x > (float)width) {
        out->pos1 = out->pos2 = out->pos3 = out->pos4 = 0;
        out->w1 = out->w2 = out->w3 = out->w4 = 0.0f;
        out->valid = 0;
        return;
    }

    if (y <= 0.0f) y = 0.0f;
    if (x <= 0.0f) x = 0.0f;

    int y_low = (int)y;
    int x_low = (int)x;
    int y_high;
    int x_high;

    if (y_low >= (int)height - 1) {
        y_high = y_low = (int)height - 1;
        y = (float)y_low;
    } else {
        y_high = y_low + 1;
    }

    if (x_low >= (int)width - 1) {
        x_high = x_low = (int)width - 1;
        x = (float)x_low;
    } else {
        x_high = x_low + 1;
    }

    float ly = y - (float)y_low;
    float lx = x - (float)x_low;
    float hy = 1.0f - ly;
    float hx = 1.0f - lx;

    out->pos1 = (uint32_t)y_low * width + (uint32_t)x_low;
    out->pos2 = (uint32_t)y_low * width + (uint32_t)x_high;
    out->pos3 = (uint32_t)y_high * width + (uint32_t)x_low;
    out->pos4 = (uint32_t)y_high * width + (uint32_t)x_high;
    out->w1 = hy * hx;
    out->w2 = hy * lx;
    out->w3 = ly * hx;
    out->w4 = ly * lx;
    out->valid = 1;
}

static void precalc_roi_grid(const RoiBox *roi, uint32_t height, uint32_t width,
                             float spatial_scale, uint32_t pooled_h, uint32_t pooled_w,
                             int sampling_ratio, int aligned,
                             BilinearSample *precalc, uint32_t *out_grid_h,
                             uint32_t *out_grid_w) {
    float offset = aligned ? 0.5f : 0.0f;
    float roi_start_w = roi->x1 * spatial_scale - offset;
    float roi_start_h = roi->y1 * spatial_scale - offset;
    float roi_end_w = roi->x2 * spatial_scale - offset;
    float roi_end_h = roi->y2 * spatial_scale - offset;

    float roi_width = roi_end_w - roi_start_w;
    float roi_height = roi_end_h - roi_start_h;
    if (!aligned) {
        if (roi_width < 1.0f) roi_width = 1.0f;
        if (roi_height < 1.0f) roi_height = 1.0f;
    }

    float bin_size_h = roi_height / (float)pooled_h;
    float bin_size_w = roi_width / (float)pooled_w;

    uint32_t grid_h = (sampling_ratio > 0)
        ? (uint32_t)sampling_ratio
        : (uint32_t)ceilf(roi_height / (float)pooled_h);
    uint32_t grid_w = (sampling_ratio > 0)
        ? (uint32_t)sampling_ratio
        : (uint32_t)ceilf(roi_width / (float)pooled_w);
    if (grid_h < 1u) grid_h = 1u;
    if (grid_w < 1u) grid_w = 1u;
    if (grid_h > 8u) grid_h = 8u;
    if (grid_w > 8u) grid_w = 8u;

    *out_grid_h = grid_h;
    *out_grid_w = grid_w;

    uint32_t idx = 0;
    for (uint32_t ph = 0; ph < pooled_h; ph++) {
        for (uint32_t pw = 0; pw < pooled_w; pw++) {
            for (uint32_t iy = 0; iy < grid_h; iy++) {
                float y = roi_start_h + (float)ph * bin_size_h +
                          ((float)iy + 0.5f) * bin_size_h / (float)grid_h;
                for (uint32_t ix = 0; ix < grid_w; ix++) {
                    float x = roi_start_w + (float)pw * bin_size_w +
                              ((float)ix + 0.5f) * bin_size_w / (float)grid_w;
                    bilinear_interpolate_coeff(height, width, y, x, &precalc[idx++]);
                }
            }
        }
    }
}

void roi_align_forward(const float *input, uint32_t channels, uint32_t height, uint32_t width,
                       const RoiBox *rois, uint32_t num_rois, float spatial_scale,
                       uint32_t pooled_h, uint32_t pooled_w, int sampling_ratio,
                       int aligned, float *output) {
    uint32_t max_samples = pooled_h * pooled_w * 64u;
    BilinearSample *precalc = (BilinearSample *)glorp_malloc(max_samples * sizeof(BilinearSample));
    if (!precalc) return;

    uint32_t plane_stride = height * width;
    uint32_t batch_stride = channels * plane_stride;
    uint32_t roi_out_stride = channels * pooled_h * pooled_w;

    for (uint32_t r = 0; r < num_rois; r++) {
        uint32_t grid_h = 1, grid_w = 1;
        precalc_roi_grid(&rois[r], height, width, spatial_scale, pooled_h, pooled_w,
                         sampling_ratio, aligned, precalc, &grid_h, &grid_w);

        uint32_t count = grid_h * grid_w;
        float inv_count = 1.0f / (float)count;
        const float *feat_batch = input + rois[r].batch_idx * batch_stride;
        float *out_roi = output + r * roi_out_stride;

        for (uint32_t c = 0; c < channels; c++) {
            const float *feat_plane = feat_batch + c * plane_stride;
            float *out_plane = out_roi + c * (pooled_h * pooled_w);
            uint32_t p_idx = 0;
            for (uint32_t ph = 0; ph < pooled_h; ph++) {
                for (uint32_t pw = 0; pw < pooled_w; pw++) {
                    float sum = 0.0f;
                    for (uint32_t s = 0; s < count; s++) {
                        const BilinearSample *bs = &precalc[p_idx++];
                        if (bs->valid) {
                            sum += bs->w1 * feat_plane[bs->pos1] +
                                   bs->w2 * feat_plane[bs->pos2] +
                                   bs->w3 * feat_plane[bs->pos3] +
                                   bs->w4 * feat_plane[bs->pos4];
                        }
                    }
                    out_plane[ph * pooled_w + pw] = sum * inv_count;
                }
            }
        }
    }

    glorp_free(precalc);
}

void roi_align_backward(const float *grad_output, uint32_t channels, uint32_t height,
                        uint32_t width, const RoiBox *rois, uint32_t num_rois,
                        float spatial_scale, uint32_t pooled_h, uint32_t pooled_w,
                        int sampling_ratio, int aligned, float *grad_input) {
    uint32_t max_samples = pooled_h * pooled_w * 64u;
    BilinearSample *precalc = (BilinearSample *)glorp_malloc(max_samples * sizeof(BilinearSample));
    if (!precalc) return;

    uint32_t plane_stride = height * width;
    uint32_t batch_stride = channels * plane_stride;
    uint32_t roi_out_stride = channels * pooled_h * pooled_w;

    for (uint32_t r = 0; r < num_rois; r++) {
        uint32_t grid_h = 1, grid_w = 1;
        precalc_roi_grid(&rois[r], height, width, spatial_scale, pooled_h, pooled_w,
                         sampling_ratio, aligned, precalc, &grid_h, &grid_w);

        uint32_t count = grid_h * grid_w;
        float inv_count = 1.0f / (float)count;
        float *grad_batch = grad_input + rois[r].batch_idx * batch_stride;
        const float *gout_roi = grad_output + r * roi_out_stride;

        for (uint32_t c = 0; c < channels; c++) {
            float *grad_plane = grad_batch + c * plane_stride;
            const float *gout_plane = gout_roi + c * (pooled_h * pooled_w);
            uint32_t p_idx = 0;
            for (uint32_t ph = 0; ph < pooled_h; ph++) {
                for (uint32_t pw = 0; pw < pooled_w; pw++) {
                    float g = gout_plane[ph * pooled_w + pw] * inv_count;
                    for (uint32_t s = 0; s < count; s++) {
                        const BilinearSample *bs = &precalc[p_idx++];
                        if (bs->valid) {
                            grad_plane[bs->pos1] += g * bs->w1;
                            grad_plane[bs->pos2] += g * bs->w2;
                            grad_plane[bs->pos3] += g * bs->w3;
                            grad_plane[bs->pos4] += g * bs->w4;
                        }
                    }
                }
            }
        }
    }

    glorp_free(precalc);
}
