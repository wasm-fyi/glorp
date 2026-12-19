#ifndef PACKER_TYPES_HPP
#define PACKER_TYPES_HPP

#include <stdint.h>
#include <stddef.h>

extern "C" {
    int32_t dee_prune_hinted(float diff, float thresh);
    int32_t metropolis_accept_hinted(float de, float boltz_u, float prob);
    int32_t quantize_energy_sat(double e);
}

static constexpr uint32_t NUM_POSITIONS = 44;
static constexpr uint32_t MAX_ROTAMERS = 18;
static constexpr uint32_t MAX_SC_ATOMS = 10;

enum AminoAcid : uint8_t {
    AA_VAL = 0,
    AA_LEU,
    AA_ILE,
    AA_PHE,
    AA_TYR,
    AA_TRP,
    AA_MET,
    AA_SER,
    AA_ASP,
    AA_GLU,
    AA_LYS,
    AA_HIS,
    AA_COUNT
};

struct Vec3f {
    float x, y, z;
};

struct BackboneRes {
    Vec3f n, ca, c, o, cb;
    float phi, psi;
    AminoAcid aa;
    uint8_t num_rotamers;
};

// SoA-friendly rotamer atom coordinates (padded to 12 for SIMD 4-lane loads)
struct Rotamer {
    float ax[12];
    float ay[12];
    float az[12];
    float radius[12];
    float eps[12];
    float charge[12];
    float lk_dgfree[12];
    float lk_lambda[12];
    uint8_t n_atoms;
    float chi1_deg;
    float chi2_deg;
    float e_dunbrack;
    bool alive;
};

struct NeighborEdge {
    uint16_t pos_a;
    uint16_t pos_b;
    uint16_t r_a;
    uint16_t r_b;
    float *e2; // size r_a * r_b
};

struct PackerProblem {
    BackboneRes *bb;
    Rotamer *rotamers; // [NUM_POSITIONS * MAX_ROTAMERS]
    float *e1;         // [NUM_POSITIONS * MAX_ROTAMERS]
    NeighborEdge *edges;
    uint32_t num_edges;
    // Adjacency list into edges[]
    uint32_t *adj_offsets; // [NUM_POSITIONS + 1]
    uint32_t *adj_edge_idx;
    uint16_t *adj_other_pos;
    uint8_t  *adj_is_first; // 1 if pos == pos_a, 0 if pos == pos_b
};

struct PackerResult {
    uint32_t initial_rotamers;
    uint32_t alive_after_goldstein;
    uint32_t alive_after_split_dee;
    uint32_t dee_rounds;
    uint32_t sa_accepts;
    float initial_energy;
    float final_energy;
    uint8_t chosen[NUM_POSITIONS];
};

void build_scaffold_and_rotamers(PackerProblem &prob, uint64_t seed);
void compute_energy_matrices(PackerProblem &prob);
PackerResult run_dee_and_annealing(PackerProblem &prob, uint64_t seed);

#endif
