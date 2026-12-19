#ifndef TEB_TYPES_HPP
#define TEB_TYPES_HPP

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <math.h>
#include <wasm_simd128.h>

namespace teb {

static constexpr double kPi = 3.14159265358979323846;
static constexpr double kTwoPi = 6.28318530717958647692;
static constexpr int32_t MAX_TEB_POSES = 40;
static constexpr int32_t MAX_DYN_OBS = 6;

struct PoseSE2 {
    double x;
    double y;
    double theta;
};

struct DynObstacle {
    double x0, y0;
    double vx, vy;
    double radius;
};

struct TebConfig {
    double dt_ref;
    double dt_min;
    double dt_max;
    double v_max;
    double omega_max;
    double acc_lin_max;
    double acc_ang_max;
    double min_obs_dist;
    double w_time;
    double w_kin;
    double w_vel;
    double w_acc;
    double w_obs;
    double w_smooth;
};

struct TebBand {
    int32_t n_poses;
    PoseSE2 poses[MAX_TEB_POSES];
    double dt[MAX_TEB_POSES]; /* dt[0 .. n_poses-2] */
    DynObstacle obs[MAX_DYN_OBS];
    int32_t n_obs;
    TebConfig cfg;
};

static inline double wrap_angle(double a) {
    while (a > kPi) a -= kTwoPi;
    while (a < -kPi) a += kTwoPi;
    return a;
}

void init_teb_scenario(TebBand &band, int scenario_id);
void teb_auto_resize(TebBand &band);
int32_t evaluate_teb_residuals(const TebBand &band, double *res_out, double *weights_out, double *min_clr_out);
void optimize_teb_lm(TebBand &band, int outer_epochs, int inner_lm_iters);

} // namespace teb

extern "C" {
void gc_teb_reset(void);
void gc_teb_load_band(const teb::PoseSE2 *poses, const double *dts, int32_t n_poses);
uint64_t gc_teb_eval_chain(const teb::DynObstacle *obs, int32_t n_obs, double min_dist);
}

#endif
