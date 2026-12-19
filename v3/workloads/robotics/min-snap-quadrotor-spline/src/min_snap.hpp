#ifndef MIN_SNAP_HPP
#define MIN_SNAP_HPP

#include <stddef.h>
#include <stdint.h>
#include "glorp_shim.h"

constexpr int MAX_SEGS = 12;
constexpr int ORDER7 = 8; /* 7th-order polynomial: c0..c7 */

struct Vec3 {
    double x, y, z;
};

struct CorridorBox {
    Vec3 lo;
    Vec3 hi;
};

struct Waypoint {
    Vec3 pos;
    double yaw;
};

struct FlatnessState {
    double thrust;
    Vec3 omega;
    double tilt_rad;
    double snap_norm;
};

struct TrajectoryResult {
    double total_snap_cost;
    double max_thrust;
    double max_tilt_rad;
    int32_t corridor_breaches_caught;
    int32_t active_set_iters;
    int32_t num_segments;
    double flatness_checksum;
};

/* WAT Wasm 3.0 exceptions + typed-function-references corridor guard */
extern "C" {
    int32_t minsnap_check_corridor_exn(const double *coeffs, double t, double lo, double hi, double *out_val);
    double  minsnap_eval_poly_ref(const double *coeffs, double t, int32_t deriv_order);
}

bool solve_min_snap_axis(const double *waypoints, const double *seg_times, int32_t num_segs,
                         const double *corr_lo, const double *corr_hi,
                         double *out_coeffs, double *out_cost,
                         int32_t *out_breaches, int32_t *out_iters);

TrajectoryResult run_quadrotor_mission(const Waypoint *wps, int32_t num_wps,
                                       const CorridorBox *corridors,
                                       const double *init_times, int32_t refine_time_steps);

#endif // MIN_SNAP_HPP
