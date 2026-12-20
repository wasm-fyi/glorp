#pragma once
#include <stdint.h>

namespace mg3d {

constexpr int NUM_LEVELS = 5; // 32^3, 16^3, 8^3, 4^3, 2^3 interior cells

struct Level {
    int n;        // interior grid size per axis (32, 16, 8, 4, 2)
    int stride;   // n + 2 (includes 1-cell Dirichlet zero ghost border on all 6 faces)
    float h;      // grid spacing 1.0 / (n + 1)
    float* phi;
    float* rhs;
    float* res;
};

class MultigridPoisson3D {
public:
    bool init();
    void setup_vortex_rhs(int case_id);
    void vcycle(int level, int nu1, int nu2);
    float residual_l2(int level) const;
    uint64_t hash_solution() const;

private:
    Level levels_[NUM_LEVELS]{};

    void smooth_red_black(int level, int iterations);
    void compute_residual(int level);
    void restrict_3d(int fine_lvl);
    void prolongate_add_3d(int coarse_lvl);
};

} // namespace mg3d
