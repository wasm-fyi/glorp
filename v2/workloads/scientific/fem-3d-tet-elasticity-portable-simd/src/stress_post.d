module stress_post;

import math_pure;
import tet_mesh;
import elasticity_bsr;

@nogc nothrow:

struct StressSummary {
    double max_von_mises;
    double mean_von_mises;
    double total_strain_energy;
    double max_hydrostatic;
    uint yield_bins;
}

StressSummary computeStressField(const TetMesh* m, const BsrMatrix* bsr, const double* u) {
    StressSummary sum;
    sum.max_von_mises = 0.0;
    sum.mean_von_mises = 0.0;
    sum.total_strain_energy = 0.0;
    sum.max_hydrostatic = 0.0;
    sum.yield_bins = 0;

    double[3][4] gphi;
    double[12][6] B;
    double total_vol = 0.0;
    double vm_vol_sum = 0.0;

    for (int e = 0; e < m.num_tets; e++) {
        double vol = tetShapeGrads(m, e, gphi);
        if (vol <= 0.0) continue;
        buildVoigtB(gphi, B);

        double[12] ue;
        for (int a = 0; a < 4; a++) {
            int nid = m.tets[e][a];
            ue[a * 3 + 0] = u[nid * 3 + 0];
            ue[a * 3 + 1] = u[nid * 3 + 1];
            ue[a * 3 + 2] = u[nid * 3 + 2];
        }

        double[6] eps;
        for (int r = 0; r < 6; r++) {
            double s = 0.0;
            for (int c = 0; c < 12; c++) s += B[r][c] * ue[c];
            eps[r] = s;
        }

        double[6] sig;
        double e_dens = 0.0;
        for (int r = 0; r < 6; r++) {
            double s = 0.0;
            for (int k = 0; k < 6; k++) s += bsr.D_const[r][k] * eps[k];
            sig[r] = s;
            e_dens += 0.5 * eps[r] * s;
        }
        sum.total_strain_energy += vol * e_dens;

        double sxx = sig[0], syy = sig[1], szz = sig[2];
        double syz = sig[3], sxz = sig[4], sxy = sig[5];

        double d01 = sxx - syy;
        double d12 = syy - szz;
        double d20 = szz - sxx;
        double vm = sqrtD(0.5 * (d01 * d01 + d12 * d12 + d20 * d20 +
                          6.0 * (syz * syz + sxz * sxz + sxy * sxy)));
        double hydro = (sxx + syy + szz) / 3.0;

        if (vm > sum.max_von_mises) sum.max_von_mises = vm;
        if (absD(hydro) > sum.max_hydrostatic) sum.max_hydrostatic = absD(hydro);
        vm_vol_sum += vol * vm;
        total_vol += vol;

        if (vm > 25.0) sum.yield_bins += 1;
    }

    if (total_vol > 0.0) {
        sum.mean_von_mises = vm_vol_sum / total_vol;
    }
    return sum;
}
