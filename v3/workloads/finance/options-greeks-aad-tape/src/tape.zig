const std = @import("std");

pub const MAX_TAPE_NODES: usize = 1_572_864; // 1.5M+ Wengert nodes in Memory64 (~48 MiB)
pub const NUM_PARAMS: usize = 56;

pub const OpKind = enum(u8) {
    leaf = 0,
    unary = 1,
    binary = 2,
};

pub const TapeNode = extern struct {
    op: u8,
    pad0: u8 = 0,
    pad1: u16 = 0,
    lhs: u32,
    rhs: u32,
    pad2: u32 = 0,
    d_lhs: f64,
    d_rhs: f64,
};

comptime {
    if (@sizeOf(TapeNode) != 32) {
        @compileError("TapeNode must be 32 bytes");
    }
}

pub const ADVar = struct {
    val: f64,
    idx: u32,
};

pub const WengertTape = struct {
    nodes: [MAX_TAPE_NODES]TapeNode,
    adjoints: [MAX_TAPE_NODES]f64,
    len: usize,
    total_nodes_recorded: u64,

    pub fn resetAll(self: *WengertTape) void {
        self.len = 0;
        self.total_nodes_recorded = 0;
    }

    /// Resets the tape back to the parameter prefix (checkpoint) between MC path batches.
    pub fn resetToCheckpoint(self: *WengertTape, checkpoint_len: usize) void {
        self.len = checkpoint_len;
    }

    pub inline fn pushLeaf(self: *WengertTape, val: f64) ADVar {
        const idx = self.len;
        self.nodes[idx] = .{
            .op = @intFromEnum(OpKind.leaf),
            .lhs = 0,
            .rhs = 0,
            .d_lhs = 0.0,
            .d_rhs = 0.0,
        };
        self.len = idx + 1;
        self.total_nodes_recorded += 1;
        return .{ .val = val, .idx = @intCast(idx) };
    }

    inline fn pushUnary(self: *WengertTape, val: f64, lhs: u32, d_lhs: f64) ADVar {
        const idx = self.len;
        self.nodes[idx] = .{
            .op = @intFromEnum(OpKind.unary),
            .lhs = lhs,
            .rhs = 0,
            .d_lhs = d_lhs,
            .d_rhs = 0.0,
        };
        self.len = idx + 1;
        self.total_nodes_recorded += 1;
        return .{ .val = val, .idx = @intCast(idx) };
    }

    inline fn pushBinary(self: *WengertTape, val: f64, lhs: u32, rhs: u32, d_lhs: f64, d_rhs: f64) ADVar {
        const idx = self.len;
        self.nodes[idx] = .{
            .op = @intFromEnum(OpKind.binary),
            .lhs = lhs,
            .rhs = rhs,
            .d_lhs = d_lhs,
            .d_rhs = d_rhs,
        };
        self.len = idx + 1;
        self.total_nodes_recorded += 1;
        return .{ .val = val, .idx = @intCast(idx) };
    }

    pub inline fn add(self: *WengertTape, a: ADVar, b: ADVar) ADVar {
        return self.pushBinary(a.val + b.val, a.idx, b.idx, 1.0, 1.0);
    }

    pub inline fn sub(self: *WengertTape, a: ADVar, b: ADVar) ADVar {
        return self.pushBinary(a.val - b.val, a.idx, b.idx, 1.0, -1.0);
    }

    pub inline fn mul(self: *WengertTape, a: ADVar, b: ADVar) ADVar {
        return self.pushBinary(a.val * b.val, a.idx, b.idx, b.val, a.val);
    }

    pub inline fn addConst(self: *WengertTape, a: ADVar, c: f64) ADVar {
        return self.pushUnary(a.val + c, a.idx, 1.0);
    }

    pub inline fn scale(self: *WengertTape, a: ADVar, c: f64) ADVar {
        return self.pushUnary(a.val * c, a.idx, c);
    }

    pub inline fn div(self: *WengertTape, a: ADVar, b: ADVar) ADVar {
        const inv = 1.0 / b.val;
        const val = a.val * inv;
        return self.pushBinary(val, a.idx, b.idx, inv, -val * inv);
    }

    pub inline fn exp(self: *WengertTape, a: ADVar) ADVar {
        const e = @exp(a.val);
        return self.pushUnary(e, a.idx, e);
    }

    pub inline fn log(self: *WengertTape, a: ADVar) ADVar {
        const safe = @max(a.val, 1.0e-12);
        return self.pushUnary(@log(safe), a.idx, 1.0 / safe);
    }

    pub inline fn sqrt(self: *WengertTape, a: ADVar) ADVar {
        const safe = @max(a.val, 1.0e-12);
        const s = @sqrt(safe);
        return self.pushUnary(s, a.idx, 0.5 / s);
    }

    /// Smooth maximum: softplus(a - b, eps) + b for unbiased pathwise payoff AD.
    pub inline fn smoothMaxZero(self: *WengertTape, x: ADVar, eps: f64) ADVar {
        const z = x.val / eps;
        if (z > 24.0) {
            return self.pushUnary(x.val, x.idx, 1.0);
        } else if (z < -24.0) {
            return self.pushUnary(0.0, x.idx, 0.0);
        } else {
            const ez = @exp(z);
            const val = eps * @log(1.0 + ez);
            const sig = ez / (1.0 + ez);
            return self.pushUnary(val, x.idx, sig);
        }
    }

    /// Smooth digital indicator: sigmoid(x / eps) for barrier / autocallable knock-in sensitivity.
    pub inline fn smoothDigital(self: *WengertTape, x: ADVar, eps: f64) ADVar {
        const z = std.math.clamp(x.val / eps, -24.0, 24.0);
        const ez = @exp(z);
        const sig = ez / (1.0 + ez);
        const deriv = sig * (1.0 - sig) / eps;
        return self.pushUnary(sig, x.idx, deriv);
    }

    /// Single O(N) reverse-mode sweep accumulating adjoints for all recorded variables & 56 inputs.
    pub fn reverseSweep(self: *WengertTape, output_idx: u32) void {
        const n = @as(usize, output_idx) + 1;
        @memset(self.adjoints[0..n], 0.0);
        self.adjoints[output_idx] = 1.0;

        var i: usize = output_idx;
        while (true) {
            const adj = self.adjoints[i];
            if (adj != 0.0) {
                const node = self.nodes[i];
                if (node.op == @intFromEnum(OpKind.binary)) {
                    self.adjoints[node.lhs] += adj * node.d_lhs;
                    self.adjoints[node.rhs] += adj * node.d_rhs;
                } else if (node.op == @intFromEnum(OpKind.unary)) {
                    self.adjoints[node.lhs] += adj * node.d_lhs;
                }
            }
            if (i == 0) break;
            i -= 1;
        }
    }
};
