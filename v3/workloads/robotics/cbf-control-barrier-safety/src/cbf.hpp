#ifndef CBF_HPP
#define CBF_HPP

#include <stdint.h>
#include <stddef.h>

namespace cbf {

static constexpr int MAX_CONSTRAINTS = 48;

struct Vec3 {
    double x, y, z;
};

struct alignas(16) HalfSpaceBatch4 {
    float ax[4];
    float ay[4];
    float az[4];
    float b[4];
};

struct ConstraintSet {
    int count;
    int dim; // 2 or 3
    double a[MAX_CONSTRAINTS][3];
    double b[MAX_CONSTRAINTS]; // A_i . u >= b_i
};

struct QpSolution {
    double u[3];
    double slack;
    int active_count;
    int iterations;
    int used_slack;
    double max_violation;
};

struct DynamicObstacle {
    double px, py, pz;
    double vx, vy, vz;
    double radius;
    double safety_margin;
};

struct CapsuleObstacle {
    double ax, ay, az;
    double bx, by, bz;
    double radius;
};

// Solve minimal-intervention QP:
//   min_u  0.5 * sum_k w[k] * (u[k] - u_nom[k])^2
//   s.t.   a_i . u >= b_i   for i = 0 .. cs.count - 1
// Falls back to soft-CBF slack relaxation if hard constraints are infeasible.
QpSolution solve_cbf_qp(
    const ConstraintSet &cs,
    const double u_nom[3],
    const double weights[3],
    double slack_penalty
);

// Vectorized relaxed-SIMD batch evaluation of CBF margins (a_i . u - b_i)
// Returns minimum margin across all constraints in the batch.
float eval_batch_min_margin_simd(
    const HalfSpaceBatch4 *batches,
    int num_batches,
    float ux,
    float uy,
    float uz
);

uint64_t run_all_scenarios();

} // namespace cbf

#endif // CBF_HPP
