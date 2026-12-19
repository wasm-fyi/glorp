const std = @import("std");
const math3d = @import("math3d.zig");
const Vec3 = math3d.Vec3;

pub extern "sdf_bank" fn sdf_bank_upload(slot: u32, src_ptr: u64, byte_len: u64) void;

pub const SdfGridDesc = struct {
    slot: u32,
    nx: u32,
    ny: u32,
    nz: u32,
    origin: Vec3,
    voxel_size: f32,
    inv_voxel: f32,
};

pub const TriMesh = struct {
    verts: []Vec3,
    tris: [][3]u32,
    face_normals: []Vec3,
    vert_normals: []Vec3,
    edge_normals: [][3]Vec3,
    tri_min: []Vec3,
    tri_max: []Vec3,
};

/// Exact closest point & signed distance query to triangle (a, b, c)
/// using Ericson's Voronoi-region test and Baerentzen-Aanaes angle-weighted pseudo-normals.
fn closestPointOnTri(
    p: Vec3,
    a: Vec3,
    b: Vec3,
    c: Vec3,
    fnorm: Vec3,
    vn0: Vec3,
    vn1: Vec3,
    vn2: Vec3,
    en0: Vec3,
    en1: Vec3,
    en2: Vec3,
) struct { dist_sq: f32, sign: f32 } {
    const ab = b.sub(a);
    const ac = c.sub(a);
    const ap = p.sub(a);

    const d1 = ab.dot(ap);
    const d2 = ac.dot(ap);
    if (d1 <= 0.0 and d2 <= 0.0) {
        const diff = p.sub(a);
        const s: f32 = if (diff.dot(vn0) >= 0.0) 1.0 else -1.0;
        return .{ .dist_sq = diff.normSq(), .sign = s };
    }

    const bp = p.sub(b);
    const d3 = ab.dot(bp);
    const d4 = ac.dot(bp);
    if (d3 >= 0.0 and d4 <= d3) {
        const diff = p.sub(b);
        const s: f32 = if (diff.dot(vn1) >= 0.0) 1.0 else -1.0;
        return .{ .dist_sq = diff.normSq(), .sign = s };
    }

    const vc = d1 * d4 - d3 * d2;
    if (vc <= 0.0 and d1 >= 0.0 and d3 <= 0.0) {
        const v = d1 / (d1 - d3);
        const q = a.add(ab.scale(v));
        const diff = p.sub(q);
        const s: f32 = if (diff.dot(en0) >= 0.0) 1.0 else -1.0;
        return .{ .dist_sq = diff.normSq(), .sign = s };
    }

    const cp = p.sub(c);
    const d5 = ab.dot(cp);
    const d6 = ac.dot(cp);
    if (d6 >= 0.0 and d5 <= d6) {
        const diff = p.sub(c);
        const s: f32 = if (diff.dot(vn2) >= 0.0) 1.0 else -1.0;
        return .{ .dist_sq = diff.normSq(), .sign = s };
    }

    const vb = d5 * d2 - d1 * d6;
    if (vb <= 0.0 and d2 >= 0.0 and d6 <= 0.0) {
        const w = d2 / (d2 - d6);
        const q = a.add(ac.scale(w));
        const diff = p.sub(q);
        const s: f32 = if (diff.dot(en2) >= 0.0) 1.0 else -1.0;
        return .{ .dist_sq = diff.normSq(), .sign = s };
    }

    const va = d3 * d6 - d5 * d4;
    if (va <= 0.0 and (d4 - d3) >= 0.0 and (d5 - d6) >= 0.0) {
        const w = (d4 - d3) / ((d4 - d3) + (d5 - d6));
        const q = b.add(c.sub(b).scale(w));
        const diff = p.sub(q);
        const s: f32 = if (diff.dot(en1) >= 0.0) 1.0 else -1.0;
        return .{ .dist_sq = diff.normSq(), .sign = s };
    }

    const denom = 1.0 / (va + vb + vc);
    const v = vb * denom;
    const w = vc * denom;
    const q = a.add(ab.scale(v)).add(ac.scale(w));
    const diff = p.sub(q);
    const s: f32 = if (diff.dot(fnorm) >= 0.0) 1.0 else -1.0;
    return .{ .dist_sq = diff.normSq(), .sign = s };
}

fn buildPseudoNormals(alloc: std.mem.Allocator, verts: []Vec3, tris: [][3]u32) !TriMesh {
    const face_normals = try alloc.alloc(Vec3, tris.len);
    const vert_normals = try alloc.alloc(Vec3, verts.len);
    const edge_normals = try alloc.alloc([3]Vec3, tris.len);
    const tri_min = try alloc.alloc(Vec3, tris.len);
    const tri_max = try alloc.alloc(Vec3, tris.len);
    @memset(vert_normals, Vec3.zero());

    for (tris, 0..) |t, ti| {
        const a = verts[t[0]];
        const b = verts[t[1]];
        const c = verts[t[2]];
        const fn_raw = b.sub(a).cross(c.sub(a));
        const fnorm = fn_raw.normalized();
        face_normals[ti] = fnorm;

        tri_min[ti] = Vec3.init(
            @min(a.x, @min(b.x, c.x)),
            @min(a.y, @min(b.y, c.y)),
            @min(a.z, @min(b.z, c.z)),
        );
        tri_max[ti] = Vec3.init(
            @max(a.x, @max(b.x, c.x)),
            @max(a.y, @max(b.y, c.y)),
            @max(a.z, @max(b.z, c.z)),
        );

        // Angle-weighted vertex normals
        const e01 = b.sub(a).normalized();
        const e02 = c.sub(a).normalized();
        const e12 = c.sub(b).normalized();
        const ang0 = std.math.acos(std.math.clamp(e01.dot(e02), -1.0, 1.0));
        const ang1 = std.math.acos(std.math.clamp(e01.scale(-1.0).dot(e12), -1.0, 1.0));
        const ang2 = std.math.pi - ang0 - ang1;
        vert_normals[t[0]] = vert_normals[t[0]].add(fnorm.scale(ang0));
        vert_normals[t[1]] = vert_normals[t[1]].add(fnorm.scale(ang1));
        vert_normals[t[2]] = vert_normals[t[2]].add(fnorm.scale(ang2));
        edge_normals[ti] = .{ fnorm, fnorm, fnorm };
    }
    for (vert_normals) |*vn| {
        vn.* = vn.normalized();
    }

    // Average shared edge normals across adjacent faces
    for (tris, 0..) |t1, i| {
        for (0..3) |ei| {
            const u = t1[ei];
            const v = t1[(ei + 1) % 3];
            var sum = face_normals[i];
            for (tris, 0..) |t2, j| {
                if (i == j) continue;
                for (0..3) |ej| {
                    const eu2 = t2[ej];
                    const ev2 = t2[(ej + 1) % 3];
                    if ((u == eu2 and v == ev2) or (u == ev2 and v == eu2)) {
                        sum = sum.add(face_normals[j]);
                        break;
                    }
                }
            }
            edge_normals[i][ei] = sum.normalized();
        }
    }

    return .{
        .verts = verts,
        .tris = tris,
        .face_normals = face_normals,
        .vert_normals = vert_normals,
        .edge_normals = edge_normals,
        .tri_min = tri_min,
        .tri_max = tri_max,
    };
}

/// Generates a closed concave saddle/parabolic bowl shell mesh with finite wall thickness.
pub fn buildConcaveBowlMesh(alloc: std.mem.Allocator) !TriMesh {
    const n_r: u32 = 5;
    const n_a: u32 = 16;
    const ring_verts = n_r * n_a;
    // Top surface + bottom surface + rim
    const total_verts = 2 + 2 * ring_verts;
    const verts = try alloc.alloc(Vec3, total_verts);

    // Center top & bottom poles (index 0 = top center, 1 = bottom center)
    verts[0] = Vec3.init(0.0, 0.28, 0.0);
    verts[1] = Vec3.init(0.0, -0.10, 0.0);

    for (0..n_r) |ri| {
        const rf = @as(f32, @floatFromInt(ri + 1)) / @as(f32, @floatFromInt(n_r));
        const rad = 0.45 + 1.55 * rf;
        const y_top = 0.28 + 0.42 * rf * rf * (1.0 + 0.22 * @sin(@as(f32, @floatFromInt(ri))));
        const y_bot = -0.10 + 0.36 * rf * rf;
        for (0..n_a) |ai| {
            const ang = (2.0 * std.math.pi) * @as(f32, @floatFromInt(ai)) / @as(f32, @floatFromInt(n_a));
            const lobe = 1.0 + 0.08 * @cos(4.0 * ang) * rf;
            const x = rad * lobe * @cos(ang);
            const z = rad * lobe * @sin(ang);
            const idx_top = 2 + ri * n_a + ai;
            const idx_bot = 2 + ring_verts + ri * n_a + ai;
            verts[idx_top] = Vec3.init(x, y_top + 0.08 * @sin(3.0 * ang) * rf, z);
            verts[idx_bot] = Vec3.init(x, y_bot, z);
        }
    }

    var tri_list: std.ArrayList([3]u32) = .empty;
    // Top inner fan (outward normal +Y)
    for (0..n_a) |ai| {
        const an = (ai + 1) % n_a;
        try tri_list.append(alloc, .{ 0, @intCast(2 + an), @intCast(2 + ai) });
        // Bottom inner fan (outward normal -Y)
        try tri_list.append(alloc, .{ 1, @intCast(2 + ring_verts + ai), @intCast(2 + ring_verts + an) });
    }
    // Concentric quads on top and bottom
    for (0..n_r - 1) |ri| {
        for (0..n_a) |ai| {
            const an = (ai + 1) % n_a;
            const t00: u32 = @intCast(2 + ri * n_a + ai);
            const t01: u32 = @intCast(2 + ri * n_a + an);
            const t10: u32 = @intCast(2 + (ri + 1) * n_a + ai);
            const t11: u32 = @intCast(2 + (ri + 1) * n_a + an);
            try tri_list.append(alloc, .{ t00, t01, t11 });
            try tri_list.append(alloc, .{ t00, t11, t10 });

            const b00: u32 = @intCast(2 + ring_verts + ri * n_a + ai);
            const b01: u32 = @intCast(2 + ring_verts + ri * n_a + an);
            const b10: u32 = @intCast(2 + ring_verts + (ri + 1) * n_a + ai);
            const b11: u32 = @intCast(2 + ring_verts + (ri + 1) * n_a + an);
            try tri_list.append(alloc, .{ b00, b11, b01 });
            try tri_list.append(alloc, .{ b00, b10, b11 });
        }
    }
    // Outer rim closure
    const last_r = n_r - 1;
    for (0..n_a) |ai| {
        const an = (ai + 1) % n_a;
        const t0: u32 = @intCast(2 + last_r * n_a + ai);
        const t1: u32 = @intCast(2 + last_r * n_a + an);
        const b0: u32 = @intCast(2 + ring_verts + last_r * n_a + ai);
        const b1: u32 = @intCast(2 + ring_verts + last_r * n_a + an);
        try tri_list.append(alloc, .{ t0, t1, b1 });
        try tri_list.append(alloc, .{ t0, b1, b0 });
    }

    return buildPseudoNormals(alloc, verts, try tri_list.toOwnedSlice(alloc));
}

/// Generates a closed concave toroidal archway / notched gear-ring mesh.
pub fn buildConcaveTorusRingMesh(alloc: std.mem.Allocator) !TriMesh {
    const n_maj: u32 = 16;
    const n_min: u32 = 8;
    const verts = try alloc.alloc(Vec3, n_maj * n_min);

    for (0..n_maj) |i| {
        const theta = (2.0 * std.math.pi) * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n_maj));
        const r_maj: f32 = 1.15 + 0.16 * @cos(4.0 * theta);
        const cy: f32 = 0.72 + 0.14 * @sin(2.0 * theta);
        for (0..n_min) |j| {
            const phi = (2.0 * std.math.pi) * @as(f32, @floatFromInt(j)) / @as(f32, @floatFromInt(n_min));
            const r_min: f32 = 0.34;
            const rr = r_maj + r_min * @cos(phi);
            verts[i * n_min + j] = Vec3.init(rr * @cos(theta), cy + r_min * @sin(phi), rr * @sin(theta));
        }
    }

    var tri_list: std.ArrayList([3]u32) = .empty;
    for (0..n_maj) |i| {
        const in = (i + 1) % n_maj;
        for (0..n_min) |j| {
            const jn = (j + 1) % n_min;
            const a: u32 = @intCast(i * n_min + j);
            const b: u32 = @intCast(in * n_min + j);
            const c: u32 = @intCast(in * n_min + jn);
            const d: u32 = @intCast(i * n_min + jn);
            try tri_list.append(alloc, .{ a, c, b });
            try tri_list.append(alloc, .{ a, d, c });
        }
    }
    return buildPseudoNormals(alloc, verts, try tri_list.toOwnedSlice(alloc));
}

/// Bakes a 3D float32 Signed Distance Field over [origin, origin + dims*voxel_size]
/// and uploads the entire grid into secondary 64-bit Memory 1 ($sdf_mem).
pub fn bakeMeshToMemory64Sdf(
    alloc: std.mem.Allocator,
    mesh: TriMesh,
    slot: u32,
    nx: u32,
    ny: u32,
    nz: u32,
    origin: Vec3,
    voxel_size: f32,
) !SdfGridDesc {
    const total: usize = @as(usize, nx) * @as(usize, ny) * @as(usize, nz);
    const grid = try alloc.alloc(f32, total);

    const nxy: usize = @as(usize, nx) * @as(usize, ny);
    for (0..nz) |iz| {
        const pz = origin.z + @as(f32, @floatFromInt(iz)) * voxel_size;
        for (0..ny) |iy| {
            const py = origin.y + @as(f32, @floatFromInt(iy)) * voxel_size;
            for (0..nx) |ix| {
                const px = origin.x + @as(f32, @floatFromInt(ix)) * voxel_size;
                const p = Vec3.init(px, py, pz);

                var best_d2: f32 = 1.0e20;
                var best_sign: f32 = 1.0;

                for (mesh.tris, 0..) |t, ti| {
                    // Quick AABB lower-bound cull against current best_d2
                    const bmin = mesh.tri_min[ti];
                    const bmax = mesh.tri_max[ti];
                    const dx = if (p.x < bmin.x) bmin.x - p.x else if (p.x > bmax.x) p.x - bmax.x else 0.0;
                    const dy = if (p.y < bmin.y) bmin.y - p.y else if (p.y > bmax.y) p.y - bmax.y else 0.0;
                    const dz = if (p.z < bmin.z) bmin.z - p.z else if (p.z > bmax.z) p.z - bmax.z else 0.0;
                    if (dx * dx + dy * dy + dz * dz >= best_d2) continue;

                    const res = closestPointOnTri(
                        p,
                        mesh.verts[t[0]],
                        mesh.verts[t[1]],
                        mesh.verts[t[2]],
                        mesh.face_normals[ti],
                        mesh.vert_normals[t[0]],
                        mesh.vert_normals[t[1]],
                        mesh.vert_normals[t[2]],
                        mesh.edge_normals[ti][0],
                        mesh.edge_normals[ti][1],
                        mesh.edge_normals[ti][2],
                    );
                    if (res.dist_sq < best_d2) {
                        best_d2 = res.dist_sq;
                        best_sign = res.sign;
                    }
                }
                grid[iz * nxy + iy * nx + ix] = best_sign * @sqrt(best_d2);
            }
        }
    }

    const byte_len: u64 = @intCast(total * @sizeOf(f32));
    sdf_bank_upload(slot, @intFromPtr(grid.ptr), byte_len);

    return .{
        .slot = slot,
        .nx = nx,
        .ny = ny,
        .nz = nz,
        .origin = origin,
        .voxel_size = voxel_size,
        .inv_voxel = 1.0 / voxel_size,
    };
}
