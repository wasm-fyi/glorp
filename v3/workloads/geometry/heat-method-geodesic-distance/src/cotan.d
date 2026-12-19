module cotan;

import arena;
import mesh;

struct TriGeom {
    Vec3 normal;
    double area;
    double[3] half_cot; // half_cot[k] opposite local vertex k
}

struct SymCSR {
    size_t n;
    const(size_t)[] rowptr;
    const(uint)[] colidx;
    double[] vals; // off-diagonal symmetric entries (both (i,j) and (j,i))
    double[] diag;
}

struct CotanOperators {
    TriGeom[] tri_geom;
    double[] vertex_mass;
    SymCSR laplacian_full; // full cotangent Laplacian L_c (for residual checks)
    SymCSR heat_op;        // H = M + t * L_c (SPD on all nv vertices)
    SymCSR poisson_free;   // L_c with pin_vid eliminated (SPD on nv - 1 vertices)
    size_t pin_vid;
    double timestep;
}

private void addEntry(const(size_t)[] rowptr, const(uint)[] colidx, double[] vals, size_t row, uint col, double delta) @nogc nothrow {
    size_t lo = rowptr[row];
    size_t hi = rowptr[row + 1];
    while (lo < hi) {
        size_t mid = lo + ((hi - lo) >> 1);
        uint c = colidx[mid];
        if (c == col) {
            vals[mid] += delta;
            return;
        } else if (c < col) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
}

/// Build cotangent Laplacian, lumped mass matrix, heat diffusion operator H = M + t*L_c,
/// and pinned Poisson operator L_c_free (with pin_vid removed).
CotanOperators buildCotanOperators(Arena* a, const Mesh* m, size_t pin_vid, double t_scale) @nogc nothrow {
    size_t nv = m.nv;
    size_t nt = m.nt;
    double timestep = t_scale * m.mean_edge_len * m.mean_edge_len;

    auto tri_geom = a.alloc!TriGeom(nt);
    auto vmass = a.allocZero!double(nv);

    // Clone adjacency CSR structure for full L_c and H
    size_t total_adj = m.v_rowptr[nv];
    auto l_vals = a.allocZero!double(total_adj);
    auto l_diag = a.allocZero!double(nv);

    for (size_t t = 0; t < nt; t++) {
        Tri tr = m.tris[t];
        Vec3 p0 = m.positions[tr.v0];
        Vec3 p1 = m.positions[tr.v1];
        Vec3 p2 = m.positions[tr.v2];

        Vec3 e01 = p1 - p0;
        Vec3 e02 = p2 - p0;
        Vec3 e12 = p2 - p1;

        Vec3 cr = e01.cross(e02);
        double dbl_area = cr.norm();
        double area = 0.5 * dbl_area;
        Vec3 n_hat = cr.scale(1.0 / dmax(1e-18, dbl_area));

        double inv_2dbl = 0.5 / dmax(1e-18, dbl_area);
        double c0 = dmax(1e-7, e01.dot(e02) * inv_2dbl);      // opp edge (1,2)
        double c1 = dmax(1e-7, (-e01.dot(e12)) * inv_2dbl);   // opp edge (2,0)
        double c2 = dmax(1e-7, e02.dot(e12) * inv_2dbl);      // opp edge (0,1)

        tri_geom[t].normal = n_hat;
        tri_geom[t].area = area;
        tri_geom[t].half_cot[0] = c0;
        tri_geom[t].half_cot[1] = c1;
        tri_geom[t].half_cot[2] = c2;

        double third_a = area / 3.0;
        vmass[tr.v0] += third_a;
        vmass[tr.v1] += third_a;
        vmass[tr.v2] += third_a;

        // Accumulate L_c: diag += w, off-diag -= w
        uint[3] vs = [tr.v0, tr.v1, tr.v2];
        size_t[2][3] edges = [[1, 2], [2, 0], [0, 1]];
        double[3] ws = [c0, c1, c2];
        for (size_t e = 0; e < 3; e++) {
            uint va = vs[edges[e][0]];
            uint vb = vs[edges[e][1]];
            double w = ws[e];
            l_diag[va] += w;
            l_diag[vb] += w;
            addEntry(m.v_rowptr, m.v_colidx, l_vals, va, vb, -w);
            addEntry(m.v_rowptr, m.v_colidx, l_vals, vb, va, -w);
        }
    }

    // Build H = M + t * L_c
    auto h_vals = a.alloc!double(total_adj);
    auto h_diag = a.alloc!double(nv);
    for (size_t k = 0; k < total_adj; k++) h_vals[k] = timestep * l_vals[k];
    for (size_t v = 0; v < nv; v++) h_diag[v] = dfma(timestep, l_diag[v], vmass[v]);

    // Build reduced Poisson operator L_c_free (nv - 1 vertices, pin_vid eliminated)
    size_t nf = nv - 1;
    auto f_rowptr = a.alloc!size_t(nf + 1);
    f_rowptr[0] = 0;
    for (size_t v = 0; v < nv; v++) {
        if (v == pin_vid) continue;
        size_t fv = v > pin_vid ? v - 1 : v;
        size_t cnt = 0;
        for (size_t k = m.v_rowptr[v]; k < m.v_rowptr[v + 1]; k++) {
            if (m.v_colidx[k] != pin_vid) cnt++;
        }
        f_rowptr[fv + 1] = f_rowptr[fv] + cnt;
    }
    size_t f_nnz = f_rowptr[nf];
    auto f_colidx = a.alloc!uint(f_nnz);
    auto f_vals = a.alloc!double(f_nnz);
    auto f_diag = a.alloc!double(nf);

    for (size_t v = 0; v < nv; v++) {
        if (v == pin_vid) continue;
        size_t fv = v > pin_vid ? v - 1 : v;
        f_diag[fv] = l_diag[v];
        size_t pos = f_rowptr[fv];
        for (size_t k = m.v_rowptr[v]; k < m.v_rowptr[v + 1]; k++) {
            uint u = m.v_colidx[k];
            if (u == pin_vid) continue;
            uint fu = u > pin_vid ? u - 1 : u;
            f_colidx[pos] = fu;
            f_vals[pos] = l_vals[k];
            pos++;
        }
    }

    CotanOperators ops;
    ops.tri_geom = tri_geom;
    ops.vertex_mass = vmass;
    ops.laplacian_full = SymCSR(nv, m.v_rowptr, m.v_colidx, l_vals, l_diag);
    ops.heat_op = SymCSR(nv, m.v_rowptr, m.v_colidx, h_vals, h_diag);
    ops.poisson_free = SymCSR(nf, f_rowptr, f_colidx, f_vals, f_diag);
    ops.pin_vid = pin_vid;
    ops.timestep = timestep;
    return ops;
}

/// Step 2 of Crane's Heat Method:
/// Compute per-triangle normalized heat gradient X_f = -grad(u_f) / ||grad(u_f)||
/// and assemble the Poisson RHS: rhs_i = int grad(psi_i) . X dA
///   = -0.5 * sum_{f=(i,j,k)} (cot(theta_k)*(p_j - p_i).X_f + cot(theta_j)*(p_k - p_i).X_f)
/// Processes TWO geodesic queries simultaneously!
void computeNormalizedGradDivergence2(
    const Mesh* m,
    const CotanOperators* ops,
    const double[] u0,
    const double[] u1,
    double[] rhs0,
    double[] rhs1
) @nogc nothrow {
    size_t nv = m.nv;
    for (size_t i = 0; i < nv; i++) {
        rhs0[i] = 0.0;
        rhs1[i] = 0.0;
    }

    size_t nt = m.nt;
    for (size_t t = 0; t < nt; t++) {
        Tri tr = m.tris[t];
        const TriGeom* g = &ops.tri_geom[t];
        Vec3 p0 = m.positions[tr.v0];
        Vec3 p1 = m.positions[tr.v1];
        Vec3 p2 = m.positions[tr.v2];

        Vec3 e01 = p1 - p0;
        Vec3 e12 = p2 - p1;
        Vec3 e20 = p0 - p2;

        // Rotated opposite edges: N x (p_k - p_j)
        Vec3 r0 = g.normal.cross(e12);
        Vec3 r1 = g.normal.cross(e20);
        Vec3 r2 = g.normal.cross(e01);

        double inv_2a = 0.5 / dmax(1e-18, g.area);

        // Query 0 gradient -> unit vector X0 = -grad(u0) / ||grad(u0)||
        Vec3 g0 = (r0.scale(u0[tr.v0]) + r1.scale(u0[tr.v1]) + r2.scale(u0[tr.v2])).scale(inv_2a);
        double n0 = g0.norm();
        Vec3 X0 = n0 > 1e-24 ? g0.scale(-1.0 / n0) : Vec3(0.0, 0.0, 0.0);

        // Query 1 gradient -> unit vector X1 = -grad(u1) / ||grad(u1)||
        Vec3 g1 = (r0.scale(u1[tr.v0]) + r1.scale(u1[tr.v1]) + r2.scale(u1[tr.v2])).scale(inv_2a);
        double n1 = g1.norm();
        Vec3 X1 = n1 > 1e-24 ? g1.scale(-1.0 / n1) : Vec3(0.0, 0.0, 0.0);

        // Remember g.half_cot[0] = 0.5*cot(theta_0) opposite edge (1,2),
        //          g.half_cot[1] = 0.5*cot(theta_1) opposite edge (2,0),
        //          g.half_cot[2] = 0.5*cot(theta_2) opposite edge (0,1).
        double c0 = g.half_cot[0];
        double c1 = g.half_cot[1];
        double c2 = g.half_cot[2];

        // Edge dot products packed into F64x2 for both queries simultaneously!
        // e01 = p1 - p0, e02 = -e20 = p2 - p0, e12 = p2 - p1
        F64x2 d01 = make2(e01.dot(X0), e01.dot(X1));
        F64x2 d02 = make2((-e20.x) * X0.x + (-e20.y) * X0.y + (-e20.z) * X0.z,
                          (-e20.x) * X1.x + (-e20.y) * X1.y + (-e20.z) * X1.z);
        F64x2 d12 = make2(e12.dot(X0), e12.dot(X1));

        // Vertex 0: edges (p1-p0) opp theta_2 (c2) and (p2-p0) opp theta_1 (c1)
        F64x2 div0 = fma2(splat2(-c2), d01, splat2(-c1) * d02);
        // Vertex 1: edges (p2-p1) opp theta_0 (c0) and (p0-p1)=-e01 opp theta_2 (c2)
        F64x2 div1 = fma2(splat2(-c0), d12, splat2(c2) * d01);
        // Vertex 2: edges (p0-p2)=-e02 opp theta_1 (c1) and (p1-p2)=-e12 opp theta_0 (c0)
        F64x2 div2 = fma2(splat2(c1), d02, splat2(c0) * d12);

        rhs0[tr.v0] += div0[0];
        rhs1[tr.v0] += div0[1];
        rhs0[tr.v1] += div1[0];
        rhs1[tr.v1] += div1[1];
        rhs0[tr.v2] += div2[0];
        rhs1[tr.v2] += div2[1];
    }
}

/// Evaluate mean Eikonal gradient norm ||grad(phi)|| across all triangles (should be ~1.0).
double evaluateEikonalMeanNorm(const Mesh* m, const CotanOperators* ops, const double[] phi) @nogc nothrow {
    double weighted_sum = 0.0;
    size_t nt = m.nt;
    for (size_t t = 0; t < nt; t++) {
        Tri tr = m.tris[t];
        const TriGeom* g = &ops.tri_geom[t];
        Vec3 p0 = m.positions[tr.v0];
        Vec3 p1 = m.positions[tr.v1];
        Vec3 p2 = m.positions[tr.v2];

        Vec3 r0 = g.normal.cross(p2 - p1);
        Vec3 r1 = g.normal.cross(p0 - p2);
        Vec3 r2 = g.normal.cross(p1 - p0);

        double inv_2a = 0.5 / dmax(1e-18, g.area);
        Vec3 grad = (r0.scale(phi[tr.v0]) + r1.scale(phi[tr.v1]) + r2.scale(phi[tr.v2])).scale(inv_2a);
        weighted_sum = dfma(g.area, grad.norm(), weighted_sum);
    }
    return weighted_sum / m.total_area;
}

/// Compute relative residual ||A*x - b||_2 / ||b||_2 for a symmetric CSR matrix.
double computeRelativeResidual(const SymCSR* A, const double[] x, const double[] b) @nogc nothrow {
    size_t n = A.n;
    double res_sq = 0.0;
    double b_sq = 0.0;
    for (size_t i = 0; i < n; i++) {
        double ax = A.diag[i] * x[i];
        size_t s = A.rowptr[i];
        size_t e = A.rowptr[i + 1];
        for (size_t k = s; k < e; k++) {
            ax = dfma(A.vals[k], x[A.colidx[k]], ax);
        }
        double r = ax - b[i];
        res_sq = dfma(r, r, res_sq);
        b_sq = dfma(b[i], b[i], b_sq);
    }
    return dsqrt(res_sq) / dmax(1e-18, dsqrt(b_sq));
}
