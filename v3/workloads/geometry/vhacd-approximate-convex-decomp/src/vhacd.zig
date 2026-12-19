const std = @import("std");
const voxelizer = @import("voxelizer.zig");
const hull3d = @import("hull3d.zig");
const clip = @import("clip.zig");

pub const MAX_PIECES: usize = 32;
pub const MAX_VERTS_PER_HULL: usize = 256;

pub const Piece = struct {
    start: usize,
    len: usize,
    depth: u8,
    hull_vol: f64,
    concavity: f64,
    vertex_count: u32,
    face_count: u32,
    geom_hash: u64,
    alive: bool,
    hull_verts: [MAX_VERTS_PER_HULL]hull3d.Pt3i,
    hull_vert_len: usize,
};

pub const DecompReport = struct {
    total_voxels: usize,
    conserved_voxels: usize,
    initial_concavity: f64,
    final_concavity: f64,
    split_count: u32,
    merge_count: u32,
    final_hull_count: u32,
    total_hull_vertices: u32,
    total_hull_faces: u32,
    total_planes_eval: u64,
    digest: u64,
};

pub const VhacdEngine = struct {
    pieces: [MAX_PIECES]Piece,
    piece_count: usize,
    left_buf: [voxelizer.MAX_ACTIVE_VOXELS]voxelizer.Voxel,
    right_buf: [voxelizer.MAX_ACTIVE_VOXELS]voxelizer.Voxel,
    hull_scratch: hull3d.HullScratch,

    fn populatePieceHull(self: *VhacdEngine, p: *Piece, voxels: []const voxelizer.Voxel, root_vol: f64) void {
        const s = self.hull_scratch.computeVoxelHull(voxels[p.start .. p.start + p.len]);
        p.hull_vol = s.volume;
        p.concavity = @max(0.0, s.volume - @as(f64, @floatFromInt(p.len))) / root_vol;
        p.vertex_count = s.vertex_count;
        p.face_count = s.face_count;
        p.geom_hash = s.geom_hash;
        p.hull_vert_len = self.hull_scratch.exportHullVertices(&p.hull_verts);
    }

    /// Execute full Khaled Mamou V-HACD pipeline:
    ///   1. Recursive concavity-driven volumetric clipping-plane BSP decomposition
    ///   2. Greedy convex hull merging pass minimizing concavity increase
    pub fn decompose(
        self: *VhacdEngine,
        voxels: []voxelizer.Voxel,
        max_concavity: f64,
        max_depth: u8,
        target_hulls: usize,
    ) DecompReport {
        const root_vol: f64 = @floatFromInt(voxels.len);
        self.piece_count = 1;
        self.pieces[0] = .{
            .start = 0,
            .len = voxels.len,
            .depth = 0,
            .hull_vol = root_vol,
            .concavity = 0.0,
            .vertex_count = 0,
            .face_count = 0,
            .geom_hash = 0,
            .alive = true,
            .hull_verts = undefined,
            .hull_vert_len = 0,
        };
        self.populatePieceHull(&self.pieces[0], voxels, root_vol);
        const initial_concavity = self.pieces[0].concavity;

        var split_count: u32 = 0;
        var total_planes_eval: u64 = 0;
        var split_hash: u64 = 0x5648_4143_4453_504C;

        // Stage 1: Best-first concavity-driven volumetric BSP splitting
        while (self.piece_count + 1 < MAX_PIECES) {
            // Select alive piece with largest concavity that is eligible for splitting
            var best_idx: usize = MAX_PIECES;
            var worst_conc: f64 = max_concavity;
            var i: usize = 0;
            while (i < self.piece_count) : (i += 1) {
                const p = &self.pieces[i];
                if (!p.alive or p.depth >= max_depth or p.len < 48) continue;
                if (p.concavity > worst_conc) {
                    worst_conc = p.concavity;
                    best_idx = i;
                }
            }
            if (best_idx == MAX_PIECES) break;

            const parent = self.pieces[best_idx];
            const slice = voxels[parent.start .. parent.start + parent.len];
            const plane = clip.findBestClippingPlane(
                slice,
                root_vol,
                &self.hull_scratch,
                &self.left_buf,
                &self.right_buf,
            );
            total_planes_eval += plane.planes_evaluated;

            // Stop splitting this piece if no plane reduces concavity meaningfully
            if (!plane.valid or (plane.left_concavity + plane.right_concavity) >= parent.concavity * 0.96) {
                self.pieces[best_idx].depth = max_depth; // mark un-splittable
                continue;
            }

            // Re-partition slice in-place: [left_voxels | right_voxels]
            const counts = clip.partitionVoxels(slice, plane.axis, plane.coord, &self.left_buf, &self.right_buf);
            const lc = counts[0];
            const rc = counts[1];
            @memcpy(slice[0..lc], self.left_buf[0..lc]);
            @memcpy(slice[lc .. lc + rc], self.right_buf[0..rc]);

            // Replace parent with left child & append right child
            const next_depth = parent.depth + 1;
            self.pieces[best_idx].start = parent.start;
            self.pieces[best_idx].len = lc;
            self.pieces[best_idx].depth = next_depth;
            self.populatePieceHull(&self.pieces[best_idx], voxels, root_vol);

            const r_idx = self.piece_count;
            self.piece_count += 1;
            self.pieces[r_idx] = .{
                .start = parent.start + lc,
                .len = rc,
                .depth = next_depth,
                .hull_vol = 0.0,
                .concavity = 0.0,
                .vertex_count = 0,
                .face_count = 0,
                .geom_hash = 0,
                .alive = true,
                .hull_verts = undefined,
                .hull_vert_len = 0,
            };
            self.populatePieceHull(&self.pieces[r_idx], voxels, root_vol);

            split_count += 1;
            split_hash = (split_hash *% 6364136223846793005 +% 1442695040888963407) ^
                (@as(u64, plane.axis) << 16) ^ @as(u64, plane.coord) ^ (@as(u64, lc) << 24);
        }

        // Stage 2: V-HACD Post-Processing Convex Hull Merging Pass
        var merge_count: u32 = 0;
        const merge_conc_limit: f64 = max_concavity * 1.15;
        while (true) {
            var alive_cnt: usize = 0;
            for (self.pieces[0..self.piece_count]) |p| {
                if (p.alive) alive_cnt += 1;
            }
            if (alive_cnt <= target_hulls) break;

            var best_a: usize = MAX_PIECES;
            var best_b: usize = MAX_PIECES;
            var best_delta: f64 = merge_conc_limit;
            var best_merged_summary: hull3d.HullSummary = undefined;

            var a: usize = 0;
            while (a < self.piece_count) : (a += 1) {
                if (!self.pieces[a].alive) continue;
                var b: usize = a + 1;
                while (b < self.piece_count) : (b += 1) {
                    if (!self.pieces[b].alive) continue;

                    // Combine exported hull vertices of piece a and piece b
                    const pa = &self.pieces[a];
                    const pb = &self.pieces[b];
                    if (pa.hull_vert_len + pb.hull_vert_len > hull3d.MAX_HULL_PTS) continue;

                    var k: usize = 0;
                    while (k < pa.hull_vert_len) : (k += 1) {
                        self.hull_scratch.pts[k] = pa.hull_verts[k];
                    }
                    var j: usize = 0;
                    while (j < pb.hull_vert_len) : (j += 1) {
                        self.hull_scratch.pts[k + j] = pb.hull_verts[j];
                    }
                    self.hull_scratch.pt_count = pa.hull_vert_len + pb.hull_vert_len;

                    const merged = self.hull_scratch.computeHull(pa.len + pb.len);
                    const merged_conc = @max(0.0, merged.volume - @as(f64, @floatFromInt(pa.len + pb.len))) / root_vol;
                    const delta = merged_conc - (pa.concavity + pb.concavity);
                    if (delta < best_delta) {
                        best_delta = delta;
                        best_a = a;
                        best_b = b;
                        best_merged_summary = merged;
                    }
                }
            }

            if (best_a == MAX_PIECES) break;

            // Merge best_b into best_a
            const pa = &self.pieces[best_a];
            const pb = &self.pieces[best_b];

            // Rebuild merged hull vertex list
            var k: usize = 0;
            while (k < pa.hull_vert_len) : (k += 1) {
                self.hull_scratch.pts[k] = pa.hull_verts[k];
            }
            var j: usize = 0;
            while (j < pb.hull_vert_len) : (j += 1) {
                self.hull_scratch.pts[k + j] = pb.hull_verts[j];
            }
            self.hull_scratch.pt_count = pa.hull_vert_len + pb.hull_vert_len;
            _ = self.hull_scratch.computeHull(pa.len + pb.len);

            pa.len += pb.len;
            pa.hull_vol = best_merged_summary.volume;
            pa.concavity = @max(0.0, best_merged_summary.volume - @as(f64, @floatFromInt(pa.len))) / root_vol;
            pa.vertex_count = best_merged_summary.vertex_count;
            pa.face_count = best_merged_summary.face_count;
            pa.geom_hash = best_merged_summary.geom_hash;
            pa.hull_vert_len = self.hull_scratch.exportHullVertices(&pa.hull_verts);
            pb.alive = false;
            merge_count += 1;
        }

        // Aggregate final decomposition statistics & XxHash64 digest
        var conserved: usize = 0;
        var final_concavity: f64 = 0.0;
        var final_hulls: u32 = 0;
        var total_verts: u32 = 0;
        var total_faces: u32 = 0;

        var hasher = std.hash.XxHash64.init(split_hash);
        for (self.pieces[0..self.piece_count]) |p| {
            if (!p.alive) continue;
            conserved += p.len;
            final_concavity += p.concavity;
            final_hulls += 1;
            total_verts += p.vertex_count;
            total_faces += p.face_count;

            const p_words = [_]u64{
                @intCast(p.len),
                p.vertex_count,
                p.face_count,
                p.geom_hash,
                @intFromFloat(std.math.clamp(@round(p.hull_vol * 100.0), 0.0, 1e12)),
            };
            hasher.update(std.mem.sliceAsBytes(&p_words));
        }

        return .{
            .total_voxels = voxels.len,
            .conserved_voxels = conserved,
            .initial_concavity = initial_concavity,
            .final_concavity = final_concavity,
            .split_count = split_count,
            .merge_count = merge_count,
            .final_hull_count = final_hulls,
            .total_hull_vertices = total_verts,
            .total_hull_faces = total_faces,
            .total_planes_eval = total_planes_eval,
            .digest = hasher.final(),
        };
    }
};
