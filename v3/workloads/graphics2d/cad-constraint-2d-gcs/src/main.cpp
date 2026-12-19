#include <stddef.h>
#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "gcs.hpp"

namespace {

// Sketch 0: Four-bar planar linkage (crank + coupler + rocker + ground anchors)
// Vars: P0(0,1), P1(2,3), P2(4,5), P3(6,7)
const char *SKETCH_FOUR_BAR = R"json({
  "vars": [0.2, -0.1, 18.0, 26.0, 68.0, 38.0, 80.5, 0.2],
  "constraints": [
    {"kind": "fixed_x", "idx": [0], "param": 0.0},
    {"kind": "fixed_y", "idx": [1], "param": 0.0},
    {"kind": "fixed_x", "idx": [6], "param": 80.0},
    {"kind": "fixed_y", "idx": [7], "param": 0.0},
    {"kind": "distance", "idx": [0, 1, 2, 3], "param": 32.0},
    {"kind": "distance", "idx": [2, 3, 4, 5], "param": 56.0},
    {"kind": "distance", "idx": [4, 5, 6, 7], "param": 44.0},
    {"kind": "fixed_x", "idx": [2], "param": 16.0}
  ]
})json";

// Sketch 1: Slider-crank mechanism + perpendicular guide rail + equal-length coupler struts
// Vars: O(0,1), A(2,3), B(4,5), C(6,7), D(8,9)
const char *SKETCH_SLIDER_CRANK = R"json({
  "vars": [0.1, 0.1, 20.0, 19.0, 74.0, 1.5, 74.5, 22.0, 20.2, 2.0],
  "constraints": [
    {"kind": "fixed_x", "idx": [0], "param": 0.0},
    {"kind": "fixed_y", "idx": [1], "param": 0.0},
    {"kind": "distance", "idx": [0, 1, 2, 3], "param": 28.0},
    {"kind": "distance", "idx": [2, 3, 4, 5], "param": 58.0},
    {"kind": "fixed_y", "idx": [5], "param": 0.0},
    {"kind": "vertical", "idx": [4, 6], "param": 0.0},
    {"kind": "distance", "idx": [4, 5, 6, 7], "param": 24.0},
    {"kind": "perpendicular", "idx": [0, 1, 4, 5, 6, 7], "param": 0.0},
    {"kind": "horizontal", "idx": [1, 9], "param": 0.0},
    {"kind": "equal_length", "idx": [0, 1, 8, 9, 4, 5], "param": 0.0}
  ]
})json";

// Sketch 2: CNC bracket with tangent fillet circles & point-on-circle flange
// Vars: P0(0,1), P1(2,3), P2(4,5), C1(6,7, r1=8), C2(9,10, r2=11), Q(12,13)
const char *SKETCH_TANGENT_BRACKET = R"json({
  "vars": [0.1, 0.1, 98.0, 1.2, 99.0, 62.0, 74.0, 34.0, 14.5, 42.0, 33.0, 16.0, 74.5, 48.0],
  "constraints": [
    {"kind": "fixed_x", "idx": [0], "param": 0.0},
    {"kind": "fixed_y", "idx": [1], "param": 0.0},
    {"kind": "horizontal", "idx": [1, 3], "param": 0.0},
    {"kind": "distance", "idx": [0, 1, 2, 3], "param": 100.0},
    {"kind": "perpendicular", "idx": [0, 1, 2, 3, 4, 5], "param": 0.0},
    {"kind": "distance", "idx": [2, 3, 4, 5], "param": 64.0},
    {"kind": "fixed_x", "idx": [8], "param": 15.0},
    {"kind": "fixed_x", "idx": [11], "param": 18.0},
    {"kind": "tangent_line_circle", "idx": [0, 1, 2, 3, 6, 7], "param": 15.0},
    {"kind": "tangent_line_circle", "idx": [2, 3, 4, 5, 6, 7], "param": 15.0},
    {"kind": "tangent_circle_circle", "idx": [6, 7, 8, 9, 10, 11], "param": 0.0},
    {"kind": "fixed_y", "idx": [10], "param": 34.0},
    {"kind": "point_on_circle", "idx": [12, 13, 6, 7, 8], "param": 0.0},
    {"kind": "fixed_x", "idx": [12], "param": 85.0}
  ]
})json";

// Sketch 3: Symmetric A-frame truss with parallel crossbeam & fixed base span
// Vars: L(0,1), R(2,3), T(4,5), ML(6,7), MR(8,9)
const char *SKETCH_TRUSS = R"json({
  "vars": [-48.0, 0.2, 51.0, -0.3, 2.5, 76.0, -24.0, 39.0, 26.0, 41.0],
  "constraints": [
    {"kind": "fixed_x", "idx": [0], "param": -50.0},
    {"kind": "fixed_y", "idx": [1], "param": 0.0},
    {"kind": "fixed_x", "idx": [2], "param": 50.0},
    {"kind": "fixed_y", "idx": [3], "param": 0.0},
    {"kind": "distance", "idx": [0, 1, 4, 5], "param": 90.0},
    {"kind": "equal_length", "idx": [0, 1, 4, 5, 2, 3], "param": 0.0},
    {"kind": "distance", "idx": [0, 1, 6, 7], "param": 45.0},
    {"kind": "parallel", "idx": [0, 1, 6, 7, 4, 5], "param": 0.0},
    {"kind": "distance", "idx": [2, 3, 8, 9], "param": 45.0},
    {"kind": "parallel", "idx": [2, 3, 8, 9, 4, 5], "param": 0.0}
  ]
})json";

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    const char *sketches[4] = {
        SKETCH_FOUR_BAR,
        SKETCH_SLIDER_CRANK,
        SKETCH_TANGENT_BRACKET,
        SKETCH_TRUSS,
    };

    uint64_t acc = glorp_fnv1a64_init();
    for (uint32_t s = 0; s < 4; ++s) {
        // Solve each sketch from 2 perturbed parameterizations
        for (uint32_t pass = 0; pass < 2; ++pass) {
            SketchProblem prob{};
            if (!parse_sketch_json(sketches[s], s * 2 + pass, prob)) {
                return 0;
            }
            if (pass == 1) {
                for (size_t i = 0; i < prob.num_vars; ++i) {
                    prob.q[i] += (i & 1) ? 1.75 : -1.5;
                }
            }
            SolveStats st = solve_gcs_lm(prob, 45);
            acc = glorp_fnv1a64_u64(acc, st.num_vars);
            acc = glorp_fnv1a64_u64(acc, st.num_cons);
            acc = glorp_fnv1a64_u64(acc, st.lm_iters);
            acc = glorp_fnv1a64_u64(acc, st.exn_recoveries);
            acc = glorp_fnv1a64_u64(acc, static_cast<uint64_t>(static_cast<int64_t>(st.final_rms * 100000.0)));
            acc = glorp_fnv1a64_u64(acc, st.q_hash);
        }
    }
    return XXH64(&acc, sizeof(acc), 0x20260003ULL);
}
