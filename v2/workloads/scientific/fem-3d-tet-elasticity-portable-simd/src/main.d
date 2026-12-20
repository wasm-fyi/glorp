module main;

import math_pure;
import tet_mesh;
import elasticity_bsr;
import ic0_pcg;
import stress_post;

@nogc nothrow:

__gshared TetMesh gMesh;
__gshared BsrMatrix gBsr;
__gshared BlockIc0Precond gIc0;
__gshared double[MAX_NODES3D * 3] gDisp = 0.0;

private ulong fnvMix(ulong h, ulong v) {
    h ^= v;
    h *= 0x100000001b3UL;
    return h;
}

extern(C) ulong benchmark() {
    ulong h = 0xcbf29ce484222325UL;

    // Two 3D solid elasticity cases:
    //   0: Structural Steel (E=210 GPa, nu=0.30) cantilever bending + torsion
    //   1: Aluminum Alloy (E=70 GPa, nu=0.33) axial compression + transverse shear
    double[2] E_vals  = [ 210.0, 70.0 ];
    double[2] nu_vals = [ 0.30,  0.33 ];

    for (int lc = 0; lc < 2; lc++) {
        buildCantileverTetMesh(&gMesh, 12, 6, 6, lc);
        assembleElasticityBsr(&gMesh, &gBsr, E_vals[lc], nu_vals[lc], lc);
        buildBlockIc0(&gBsr, &gIc0);
        Ic0PcgStats st = solveIc0Pcg(&gBsr, &gIc0, gDisp.ptr, 320);
        StressSummary sum = computeStressField(&gMesh, &gBsr, gDisp.ptr);

        h = fnvMix(h, cast(ulong)gMesh.num_nodes);
        h = fnvMix(h, cast(ulong)gMesh.num_tets);
        h = fnvMix(h, cast(ulong)gBsr.nnzb);
        h = fnvMix(h, cast(ulong)st.iters);
        h = fnvMix(h, cast(ulong)qroundD(st.max_disp * 1e9));
        h = fnvMix(h, cast(ulong)qroundD(sum.max_von_mises * 1e6));
        h = fnvMix(h, cast(ulong)qroundD(sum.mean_von_mises * 1e6));
        h = fnvMix(h, cast(ulong)qroundD(sum.total_strain_energy * 1e9));
        h = fnvMix(h, cast(ulong)sum.yield_bins);

        int ndof = gMesh.num_nodes * 3;
        for (int i = 0; i < ndof; i += 6) {
            h = fnvMix(h, cast(ulong)qroundD(gDisp[i] * 1e9));
        }
    }

    return h ^ (h >> 31);
}
