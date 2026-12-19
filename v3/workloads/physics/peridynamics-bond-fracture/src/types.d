module types;

import ldc.intrinsics : llvm_sqrt;

enum uint NX = 48;
enum uint NY = 24;
enum uint NZ = 2;
enum uint NUM_NODES = NX * NY * NZ; // 2304 material points
enum uint MAX_BONDS = 160_000;      // CSR directed horizon bonds

enum uint GRID_CX = 20;
enum uint GRID_CY = 12;
enum uint GRID_CZ = 2;
enum uint NUM_CELLS = GRID_CX * GRID_CY * GRID_CZ;

enum ubyte BC_FREE = 0;
enum ubyte BC_TOP_GRIP = 1;
enum ubyte BC_BOT_GRIP = 2;
enum ubyte BC_NOTCH_PULSE = 3;

struct MaterialParams {
    double dx;          // lattice spacing (m)
    double horizon;     // nonlocal horizon radius delta (m)
    double bulk_k;      // bulk modulus K (Pa)
    double shear_mu;    // shear modulus mu (Pa)
    double density;     // mass density rho (kg/m^3)
    double crit_s0;     // critical bond stretch s0 for fracture
    double damping;     // viscous bond damping coefficient
    double dt;          // explicit timestep (s)
    double grip_vel;    // prescribed Mode-I tensile grip velocity (m/s)
}

struct NodeState {
    double[NUM_NODES] x0;
    double[NUM_NODES] y0;
    double[NUM_NODES] z0;

    double[NUM_NODES] x;
    double[NUM_NODES] y;
    double[NUM_NODES] z;

    double[NUM_NODES] vx;
    double[NUM_NODES] vy;
    double[NUM_NODES] vz;

    double[NUM_NODES] ax;
    double[NUM_NODES] ay;
    double[NUM_NODES] az;

    double[NUM_NODES] fx;
    double[NUM_NODES] fy;
    double[NUM_NODES] fz;

    double[NUM_NODES] vol;
    double[NUM_NODES] m_weight;
    double[NUM_NODES] init_vol_sum;
    double[NUM_NODES] theta;
    double[NUM_NODES] damage;

    ubyte[NUM_NODES] bc_type;
}

struct BondGraph {
    uint num_bonds;
    uint[NUM_NODES + 1] row_ptr;
    uint[MAX_BONDS] nbr_idx;
    uint[MAX_BONDS] dual_idx;
    double[MAX_BONDS] xi_len;
    double[MAX_BONDS] omega;
    double[MAX_BONDS] eff_vol;
    double[MAX_BONDS] ext_e;
    double[MAX_BONDS] scalar_t;
    ubyte[MAX_BONDS] intact;
}

struct SpatialHash {
    int[NUM_CELLS] cell_head;
    int[NUM_NODES] node_next;
}

struct FractureDiagnostics {
    uint broken_bonds;
    uint damaged_nodes;
    uint crack_components;
    double max_crack_x;
    double branch_span_y;
    double kinetic_energy;
    double strain_energy;
    double fracture_energy;
}

pragma(inline, true)
double fastSqrt(double v) @nogc nothrow pure {
    return llvm_sqrt(v);
}

pragma(inline, true)
double fastAbs(double v) @nogc nothrow pure {
    return v < 0.0 ? -v : v;
}

pragma(inline, true)
double fastMin(double a, double b) @nogc nothrow pure {
    return a < b ? a : b;
}

pragma(inline, true)
double fastMax(double a, double b) @nogc nothrow pure {
    return a > b ? a : b;
}
