#pragma once
#include <stddef.h>
#include <stdint.h>

enum ConstraintKind : uint8_t {
    C_FIXED_X = 0,
    C_FIXED_Y = 1,
    C_COINCIDENT_X = 2,
    C_COINCIDENT_Y = 3,
    C_DISTANCE = 4,
    C_HORIZONTAL = 5,
    C_VERTICAL = 6,
    C_PERPENDICULAR = 7,
    C_PARALLEL = 8,
    C_POINT_ON_CIRCLE = 9,
    C_TANGENT_LINE_CIRCLE = 10,
    C_TANGENT_CIRCLE_CIRCLE = 11,
    C_EQUAL_LENGTH = 12,
};

struct Constraint {
    ConstraintKind kind;
    int32_t idx[6]; // variable indices into q[] (x, y, or r)
    double param;   // target distance, coordinate, or fixed radius
};

static constexpr size_t MAX_VARS = 48;
static constexpr size_t MAX_CONS = 64;

struct SketchProblem {
    uint32_t id;
    size_t num_vars;
    size_t num_cons;
    double q[MAX_VARS];
    Constraint cons[MAX_CONS];
};

struct SolveStats {
    uint32_t num_vars;
    uint32_t num_cons;
    uint32_t lm_iters;
    uint32_t exn_recoveries;
    double initial_rms;
    double final_rms;
    uint64_t q_hash;
};

bool parse_sketch_json(const char *json_src, uint32_t id, SketchProblem &out);
SolveStats solve_gcs_lm(SketchProblem &prob, uint32_t max_iters);

extern "C" {
int32_t gcs_guarded_pivot_check(double pivot, double min_tol, double resid_ratio);
}
