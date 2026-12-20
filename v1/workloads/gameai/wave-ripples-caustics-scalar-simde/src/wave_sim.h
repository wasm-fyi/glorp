#ifndef WAVE_SIM_H
#define WAVE_SIM_H

#include <stdint.h>

#define WAVE_W 128
#define WAVE_H 128
#define WAVE_CELLS (WAVE_W * WAVE_H)

typedef struct {
    float *h_prev;
    float *h_curr;
    float *h_next;
    float *damping;
    float *caustic;
    float *nx;
    float *ny;
    float *nz;
    uint8_t *solid;
} WaveGrid;

void wave_grid_init(WaveGrid *g);
void wave_add_ripple(WaveGrid *g, int cx, int cy, float radius, float amp);
void wave_step(WaveGrid *g, float c2_dt2);
void wave_compute_normals_and_caustics(WaveGrid *g, float depth);

#endif
