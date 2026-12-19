module types;

const uint NX = 64;
const uint NY = 40;
const uint CELLS = NX * NY;              // 2560 (divisible by 4 for SIMD128)
const uint U_NX = NX + 1;                // 65
const uint U_COUNT = U_NX * NY;          // 2600 (divisible by 4 for SIMD128)
const uint V_NY = NY + 1;                // 41
const uint V_COUNT = NX * V_NY;          // 2624 (divisible by 4 for SIMD128)
const uint MAX_PARTICLES = 4096;

const char CELL_AIR = 0;
const char CELL_FLUID = 1;
const char CELL_SOLID = 2;

const float CELL_SIZE = 0.125;           // 8.0m x 5.0m physical liquid tank
const float GRAVITY = -9.81;
const float FLIP_RATIO = 0.95;           // 95% FLIP / 5% PIC blender
const float REST_DENSITY = 4.0;          // Target ~4 particles per fluid cell

struct FlipGrid {
    // Staggered MAC velocity fields and FLIP velocity deltas
    float[U_COUNT] u;
    float[U_COUNT] u_prev;
    float[U_COUNT] u_delta;
    float[U_COUNT] u_weight;

    float[V_COUNT] v;
    float[V_COUNT] v_prev;
    float[V_COUNT] v_delta;
    float[V_COUNT] v_weight;

    // Pressure Poisson PCG solver work buffers
    float[CELLS] p;
    float[CELLS] div;
    float[CELLS] r;
    float[CELLS] z;
    float[CELLS] d;
    float[CELLS] ap;
    float[CELLS] inv_diag;
    float[CELLS] density;

    // Cell classification & face validity masks
    char[CELLS] cell;
    char[CELLS] solid_mask;
    char[U_COUNT] u_valid;
    char[U_COUNT] u_valid_tmp;
    char[V_COUNT] v_valid;
    char[V_COUNT] v_valid_tmp;

    // Spatial hash linked list for O(N) particle separation
    int[CELLS] cell_head;
    int[MAX_PARTICLES] next_p;
}

struct ParticleSystem {
    float[MAX_PARTICLES] px;
    float[MAX_PARTICLES] py;
    float[MAX_PARTICLES] vx;
    float[MAX_PARTICLES] vy;
    uint count;
}

struct SimStats {
    float total_ke;
    float max_speed;
    float peak_height;
    float div_before_sum;
    float div_after_sum;
    uint splash_count;
    uint pcg_iters;
}

fn uint idx_cell(uint i, uint j) @inline {
    return j * NX + i;
}

fn uint idx_u(uint i, uint j) @inline {
    return j * U_NX + i;
}

fn uint idx_v(uint i, uint j) @inline {
    return j * NX + i;
}
