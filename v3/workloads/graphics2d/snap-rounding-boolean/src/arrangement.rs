use crate::exact_geom::{cmp_angle, IPoint};
use crate::kdtree_split::SnappedSegment;
use rustc_hash::FxHashMap;
use smallvec::SmallVec;

#[derive(Clone, Copy, Debug)]
pub struct ArrangementMetrics {
    pub num_vertices: usize,
    pub num_half_edges: usize,
    pub num_faces: usize,
    pub area_a: i128,
    pub area_b: i128,
    pub union_area: i128,
    pub inter_area: i128,
    pub diff_area: i128,
    pub xor_area: i128,
}

#[derive(Clone, Copy, Debug, Default)]
struct EdgeMultiplicity {
    da: i32,
    db: i32,
}

#[derive(Clone, Copy, Debug)]
struct HalfEdge {
    origin: usize,
    dest: usize,
    twin: usize,
    next: usize,
    da: i32, // winding jump across edge (right -> left) for Poly A
    db: i32, // winding jump across edge (right -> left) for Poly B
    face: i32,
}

/// Build planar DCEL arrangement from snapped segments and extract exact Boolean face areas.
pub fn compute_boolean_arrangement(segments: &[SnappedSegment]) -> ArrangementMetrics {
    let mut v_map: FxHashMap<IPoint, usize> = FxHashMap::default();
    let mut verts: Vec<IPoint> = Vec::new();
    let mut get_vid = |p: IPoint| -> usize {
        if let Some(&id) = v_map.get(&p) {
            id
        } else {
            let id = verts.len();
            verts.push(p);
            v_map.insert(p, id);
            id
        }
    };

    // Merge coincident undirected snapped edges while preserving net winding multiplicities
    let mut undirected: FxHashMap<(usize, usize), EdgeMultiplicity> = FxHashMap::default();
    for s in segments {
        let u = get_vid(s.a);
        let v = get_vid(s.b);
        if u == v {
            continue;
        }
        let (k, sign) = if u < v { ((u, v), 1i32) } else { ((v, u), -1i32) };
        let entry = undirected.entry(k).or_default();
        let w = sign * (s.dir as i32);
        if s.poly_id == 0 {
            entry.da += w;
        } else {
            entry.db += w;
        }
    }

    let mut half_edges: Vec<HalfEdge> = Vec::with_capacity(undirected.len() * 2);
    let mut out_adj: Vec<SmallVec<[usize; 8]>> = vec![SmallVec::new(); verts.len()];

    for ((u, v), mult) in undirected {
        if mult.da == 0 && mult.db == 0 {
            continue;
        }
        let e0 = half_edges.len();
        let e1 = e0 + 1;
        half_edges.push(HalfEdge {
            origin: u,
            dest: v,
            twin: e1,
            next: usize::MAX,
            da: mult.da,
            db: mult.db,
            face: -1,
        });
        half_edges.push(HalfEdge {
            origin: v,
            dest: u,
            twin: e0,
            next: usize::MAX,
            da: -mult.da,
            db: -mult.db,
            face: -1,
        });
        out_adj[u].push(e0);
        out_adj[v].push(e1);
    }

    // Sort outgoing half-edges CCW around every vertex using exact integer cross products
    for (vid, adj) in out_adj.iter_mut().enumerate() {
        let orig = verts[vid];
        adj.sort_by(|&ea, &eb| {
            let pa = verts[half_edges[ea].dest];
            let pb = verts[half_edges[eb].dest];
            cmp_angle(pa.x - orig.x, pa.y - orig.y, pb.x - orig.x, pb.y - orig.y)
        });
    }

    // Link DCEL `next` pointers: for edge e=(u->v), next(e) is the predecessor of twin(e) in CCW order at v
    for adj in &out_adj {
        let m = adj.len();
        if m == 0 {
            continue;
        }
        for i in 0..m {
            let e_out = adj[i];
            let e_in = half_edges[e_out].twin;
            let next_idx = if i == 0 { m - 1 } else { i - 1 };
            half_edges[e_in].next = adj[next_idx];
        }
    }

    // Extract faces & compute doubled signed area (sum of cross products)
    let mut face_area2: Vec<i128> = Vec::new();
    let mut face_edges: Vec<Vec<usize>> = Vec::new();
    let mut outer_face: Option<usize> = None;

    for e_start in 0..half_edges.len() {
        if half_edges[e_start].face != -1 {
            continue;
        }
        let fid = face_area2.len();
        let mut cur = e_start;
        let mut area2 = 0i128;
        let mut edges = Vec::new();
        let mut steps = 0usize;
        while half_edges[cur].face == -1 && steps <= half_edges.len() {
            half_edges[cur].face = fid as i32;
            edges.push(cur);
            let p = verts[half_edges[cur].origin];
            let q = verts[half_edges[cur].dest];
            area2 += (p.x as i128) * (q.y as i128) - (q.x as i128) * (p.y as i128);
            cur = half_edges[cur].next;
            steps += 1;
        }
        if area2 < 0 {
            // Unbounded exterior face has negative CCW signed area
            outer_face = Some(fid);
        }
        face_area2.push(area2);
        face_edges.push(edges);
    }

    // Propagate exact (winding_A, winding_B) via BFS across dual face-adjacency graph from outer face (0, 0)
    let num_faces = face_area2.len();
    let mut face_wind: Vec<Option<(i32, i32)>> = vec![None; num_faces];
    let mut queue = std::collections::VecDeque::new();

    if let Some(of) = outer_face {
        face_wind[of] = Some((0, 0));
        queue.push_back(of);
    }

    // Handle disconnected components gracefully if multiple unbounded outer components exist
    for start_fid in 0..num_faces {
        if face_wind[start_fid].is_none() && face_area2[start_fid] <= 0 {
            face_wind[start_fid] = Some((0, 0));
            queue.push_back(start_fid);
        }
        while let Some(f) = queue.pop_front() {
            let (wa, wb) = face_wind[f].unwrap();
            for &e in &face_edges[f] {
                let tw = half_edges[e].twin;
                let nf = half_edges[tw].face as usize;
                if face_wind[nf].is_none() {
                    // Crossing from face f (left of e) to face nf (left of twin(e), i.e., right of e)
                    let nwa = wa - half_edges[e].da;
                    let nwb = wb - half_edges[e].db;
                    face_wind[nf] = Some((nwa, nwb));
                    queue.push_back(nf);
                }
            }
        }
    }

    let mut area_a = 0i128;
    let mut area_b = 0i128;
    let mut union_area = 0i128;
    let mut inter_area = 0i128;
    let mut diff_area = 0i128;
    let mut xor_area = 0i128;

    for (fid, &a2) in face_area2.iter().enumerate() {
        if a2 <= 0 {
            continue;
        }
        let (wa, wb) = face_wind[fid].unwrap_or((0, 0));
        let in_a = wa != 0;
        let in_b = wb != 0;
        if in_a {
            area_a += a2;
        }
        if in_b {
            area_b += a2;
        }
        if in_a || in_b {
            union_area += a2;
        }
        if in_a && in_b {
            inter_area += a2;
        }
        if in_a && !in_b {
            diff_area += a2;
        }
        if in_a ^ in_b {
            xor_area += a2;
        }
    }

    ArrangementMetrics {
        num_vertices: verts.len(),
        num_half_edges: half_edges.len(),
        num_faces,
        area_a,
        area_b,
        union_area,
        inter_area,
        diff_area,
        xor_area,
    }
}
