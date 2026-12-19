#pragma once
#include <stdint.h>
#include <stddef.h>

namespace shanchen {

constexpr int NX = 64;
constexpr int NY = 48;
constexpr int NCELLS = NX * NY;
constexpr int Q = 9;

struct SimStats {
    float total_mass;
    float min_rho;
    float max_rho;
    float kinetic_energy;
    int32_t liquid_cells;
    int32_t vapor_cells;
    uint64_t field_hash;
};

class ShanChenLBM {
public:
    bool init();
    void step(int num_steps);
    SimStats compute_stats() const;

private:
    float* f_ = nullptr;
    float* f_next_ = nullptr;
    float* rho_ = nullptr;
    float* psi_ = nullptr;
    float* ux_ = nullptr;
    float* uy_ = nullptr;
    float* fx_ = nullptr;
    float* fy_ = nullptr;
    float* wall_psi_ = nullptr;
    uint8_t* solid_ = nullptr;

    void compute_macroscopic_and_psi();
    void compute_interaction_forces();
    void collide_and_stream();
};

} // namespace shanchen
