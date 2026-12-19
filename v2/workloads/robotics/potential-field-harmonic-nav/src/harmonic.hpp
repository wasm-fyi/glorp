#ifndef HARMONIC_HPP
#define HARMONIC_HPP

#include <stdint.h>

constexpr int GRID_W = 80;
constexpr int GRID_H = 80;
constexpr int GRID_N = GRID_W * GRID_H;

enum CellKind : uint8_t {
    CELL_FREE = 0,
    CELL_WALL = 1,
    CELL_GOAL = 2,
};

struct HarmonicGrid {
    alignas(16) float phi[GRID_N];
    alignas(16) float free_mask[GRID_N]; /* 1.0f if free interior cell, 0.0f if Dirichlet boundary */
    uint8_t kind[GRID_N];
    int goal_x;
    int goal_y;
};

struct NavResult {
    float final_x;
    float final_y;
    float path_len;
    float final_phi;
    int steps_taken;
    int reached_goal;
};

void build_maze_world(HarmonicGrid &grid);
int solve_harmonic_sor(HarmonicGrid &grid, int max_iters, float tol, float *out_residual);
NavResult navigate_harmonic_path(const HarmonicGrid &grid, float start_x, float start_y, int max_steps);

#endif /* HARMONIC_HPP */
