const std = @import("std");
const m = @import("math3d.zig");
const mesh_gen = @import("mesh_gen.zig");

const Vec3 = m.Vec3;
const BoundingSphere = m.BoundingSphere;
const NormalCone = m.NormalCone;
const Quadric = m.Quadric;
const MeshVertex = mesh_gen.MeshVertex;

pub const MAX_CLUSTER_TRIS: u32 = 64;
pub const MAX_LOD_LEVELS: u32 = 4;

pub const Cluster = struct {
    vert_offset: u32,
    vert_count: u32,
    tri_offset: u32, // offset into cluster_tris (3 * u8 local indices per tri)
    tri_count: u32,
    self_sphere: BoundingSphere,
    parent_sphere: BoundingSphere,
    cone: NormalCone,
    self_error: f32,
    parent_error: f32, // +inf for root clusters
    lod_level: u8,
    group_id: u16,
};

pub const HierarchyNode = struct {
    sphere: BoundingSphere,
    max_parent_error: f32,
    min_self_error: f32,
    child_start: u32,
    child_count: u16,
    is_leaf: bool, // if true, child_start..+child_count are Cluster indices; else HierarchyNode indices
};

pub const DagStats = struct {
    total_clusters: u32,
    total_groups: u32,
    total_qem_collapses: u32,
    clusters_per_lod: [MAX_LOD_LEVELS]u32,
    tris_per_lod: [MAX_LOD_LEVELS]u32,
    hierarchy_nodes: u32,
};

pub const NaniteDAG = struct {
    // All cluster vertices and local triangle indices live in memory64 flat pools
    verts: []MeshVertex,
    vert_count: u32,
    tri_indices: []u8, // local vertex indices (3 per tri)
    tri_idx_count: u32,
    clusters: []Cluster,
    cluster_count: u32,
    nodes: []HierarchyNode,
    node_count: u32,
    root_node: u32,
    stats: DagStats,
};

const MortonTri = struct {
    code: u32,
    tri_idx: u32,
};

fn mortonLess(_: void, a: MortonTri, b: MortonTri) bool {
    return a.code < b.code;
}

fn computeClusterBoundsAndCone(
    verts: []const MeshVertex,
    tris: []const u8,
    tri_count: u32,
) struct { sphere: BoundingSphere, cone: NormalCone } {
    var bmin = Vec3.init(1e30, 1e30, 1e30);
    var bmax = Vec3.init(-1e30, -1e30, -1e30);
    for (verts) |v| {
        bmin = Vec3.min(bmin, v.pos);
        bmax = Vec3.max(bmax, v.pos);
    }
    const center = bmin.add(bmax).scale(0.5);
    var max_r2: f32 = 0.0;
    for (verts) |v| {
        const d2 = v.pos.sub(center).lenSq();
        if (d2 > max_r2) max_r2 = d2;
    }

    // Compute average triangle normal and half-angle cone cutoff
    var avg_n = Vec3.zero();
    var t: u32 = 0;
    while (t < tri_count) : (t += 1) {
        const p0 = verts[tris[t * 3 + 0]].pos;
        const p1 = verts[tris[t * 3 + 1]].pos;
        const p2 = verts[tris[t * 3 + 2]].pos;
        const fn_raw = p1.sub(p0).cross(p2.sub(p0));
        if (fn_raw.lenSq() > 1e-12) {
            avg_n = avg_n.add(fn_raw.normalize());
        }
    }
    const axis = avg_n.normalize();
    var min_dot: f32 = 1.0;
    t = 0;
    while (t < tri_count) : (t += 1) {
        const p0 = verts[tris[t * 3 + 0]].pos;
        const p1 = verts[tris[t * 3 + 1]].pos;
        const p2 = verts[tris[t * 3 + 2]].pos;
        const fn_raw = p1.sub(p0).cross(p2.sub(p0));
        if (fn_raw.lenSq() > 1e-12) {
            const d = fn_raw.normalize().dot(axis);
            if (d < min_dot) min_dot = d;
        }
    }
    // Conservative backface cutoff: -sin(half_angle) = -sqrt(1 - min_dot^2)
    const cutoff: f32 = if (min_dot <= 0.05) 1.0 else -@sqrt(@max(0.0, 1.0 - min_dot * min_dot));

    return .{
        .sphere = .{ .center = center, .radius = @sqrt(max_r2) + 1e-4 },
        .cone = .{ .axis = axis, .cutoff = cutoff },
    };
}

// Emit a single Cluster from a slice of triangles referencing `src_verts`
fn emitClusterFromTris(
    dag: *NaniteDAG,
    src_verts: []const MeshVertex,
    src_tris: []const [3]u32,
    lod: u8,
    self_error: f32,
    group_id: u16,
    alloc: std.mem.Allocator,
) !u32 {
    const tri_cnt: u32 = @intCast(src_tris.len);
    const v_base = dag.vert_count;
    const t_base = dag.tri_idx_count;

    // Local deduplication map for up to 255 vertices in this cluster
    var local_map = try alloc.alloc(u16, src_verts.len);
    @memset(local_map, 0xFFFF);

    var local_vcount: u32 = 0;
    for (src_tris) |tri| {
        for (tri) |gi| {
            var li = local_map[gi];
            if (li == 0xFFFF) {
                li = @intCast(local_vcount);
                local_map[gi] = li;
                dag.verts[v_base + local_vcount] = src_verts[gi];
                local_vcount += 1;
            }
            dag.tri_indices[dag.tri_idx_count] = @intCast(li);
            dag.tri_idx_count += 1;
        }
    }
    dag.vert_count += local_vcount;

    const bc = computeClusterBoundsAndCone(
        dag.verts[v_base .. v_base + local_vcount],
        dag.tri_indices[t_base .. t_base + tri_cnt * 3],
        tri_cnt,
    );

    const cid = dag.cluster_count;
    dag.cluster_count += 1;
    dag.clusters[cid] = .{
        .vert_offset = v_base,
        .vert_count = local_vcount,
        .tri_offset = t_base,
        .tri_count = tri_cnt,
        .self_sphere = bc.sphere,
        .parent_sphere = bc.sphere,
        .cone = bc.cone,
        .self_error = self_error,
        .parent_error = 1e9, // updated when grouped into parent LOD
        .lod_level = lod,
        .group_id = group_id,
    };
    dag.stats.clusters_per_lod[lod] += 1;
    dag.stats.tris_per_lod[lod] += tri_cnt;
    return cid;
}

// Quantized position hash for welding vertices across sibling clusters inside a Cluster Group
fn quantKey(p: Vec3) u64 {
    const qx: i64 = @intFromFloat(@round(p.x * 2048.0));
    const qy: i64 = @intFromFloat(@round(p.y * 2048.0));
    const qz: i64 = @intFromFloat(@round(p.z * 2048.0));
    const ux: u64 = @bitCast(qx);
    const uy: u64 = @bitCast(qy);
    const uz: u64 = @bitCast(qz);
    return ((ux & 0x1FFFFF) << 42) | ((uy & 0x1FFFFF) << 21) | (uz & 0x1FFFFF);
}

const GroupMesh = struct {
    verts: []MeshVertex,
    vert_count: u32,
    tris: [][3]u32,
    tri_count: u32,
    locked: []bool, // group boundary vertices locked to guarantee crack-free LOD cuts
};

// Merge up to 4 sibling clusters into a welded local mesh and detect boundary vertices
fn mergeClusterGroup(
    dag: *const NaniteDAG,
    group_cids: []const u32,
    alloc: std.mem.Allocator,
) !GroupMesh {
    var max_v: u32 = 0;
    var max_t: u32 = 0;
    for (group_cids) |cid| {
        max_v += dag.clusters[cid].vert_count;
        max_t += dag.clusters[cid].tri_count;
    }

    var verts = try alloc.alloc(MeshVertex, max_v);
    var keys = try alloc.alloc(u64, max_v);
    var tris = try alloc.alloc([3]u32, max_t);
    var vcount: u32 = 0;
    var tcount: u32 = 0;

    for (group_cids) |cid| {
        const cl = dag.clusters[cid];
        const v_map = try alloc.alloc(u32, cl.vert_count);
        for (0..cl.vert_count) |vi| {
            const v = dag.verts[cl.vert_offset + @as(u32, @intCast(vi))];
            const k = quantKey(v.pos);
            var found: u32 = 0xFFFFFFFF;
            var j: u32 = 0;
            while (j < vcount) : (j += 1) {
                if (keys[j] == k) {
                    found = j;
                    break;
                }
            }
            if (found == 0xFFFFFFFF) {
                found = vcount;
                verts[vcount] = v;
                keys[vcount] = k;
                vcount += 1;
            }
            v_map[vi] = found;
        }

        for (0..cl.tri_count) |ti| {
            const idx0 = v_map[dag.tri_indices[cl.tri_offset + @as(u32, @intCast(ti)) * 3 + 0]];
            const idx1 = v_map[dag.tri_indices[cl.tri_offset + @as(u32, @intCast(ti)) * 3 + 1]];
            const idx2 = v_map[dag.tri_indices[cl.tri_offset + @as(u32, @intCast(ti)) * 3 + 2]];
            if (idx0 != idx1 and idx1 != idx2 and idx2 != idx0) {
                tris[tcount] = .{ idx0, idx1, idx2 };
                tcount += 1;
            }
        }
    }

    // Detect open boundary edges (edges appearing in only 1 triangle inside the group)
    const edge_cap = tcount * 3;
    var edges = try alloc.alloc(u64, edge_cap);
    var ecount: usize = 0;
    for (0..tcount) |ti| {
        const t = tris[ti];
        const pairs = [3][2]u32{ .{ t[0], t[1] }, .{ t[1], t[2] }, .{ t[2], t[0] } };
        for (pairs) |e| {
            const a = @min(e[0], e[1]);
            const b = @max(e[0], e[1]);
            edges[ecount] = (@as(u64, a) << 32) | @as(u64, b);
            ecount += 1;
        }
    }
    std.sort.pdq(u64, edges[0..ecount], {}, comptime std.sort.asc(u64));

    var locked = try alloc.alloc(bool, vcount);
    @memset(locked, false);
    var ei: usize = 0;
    while (ei < ecount) {
        var run_end = ei + 1;
        while (run_end < ecount and edges[run_end] == edges[ei]) : (run_end += 1) {}
        if (run_end - ei == 1) {
            // Open boundary edge -> lock both endpoints so sibling groups stay crack-free
            const a: u32 = @intCast(edges[ei] >> 32);
            const b: u32 = @intCast(edges[ei] & 0xFFFFFFFF);
            locked[a] = true;
            locked[b] = true;
        }
        ei = run_end;
    }

    return .{
        .verts = verts,
        .vert_count = vcount,
        .tris = tris,
        .tri_count = tcount,
        .locked = locked,
    };
}

// Garland-Heckbert QEM boundary-locked edge collapse simplification (~50% triangle reduction)
fn simplifyGroupQEM(
    gm: *GroupMesh,
    target_tris: u32,
    alloc: std.mem.Allocator,
) !struct { max_error: f32, collapses: u32 } {
    const n = gm.vert_count;
    var quadrics = try alloc.alloc(Quadric, n);
    for (0..n) |i| quadrics[i] = Quadric.zero();

    // Accumulate face plane quadrics weighted by triangle area
    for (0..gm.tri_count) |ti| {
        const t = gm.tris[ti];
        const p0 = gm.verts[t[0]].pos;
        const p1 = gm.verts[t[1]].pos;
        const p2 = gm.verts[t[2]].pos;
        const cr = p1.sub(p0).cross(p2.sub(p0));
        const area2 = cr.len();
        if (area2 < 1e-10) continue;
        const norm = cr.scale(1.0 / area2);
        const d = -norm.dot(p0);
        const q = Quadric.fromPlane(norm.x, norm.y, norm.z, d, area2 * 0.5);
        quadrics[t[0]] = quadrics[t[0]].add(q);
        quadrics[t[1]] = quadrics[t[1]].add(q);
        quadrics[t[2]] = quadrics[t[2]].add(q);
    }

    // Union-Find parent for collapsed vertices
    var remap = try alloc.alloc(u32, n);
    for (0..n) |i| remap[i] = @intCast(i);

    const findRoot = struct {
        fn f(r: []u32, idx: u32) u32 {
            var cur = idx;
            while (r[cur] != cur) {
                r[cur] = r[r[cur]];
                cur = r[cur];
            }
            return cur;
        }
    }.f;

    var alive = try alloc.alloc(bool, gm.tri_count);
    @memset(alive, true);
    var live_tris = gm.tri_count;
    var max_err_sq: f32 = 0.0;
    var collapses: u32 = 0;

    // Iterative greedy best-edge collapse over active interior edges
    const max_steps = gm.tri_count;
    var step: u32 = 0;
    while (live_tris > target_tris and step < max_steps) : (step += 1) {
        var best_cost: f32 = 1e30;
        var best_u: u32 = 0xFFFFFFFF;
        var best_v: u32 = 0xFFFFFFFF;
        var best_pos: Vec3 = Vec3.zero();

        for (0..gm.tri_count) |ti| {
            if (!alive[ti]) continue;
            const t = gm.tris[ti];
            const r0 = findRoot(remap, t[0]);
            const r1 = findRoot(remap, t[1]);
            const r2 = findRoot(remap, t[2]);
            if (r0 == r1 or r1 == r2 or r2 == r0) {
                alive[ti] = false;
                if (live_tris > 0) live_tris -= 1;
                continue;
            }
            const edges = [3][2]u32{ .{ r0, r1 }, .{ r1, r2 }, .{ r2, r0 } };
            for (edges) |e| {
                const u = e[0];
                const v = e[1];
                // Never collapse an edge where both endpoints are locked boundary vertices
                if (gm.locked[u] and gm.locked[v]) continue;

                const qsum = quadrics[u].add(quadrics[v]);
                var cand_pos: Vec3 = undefined;
                var cand_err: f32 = undefined;
                if (gm.locked[u]) {
                    cand_pos = gm.verts[u].pos;
                    cand_err = qsum.eval(cand_pos);
                } else if (gm.locked[v]) {
                    cand_pos = gm.verts[v].pos;
                    cand_err = qsum.eval(cand_pos);
                } else {
                    const opt = qsum.optimalPoint(gm.verts[u].pos, gm.verts[v].pos);
                    cand_pos = opt.pos;
                    cand_err = opt.err;
                }
                // Slight edge-length tie-breaker keeps triangles well-shaped
                const cost = cand_err + 1e-4 * gm.verts[u].pos.sub(gm.verts[v].pos).lenSq();
                if (cost < best_cost) {
                    best_cost = cost;
                    best_u = u;
                    best_v = v;
                    best_pos = cand_pos;
                }
            }
        }

        if (best_u == 0xFFFFFFFF) break;

        // Collapse best_v -> best_u
        const keep = if (gm.locked[best_v]) best_v else best_u;
        const drop = if (keep == best_u) best_v else best_u;

        const qsum = quadrics[keep].add(quadrics[drop]);
        const real_err = qsum.eval(best_pos);
        if (real_err > max_err_sq) max_err_sq = real_err;

        gm.verts[keep].pos = best_pos;
        gm.verts[keep].normal = gm.verts[keep].normal.add(gm.verts[drop].normal).normalize();
        gm.verts[keep].color = gm.verts[keep].color.add(gm.verts[drop].color).scale(0.5);
        quadrics[keep] = qsum;
        remap[drop] = keep;
        collapses += 1;

        // Compact degenerate triangles created by this collapse
        for (0..gm.tri_count) |ti| {
            if (!alive[ti]) continue;
            const r0 = findRoot(remap, gm.tris[ti][0]);
            const r1 = findRoot(remap, gm.tris[ti][1]);
            const r2 = findRoot(remap, gm.tris[ti][2]);
            gm.tris[ti] = .{ r0, r1, r2 };
            if (r0 == r1 or r1 == r2 or r2 == r0) {
                alive[ti] = false;
                if (live_tris > 0) live_tris -= 1;
            }
        }
    }

    // Pack surviving triangles to the front
    var dst: u32 = 0;
    for (0..gm.tri_count) |ti| {
        if (!alive[ti]) continue;
        const r0 = findRoot(remap, gm.tris[ti][0]);
        const r1 = findRoot(remap, gm.tris[ti][1]);
        const r2 = findRoot(remap, gm.tris[ti][2]);
        if (r0 != r1 and r1 != r2 and r2 != r0) {
            gm.tris[dst] = .{ r0, r1, r2 };
            dst += 1;
        }
    }
    gm.tri_count = dst;

    return .{ .max_error = @sqrt(max_err_sq), .collapses = collapses };
}

// Build a 4-ary BVH Hierarchy over all DAG clusters for fast frustum + error culling
fn buildHierarchyRecursive(
    dag: *NaniteDAG,
    cids: []u32,
    alloc: std.mem.Allocator,
) !u32 {
    if (cids.len <= 4) {
        const nid = dag.node_count;
        dag.node_count += 1;
        var sph = dag.clusters[cids[0]].parent_sphere;
        var max_pe = dag.clusters[cids[0]].parent_error;
        var min_se = dag.clusters[cids[0]].self_error;
        for (cids[1..]) |cid| {
            sph = BoundingSphere.merge(sph, dag.clusters[cid].parent_sphere);
            if (dag.clusters[cid].parent_error > max_pe) max_pe = dag.clusters[cid].parent_error;
            if (dag.clusters[cid].self_error < min_se) min_se = dag.clusters[cid].self_error;
        }
        // Pack cluster indices into a contiguous range by storing indices directly?
        // Even cleaner: we sort clusters into hierarchy order or store leaf cluster range!
        // Since cids is a slice of a contiguous permutation array, we store cids's indices into a flat cluster_order?
        // Instead, we store leaf node referencing `cids` directly in `dag.clusters` by reordering or up to 4 children!
        dag.nodes[nid] = .{
            .sphere = sph,
            .max_parent_error = max_pe,
            .min_self_error = min_se,
            .child_start = cids[0],
            .child_count = @intCast(cids.len),
            .is_leaf = true,
        };
        return nid;
    }

    // Split cids into 4 contiguous spatial chunks (already Morton-ordered!)
    const n = cids.len;
    const c_base = dag.node_count;
    // Reserve 1 parent node + 4 child slots? Easier: build children first into temp, then append contiguous children
    var child_nodes: [4]HierarchyNode = undefined;
    var child_cnt: u16 = 0;

    // Wait: to keep child_start..child_start+child_count contiguous in dag.nodes, build in BFS/2-step:
    const step = (n + 3) / 4;
    var i: usize = 0;
    while (i < n and child_cnt < 4) : (i += step) {
        const end = @min(i + step, n);
        const sub_id = try buildHierarchyRecursive(dag, cids[i..end], alloc);
        child_nodes[child_cnt] = dag.nodes[sub_id];
        child_cnt += 1;
    }
    _ = c_base;

    // Copy the 4 children into contiguous slots at the end of dag.nodes
    const start_slot = dag.node_count;
    for (0..child_cnt) |k| {
        dag.nodes[dag.node_count] = child_nodes[k];
        dag.node_count += 1;
    }

    var sph = child_nodes[0].sphere;
    var max_pe = child_nodes[0].max_parent_error;
    var min_se = child_nodes[0].min_self_error;
    for (1..child_cnt) |k| {
        sph = BoundingSphere.merge(sph, child_nodes[k].sphere);
        if (child_nodes[k].max_parent_error > max_pe) max_pe = child_nodes[k].max_parent_error;
        if (child_nodes[k].min_self_error < min_se) min_se = child_nodes[k].min_self_error;
    }

    const parent_id = dag.node_count;
    dag.node_count += 1;
    dag.nodes[parent_id] = .{
        .sphere = sph,
        .max_parent_error = max_pe,
        .min_self_error = min_se,
        .child_start = start_slot,
        .child_count = child_cnt,
        .is_leaf = false,
    };
    return parent_id;
}

pub fn buildNaniteDAG(base: mesh_gen.BaseMesh, alloc: std.mem.Allocator) !NaniteDAG {
    // Allocate generous pools in memory64 address space
    const max_clusters: usize = 512;
    const max_verts: usize = 48000;
    const max_tri_idx: usize = 96000;
    const max_nodes: usize = 2048;

    var dag = NaniteDAG{
        .verts = try alloc.alloc(MeshVertex, max_verts),
        .vert_count = 0,
        .tri_indices = try alloc.alloc(u8, max_tri_idx),
        .tri_idx_count = 0,
        .clusters = try alloc.alloc(Cluster, max_clusters),
        .cluster_count = 0,
        .nodes = try alloc.alloc(HierarchyNode, max_nodes),
        .node_count = 0,
        .root_node = 0,
        .stats = .{
            .total_clusters = 0,
            .total_groups = 0,
            .total_qem_collapses = 0,
            .clusters_per_lod = .{ 0, 0, 0, 0 },
            .tris_per_lod = .{ 0, 0, 0, 0 },
            .hierarchy_nodes = 0,
        },
    };

    // 1. Compute mesh AABB and Morton-sort all base triangles for spatially coherent LOD 0 clusters
    var bmin = Vec3.init(1e30, 1e30, 1e30);
    var bmax = Vec3.init(-1e30, -1e30, -1e30);
    for (base.verts) |v| {
        bmin = Vec3.min(bmin, v.pos);
        bmax = Vec3.max(bmax, v.pos);
    }
    const ext = bmax.sub(bmin);
    const inv_ext = Vec3.init(
        if (ext.x > 1e-6) 1.0 / ext.x else 1.0,
        if (ext.y > 1e-6) 1.0 / ext.y else 1.0,
        if (ext.z > 1e-6) 1.0 / ext.z else 1.0,
    );

    var mtris = try alloc.alloc(MortonTri, base.tri_count);
    for (0..base.tri_count) |ti| {
        const idx0 = base.indices[ti * 3 + 0];
        const idx1 = base.indices[ti * 3 + 1];
        const idx2 = base.indices[ti * 3 + 2];
        const c = base.verts[idx0].pos.add(base.verts[idx1].pos).add(base.verts[idx2].pos).scale(1.0 / 3.0);
        const norm_c = c.sub(bmin).mul(inv_ext);
        mtris[ti] = .{
            .code = m.morton3D(norm_c.x, norm_c.y, norm_c.z),
            .tri_idx = @intCast(ti),
        };
    }
    std.sort.pdq(MortonTri, mtris, {}, mortonLess);

    // 2. Partition Morton-sorted triangles into LOD 0 micropolygon clusters (64 tris each)
    var level_cids = try alloc.alloc(u32, max_clusters);
    var level_count: usize = 0;

    var tri_buf = try alloc.alloc([3]u32, MAX_CLUSTER_TRIS);
    var ti: usize = 0;
    while (ti < base.tri_count) : (ti += MAX_CLUSTER_TRIS) {
        const end = @min(ti + MAX_CLUSTER_TRIS, base.tri_count);
        const cnt = end - ti;
        for (0..cnt) |k| {
            const orig_t = mtris[ti + k].tri_idx;
            tri_buf[k] = .{
                base.indices[orig_t * 3 + 0],
                base.indices[orig_t * 3 + 1],
                base.indices[orig_t * 3 + 2],
            };
        }
        const cid = try emitClusterFromTris(&dag, base.verts, tri_buf[0..cnt], 0, 0.0, 0, alloc);
        level_cids[level_count] = cid;
        level_count += 1;
    }

    // 3. Bottom-up Nanite Cluster-Group LOD DAG construction (LOD 1..MAX_LOD_LEVELS-1)
    var group_id_counter: u16 = 1;
    var lod: u8 = 1;
    while (lod < MAX_LOD_LEVELS and level_count > 1) : (lod += 1) {
        var next_cids = try alloc.alloc(u32, max_clusters);
        var next_count: usize = 0;

        // Group consecutive Morton-ordered clusters into groups of 4 (preserving spatial locality)
        var gi: usize = 0;
        while (gi < level_count) : (gi += 4) {
            const gend = @min(gi + 4, level_count);
            const g_slice = level_cids[gi..gend];
            const gid = group_id_counter;
            group_id_counter += 1;
            dag.stats.total_groups += 1;

            var gm = try mergeClusterGroup(&dag, g_slice, alloc);
            const target_t = @max(gm.tri_count / 2, 8);
            const qres = try simplifyGroupQEM(&gm, target_t, alloc);
            dag.stats.total_qem_collapses += qres.collapses;

            // Compute monotonic parent error & merged enclosing bounding sphere across the group
            var max_child_err: f32 = 0.0;
            var group_sphere = dag.clusters[g_slice[0]].parent_sphere;
            for (g_slice) |cid| {
                if (dag.clusters[cid].self_error > max_child_err) {
                    max_child_err = dag.clusters[cid].self_error;
                }
                group_sphere = BoundingSphere.merge(group_sphere, dag.clusters[cid].parent_sphere);
            }

            // Guarantee strictly increasing LOD error so every screen-space cut is unique & watertight
            const min_lod_step: f32 = 0.018 * @as(f32, @floatFromInt(@as(u32, 1) << @intCast(lod - 1)));
            const parent_err = max_child_err + @max(qres.max_error, min_lod_step);

            // Propagate parent_error & parent_sphere back to all child clusters in this group!
            for (g_slice) |cid| {
                dag.clusters[cid].parent_error = parent_err;
                dag.clusters[cid].parent_sphere = group_sphere;
                dag.clusters[cid].group_id = gid;
            }

            // Split simplified group mesh into up to 2 parent clusters at `lod`
            if (gm.tri_count > 0) {
                // Sort simplified triangles by centroid along longest axis for tight spatial split
                var sm_min = Vec3.init(1e30, 1e30, 1e30);
                var sm_max = Vec3.init(-1e30, -1e30, -1e30);
                for (0..gm.vert_count) |vi| {
                    sm_min = Vec3.min(sm_min, gm.verts[vi].pos);
                    sm_max = Vec3.max(sm_max, gm.verts[vi].pos);
                }
                const sext = sm_max.sub(sm_min);
                const sinv = Vec3.init(
                    if (sext.x > 1e-6) 1.0 / sext.x else 1.0,
                    if (sext.y > 1e-6) 1.0 / sext.y else 1.0,
                    if (sext.z > 1e-6) 1.0 / sext.z else 1.0,
                );
                var g_mtris = try alloc.alloc(MortonTri, gm.tri_count);
                for (0..gm.tri_count) |k| {
                    const t = gm.tris[k];
                    const c = gm.verts[t[0]].pos.add(gm.verts[t[1]].pos).add(gm.verts[t[2]].pos).scale(1.0 / 3.0);
                    const nc = c.sub(sm_min).mul(sinv);
                    g_mtris[k] = .{
                        .code = m.morton3D(nc.x, nc.y, nc.z),
                        .tri_idx = @intCast(k),
                    };
                }
                std.sort.pdq(MortonTri, g_mtris, {}, mortonLess);

                var sorted_tris = try alloc.alloc([3]u32, gm.tri_count);
                for (0..gm.tri_count) |k| sorted_tris[k] = gm.tris[g_mtris[k].tri_idx];

                var k_start: usize = 0;
                const chunk = if (gm.tri_count > MAX_CLUSTER_TRIS) (gm.tri_count + 1) / 2 else gm.tri_count;
                while (k_start < gm.tri_count) : (k_start += chunk) {
                    const k_end = @min(k_start + chunk, gm.tri_count);
                    const pcid = try emitClusterFromTris(
                        &dag,
                        gm.verts[0..gm.vert_count],
                        sorted_tris[k_start..k_end],
                        lod,
                        parent_err,
                        gid,
                        alloc,
                    );
                    next_cids[next_count] = pcid;
                    next_count += 1;
                }
            }
        }

        level_cids = next_cids;
        level_count = next_count;
    }

    // Build contiguous cluster index array [0..cluster_count) for the 4-ary BVH hierarchy
    var all_cids = try alloc.alloc(u32, dag.cluster_count);
    for (0..dag.cluster_count) |i| all_cids[i] = @intCast(i);
    dag.root_node = try buildHierarchyRecursive(&dag, all_cids, alloc);

    dag.stats.total_clusters = dag.cluster_count;
    dag.stats.hierarchy_nodes = dag.node_count;
    return dag;
}
