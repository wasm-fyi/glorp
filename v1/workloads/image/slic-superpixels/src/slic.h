#ifndef SLIC_H
#define SLIC_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    int width;
    int height;
    uint8_t *rgb; /* width * height * 3 */
} SlicImage;

typedef struct {
    float l;
    float a;
    float b;
    float x;
    float y;
} SlicCenter;

typedef struct {
    int num_clusters;
    int num_final_labels;
    int boundary_pixels;
    float mean_lab_err;
    uint64_t digest;
} SlicResult;

void synth_generate_scene(SlicImage *img, uint32_t seed);
SlicResult slic_segment(const SlicImage *img, int step_s, float compactness_m, int iterations);

#endif /* SLIC_H */
