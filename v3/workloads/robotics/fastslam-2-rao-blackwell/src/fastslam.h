#ifndef FASTSLAM_H
#define FASTSLAM_H

#include <stdint.h>
#include <stddef.h>

#define NUM_PARTICLES 48
#define NUM_LANDMARKS 64
#define NUM_STEPS 120
#define MAX_OBS_PER_STEP 6

typedef struct {
    double x;
    double y;
    double theta;
} Pose2D;

typedef struct {
    int32_t lm_id;
    double range;
    double bearing;
} Observation;

typedef struct {
    double v;
    double omega;
    double dt;
} ControlCmd;

typedef struct {
    double x;
    double y;
    double p00;
    double p01;
    double p11;
    int32_t obs_cnt;
    int32_t pad;
} LandmarkEkf;

typedef struct {
    Pose2D true_poses[NUM_STEPS + 1];
    double lm_true[NUM_LANDMARKS][2];
    ControlCmd cmds[NUM_STEPS];
    int obs_count[NUM_STEPS];
    Observation obs[NUM_STEPS][MAX_OBS_PER_STEP];
} SlamDataset;

double wrap_angle(double a);
double sim_randn(uint64_t *rng);
void build_slam_dataset(int run_id, SlamDataset *ds);

/* FastSLAM 2.0 proposal sampling + importance weight + EKF landmark update */
double fastslam2_step_particle(
    Pose2D *pose,
    int particle_idx,
    const ControlCmd *cmd,
    const Observation *obs,
    int nobs,
    uint64_t *rng
);

uint64_t run_fastslam2_dataset(int run_id);

/* WasmGC CoW Landmark KD/BST tree & particle store bridge */
void gc_fastslam_reset(int num_particles);
void gc_particle_set_pose(int pid, double x, double y, double th, double log_w);
void gc_particle_get_pose(int pid, double *out4);
int gc_landmark_get(int pid, int lm_id, LandmarkEkf *out_lm);
void gc_landmark_cow_set(int pid, int lm_id, double x, double y, double p00, double p01, double p11, int obs_cnt);
void gc_fastslam_resample(const int32_t *indices, int num_particles);
double gc_eval_mahalanobis(double dx, double dy, double s00, double s01, double s11);
uint64_t gc_fastslam_digest(int best_pid);

#endif /* FASTSLAM_H */
