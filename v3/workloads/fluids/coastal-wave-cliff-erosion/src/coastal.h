#ifndef COASTAL_H
#define COASTAL_H

#include <stdint.h>
#include <stddef.h>

#define COAST_NX 128
#define COAST_NY 80
#define COAST_CELLS (COAST_NX * COAST_NY)

typedef struct {
    float elev[COAST_CELLS];        /* Surface elevation (m relative to MSL) */
    float sediment[COAST_CELLS];    /* Mobile beach/spit sediment thickness (m) */
    float rock_hard[COAST_CELLS];   /* Bedrock erodibility resistance */
    float notch_depth[COAST_CELLS]; /* Basal wave-cut notch undercut (m) */
    float wave_h[COAST_CELLS];      /* Significant wave height H_s (m) */
    float wave_ang[COAST_CELLS];    /* Wave propagation angle (rad from shore normal) */
    float wave_diss[COAST_CELLS];   /* Breaking wave dissipation flux */
    float flux_x[COAST_CELLS];      /* Longshore sediment flux */
    float flux_y[COAST_CELLS];      /* Cross-shore sediment flux */
    float scratch[COAST_CELLS];     /* Temporary double-buffer */
    uint64_t cliff_slumps;
    double total_eroded_vol;
    double total_spit_vol;
} CoastalModel;

void coastal_init_dem(CoastalModel *m);
void coastal_propagate_waves(CoastalModel *m, float h0, float period_s, float theta0);
void coastal_step_morphodynamics(CoastalModel *m, float dt_yr);
void coastal_run_epochs_tail(CoastalModel *m, int epoch, int total_epochs);

#endif /* COASTAL_H */
