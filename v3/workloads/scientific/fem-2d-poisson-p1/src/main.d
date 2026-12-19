module main;

import math_pure;
import mesh_2d;
import fem_assemble;
import pcg_solver;

@nogc nothrow:

__gshared Mesh2D gMesh;
__gshared CsrSystem gSys;
__gshared double[MAX_NODES] gSol = 0.0;

private ulong fnvMix(ulong h, ulong v) {
    h ^= v;
    h *= 0x100000001b3UL;
    return h;
}

extern(C) ulong benchmark() {
    ulong h = 0xcbf29ce484222325UL;

    // Solve 2D P1 Poisson FEM on both L-shaped re-entrant domain and perturbed unit square
    int[2] sides = [ 28, 26 ];
    for (int mode = 0; mode < 2; mode++) {
        buildMesh2D(&gMesh, sides[mode], mode);
        assemblePoissonP1(&gMesh, &gSys, mode);
        PcgResult res = solvePcg(&gSys, gSol.ptr, 450);

        h = fnvMix(h, cast(ulong)gMesh.num_nodes);
        h = fnvMix(h, cast(ulong)gMesh.num_tris);
        h = fnvMix(h, cast(ulong)gSys.nnz);
        h = fnvMix(h, cast(ulong)res.iters);
        h = fnvMix(h, cast(ulong)qroundD(res.l2_norm * 1e9));
        h = fnvMix(h, cast(ulong)qroundD(res.energy_norm * 1e8));

        for (int i = 0; i < gSys.n; i += 3) {
            h = fnvMix(h, cast(ulong)qroundD(gSol[i] * 1e8));
        }
    }

    return h ^ (h >> 31);
}
