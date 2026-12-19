module main;

import types;
import horizon;
import solver;

private __gshared NodeState g_nodes = void;
private __gshared BondGraph g_bonds = void;
private __gshared SpatialHash g_hash = void;
private __gshared ubyte[NUM_NODES] g_visited = void;
private __gshared uint[NUM_NODES] g_queue = void;

pragma(inline, true)
private ulong mixU64(ulong h, ulong v) @nogc nothrow pure {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

pragma(inline, true)
private ulong hashDouble(ulong h, double v) @nogc nothrow pure {
    const double norm = (v == 0.0) ? 0.0 : v;
    const ulong bits = *cast(const ulong*)&norm;
    return mixU64(h, bits);
}

extern (C) ulong benchmark() @nogc nothrow {
    // Soda-lime glass / brittle ceramic-concrete plate parameters
    MaterialParams mat;
    mat.dx = 0.002;                  // 2 mm lattice spacing (96mm x 48mm x 4mm plate)
    mat.horizon = 2.65 * mat.dx;     // Nonlocal horizon delta = 5.3 mm
    mat.bulk_k = 36.0e9;             // 36 GPa bulk modulus
    mat.shear_mu = 24.0e9;           // 24 GPa shear modulus
    mat.density = 2440.0;            // 2440 kg/m^3 glass density
    mat.crit_s0 = 0.0018;            // Critical stretch s0 for brittle crack nucleation/branching
    mat.damping = 1.6e6;             // High-frequency dispersion damping
    mat.dt = 1.6e-7;                 // Explicit CFL-stable timestep (0.16 us)
    mat.grip_vel = 6.5;              // Dynamic Mode-I tensile velocity (6.5 m/s)

    initSpecimen(g_nodes, mat);
    buildHorizonGraph(g_nodes, g_bonds, g_hash, mat);

    uint broken_total = 0;
    double fracture_energy = 0.0;
    enum uint NUM_STEPS = 120;

    ulong h = 14695981039346656037UL;
    h = mixU64(h, cast(ulong)g_bonds.num_bonds);

    for (uint step = 0; step < NUM_STEPS; step++) {
        stepOSBPeridynamics(g_nodes, g_bonds, mat, step, broken_total, fracture_energy);
        if ((step & 7) == 7) {
            h = mixU64(h, cast(ulong)broken_total);
            h = hashDouble(h, fracture_energy);
        }
    }

    const FractureDiagnostics diag = analyzeFractureTopology(
        g_nodes, g_bonds, mat, broken_total, fracture_energy, g_visited, g_queue
    );

    h = mixU64(h, cast(ulong)diag.broken_bonds);
    h = mixU64(h, cast(ulong)diag.damaged_nodes);
    h = mixU64(h, cast(ulong)diag.crack_components);
    h = hashDouble(h, diag.max_crack_x);
    h = hashDouble(h, diag.branch_span_y);
    h = hashDouble(h, diag.kinetic_energy);
    h = hashDouble(h, diag.strain_energy);
    h = hashDouble(h, diag.fracture_energy);

    // Hash final displacement, dilatation, and damage scalar fields
    for (uint i = 0; i < NUM_NODES; i++) {
        h = hashDouble(h, g_nodes.x[i] - g_nodes.x0[i]);
        h = hashDouble(h, g_nodes.y[i] - g_nodes.y0[i]);
        h = hashDouble(h, g_nodes.damage[i]);
        h = hashDouble(h, g_nodes.theta[i]);
    }

    // Hash intact bond bitmap in 64-bond words
    ulong word = 0;
    uint bit = 0;
    for (uint b = 0; b < g_bonds.num_bonds; b++) {
        if (g_bonds.intact[b] == 0) {
            word |= (1UL << bit);
        }
        bit++;
        if (bit == 64) {
            h = mixU64(h, word);
            word = 0;
            bit = 0;
        }
    }
    if (bit > 0) {
        h = mixU64(h, word);
    }

    // Final SplitMix64 avalanche
    h ^= h >> 30;
    h *= 0xbf58476d1ce4e5b9UL;
    h ^= h >> 27;
    h *= 0x94d049bb133111ebUL;
    h ^= h >> 31;
    return h;
}
