use crate::geometry::{cross2, evaluate_roof_triangles_simd};
use crate::skeleton::StraightSkeleton;
use glam::{DVec2, DVec3};
use smallvec::SmallVec;

pub struct InsetReport {
    pub total_segments: u32,
    pub total_perimeter: f64,
    pub total_signed_area: f64,
}

pub struct RoofMeshReport {
    pub face_count: u32,
    pub triangle_count: u32,
    pub surface_area: f64,
    pub attic_volume: f64,
    pub ridge_length: f64,
    pub simd_quant_hash: i64,
}

/// Extracts mitered polygon offset segments at wavefront distance `t` by intersecting
/// all skeleton arcs spanning `[t_from, t_to]` and pairing vertices belonging to each edge face.
pub fn extract_mitered_inset(skel: &StraightSkeleton, t: f64) -> InsetReport {
    let n_edges = skel.edges.len();
    // For each original edge, collect (start_pt, end_pt) along the offset line at time `t`
    let mut edge_pts: Vec<SmallVec<[DVec2; 4]>> = vec![SmallVec::new(); n_edges];

    for arc in &skel.arcs {
        let a = &skel.nodes[arc.from];
        let b = &skel.nodes[arc.to];
        let (lo, hi) = if a.time <= b.time { (a, b) } else { (b, a) };
        if t >= lo.time && t <= hi.time && (hi.time - lo.time) > 1e-9 {
            let alpha = (t - lo.time) / (hi.time - lo.time);
            let pt = lo.pos.lerp(hi.pos, alpha);
            if arc.left_edge < n_edges {
                edge_pts[arc.left_edge].push(pt);
            }
            if arc.right_edge < n_edges && arc.right_edge != arc.left_edge {
                edge_pts[arc.right_edge].push(pt);
            }
        }
    }

    let mut total_segments = 0u32;
    let mut total_perimeter = 0.0f64;
    let mut total_signed_area = 0.0f64;

    for (eid, pts) in edge_pts.iter_mut().enumerate() {
        if pts.len() < 2 {
            continue;
        }
        let dir = skel.edges[eid].dir;
        pts.sort_by(|p, q| {
            let dp = p.dot(dir);
            let dq = q.dot(dir);
            dp.total_cmp(&dq)
        });
        // Pair consecutive offset intercepts into active inset segments
        let mut i = 0;
        while i + 1 < pts.len() {
            let p0 = pts[i];
            let p1 = pts[i + 1];
            let len = (p1 - p0).length();
            if len > 1e-6 {
                total_segments += 1;
                total_perimeter += len;
                total_signed_area += 0.5 * cross2(p0, p1);
            }
            i += 2;
        }
    }

    InsetReport {
        total_segments,
        total_perimeter,
        total_signed_area,
    }
}

/// Ear-clipping triangulation of a 2D face ring (projected onto XY), returning triangle index triples.
fn triangulate_face_2d(pts: &[DVec2]) -> Vec<[usize; 3]> {
    let n = pts.len();
    if n < 3 {
        return Vec::new();
    }
    if n == 3 {
        return vec![[0, 1, 2]];
    }

    // Ensure CCW ordering for ear clipping
    let mut area2 = 0.0;
    for i in 0..n {
        area2 += cross2(pts[i], pts[(i + 1) % n]);
    }
    let mut idx: Vec<usize> = (0..n).collect();
    if area2 < 0.0 {
        idx.reverse();
    }

    let mut tris = Vec::with_capacity(n - 2);
    let mut guard = n * n + 8;

    while idx.len() > 3 && guard > 0 {
        guard -= 1;
        let m = idx.len();
        let mut clipped = false;
        for i in 0..m {
            let ia = idx[(i + m - 1) % m];
            let ib = idx[i];
            let ic = idx[(i + 1) % m];
            let a = pts[ia];
            let b = pts[ib];
            let c = pts[ic];
            if cross2(b - a, c - a) <= 1e-10 {
                continue;
            }
            // Check no other vertex lies inside triangle (a, b, c)
            let mut empty = true;
            for j in 0..m {
                let ij = idx[j];
                if ij == ia || ij == ib || ij == ic {
                    continue;
                }
                let p = pts[ij];
                let c1 = cross2(b - a, p - a);
                let c2 = cross2(c - b, p - b);
                let c3 = cross2(a - c, p - c);
                if c1 >= -1e-9 && c2 >= -1e-9 && c3 >= -1e-9 {
                    empty = false;
                    break;
                }
            }
            if empty {
                tris.push([ia, ib, ic]);
                idx.remove(i);
                clipped = true;
                break;
            }
        }
        if !clipped {
            // Fallback fan for near-collinear / degenerate remainder
            for k in 1..idx.len() - 1 {
                tris.push([idx[0], idx[k], idx[k + 1]]);
            }
            break;
        }
    }

    if idx.len() == 3 {
        tris.push([idx[0], idx[1], idx[2]]);
    }
    tris
}

/// Builds the full 3D pitched roof mesh from the Straight Skeleton by reconstructing each
/// original edge's roof face polygon, lifting vertices to `z = time * pitch_scale`,
/// triangulating each face, and running the Wasm 3.0 `relaxed-simd` surface-area & volume kernel.
pub fn build_and_measure_roof_mesh(skel: &StraightSkeleton, pitch_scale: f64) -> RoofMeshReport {
    let n_edges = skel.edges.len();

    // Collect incident skeleton arcs per original edge face
    let mut face_arcs: Vec<SmallVec<[(usize, usize); 8]>> = vec![SmallVec::new(); n_edges];
    let mut ridge_length = 0.0f64;

    for arc in &skel.arcs {
        let p0 = skel.nodes[arc.from].pos;
        let p1 = skel.nodes[arc.to].pos;
        let z0 = skel.nodes[arc.from].time * pitch_scale;
        let z1 = skel.nodes[arc.to].time * pitch_scale;
        let seg3 = DVec3::new(p1.x - p0.x, p1.y - p0.y, z1 - z0).length();
        if arc.is_ridge {
            ridge_length += seg3;
        }

        if arc.left_edge < n_edges {
            face_arcs[arc.left_edge].push((arc.from, arc.to));
        }
        if arc.right_edge < n_edges && arc.right_edge != arc.left_edge {
            face_arcs[arc.right_edge].push((arc.to, arc.from));
        }
    }

    let mut all_tris: Vec<[DVec3; 3]> = Vec::with_capacity(n_edges * 4);
    let mut face_count = 0u32;

    for (eid, segs) in face_arcs.iter().enumerate() {
        let e = &skel.edges[eid];
        // Gather unique 3D vertices belonging to this roof face (base edge p0..p1 + skeleton nodes)
        let mut verts3: SmallVec<[DVec3; 12]> = SmallVec::new();
        verts3.push(DVec3::new(e.p0.x, e.p0.y, 0.0));
        verts3.push(DVec3::new(e.p1.x, e.p1.y, 0.0));

        for &(u, v) in segs {
            for &nid in &[u, v] {
                let n = &skel.nodes[nid];
                let p3 = DVec3::new(n.pos.x, n.pos.y, n.time * pitch_scale);
                let dup = verts3.iter().any(|q| (*q - p3).length_squared() < 1e-8);
                if !dup {
                    verts3.push(p3);
                }
            }
        }

        if verts3.len() < 3 {
            continue;
        }

        // Order face vertices cleanly around the face centroid in the local (dir, normal) plane
        let mut cx = 0.0;
        let mut cy = 0.0;
        let mut proj2: SmallVec<[DVec2; 12]> = SmallVec::with_capacity(verts3.len());
        for v in &verts3 {
            let d = DVec2::new(v.x - e.p0.x, v.y - e.p0.y);
            let u = d.dot(e.dir);
            let w = d.dot(e.normal);
            cx += u;
            cy += w;
            proj2.push(DVec2::new(u, w));
        }
        cx /= verts3.len() as f64;
        cy /= verts3.len() as f64;

        let mut order: SmallVec<[usize; 12]> = (0..verts3.len()).collect();
        order.sort_by(|&a, &b| {
            let aa = (proj2[a].y - cy).atan2(proj2[a].x - cx);
            let ab = (proj2[b].y - cy).atan2(proj2[b].x - cx);
            aa.total_cmp(&ab)
        });

        let ordered_2d: SmallVec<[DVec2; 12]> = order.iter().map(|&i| proj2[i]).collect();
        let ordered_3d: SmallVec<[DVec3; 12]> = order.iter().map(|&i| verts3[i]).collect();

        let tris = triangulate_face_2d(&ordered_2d);
        if !tris.is_empty() {
            face_count += 1;
            for [a, b, c] in tris {
                all_tris.push([ordered_3d[a], ordered_3d[b], ordered_3d[c]]);
            }
        }
    }

    let (surface_area, attic_volume, simd_quant_hash) = evaluate_roof_triangles_simd(&all_tris);

    RoofMeshReport {
        face_count,
        triangle_count: all_tris.len() as u32,
        surface_area,
        attic_volume,
        ridge_length,
        simd_quant_hash,
    }
}
