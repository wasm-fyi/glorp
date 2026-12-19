const std = @import("std");

pub const Vec2 = @Vector(2, f64);

pub const TapeOp = enum(u8) {
    Const = 0,
    Var = 1,
    Add = 2,
    Sub = 3,
    Mul = 4,
    Div = 5,
    Sin = 6,
    Cos = 7,
    Exp = 8,
    Log = 9,
    Tanh = 10,
    Sqrt = 11,
    Square = 12,
    Hadd = 13,
};

pub const TapeNode = struct {
    op: TapeOp,
    arity: u8,
    lhs: u32,
    rhs: u32,
    primal: Vec2,
    dl: Vec2,
    dr: Vec2,
};

pub const WengertTape = struct {
    nodes: []TapeNode,
    grads: []Vec2,
    backup_grads: []Vec2,
    len: usize,
    cap: usize,

    pub fn init(alloc: std.mem.Allocator, cap: usize) !WengertTape {
        const nodes = try alloc.alloc(TapeNode, cap);
        const grads = try alloc.alloc(Vec2, cap);
        const backup = try alloc.alloc(Vec2, cap);
        @memset(grads, Vec2{ 0.0, 0.0 });
        @memset(backup, Vec2{ 0.0, 0.0 });
        return WengertTape{
            .nodes = nodes,
            .grads = grads,
            .backup_grads = backup,
            .len = 0,
            .cap = cap,
        };
    }

    pub fn reset(self: *WengertTape) void {
        self.len = 0;
    }

    pub fn zeroGrad(self: *WengertTape) void {
        @memset(self.grads[0..self.len], Vec2{ 0.0, 0.0 });
    }

    pub fn snapshotGrads(self: *WengertTape) void {
        @memcpy(self.backup_grads[0..self.len], self.grads[0..self.len]);
    }

    pub fn restoreGrads(self: *WengertTape) void {
        @memcpy(self.grads[0..self.len], self.backup_grads[0..self.len]);
    }

    inline fn push(self: *WengertTape, node: TapeNode) u32 {
        const idx: u32 = @intCast(self.len);
        self.nodes[idx] = node;
        self.grads[idx] = Vec2{ 0.0, 0.0 };
        self.len += 1;
        return idx;
    }

    pub fn constant(self: *WengertTape, v: Vec2) u32 {
        return self.push(.{
            .op = .Const,
            .arity = 0,
            .lhs = 0,
            .rhs = 0,
            .primal = v,
            .dl = Vec2{ 0.0, 0.0 },
            .dr = Vec2{ 0.0, 0.0 },
        });
    }

    pub fn variable(self: *WengertTape, v: Vec2) u32 {
        return self.push(.{
            .op = .Var,
            .arity = 0,
            .lhs = 0,
            .rhs = 0,
            .primal = v,
            .dl = Vec2{ 0.0, 0.0 },
            .dr = Vec2{ 0.0, 0.0 },
        });
    }

    pub fn add(self: *WengertTape, a: u32, b: u32) u32 {
        const pa = self.nodes[a].primal;
        const pb = self.nodes[b].primal;
        return self.push(.{
            .op = .Add,
            .arity = 2,
            .lhs = a,
            .rhs = b,
            .primal = pa + pb,
            .dl = Vec2{ 1.0, 1.0 },
            .dr = Vec2{ 1.0, 1.0 },
        });
    }

    pub fn sub(self: *WengertTape, a: u32, b: u32) u32 {
        const pa = self.nodes[a].primal;
        const pb = self.nodes[b].primal;
        return self.push(.{
            .op = .Sub,
            .arity = 2,
            .lhs = a,
            .rhs = b,
            .primal = pa - pb,
            .dl = Vec2{ 1.0, 1.0 },
            .dr = Vec2{ -1.0, -1.0 },
        });
    }

    pub fn mul(self: *WengertTape, a: u32, b: u32) u32 {
        const pa = self.nodes[a].primal;
        const pb = self.nodes[b].primal;
        return self.push(.{
            .op = .Mul,
            .arity = 2,
            .lhs = a,
            .rhs = b,
            .primal = pa * pb,
            .dl = pb,
            .dr = pa,
        });
    }

    pub fn div(self: *WengertTape, a: u32, b: u32) u32 {
        const pa = self.nodes[a].primal;
        const pb = self.nodes[b].primal;
        const inv_b = Vec2{ 1.0, 1.0 } / pb;
        return self.push(.{
            .op = .Div,
            .arity = 2,
            .lhs = a,
            .rhs = b,
            .primal = pa * inv_b,
            .dl = inv_b,
            .dr = -pa * inv_b * inv_b,
        });
    }

    pub fn square(self: *WengertTape, a: u32) u32 {
        const pa = self.nodes[a].primal;
        return self.push(.{
            .op = .Square,
            .arity = 1,
            .lhs = a,
            .rhs = 0,
            .primal = pa * pa,
            .dl = pa * Vec2{ 2.0, 2.0 },
            .dr = Vec2{ 0.0, 0.0 },
        });
    }

    pub fn sqrt(self: *WengertTape, a: u32) u32 {
        const pa = self.nodes[a].primal;
        const s = @sqrt(pa);
        return self.push(.{
            .op = .Sqrt,
            .arity = 1,
            .lhs = a,
            .rhs = 0,
            .primal = s,
            .dl = Vec2{ 0.5, 0.5 } / s,
            .dr = Vec2{ 0.0, 0.0 },
        });
    }

    pub fn sin(self: *WengertTape, a: u32) u32 {
        const pa = self.nodes[a].primal;
        const s = Vec2{ @sin(pa[0]), @sin(pa[1]) };
        const c = Vec2{ @cos(pa[0]), @cos(pa[1]) };
        return self.push(.{
            .op = .Sin,
            .arity = 1,
            .lhs = a,
            .rhs = 0,
            .primal = s,
            .dl = c,
            .dr = Vec2{ 0.0, 0.0 },
        });
    }

    pub fn cos(self: *WengertTape, a: u32) u32 {
        const pa = self.nodes[a].primal;
        const c = Vec2{ @cos(pa[0]), @cos(pa[1]) };
        const ns = Vec2{ -@sin(pa[0]), -@sin(pa[1]) };
        return self.push(.{
            .op = .Cos,
            .arity = 1,
            .lhs = a,
            .rhs = 0,
            .primal = c,
            .dl = ns,
            .dr = Vec2{ 0.0, 0.0 },
        });
    }

    pub fn exp(self: *WengertTape, a: u32) u32 {
        const pa = self.nodes[a].primal;
        const e = Vec2{ @exp(pa[0]), @exp(pa[1]) };
        return self.push(.{
            .op = .Exp,
            .arity = 1,
            .lhs = a,
            .rhs = 0,
            .primal = e,
            .dl = e,
            .dr = Vec2{ 0.0, 0.0 },
        });
    }

    pub fn log(self: *WengertTape, a: u32) u32 {
        const pa = self.nodes[a].primal;
        const l = Vec2{ @log(pa[0]), @log(pa[1]) };
        return self.push(.{
            .op = .Log,
            .arity = 1,
            .lhs = a,
            .rhs = 0,
            .primal = l,
            .dl = Vec2{ 1.0, 1.0 } / pa,
            .dr = Vec2{ 0.0, 0.0 },
        });
    }

    pub fn tanh(self: *WengertTape, a: u32) u32 {
        const pa = self.nodes[a].primal;
        const t = Vec2{ std.math.tanh(pa[0]), std.math.tanh(pa[1]) };
        const one = Vec2{ 1.0, 1.0 };
        return self.push(.{
            .op = .Tanh,
            .arity = 1,
            .lhs = a,
            .rhs = 0,
            .primal = t,
            .dl = one - t * t,
            .dr = Vec2{ 0.0, 0.0 },
        });
    }

    // Horizontal sum across the 2 lanes: [p0+p1, p0+p1]
    pub fn hadd(self: *WengertTape, a: u32) u32 {
        const pa = self.nodes[a].primal;
        const swapped = @shuffle(f64, pa, pa, [2]i32{ 1, 0 });
        return self.push(.{
            .op = .Hadd,
            .arity = 1,
            .lhs = a,
            .rhs = 0,
            .primal = pa + swapped,
            .dl = Vec2{ 1.0, 1.0 },
            .dr = Vec2{ 0.0, 0.0 },
        });
    }

    // Reverse-mode f64x2 SIMD backpropagation pass from `root` down to 0
    pub fn backward(self: *WengertTape, root: u32) void {
        self.zeroGrad();
        self.grads[root] = Vec2{ 1.0, 1.0 };

        var i: usize = @as(usize, root) + 1;
        while (i > 0) {
            i -= 1;
            const adj = self.grads[i];
            if (adj[0] == 0.0 and adj[1] == 0.0) continue;
            const n = self.nodes[i];
            if (n.arity >= 1) {
                self.grads[n.lhs] += adj * n.dl;
            }
            if (n.arity == 2) {
                self.grads[n.rhs] += adj * n.dr;
            }
        }
    }
};
