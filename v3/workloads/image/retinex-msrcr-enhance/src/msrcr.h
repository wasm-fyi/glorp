#ifndef GLORP_MSRCR_H
#define GLORP_MSRCR_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    int width;
    int height;
    float *r;
    float *g;
    float *b;
} ImagePlanesF32;

typedef struct {
    float sigmas[3];
    float weights[3];
    float alpha;
    float beta;
    float gain;
    float offset;
    float low_clip;
    float high_clip;
} MsrcrParams;

void msrcr_enhance(const ImagePlanesF32 *src,
                   uint8_t *dst_rgb,
                   const MsrcrParams *params,
                   uint64_t *out_stats_hash);

#endif /* GLORP_MSRCR_H */
