#ifndef VQM_DETECTOR_H
#define VQM_DETECTOR_H

#include <stdint.h>
#include <stddef.h>

#define VQM_W 128
#define VQM_H 96
#define VQM_PIXELS (VQM_W * VQM_H)
#define VQM_FRAMES 8

typedef struct {
    uint32_t flat_pixels;
    uint32_t contour_edges;
    uint32_t block_discont_count;
    uint32_t blockiness_q8;
    uint32_t banding_score_q8;
    uint32_t flagged;
} vqm_frame_metrics_t;

void vqm_analyze_banding(const uint8_t *frame, uint8_t *mask_out, vqm_frame_metrics_t *out);
void vqm_analyze_blockiness(const uint8_t *frame, vqm_frame_metrics_t *out);

/* Imported from src/vqm_bank.wat */
void vqm_bank_reset(void);
void vqm_store_frame(int32_t idx, const void *src, uint64_t nbytes);
void vqm_load_frame(int32_t idx, void *dst, uint64_t nbytes);
void vqm_store_mask(int32_t idx, const void *src, uint64_t nbytes);
int32_t vqm_temporal_mask_diff(int32_t idx_a, int32_t idx_b, uint64_t nbytes);

#endif
