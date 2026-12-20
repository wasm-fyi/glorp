#ifndef THERMAL_LBM_H
#define THERMAL_LBM_H

#include <stdint.h>
#include <stdbool.h>

#define TLBM_NX 64
#define TLBM_NY 32
#define TLBM_NCELLS (TLBM_NX * TLBM_NY)
#define TLBM_Q9 9
#define TLBM_Q5 5

typedef struct {
    float *f;
    float *f_next;
    float *g;
    float *g_next;
    float *rho;
    float *ux;
    float *uy;
    float *temp;
    uint8_t *solid;
} ThermalLBM;

typedef struct {
    float mean_temp;
    float nusselt;
    float kinetic_energy;
    float max_speed;
    uint64_t checksum;
} ThermalStats;

bool tlbm_init(ThermalLBM *sim);
void tlbm_step(ThermalLBM *sim, int steps);
ThermalStats tlbm_stats(const ThermalLBM *sim);

#endif
