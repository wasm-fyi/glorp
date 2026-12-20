pub const Vec3 = struct {
    x: f32,
    y: f32,
    z: f32,

    pub inline fn add(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x + b.x, .y = a.y + b.y, .z = a.z + b.z };
    }

    pub inline fn sub(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x - b.x, .y = a.y - b.y, .z = a.z - b.z };
    }

    pub inline fn scale(a: Vec3, s: f32) Vec3 {
        return .{ .x = a.x * s, .y = a.y * s, .z = a.z * s };
    }

    pub inline fn dot(a: Vec3, b: Vec3) f32 {
        return a.x * b.x + a.y * b.y + a.z * b.z;
    }

    pub inline fn cross(a: Vec3, b: Vec3) Vec3 {
        return .{
            .x = a.y * b.z - a.z * b.y,
            .y = a.z * b.x - a.x * b.z,
            .z = a.x * b.y - a.y * b.x,
        };
    }

    pub inline fn normalize(a: Vec3) Vec3 {
        const l = @sqrt(dot(a, a));
        if (l < 1e-8) return .{ .x = 0.0, .y = 1.0, .z = 0.0 };
        const inv = 1.0 / l;
        return .{ .x = a.x * inv, .y = a.y * inv, .z = a.z * inv };
    }
};

pub const Vertex = struct {
    pos: Vec3,
    normal: Vec3,
    u: f32,
    v: f32,
};

pub const Triangle = struct {
    v0: Vertex,
    v1: Vertex,
    v2: Vertex,
};

pub const MAX_TRIS: usize = 96;

pub const SceneMesh = struct {
    tris: [MAX_TRIS]Triangle,
    count: usize,

    pub fn init(self: *SceneMesh) void {
        self.count = 0;
    }

    fn addQuadChart(
        self: *SceneMesh,
        p0: Vec3,
        p1: Vec3,
        p2: Vec3,
        p3: Vec3,
        chart_idx: usize,
        cols: usize,
    ) void {
        const n = Vec3.cross(Vec3.sub(p1, p0), Vec3.sub(p3, p0)).normalize();
        const col = chart_idx % cols;
        const row = chart_idx / cols;
        const cell = 1.0 / @as(f32, @floatFromInt(cols));
        const pad = cell * 0.06;
        const uv_u0 = @as(f32, @floatFromInt(col)) * cell + pad;
        const uv_v0 = @as(f32, @floatFromInt(row)) * cell + pad;
        const uv_u1 = @as(f32, @floatFromInt(col + 1)) * cell - pad;
        const uv_v1 = @as(f32, @floatFromInt(row + 1)) * cell - pad;

        const a = Vertex{ .pos = p0, .normal = n, .u = uv_u0, .v = uv_v0 };
        const b = Vertex{ .pos = p1, .normal = n, .u = uv_u1, .v = uv_v0 };
        const c = Vertex{ .pos = p2, .normal = n, .u = uv_u1, .v = uv_v1 };
        const d = Vertex{ .pos = p3, .normal = n, .u = uv_u0, .v = uv_v1 };

        self.tris[self.count] = .{ .v0 = a, .v1 = b, .v2 = c };
        self.count += 1;
        self.tris[self.count] = .{ .v0 = a, .v1 = c, .v2 = d };
        self.count += 1;
    }

    fn addBox(self: *SceneMesh, mn: Vec3, mx: Vec3, base_chart: usize, cols: usize) void {
        // Top (+Y)
        self.addQuadChart(
            .{ .x = mn.x, .y = mx.y, .z = mx.z },
            .{ .x = mx.x, .y = mx.y, .z = mx.z },
            .{ .x = mx.x, .y = mx.y, .z = mn.z },
            .{ .x = mn.x, .y = mx.y, .z = mn.z },
            base_chart + 0,
            cols,
        );
        // Front (+Z)
        self.addQuadChart(
            .{ .x = mn.x, .y = mn.y, .z = mx.z },
            .{ .x = mx.x, .y = mn.y, .z = mx.z },
            .{ .x = mx.x, .y = mx.y, .z = mx.z },
            .{ .x = mn.x, .y = mx.y, .z = mx.z },
            base_chart + 1,
            cols,
        );
        // Back (-Z)
        self.addQuadChart(
            .{ .x = mx.x, .y = mn.y, .z = mn.z },
            .{ .x = mn.x, .y = mn.y, .z = mn.z },
            .{ .x = mn.x, .y = mx.y, .z = mn.z },
            .{ .x = mx.x, .y = mx.y, .z = mn.z },
            base_chart + 2,
            cols,
        );
        // Left (-X)
        self.addQuadChart(
            .{ .x = mn.x, .y = mn.y, .z = mn.z },
            .{ .x = mn.x, .y = mn.y, .z = mx.z },
            .{ .x = mn.x, .y = mx.y, .z = mx.z },
            .{ .x = mn.x, .y = mx.y, .z = mn.z },
            base_chart + 3,
            cols,
        );
        // Right (+X)
        self.addQuadChart(
            .{ .x = mx.x, .y = mn.y, .z = mx.z },
            .{ .x = mx.x, .y = mn.y, .z = mn.z },
            .{ .x = mx.x, .y = mx.y, .z = mn.z },
            .{ .x = mx.x, .y = mx.y, .z = mx.z },
            base_chart + 4,
            cols,
        );
    }

    pub fn buildCourtyardScene(self: *SceneMesh) void {
        self.init();
        const cols: usize = 5; // 5x5 UV chart atlas (25 slots)

        // 0: Floor
        self.addQuadChart(
            .{ .x = -3.0, .y = 0.0, .z = 3.0 },
            .{ .x = 3.0, .y = 0.0, .z = 3.0 },
            .{ .x = 3.0, .y = 0.0, .z = -3.0 },
            .{ .x = -3.0, .y = 0.0, .z = -3.0 },
            0,
            cols,
        );
        // 1: Back wall (-Z)
        self.addQuadChart(
            .{ .x = -3.0, .y = 0.0, .z = -3.0 },
            .{ .x = 3.0, .y = 0.0, .z = -3.0 },
            .{ .x = 3.0, .y = 4.0, .z = -3.0 },
            .{ .x = -3.0, .y = 4.0, .z = -3.0 },
            1,
            cols,
        );
        // 2: Left wall (-X)
        self.addQuadChart(
            .{ .x = -3.0, .y = 0.0, .z = 3.0 },
            .{ .x = -3.0, .y = 0.0, .z = -3.0 },
            .{ .x = -3.0, .y = 4.0, .z = -3.0 },
            .{ .x = -3.0, .y = 4.0, .z = 3.0 },
            2,
            cols,
        );
        // 3: Right wall (+X)
        self.addQuadChart(
            .{ .x = 3.0, .y = 0.0, .z = -3.0 },
            .{ .x = 3.0, .y = 0.0, .z = 3.0 },
            .{ .x = 3.0, .y = 4.0, .z = 3.0 },
            .{ .x = 3.0, .y = 4.0, .z = -3.0 },
            3,
            cols,
        );
        // 4: Overhanging lintel beam (casts strong ambient occlusion on floor/pillar below)
        self.addQuadChart(
            .{ .x = -2.2, .y = 2.6, .z = 0.8 },
            .{ .x = 2.2, .y = 2.6, .z = 0.8 },
            .{ .x = 2.2, .y = 2.6, .z = -1.6 },
            .{ .x = -2.2, .y = 2.6, .z = -1.6 },
            4,
            cols,
        );

        // 5..9: Tall pillar
        self.addBox(.{ .x = -2.1, .y = 0.0, .z = -1.7 }, .{ .x = -1.1, .y = 3.4, .z = -0.7 }, 5, cols);
        // 10..14: Stepped plinth
        self.addBox(.{ .x = 0.4, .y = 0.0, .z = -2.2 }, .{ .x = 2.3, .y = 1.1, .z = -0.5 }, 10, cols);
        // 15..19: Foreground crate
        self.addBox(.{ .x = -0.8, .y = 0.0, .z = 0.5 }, .{ .x = 0.7, .y = 1.3, .z = 1.9 }, 15, cols);
    }
};
