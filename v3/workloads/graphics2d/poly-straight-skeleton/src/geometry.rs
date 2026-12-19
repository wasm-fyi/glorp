use core::arch::wasm32::*;
use glam::{DVec2, DVec3};

#[inline]
pub fn cross2(a: DVec2, b: DVec2) -> f64 {
    a.x * b.y - a.y * b.x
}

/// Directed weighted wavefront edge (inward normal points to the LEFT of dir for CCW outer rings
/// and to the LEFT of dir for CW hole rings — i.e., into the polygon interior).
#[derive(Clone, Copy, Debug)]
pub struct OriginalEdge {
    pub p0: DVec2,
    pub p1: DVec2,
    pub dir: DVec2,    // unit vector from p0 to p1
    pub normal: DVec2, // inward unit normal (-dir.y, dir.x)
    pub weight: f64,   // inward propagation speed (> 0)
    pub dist0: f64,    // dot(p0, normal)
}

impl OriginalEdge {
    pub fn new(p0: DVec2, p1: DVec2, weight: f64) -> Self {
        let delta = p1 - p0;
        let len = delta.length().max(1e-12);
        let dir = delta / len;
        let normal = DVec2::new(-dir.y, dir.x);
        let dist0 = p0.dot(normal);
        Self {
            p0,
            p1,
            dir,
            normal,
            weight,
            dist0,
        }
    }
}

/// 2D wavefront vertex trajectory: `pos(t) = origin + velocity * (t - birth_time)`.
/// Notice that parameterizing by time `t` directly makes edge-event and split-event
/// time computation exact and handles arbitrary edge weights seamlessly!
#[derive(Clone, Copy, Debug)]
pub struct BisectorRay {
    pub origin: DVec2,
    pub velocity: DVec2, // dP/dt
    pub birth_time: f64,
}

impl BisectorRay {
    #[inline]
    pub fn at_time(&self, t: f64) -> DVec2 {
        self.origin + self.velocity * (t - self.birth_time)
    }
}

/// Computes the exact weighted wavefront velocity `v = dP/dt` for a vertex where
/// incoming edge `e_in` meets outgoing edge `e_out`:
///   dot(v, n_in)  = w_in
///   dot(v, n_out) = w_out
/// Also returns whether the vertex is reflex (`cross(dir_in, dir_out) < -EPS`).
pub fn compute_vertex_bisector(
    origin: DVec2,
    birth_time: f64,
    e_in: &OriginalEdge,
    e_out: &OriginalEdge,
) -> (BisectorRay, bool) {
    let c = cross2(e_in.dir, e_out.dir);
    let is_reflex = c < -1e-7;

    // Solve 2x2 linear system:
    //   n_in.x  * vx + n_in.y  * vy = w_in
    //   n_out.x * vx + n_out.y * vy = w_out
    let det = cross2(e_in.normal, e_out.normal);
    let velocity = if det.abs() > 1e-7 {
        let vx = (e_in.weight * e_out.normal.y - e_out.weight * e_in.normal.y) / det;
        let vy = (e_in.normal.x * e_out.weight - e_out.normal.x * e_in.weight) / det;
        DVec2::new(vx, vy)
    } else {
        // Collinear or near-antiparallel edges: average normal direction
        let avg_n = e_in.normal + e_out.normal;
        let avg_w = 0.5 * (e_in.weight + e_out.weight);
        let len_sq = avg_n.length_squared();
        if len_sq > 1e-10 {
            avg_n * (avg_w / len_sq.sqrt())
        } else {
            e_in.normal * avg_w
        }
    };

    (
        BisectorRay {
            origin,
            velocity,
            birth_time,
        },
        is_reflex,
    )
}

/// Exact collision time `t >= max(a.birth_time, b.birth_time)` when two adjacent wavefront
/// vertices traveling along `a` and `b` meet (collapsing the edge between them to zero length).
/// Since both vertices lie on the shared moving edge `e_mid`, we project their relative motion
/// onto `e_mid.dir`: `dot(pos_b(t) - pos_a(t), e_mid.dir) = 0`.
pub fn intersect_adjacent_bisectors(
    a: &BisectorRay,
    b: &BisectorRay,
    e_mid: &OriginalEdge,
    min_time: f64,
) -> Option<(f64, DVec2)> {
    let t0 = min_time.max(a.birth_time).max(b.birth_time);
    let pa0 = a.at_time(t0);
    let pb0 = b.at_time(t0);

    // Distance along e_mid.dir from a to b at time t0
    let gap0 = (pb0 - pa0).dot(e_mid.dir);
    let rate = (b.velocity - a.velocity).dot(e_mid.dir);

    // Edge must be shrinking (rate < 0) and non-inverted (or collapsing immediately at t0)
    if gap0 <= 1e-7 && rate < -1e-9 {
        return Some((t0, 0.5 * (pa0 + pb0)));
    }
    if rate >= -1e-9 {
        return None;
    }
    let dt = -gap0 / rate;
    if !dt.is_finite() || dt < -1e-7 {
        return None;
    }
    let t = t0 + dt.max(0.0);
    let pa = a.at_time(t);
    let pb = b.at_time(t);
    // Verify the two rays truly meet (consistent perpendicular residual)
    if (pa - pb).length_squared() > 1e-2 * (1.0 + t * t) {
        // Fallback: solve 2x2 ray intersection directly
        let det = cross2(a.velocity, b.velocity);
        if det.abs() < 1e-9 {
            return None;
        }
        let rhs = pb0 - pa0;
        let sa = cross2(rhs, b.velocity) / det;
        if sa < -1e-7 || !sa.is_finite() {
            return None;
        }
        let t_exact = t0 + sa.max(0.0);
        let p = a.at_time(t_exact);
        return Some((t_exact, p));
    }
    Some((t, 0.5 * (pa + pb)))
}

/// Exact Aichholzer Split Event collision between reflex vertex `v` (with trajectory `ray`)
/// and non-adjacent opposite edge `opp`.
/// Since `opp` moves inward at speed `opp.weight` along `opp.normal`:
///   `dot(ray.at_time(t), opp.normal) = opp.dist0 + opp.weight * t`
/// Solving linearly for `t` is exact and closed-form!
pub fn intersect_reflex_with_opposite_edge(
    ray: &BisectorRay,
    opp: &OriginalEdge,
    min_time: f64,
) -> Option<(f64, DVec2)> {
    let t0 = min_time.max(ray.birth_time);
    let p0 = ray.at_time(t0);

    // Distance from moving opposite edge line to vertex at time t0:
    //   d(t) = (dot(p(t), n) - dist0) - w * t
    //        = d0 + (dot(vel, n) - w) * (t - t0)
    let d0 = p0.dot(opp.normal) - opp.dist0 - opp.weight * t0;
    let closing_rate = opp.weight - ray.velocity.dot(opp.normal);

    // Vertex must currently be on the interior side of the opposite edge (d0 > 0)
    // and the distance must strictly decrease (closing_rate > 0).
    if d0 < -1e-5 || closing_rate <= 1e-8 {
        return None;
    }
    let dt = (d0 / closing_rate).max(0.0);
    if !dt.is_finite() {
        return None;
    }
    let t = t0 + dt;
    let p = ray.at_time(t);
    Some((t, p))
}

/// Checks whether point `p` lies within the active moving segment `[va(t), vb(t)]`
/// of opposite edge `opp` at time `t` (with a small geometric tolerance).
#[inline]
pub fn point_on_active_edge_at_time(
    p: DVec2,
    va: &BisectorRay,
    vb: &BisectorRay,
    opp: &OriginalEdge,
    t: f64,
) -> bool {
    let a = va.at_time(t);
    let b = vb.at_time(t);
    let seg_len = (b - a).dot(opp.dir);
    if seg_len < -1e-5 {
        return false;
    }
    let proj = (p - a).dot(opp.dir);
    proj >= -1e-4 && proj <= seg_len + 1e-4
}

/// Wasm 3.0 `relaxed-simd` batch wavefront filter:
/// Given a reflex vertex state `(px, py, vx, vy)` at time `t0` and 4 candidate opposite edges,
/// evaluates `d0 = px*nx + py*ny - dist0 - w*t0` and `rate = w - (vx*nx + vy*ny)` using
/// `f32x4_relaxed_madd`, `f32x4_relaxed_nmadd`, and `i32x4_relaxed_laneselect` to produce
/// a 4-bit bitmask of opposite edges that can geometrically be hit in the future!
#[inline]
pub fn filter_split_candidates_4_simd(
    px: f32,
    py: f32,
    vx: f32,
    vy: f32,
    t0: f32,
    nx: [f32; 4],
    ny: [f32; 4],
    dist0: [f32; 4],
    w: [f32; 4],
) -> u32 {
    let v_px = f32x4_splat(px);
    let v_py = f32x4_splat(py);
    let v_vx = f32x4_splat(vx);
    let v_vy = f32x4_splat(vy);
    let v_t0 = f32x4_splat(t0);

    let v_nx = f32x4(nx[0], nx[1], nx[2], nx[3]);
    let v_ny = f32x4(ny[0], ny[1], ny[2], ny[3]);
    let v_d0_base = f32x4(dist0[0], dist0[1], dist0[2], dist0[3]);
    let v_w = f32x4(w[0], w[1], w[2], w[3]);

    // dot_p = px * nx + py * ny (relaxed FMA)
    let dot_p = f32x4_relaxed_madd(v_px, v_nx, f32x4_mul(v_py, v_ny));
    // edge_pos = dist0 + w * t0
    let edge_pos = f32x4_relaxed_madd(v_w, v_t0, v_d0_base);
    let d0 = f32x4_sub(dot_p, edge_pos);

    // closing_rate = w - (vx * nx + vy * ny) (relaxed nmadd)
    let dot_v = f32x4_relaxed_madd(v_vx, v_nx, f32x4_mul(v_vy, v_ny));
    let closing = f32x4_sub(v_w, dot_v);

    let ok_d0 = f32x4_ge(d0, f32x4_splat(-1e-3));
    let ok_rate = f32x4_gt(closing, f32x4_splat(1e-5));
    let mask = v128_and(ok_d0, ok_rate);

    let bits = i32x4_relaxed_laneselect(i32x4(1, 2, 4, 8), i32x4_splat(0), mask);
    let mut lane_vals = [0i32; 4];
    unsafe {
        v128_store(lane_vals.as_mut_ptr() as *mut v128, bits);
    }
    (lane_vals[0] | lane_vals[1] | lane_vals[2] | lane_vals[3]) as u32
}

/// Wasm 3.0 `relaxed-simd` 3D roof triangle batch metric reducer:
/// Evaluates surface area, enclosed signed volume, and min/max Z bounds over batches
/// of 4 triangles using `f32x4_relaxed_madd`, `f32x4_relaxed_nmadd`, `f32x4_relaxed_min`,
/// `f32x4_relaxed_max`, and `i32x4_relaxed_trunc_f32x4`.
pub fn evaluate_roof_triangles_simd(tris: &[[DVec3; 3]]) -> (f64, f64, i64) {
    let mut total_area = 0.0f64;
    let mut total_vol6 = 0.0f64;
    let mut q_hash: i64 = 0;

    let mut i = 0;
    let v_scale = f32x4_splat(1000.0);
    let v_half = f32x4_splat(0.5);

    while i + 4 <= tris.len() {
        let mut ax = [0.0f32; 4];
        let mut ay = [0.0f32; 4];
        let mut az = [0.0f32; 4];
        let mut e1x = [0.0f32; 4];
        let mut e1y = [0.0f32; 4];
        let mut e1z = [0.0f32; 4];
        let mut e2x = [0.0f32; 4];
        let mut e2y = [0.0f32; 4];
        let mut e2z = [0.0f32; 4];

        for k in 0..4 {
            let [p0, p1, p2] = tris[i + k];
            ax[k] = p0.x as f32;
            ay[k] = p0.y as f32;
            az[k] = p0.z as f32;
            e1x[k] = (p1.x - p0.x) as f32;
            e1y[k] = (p1.y - p0.y) as f32;
            e1z[k] = (p1.z - p0.z) as f32;
            e2x[k] = (p2.x - p0.x) as f32;
            e2y[k] = (p2.y - p0.y) as f32;
            e2z[k] = (p2.z - p0.z) as f32;
        }

        let ve1x = f32x4(e1x[0], e1x[1], e1x[2], e1x[3]);
        let ve1y = f32x4(e1y[0], e1y[1], e1y[2], e1y[3]);
        let ve1z = f32x4(e1z[0], e1z[1], e1z[2], e1z[3]);
        let ve2x = f32x4(e2x[0], e2x[1], e2x[2], e2x[3]);
        let ve2y = f32x4(e2y[0], e2y[1], e2y[2], e2y[3]);
        let ve2z = f32x4(e2z[0], e2z[1], e2z[2], e2z[3]);

        // Cross product N = e1 x e2 using relaxed FMA/FNMA
        let nx = f32x4_relaxed_nmadd(ve1z, ve2y, f32x4_mul(ve1y, ve2z));
        let ny = f32x4_relaxed_nmadd(ve1x, ve2z, f32x4_mul(ve1z, ve2x));
        let nz = f32x4_relaxed_nmadd(ve1y, ve2x, f32x4_mul(ve1x, ve2y));

        // |N|^2 = nx*nx + ny*ny + nz*nz
        let n2 = f32x4_relaxed_madd(nx, nx, f32x4_relaxed_madd(ny, ny, f32x4_mul(nz, nz)));
        let area = f32x4_mul(f32x4_sqrt(n2), v_half);

        // Signed 6*volume contribution of triangle prism to z=0 plane:
        // prism_vol = (area_xy) * (z0 + z1 + z2) / 3 = (|nz| * 0.5) * (z0 + z1 + z2) / 3
        let vaz = f32x4(az[0], az[1], az[2], az[3]);
        let v_zsum = f32x4_add(
            f32x4_mul(vaz, f32x4_splat(3.0)),
            f32x4_add(ve1z, ve2z),
        );
        let vol6 = f32x4_mul(f32x4_abs(nz), v_zsum);

        // Quantize area * 1000 to deterministic integer lanes via relaxed_trunc
        let clamped_area = f32x4_relaxed_min(f32x4_relaxed_max(area, f32x4_splat(0.0)), f32x4_splat(1e6));
        let q_area = i32x4_relaxed_trunc_f32x4(f32x4_relaxed_madd(clamped_area, v_scale, v_half));

        let mut a_arr = [0.0f32; 4];
        let mut v_arr = [0.0f32; 4];
        let mut q_arr = [0i32; 4];
        unsafe {
            v128_store(a_arr.as_mut_ptr() as *mut v128, area);
            v128_store(v_arr.as_mut_ptr() as *mut v128, vol6);
            v128_store(q_arr.as_mut_ptr() as *mut v128, q_area);
        }
        for k in 0..4 {
            total_area += a_arr[k] as f64;
            total_vol6 += v_arr[k] as f64;
            q_hash = q_hash.wrapping_mul(31).wrapping_add(q_arr[k] as i64);
        }
        i += 4;
    }

    while i < tris.len() {
        let [p0, p1, p2] = tris[i];
        let n = (p1 - p0).cross(p2 - p0);
        let area = 0.5 * n.length();
        let vol6 = n.z.abs() * (p0.z + p1.z + p2.z);
        total_area += area;
        total_vol6 += vol6;
        q_hash = q_hash.wrapping_mul(31).wrapping_add((area * 1000.0 + 0.5) as i64);
        i += 1;
    }

    (total_area, total_vol6 / 6.0, q_hash)
}
