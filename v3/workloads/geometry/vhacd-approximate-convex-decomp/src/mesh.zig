const std = @import("std");

pub const MAX_TRIS: usize = 2048;

pub const Tri = struct {
    v0: [3]f32,
    v1: [3]f32,
    v2: [3]f32,
};

pub const Mesh = struct {
    tris: [MAX_TRIS]Tri,
    count: usize,
    bmin: [3]f32,
    bmax: [3]f32,

    pub fn reset(self: *Mesh) void {
        self.count = 0;
        self.bmin = .{ 1e9, 1e9, 1e9 };
        self.bmax = .{ -1e9, -1e9, -1e9 };
    }

    fn expandBounds(self: *Mesh, p: [3]f32) void {
        self.bmin[0] = @min(self.bmin[0], p[0]);
        self.bmin[1] = @min(self.bmin[1], p[1]);
        self.bmin[2] = @min(self.bmin[2], p[2]);
        self.bmax[0] = @max(self.bmax[0], p[0]);
        self.bmax[1] = @max(self.bmax[1], p[1]);
        self.bmax[2] = @max(self.bmax[2], p[2]);
    }

    pub fn addTri(self: *Mesh, a: [3]f32, b: [3]f32, c: [3]f32) void {
        if (self.count >= MAX_TRIS) return;
        self.tris[self.count] = .{ .v0 = a, .v1 = b, .v2 = c };
        self.count += 1;
        self.expandBounds(a);
        self.expandBounds(b);
        self.expandBounds(c);
    }

    pub fn addQuad(self: *Mesh, a: [3]f32, b: [3]f32, c: [3]f32, d: [3]f32) void {
        self.addTri(a, b, c);
        self.addTri(a, c, d);
    }

    /// Add an axis-aligned closed box [x0,x1] x [y0,y1] x [z0,z1] (12 triangles).
    pub fn addBox(self: *Mesh, x0: f32, y0: f32, z0: f32, x1: f32, y1: f32, z1: f32) void {
        const p000 = [3]f32{ x0, y0, z0 };
        const p100 = [3]f32{ x1, y0, z0 };
        const p110 = [3]f32{ x1, y1, z0 };
        const p010 = [3]f32{ x0, y1, z0 };
        const p001 = [3]f32{ x0, y0, z1 };
        const p101 = [3]f32{ x1, y0, z1 };
        const p111 = [3]f32{ x1, y1, z1 };
        const p011 = [3]f32{ x0, y1, z1 };

        self.addQuad(p000, p010, p110, p100); // -Z
        self.addQuad(p001, p101, p111, p011); // +Z
        self.addQuad(p000, p100, p101, p001); // -Y
        self.addQuad(p010, p011, p111, p110); // +Y
        self.addQuad(p000, p001, p011, p010); // -X
        self.addQuad(p100, p110, p111, p101); // +X
    }

    /// Add a closed extruded polygonal arch or tapered strut (8 corners).
    pub fn addHexahedron(self: *Mesh, p: [8][3]f32) void {
        self.addQuad(p[0], p[3], p[2], p[1]); // bottom
        self.addQuad(p[4], p[5], p[6], p[7]); // top
        self.addQuad(p[0], p[1], p[5], p[4]); // front
        self.addQuad(p[2], p[3], p[7], p[6]); // back
        self.addQuad(p[0], p[4], p[7], p[3]); // left
        self.addQuad(p[1], p[2], p[6], p[5]); // right
    }

    /// Add a segmented closed semicircular arch in the XY plane extruded along Z.
    pub fn addArch(self: *Mesh, cx: f32, cy: f32, r_in: f32, r_out: f32, z0: f32, z1: f32, segs: usize) void {
        var i: usize = 0;
        while (i < segs) : (i += 1) {
            const a0 = std.math.pi * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(segs));
            const a1 = std.math.pi * @as(f32, @floatFromInt(i + 1)) / @as(f32, @floatFromInt(segs));
            const c0 = @cos(a0);
            const s0 = @sin(a0);
            const c1 = @cos(a1);
            const s1 = @sin(a1);

            const corners = [8][3]f32{
                .{ cx + r_in * c0, cy + r_in * s0, z0 },
                .{ cx + r_out * c0, cy + r_out * s0, z0 },
                .{ cx + r_out * c1, cy + r_out * s1, z0 },
                .{ cx + r_in * c1, cy + r_in * s1, z0 },
                .{ cx + r_in * c0, cy + r_in * s0, z1 },
                .{ cx + r_out * c0, cy + r_out * s0, z1 },
                .{ cx + r_out * c1, cy + r_out * s1, z1 },
                .{ cx + r_in * c1, cy + r_in * s1, z1 },
            };
            self.addHexahedron(corners);
        }
    }

    /// Build Concave Mesh 0: Articulated Mechanical C-Clamp & Arch Bridge Assembly.
    pub fn buildMechanicalClamp(self: *Mesh) void {
        self.reset();
        // Base spine
        self.addBox(0.0, 0.0, 0.25, 1.0, 0.20, 0.75);
        // Left vertical pillar + overhanging jaw
        self.addBox(0.0, 0.20, 0.25, 0.20, 0.95, 0.75);
        self.addBox(0.20, 0.76, 0.30, 0.44, 0.95, 0.70);
        // Right vertical pillar + opposite overhanging jaw
        self.addBox(0.80, 0.20, 0.25, 1.0, 0.95, 0.75);
        self.addBox(0.56, 0.76, 0.30, 0.80, 0.95, 0.70);
        // Sweeping front-side arch spanning the central cavity
        self.addArch(0.50, 0.20, 0.24, 0.36, 0.02, 0.26, 12);
        // Rear protruding mounting flange (orthogonal Z arm)
        self.addBox(0.36, 0.05, 0.74, 0.64, 0.32, 1.0);
        // Angled gusset strut on the rear flange
        self.addHexahedron(.{
            .{ 0.40, 0.28, 0.74 },
            .{ 0.60, 0.28, 0.74 },
            .{ 0.60, 0.28, 0.94 },
            .{ 0.40, 0.28, 0.94 },
            .{ 0.40, 0.62, 0.62 },
            .{ 0.60, 0.62, 0.62 },
            .{ 0.60, 0.62, 0.75 },
            .{ 0.40, 0.62, 0.75 },
        });
    }

    /// Build Concave Mesh 1: 6-Arm 3D Jack / Orthogonal Cross-Frame with End Flanges.
    pub fn buildCrossJack(self: *Mesh) void {
        self.reset();
        // X-axis beam + end caps
        self.addBox(0.02, 0.38, 0.38, 0.98, 0.62, 0.62);
        self.addBox(0.00, 0.30, 0.30, 0.14, 0.70, 0.70);
        self.addBox(0.86, 0.30, 0.30, 1.00, 0.70, 0.70);
        // Y-axis beam + end caps
        self.addBox(0.38, 0.02, 0.38, 0.62, 0.98, 0.62);
        self.addBox(0.30, 0.00, 0.30, 0.70, 0.14, 0.70);
        self.addBox(0.30, 0.86, 0.30, 0.70, 1.00, 0.70);
        // Z-axis beam + end caps
        self.addBox(0.38, 0.38, 0.02, 0.62, 0.62, 0.98);
        self.addBox(0.30, 0.30, 0.00, 0.70, 0.70, 0.14);
        self.addBox(0.30, 0.30, 0.86, 0.70, 0.70, 1.00);
    }
};

inline fn axisTest(a: f32, b: f32, fa: f32, fb: f32, v0a: f32, v0b: f32, v2a: f32, v2b: f32, ha: f32, hb: f32) bool {
    const p0 = a * v0a + b * v0b;
    const p2 = a * v2a + b * v2b;
    const lo = @min(p0, p2);
    const hi = @max(p0, p2);
    const rad = fa * ha + fb * hb;
    return !(lo > rad or hi < -rad);
}

/// Akenine-Möller (2001) exact 13-axis Separating Axis Theorem (SAT) triangle-AABB overlap test.
pub fn triangleIntersectsBox(tri: Tri, center: [3]f32, half: [3]f32) bool {
    // Translate triangle into box-centered coordinates using SIMD vectors
    const c = @Vector(4, f32){ center[0], center[1], center[2], 0.0 };
    const v0 = @Vector(4, f32){ tri.v0[0], tri.v0[1], tri.v0[2], 0.0 } - c;
    const v1 = @Vector(4, f32){ tri.v1[0], tri.v1[1], tri.v1[2], 0.0 } - c;
    const v2 = @Vector(4, f32){ tri.v2[0], tri.v2[1], tri.v2[2], 0.0 } - c;

    // 1. Test 3 AABB face normals (X, Y, Z)
    inline for (0..3) |ax| {
        const lo = @min(v0[ax], @min(v1[ax], v2[ax]));
        const hi = @max(v0[ax], @max(v1[ax], v2[ax]));
        if (lo > half[ax] or hi < -half[ax]) return false;
    }

    const e0 = v1 - v0;
    const e1 = v2 - v1;
    const e2 = v0 - v2;

    // 2. Test triangle plane normal
    const n = [3]f32{
        e0[1] * e1[2] - e0[2] * e1[1],
        e0[2] * e1[0] - e0[0] * e1[2],
        e0[0] * e1[1] - e0[1] * e1[0],
    };
    const r_plane = half[0] * @abs(n[0]) + half[1] * @abs(n[1]) + half[2] * @abs(n[2]);
    const d_plane = n[0] * v0[0] + n[1] * v0[1] + n[2] * v0[2];
    if (@abs(d_plane) > r_plane) return false;

    // 3. Test 9 cross-product axes (e_i x box_axis_j)
    const fe0 = [3]f32{ @abs(e0[0]), @abs(e0[1]), @abs(e0[2]) };
    if (!axisTest(e0[2], -e0[1], fe0[2], fe0[1], v0[1], v0[2], v2[1], v2[2], half[1], half[2])) return false;
    if (!axisTest(-e0[2], e0[0], fe0[2], fe0[0], v0[0], v0[2], v2[0], v2[2], half[0], half[2])) return false;
    if (!axisTest(e0[1], -e0[0], fe0[1], fe0[0], v1[0], v1[1], v2[0], v2[1], half[0], half[1])) return false;

    const fe1 = [3]f32{ @abs(e1[0]), @abs(e1[1]), @abs(e1[2]) };
    if (!axisTest(e1[2], -e1[1], fe1[2], fe1[1], v0[1], v0[2], v2[1], v2[2], half[1], half[2])) return false;
    if (!axisTest(-e1[2], e1[0], fe1[2], fe1[0], v0[0], v0[2], v2[0], v2[2], half[0], half[2])) return false;
    if (!axisTest(e1[1], -e1[0], fe1[1], fe1[0], v0[0], v0[1], v1[0], v1[1], half[0], half[1])) return false;

    const fe2 = [3]f32{ @abs(e2[0]), @abs(e2[1]), @abs(e2[2]) };
    if (!axisTest(e2[2], -e2[1], fe2[2], fe2[1], v0[1], v0[2], v1[1], v1[2], half[1], half[2])) return false;
    if (!axisTest(-e2[2], e2[0], fe2[2], fe2[0], v0[0], v0[2], v1[0], v1[2], half[0], half[2])) return false;
    if (!axisTest(e2[1], -e2[0], fe2[1], fe2[0], v1[0], v1[1], v2[0], v2[1], half[0], half[1])) return false;

    return true;
}
