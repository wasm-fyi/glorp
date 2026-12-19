module mps_types;

nothrow @nogc:

enum uint PT_FLUID = 0;
enum uint PT_WALL  = 1;
enum uint PT_DUMMY = 2;
enum uint PT_HULL  = 3;

enum uint MAX_PARTICLES = 1200;
enum uint MAX_NBRS_PER_P = 48;
enum uint HASH_NX = 44;
enum uint HASH_NY = 36;
enum uint HASH_CELLS = HASH_NX * HASH_NY;

enum float L0 = 0.04f;                  // Initial particle spacing (4 cm)
enum float RE_NUM = 2.1f * L0;          // Radius for number density & gradient
enum float RE_LAP = 3.1f * L0;          // Radius for Laplacian
enum float R_COLL = 0.5f * L0;          // Particle collision distance
enum float RHO0 = 1000.0f;              // Water density (kg/m^3)
enum float NU_VISC = 1.0e-3f;           // Kinematic viscosity (numerical stabilization)
enum float GRAVITY = -9.81f;
enum float BETA_SURF = 0.97f;           // Free-surface threshold n* < 0.97 * n0
enum float GAMMA_DIV = 0.05f;           // Tanaka-Masunaga divergence blend

struct MpsState {
    uint count;
    uint fluid_end;
    uint hull_start;
    uint hull_end;

    float n0 = 0.0f;
    float lambda_lap = 0.0f;
    float dt = 0.0f;
    float hull_y_offset = 0.0f;
    float peak_hull_p = 0.0f;
    uint total_cg_iters = 0;
    uint total_collisions = 0;

    uint[MAX_PARTICLES] ptype = 0;
    ubyte[MAX_PARTICLES] is_surface = 0;
    float[MAX_PARTICLES] px = 0.0f;
    float[MAX_PARTICLES] py = 0.0f;
    float[MAX_PARTICLES] vx = 0.0f;
    float[MAX_PARTICLES] vy = 0.0f;
    float[MAX_PARTICLES] vx_star = 0.0f;
    float[MAX_PARTICLES] vy_star = 0.0f;
    float[MAX_PARTICLES] px_star = 0.0f;
    float[MAX_PARTICLES] py_star = 0.0f;
    float[MAX_PARTICLES] n_star = 0.0f;
    float[MAX_PARTICLES] div_u = 0.0f;
    float[MAX_PARTICLES] press = 0.0f;

    // CG solver vectors
    float[MAX_PARTICLES] rhs = 0.0f;
    float[MAX_PARTICLES] diag = 0.0f;
    float[MAX_PARTICLES] cg_r = 0.0f;
    float[MAX_PARTICLES] cg_z = 0.0f;
    float[MAX_PARTICLES] cg_p = 0.0f;
    float[MAX_PARTICLES] cg_ap = 0.0f;

    // Spatial hash
    int[HASH_CELLS] cell_head = 0;
    int[MAX_PARTICLES] cell_next = 0;

    // Compact neighbor list (for Laplacian & PPE)
    uint[MAX_PARTICLES] nbr_cnt = 0;
    uint[MAX_PARTICLES * MAX_NBRS_PER_P] nbr_idx = 0;
    float[MAX_PARTICLES * MAX_NBRS_PER_P] nbr_w_lap = 0.0f;
    float[MAX_PARTICLES * MAX_NBRS_PER_P] nbr_w_num = 0.0f;
    float[MAX_PARTICLES * MAX_NBRS_PER_P] nbr_r2 = 0.0f;
}
