#ifndef RCPSP_H
#define RCPSP_H

#include <stdint.h>
#include <stdbool.h>

#define MAX_JOBS 64
#define MAX_DEG  12
#define NUM_RES  4
#define MAX_HORIZON 1024

typedef struct {
    int n_jobs;
    int cap[NUM_RES];
    int dur[MAX_JOBS];
    int req[MAX_JOBS][NUM_RES];
    int pred_cnt[MAX_JOBS];
    int preds[MAX_JOBS][MAX_DEG];
    int succ_cnt[MAX_JOBS];
    int succs[MAX_JOBS][MAX_DEG];
    int horizon;
} RCPSPInstance;

typedef struct {
    int order[MAX_JOBS];
    int start[MAX_JOBS];
    int finish[MAX_JOBS];
    int makespan;
} Schedule;

/* sgs.c */
int compute_cpm_lower_bound(const RCPSPInstance *inst);
void build_topo_order(const RCPSPInstance *inst, int *order, uint64_t *rng);
void serial_sgs_decode(const RCPSPInstance *inst, Schedule *sched);
void parallel_sgs_decode(const RCPSPInstance *inst, const int *priority_rank, Schedule *sched);
void double_justify(const RCPSPInstance *inst, Schedule *sched);
bool verify_schedule(const RCPSPInstance *inst, const Schedule *sched);
uint64_t skyline_energy_simd(const RCPSPInstance *inst, const Schedule *sched);

/* ga.c */
Schedule run_bipop_ga(const RCPSPInstance *inst, int pop_size, int generations, uint64_t seed);

/* instances.c */
void gen_rcpsp_instance(RCPSPInstance *inst, int kind, uint64_t seed);

#endif /* RCPSP_H */
