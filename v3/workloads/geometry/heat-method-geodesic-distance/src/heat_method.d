module heat_method;

import arena;
import mesh;
import cotan;
import sparse_cholesky;

struct GeodesicResult {
    bool ok;
    double max_dist_q0;
    double max_dist_q1;
    double mean_eikonal_q0;
    double mean_eikonal_q1;
    double heat_res_q0;
    double poisson_res_q0;
    size_t heat_nnz_l;
    size_t poisson_nnz_l;
    ulong field_hash;
}

pragma(inline, true)
private long quantize(double v, double scale) @nogc nothrow {
    double s = v * scale;
    return cast(long)(s >= 0.0 ? s + 0.5 : s - 0.5);
}

/// Run the full Crane Heat Method pipeline on a 3D manifold mesh:
///  1. Assemble cotangent Laplacian L_c and heat operator H = M + t*L_c.
///  2. Prefactor BOTH H and pinned L_c once with Memory64 RCM Sparse Cholesky.
///  3. Solve TWO geodesic queries simultaneously (Query 0: single-source all-vertex geodesic,
///     Query 1: multi-source Voronoi geodesic distance field) using SIMD 2-RHS solves.
///  4. Verify linear residuals, Eikonal gradient unit-norm property, and hash results via XXH64.
GeodesicResult runHeatMethodOnMesh(
    Arena* a,
    const Mesh* m,
    const uint[] src_q0,
    const uint[] src_q1,
    double t_scale,
    ulong hash_seed
) @nogc nothrow {
    GeodesicResult res;
    res.ok = false;

    size_t nv = m.nv;
    size_t nf = nv - 1;
    size_t pin_vid = 0;

    // 1. Build differential operators
    CotanOperators ops = buildCotanOperators(a, m, pin_vid, t_scale);

    // 2. Prefactor H = M + t*L_c and pinned Poisson L_c ONCE
    SparseCholesky chol_heat = factorizeSPD(a, &ops.heat_op);
    if (!chol_heat.ok) return res;
    SparseCholesky chol_poisson = factorizeSPD(a, &ops.poisson_free);
    if (!chol_poisson.ok) return res;

    // 3. Prepare Kronecker delta initial heat impulses for both queries
    auto delta0 = a.allocZero!double(nv);
    auto delta1 = a.allocZero!double(nv);
    for (size_t i = 0; i < src_q0.length; i++) delta0[src_q0[i]] = 1.0;
    for (size_t i = 0; i < src_q1.length; i++) delta1[src_q1[i]] = 1.0;

    auto u0 = a.alloc!double(nv);
    auto u1 = a.alloc!double(nv);

    // Step 1: Backward-Euler heat diffusion solve (M + t*L_c) u = delta
    solve2(&chol_heat, delta0, delta1, u0, u1);
    double heat_res0 = computeRelativeResidual(&ops.heat_op, u0, delta0);
    if (heat_res0 > 1e-8) return res;

    // Step 2: Per-triangle normalized gradient X = -grad(u)/||grad(u)|| & integrated divergence
    auto div0 = a.alloc!double(nv);
    auto div1 = a.alloc!double(nv);
    computeNormalizedGradDivergence2(m, &ops, u0, u1, div0, div1);

    // Pack free RHS (removing pin_vid)
    auto rhs_f0 = a.alloc!double(nf);
    auto rhs_f1 = a.alloc!double(nf);
    for (size_t v = 0; v < nv; v++) {
        if (v == pin_vid) continue;
        size_t fv = v > pin_vid ? v - 1 : v;
        rhs_f0[fv] = div0[v];
        rhs_f1[fv] = div1[v];
    }

    auto phi_f0 = a.alloc!double(nf);
    auto phi_f1 = a.alloc!double(nf);

    // Step 3: Poisson solve L_c * phi = rhs
    solve2(&chol_poisson, rhs_f0, rhs_f1, phi_f0, phi_f1);
    double poisson_res0 = computeRelativeResidual(&ops.poisson_free, phi_f0, rhs_f0);
    if (poisson_res0 > 1e-8) return res;

    // Unpack full phi arrays (with phi[pin_vid] = 0 before shift)
    auto phi0 = a.alloc!double(nv);
    auto phi1 = a.alloc!double(nv);
    phi0[pin_vid] = 0.0;
    phi1[pin_vid] = 0.0;
    for (size_t v = 0; v < nv; v++) {
        if (v == pin_vid) continue;
        size_t fv = v > pin_vid ? v - 1 : v;
        phi0[v] = phi_f0[fv];
        phi1[v] = phi_f1[fv];
    }

    // Shift geodesic distances so minimum is exactly 0.0
    double min0 = phi0[0], min1 = phi1[0];
    for (size_t v = 1; v < nv; v++) {
        if (phi0[v] < min0) min0 = phi0[v];
        if (phi1[v] < min1) min1 = phi1[v];
    }
    double max0 = 0.0, max1 = 0.0;
    for (size_t v = 0; v < nv; v++) {
        phi0[v] -= min0;
        phi1[v] -= min1;
        if (phi0[v] > max0) max0 = phi0[v];
        if (phi1[v] > max1) max1 = phi1[v];
    }

    // Verify Eikonal unit-gradient property ||grad(phi)|| ~ 1.0
    double eik0 = evaluateEikonalMeanNorm(m, &ops, phi0);
    double eik1 = evaluateEikonalMeanNorm(m, &ops, phi1);
    if (eik0 < 0.80 || eik0 > 1.20) return res;
    if (eik1 < 0.80 || eik1 > 1.20) return res;

    // Verify source vertices sit near the minimum of the geodesic distance field
    if (phi0[src_q0[0]] > 0.10 * max0) return res;

    // Quantize both full all-vertex geodesic fields into a contiguous i64 buffer and hash via vendored XXH64
    auto qbuf = a.alloc!long(2 * nv + 8);
    for (size_t v = 0; v < nv; v++) {
        qbuf[2 * v] = quantize(phi0[v], 1e6);
        qbuf[2 * v + 1] = quantize(phi1[v], 1e6);
    }
    qbuf[2 * nv + 0] = quantize(max0, 1e6);
    qbuf[2 * nv + 1] = quantize(max1, 1e6);
    qbuf[2 * nv + 2] = quantize(eik0, 1e6);
    qbuf[2 * nv + 3] = quantize(eik1, 1e6);
    qbuf[2 * nv + 4] = cast(long)chol_heat.nnz_l;
    qbuf[2 * nv + 5] = cast(long)chol_poisson.nnz_l;
    qbuf[2 * nv + 6] = cast(long)nv;
    qbuf[2 * nv + 7] = cast(long)m.nt;

    res.ok = true;
    res.max_dist_q0 = max0;
    res.max_dist_q1 = max1;
    res.mean_eikonal_q0 = eik0;
    res.mean_eikonal_q1 = eik1;
    res.heat_res_q0 = heat_res0;
    res.poisson_res_q0 = poisson_res0;
    res.heat_nnz_l = chol_heat.nnz_l;
    res.poisson_nnz_l = chol_poisson.nnz_l;
    res.field_hash = XXH64(qbuf.ptr, qbuf.length * long.sizeof, hash_seed);
    return res;
}
