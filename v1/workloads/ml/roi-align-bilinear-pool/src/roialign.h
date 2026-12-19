#ifndef ROIALIGN_H
#define ROIALIGN_H

#include <stdint.h>

typedef struct {
    uint32_t batch_idx;
    float x1;
    float y1;
    float x2;
    float y2;
} RoiBox;

typedef struct {
    uint32_t pos1;
    uint32_t pos2;
    uint32_t pos3;
    uint32_t pos4;
    float w1;
    float w2;
    float w3;
    float w4;
    uint8_t valid;
} BilinearSample;

void roi_align_forward(const float *input, uint32_t channels, uint32_t height, uint32_t width,
                       const RoiBox *rois, uint32_t num_rois, float spatial_scale,
                       uint32_t pooled_h, uint32_t pooled_w, int sampling_ratio,
                       int aligned, float *output);

void roi_align_backward(const float *grad_output, uint32_t channels, uint32_t height,
                        uint32_t width, const RoiBox *rois, uint32_t num_rois,
                        float spatial_scale, uint32_t pooled_h, uint32_t pooled_w,
                        int sampling_ratio, int aligned, float *grad_input);

#endif
