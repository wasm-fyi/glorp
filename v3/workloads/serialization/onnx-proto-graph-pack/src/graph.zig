const std = @import("std");
const proto = @import("proto.zig");
const quantize = @import("quantize.zig");
const tensor = @import("tensor.zig");

pub const Attribute = struct {
    name: []const u8,
    kind: proto.AttrType,
    i_val: i64 = 0,
    f_val: f32 = 0.0,
    s_val: []const u8 = "",
    ints_val: []const i64 = &.{},
    floats_val: []const f32 = &.{},
};

pub const Node = struct {
    name: []const u8,
    op_type: []const u8,
    domain: []const u8 = "",
    inputs: std.ArrayListUnmanaged([]const u8) = .empty,
    outputs: std.ArrayListUnmanaged([]const u8) = .empty,
    attrs: std.ArrayListUnmanaged(Attribute) = .empty,
    alive: bool = true,
};

pub const InitializerF32 = struct {
    name: []const u8,
    dims: []const i64,
    data: []f32,
    quant_mode: QuantMode = .fp16,
    use_external: bool = true,
    alive: bool = true,
};

pub const QuantMode = enum {
    fp32,
    fp16,
    int8_per_channel,
};

pub const ValueInfo = struct {
    name: []const u8,
    dtype: proto.DataType,
    dims: []const i64,
};

pub const GraphStats = struct {
    folded_bn_count: u64 = 0,
    dce_pruned_nodes: u64 = 0,
    topo_nodes: u64 = 0,
    packed_tensors: u64 = 0,
    fp16_tensors: u64 = 0,
    int8_tensors: u64 = 0,
    quant_err_hash: u64 = 0,
};

pub const OnnxGraph = struct {
    gpa: std.mem.Allocator,
    name: []const u8,
    nodes: std.ArrayListUnmanaged(Node) = .empty,
    inits: std.ArrayListUnmanaged(InitializerF32) = .empty,
    init_index: std.StringHashMapUnmanaged(usize) = .empty,
    inputs: std.ArrayListUnmanaged(ValueInfo) = .empty,
    outputs: std.ArrayListUnmanaged(ValueInfo) = .empty,
    rng: u64 = 0x517cc1b727220a95,

    pub fn init(gpa: std.mem.Allocator, name: []const u8) OnnxGraph {
        return .{
            .gpa = gpa,
            .name = name,
        };
    }

    fn nextRandF32(self: *OnnxGraph, scale: f32) f32 {
        self.rng +%= 0x9e3779b97f4a7c15;
        var z = self.rng;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        z = z ^ (z >> 31);
        const u: f32 = @as(f32, @floatFromInt(z & 0xffffff)) / 16777216.0;
        return (u * 2.0 - 1.0) * scale;
    }

    fn fmtName(self: *OnnxGraph, prefix: []const u8, idx: usize, suffix: []const u8) ![]const u8 {
        var tmp: [96]u8 = undefined;
        var pos: usize = 0;
        @memcpy(tmp[pos .. pos + prefix.len], prefix);
        pos += prefix.len;
        var nbuf: [32]u8 = undefined;
        const ns = tensor.formatU64(&nbuf, @intCast(idx));
        @memcpy(tmp[pos .. pos + ns.len], ns);
        pos += ns.len;
        @memcpy(tmp[pos .. pos + suffix.len], suffix);
        pos += suffix.len;
        return try self.gpa.dupe(u8, tmp[0..pos]);
    }

    fn addInit(
        self: *OnnxGraph,
        name: []const u8,
        dims: []const i64,
        scale: f32,
        bias_offset: f32,
        qmode: QuantMode,
        use_external: bool,
    ) !void {
        var total: usize = 1;
        for (dims) |d| total *= @intCast(d);
        const dims_copy = try self.gpa.dupe(i64, dims);
        const data = try self.gpa.alloc(f32, total);
        for (0..total) |i| {
            data[i] = self.nextRandF32(scale) + bias_offset;
        }
        const idx = self.inits.items.len;
        try self.inits.append(self.gpa, .{
            .name = name,
            .dims = dims_copy,
            .data = data,
            .quant_mode = qmode,
            .use_external = use_external,
            .alive = true,
        });
        try self.init_index.put(self.gpa, name, idx);
    }

    fn addNode(
        self: *OnnxGraph,
        name: []const u8,
        op_type: []const u8,
        inputs: []const []const u8,
        outputs: []const []const u8,
        attrs: []const Attribute,
    ) !void {
        var n = Node{
            .name = name,
            .op_type = op_type,
        };
        try n.inputs.appendSlice(self.gpa, inputs);
        try n.outputs.appendSlice(self.gpa, outputs);
        try n.attrs.appendSlice(self.gpa, attrs);
        try self.nodes.append(self.gpa, n);
    }

    /// Build a realistic Hybrid Vision-Transformer ONNX Computation Graph
    /// Includes Stem Conv+BN+Silu, 4 Residual Conv+BN Blocks, 4 Transformer Encoder Blocks,
    /// Dead-code branch (for DCE pass verification), and Classification Head.
    pub fn buildHybridViTModel(self: *OnnxGraph) !void {
        const in_dims = try self.gpa.dupe(i64, &.{ 1, 3, 64, 64 });
        const out_dims = try self.gpa.dupe(i64, &.{ 1, 64 });
        try self.inputs.append(self.gpa, .{ .name = "pixel_values", .dtype = .float32, .dims = in_dims });
        try self.outputs.append(self.gpa, .{ .name = "logits", .dtype = .float32, .dims = out_dims });

        const k3 = try self.gpa.dupe(i64, &.{ 3, 3 });
        const k1 = try self.gpa.dupe(i64, &.{ 1, 1 });
        const s2 = try self.gpa.dupe(i64, &.{ 2, 2 });
        const s1 = try self.gpa.dupe(i64, &.{ 1, 1 });
        const p1 = try self.gpa.dupe(i64, &.{ 1, 1, 1, 1 });
        const p0 = try self.gpa.dupe(i64, &.{ 0, 0, 0, 0 });

        // Stem: Conv(3 -> 32, 3x3, stride 2) + BatchNorm + Silu
        try self.addInit("stem.conv.weight", &.{ 32, 3, 3, 3 }, 0.35, 0.0, .fp16, true);
        try self.addInit("stem.conv.bias", &.{32}, 0.05, 0.0, .fp32, false);
        try self.addInit("stem.bn.scale", &.{32}, 0.15, 1.0, .fp32, false);
        try self.addInit("stem.bn.B", &.{32}, 0.05, 0.0, .fp32, false);
        try self.addInit("stem.bn.mean", &.{32}, 0.1, 0.0, .fp32, false);
        try self.addInit("stem.bn.var", &.{32}, 0.1, 1.0, .fp32, false);

        try self.addNode("stem_conv", "Conv", &.{ "pixel_values", "stem.conv.weight", "stem.conv.bias" }, &.{"stem_conv_out"}, &.{
            .{ .name = "kernel_shape", .kind = .ints, .ints_val = k3 },
            .{ .name = "strides", .kind = .ints, .ints_val = s2 },
            .{ .name = "pads", .kind = .ints, .ints_val = p1 },
        });
        try self.addNode(
            "stem_bn",
            "BatchNormalization",
            &.{ "stem_conv_out", "stem.bn.scale", "stem.bn.B", "stem.bn.mean", "stem.bn.var" },
            &.{"stem_bn_out"},
            &.{.{ .name = "epsilon", .kind = .float, .f_val = 1e-5 }},
        );
        try self.addNode("stem_act", "Sigmoid", &.{"stem_bn_out"}, &.{"stem_sig"}, &.{});
        try self.addNode("stem_silu", "Mul", &.{ "stem_bn_out", "stem_sig" }, &.{"cur_0"}, &.{});

        var prev_tensor: []const u8 = "cur_0";
        var cur_c: i64 = 32;

        // 4 Residual Conv+BN Stages (32 -> 32 -> 64 -> 64 -> 64)
        const stage_ch = [_]i64{ 32, 64, 64, 64 };
        for (0..4) |b| {
            const out_c = stage_ch[b];
            const w1_name = try self.fmtName("res.", b, ".conv1.weight");
            const b1_name = try self.fmtName("res.", b, ".conv1.bias");
            const bn1_s = try self.fmtName("res.", b, ".bn1.scale");
            const bn1_b = try self.fmtName("res.", b, ".bn1.B");
            const bn1_m = try self.fmtName("res.", b, ".bn1.mean");
            const bn1_v = try self.fmtName("res.", b, ".bn1.var");

            try self.addInit(w1_name, &.{ out_c, cur_c, 3, 3 }, 0.25, 0.0, if (b % 2 == 0) .int8_per_channel else .fp16, true);
            try self.addInit(b1_name, &.{out_c}, 0.04, 0.0, .fp32, false);
            try self.addInit(bn1_s, &.{out_c}, 0.12, 1.0, .fp32, false);
            try self.addInit(bn1_b, &.{out_c}, 0.04, 0.0, .fp32, false);
            try self.addInit(bn1_m, &.{out_c}, 0.08, 0.0, .fp32, false);
            try self.addInit(bn1_v, &.{out_c}, 0.12, 1.0, .fp32, false);

            const c1_out = try self.fmtName("res_", b, "_c1_out");
            const bn1_out = try self.fmtName("res_", b, "_bn1_out");
            const act1_out = try self.fmtName("res_", b, "_act1_out");

            try self.addNode(try self.fmtName("res_conv1_", b, ""), "Conv", &.{ prev_tensor, w1_name, b1_name }, &.{c1_out}, &.{
                .{ .name = "kernel_shape", .kind = .ints, .ints_val = k3 },
                .{ .name = "strides", .kind = .ints, .ints_val = s1 },
                .{ .name = "pads", .kind = .ints, .ints_val = p1 },
            });
            try self.addNode(try self.fmtName("res_bn1_", b, ""), "BatchNormalization", &.{ c1_out, bn1_s, bn1_b, bn1_m, bn1_v }, &.{bn1_out}, &.{
                .{ .name = "epsilon", .kind = .float, .f_val = 1e-5 },
            });
            try self.addNode(try self.fmtName("res_relu1_", b, ""), "Relu", &.{bn1_out}, &.{act1_out}, &.{});

            // 1x1 projection conv + BN
            const w2_name = try self.fmtName("res.", b, ".conv2.weight");
            const b2_name = try self.fmtName("res.", b, ".conv2.bias");
            const bn2_s = try self.fmtName("res.", b, ".bn2.scale");
            const bn2_b = try self.fmtName("res.", b, ".bn2.B");
            const bn2_m = try self.fmtName("res.", b, ".bn2.mean");
            const bn2_v = try self.fmtName("res.", b, ".bn2.var");

            try self.addInit(w2_name, &.{ out_c, out_c, 1, 1 }, 0.22, 0.0, .fp16, true);
            try self.addInit(b2_name, &.{out_c}, 0.03, 0.0, .fp32, false);
            try self.addInit(bn2_s, &.{out_c}, 0.1, 1.0, .fp32, false);
            try self.addInit(bn2_b, &.{out_c}, 0.03, 0.0, .fp32, false);
            try self.addInit(bn2_m, &.{out_c}, 0.05, 0.0, .fp32, false);
            try self.addInit(bn2_v, &.{out_c}, 0.1, 1.0, .fp32, false);

            const c2_out = try self.fmtName("res_", b, "_c2_out");
            const bn2_out = try self.fmtName("res_", b, "_bn2_out");
            const sum_out = try self.fmtName("res_", b, "_sum");

            try self.addNode(try self.fmtName("res_conv2_", b, ""), "Conv", &.{ act1_out, w2_name, b2_name }, &.{c2_out}, &.{
                .{ .name = "kernel_shape", .kind = .ints, .ints_val = k1 },
                .{ .name = "strides", .kind = .ints, .ints_val = s1 },
                .{ .name = "pads", .kind = .ints, .ints_val = p0 },
            });
            try self.addNode(try self.fmtName("res_bn2_", b, ""), "BatchNormalization", &.{ c2_out, bn2_s, bn2_b, bn2_m, bn2_v }, &.{bn2_out}, &.{
                .{ .name = "epsilon", .kind = .float, .f_val = 1e-5 },
            });

            var skip_src = prev_tensor;
            if (cur_c != out_c) {
                const ws_name = try self.fmtName("res.", b, ".skip.weight");
                const bs_name = try self.fmtName("res.", b, ".skip.bias");
                const skip_out = try self.fmtName("res_", b, "_skip");
                try self.addInit(ws_name, &.{ out_c, cur_c, 1, 1 }, 0.2, 0.0, .fp16, true);
                try self.addInit(bs_name, &.{out_c}, 0.02, 0.0, .fp32, false);
                try self.addNode(try self.fmtName("res_skip_", b, ""), "Conv", &.{ prev_tensor, ws_name, bs_name }, &.{skip_out}, &.{
                    .{ .name = "kernel_shape", .kind = .ints, .ints_val = k1 },
                });
                skip_src = skip_out;
            }
            try self.addNode(try self.fmtName("res_add_", b, ""), "Add", &.{ bn2_out, skip_src }, &.{sum_out}, &.{});
            prev_tensor = sum_out;
            cur_c = out_c;
        }

        // Insert a dead auxiliary training branch (must be pruned by DCE pass!)
        try self.addInit("aux_dead.weight", &.{ 16, 64, 1, 1 }, 0.1, 0.0, .fp16, true);
        try self.addNode("aux_dead_conv", "Conv", &.{ prev_tensor, "aux_dead.weight" }, &.{"aux_dead_feat"}, &.{
            .{ .name = "kernel_shape", .kind = .ints, .ints_val = k1 },
        });
        try self.addNode("aux_dead_relu", "Relu", &.{"aux_dead_feat"}, &.{"aux_dead_out"}, &.{});

        // Flatten spatial tokens: GlobalAveragePool -> Flatten -> 4 Transformer-style MLP/Attention blocks (D=64)
        try self.addNode("gap", "GlobalAveragePool", &.{prev_tensor}, &.{"gap_out"}, &.{});
        try self.addNode("flatten", "Flatten", &.{"gap_out"}, &.{"tok_in"}, &.{
            .{ .name = "axis", .kind = .int, .i_val = 1 },
        });
        prev_tensor = "tok_in";

        const perm_t = try self.gpa.dupe(i64, &.{ 1, 0 });
        for (0..4) |t| {
            const ln_s = try self.fmtName("tr.", t, ".ln1.scale");
            const ln_b = try self.fmtName("tr.", t, ".ln1.bias");
            const wq = try self.fmtName("tr.", t, ".attn.wq");
            const wk = try self.fmtName("tr.", t, ".attn.wk");
            const wv = try self.fmtName("tr.", t, ".attn.wv");
            const wo = try self.fmtName("tr.", t, ".attn.wo");
            const w_up = try self.fmtName("tr.", t, ".ffn.up");
            const b_up = try self.fmtName("tr.", t, ".ffn.up.bias");
            const w_dn = try self.fmtName("tr.", t, ".ffn.down");
            const b_dn = try self.fmtName("tr.", t, ".ffn.down.bias");

            try self.addInit(ln_s, &.{64}, 0.08, 1.0, .fp32, false);
            try self.addInit(ln_b, &.{64}, 0.04, 0.0, .fp32, false);
            try self.addInit(wq, &.{ 64, 64 }, 0.18, 0.0, .int8_per_channel, true);
            try self.addInit(wk, &.{ 64, 64 }, 0.18, 0.0, .int8_per_channel, true);
            try self.addInit(wv, &.{ 64, 64 }, 0.18, 0.0, .fp16, true);
            try self.addInit(wo, &.{ 64, 64 }, 0.18, 0.0, .fp16, true);
            try self.addInit(w_up, &.{ 64, 128 }, 0.14, 0.0, .int8_per_channel, true);
            try self.addInit(b_up, &.{128}, 0.02, 0.0, .fp32, false);
            try self.addInit(w_dn, &.{ 128, 64 }, 0.14, 0.0, .fp16, true);
            try self.addInit(b_dn, &.{64}, 0.02, 0.0, .fp32, false);

            const ln1_o = try self.fmtName("tr_", t, "_ln1");
            const q_o = try self.fmtName("tr_", t, "_q");
            const k_o = try self.fmtName("tr_", t, "_k");
            const v_o = try self.fmtName("tr_", t, "_v");
            const kt_o = try self.fmtName("tr_", t, "_kt");
            const sc_o = try self.fmtName("tr_", t, "_scores");
            const sm_o = try self.fmtName("tr_", t, "_probs");
            const ctx_o = try self.fmtName("tr_", t, "_ctx");
            const proj_o = try self.fmtName("tr_", t, "_proj");
            const res1_o = try self.fmtName("tr_", t, "_res1");
            const up_o = try self.fmtName("tr_", t, "_up");
            const gelu_o = try self.fmtName("tr_", t, "_gelu");
            const dn_o = try self.fmtName("tr_", t, "_dn");
            const res2_o = try self.fmtName("tr_", t, "_res2");

            try self.addNode(try self.fmtName("tr_ln1_", t, ""), "LayerNormalization", &.{ prev_tensor, ln_s, ln_b }, &.{ln1_o}, &.{
                .{ .name = "axis", .kind = .int, .i_val = -1 },
                .{ .name = "epsilon", .kind = .float, .f_val = 1e-5 },
            });
            try self.addNode(try self.fmtName("tr_q_", t, ""), "MatMul", &.{ ln1_o, wq }, &.{q_o}, &.{});
            try self.addNode(try self.fmtName("tr_k_", t, ""), "MatMul", &.{ ln1_o, wk }, &.{k_o}, &.{});
            try self.addNode(try self.fmtName("tr_v_", t, ""), "MatMul", &.{ ln1_o, wv }, &.{v_o}, &.{});
            try self.addNode(try self.fmtName("tr_kt_", t, ""), "Transpose", &.{k_o}, &.{kt_o}, &.{
                .{ .name = "perm", .kind = .ints, .ints_val = perm_t },
            });
            try self.addNode(try self.fmtName("tr_qk_", t, ""), "MatMul", &.{ q_o, kt_o }, &.{sc_o}, &.{});
            try self.addNode(try self.fmtName("tr_sm_", t, ""), "Softmax", &.{sc_o}, &.{sm_o}, &.{
                .{ .name = "axis", .kind = .int, .i_val = -1 },
            });
            try self.addNode(try self.fmtName("tr_ctx_", t, ""), "MatMul", &.{ sm_o, v_o }, &.{ctx_o}, &.{});
            try self.addNode(try self.fmtName("tr_wo_", t, ""), "MatMul", &.{ ctx_o, wo }, &.{proj_o}, &.{});
            try self.addNode(try self.fmtName("tr_add1_", t, ""), "Add", &.{ prev_tensor, proj_o }, &.{res1_o}, &.{});

            try self.addNode(try self.fmtName("tr_up_", t, ""), "Gemm", &.{ res1_o, w_up, b_up }, &.{up_o}, &.{
                .{ .name = "alpha", .kind = .float, .f_val = 1.0 },
                .{ .name = "beta", .kind = .float, .f_val = 1.0 },
            });
            try self.addNode(try self.fmtName("tr_gelu_", t, ""), "Gelu", &.{up_o}, &.{gelu_o}, &.{});
            try self.addNode(try self.fmtName("tr_dn_", t, ""), "Gemm", &.{ gelu_o, w_dn, b_dn }, &.{dn_o}, &.{
                .{ .name = "alpha", .kind = .float, .f_val = 1.0 },
                .{ .name = "beta", .kind = .float, .f_val = 1.0 },
            });
            try self.addNode(try self.fmtName("tr_add2_", t, ""), "Add", &.{ res1_o, dn_o }, &.{res2_o}, &.{});
            prev_tensor = res2_o;
        }

        // Classification Head
        try self.addInit("head.weight", &.{ 64, 64 }, 0.12, 0.0, .fp16, true);
        try self.addInit("head.bias", &.{64}, 0.01, 0.0, .fp32, false);
        try self.addNode("head_gemm", "Gemm", &.{ prev_tensor, "head.weight", "head.bias" }, &.{"logits"}, &.{
            .{ .name = "alpha", .kind = .float, .f_val = 1.0 },
            .{ .name = "beta", .kind = .float, .f_val = 1.0 },
        });
    }

    /// Pass 1: Algebraic Conv + BatchNormalization Folding
    /// W_folded[c] = W[c] * (gamma[c] / sqrt(var[c] + eps))
    /// B_folded[c] = (B[c] - mean[c]) * (gamma[c] / sqrt(var[c] + eps)) + beta[c]
    pub fn foldConvBatchNorm(self: *OnnxGraph) !u64 {
        var producer = std.StringHashMapUnmanaged(usize).empty;
        for (self.nodes.items, 0..) |*n, idx| {
            if (!n.alive) continue;
            for (n.outputs.items) |out_name| {
                try producer.put(self.gpa, out_name, idx);
            }
        }

        var folded: u64 = 0;
        for (self.nodes.items) |*bn| {
            if (!bn.alive or !std.mem.eql(u8, bn.op_type, "BatchNormalization")) continue;
            if (bn.inputs.items.len < 5 or bn.outputs.items.len < 1) continue;

            const conv_idx = producer.get(bn.inputs.items[0]) orelse continue;
            const conv = &self.nodes.items[conv_idx];
            if (!conv.alive or !std.mem.eql(u8, conv.op_type, "Conv")) continue;
            if (conv.inputs.items.len < 3) continue;

            const w_idx = self.init_index.get(conv.inputs.items[1]) orelse continue;
            const b_idx = self.init_index.get(conv.inputs.items[2]) orelse continue;
            const s_idx = self.init_index.get(bn.inputs.items[1]) orelse continue;
            const beta_idx = self.init_index.get(bn.inputs.items[2]) orelse continue;
            const mean_idx = self.init_index.get(bn.inputs.items[3]) orelse continue;
            const var_idx = self.init_index.get(bn.inputs.items[4]) orelse continue;

            var eps: f32 = 1e-5;
            for (bn.attrs.items) |a| {
                if (std.mem.eql(u8, a.name, "epsilon")) eps = a.f_val;
            }

            const w_init = &self.inits.items[w_idx];
            const b_init = &self.inits.items[b_idx];
            const gamma = self.inits.items[s_idx].data;
            const beta = self.inits.items[beta_idx].data;
            const mean = self.inits.items[mean_idx].data;
            const variance = self.inits.items[var_idx].data;

            const out_c: usize = @intCast(w_init.dims[0]);
            const fan_size = w_init.data.len / out_c;

            for (0..out_c) |c| {
                const inv_std = gamma[c] / @sqrt(@abs(variance[c]) + eps);
                const base = c * fan_size;
                const inv_v: @Vector(4, f32) = @splat(inv_std);
                var j: usize = 0;
                while (j + 4 <= fan_size) : (j += 4) {
                    const wv: @Vector(4, f32) = .{
                        w_init.data[base + j],
                        w_init.data[base + j + 1],
                        w_init.data[base + j + 2],
                        w_init.data[base + j + 3],
                    };
                    const r = wv * inv_v;
                    w_init.data[base + j] = r[0];
                    w_init.data[base + j + 1] = r[1];
                    w_init.data[base + j + 2] = r[2];
                    w_init.data[base + j + 3] = r[3];
                }
                while (j < fan_size) : (j += 1) {
                    w_init.data[base + j] *= inv_std;
                }
                b_init.data[c] = (b_init.data[c] - mean[c]) * inv_std + beta[c];
            }

            // Redirect conv output directly to BN output and mark BN dead
            conv.outputs.items[0] = bn.outputs.items[0];
            bn.alive = false;
            self.inits.items[s_idx].alive = false;
            self.inits.items[beta_idx].alive = false;
            self.inits.items[mean_idx].alive = false;
            self.inits.items[var_idx].alive = false;
            folded += 1;
        }
        return folded;
    }

    /// Pass 2: Dead-Node & Dead-Initializer Elimination via reverse reachability
    pub fn eliminateDeadCode(self: *OnnxGraph) !u64 {
        var producer = std.StringHashMapUnmanaged(usize).empty;
        for (self.nodes.items, 0..) |*n, idx| {
            if (!n.alive) continue;
            for (n.outputs.items) |o| {
                try producer.put(self.gpa, o, idx);
            }
        }

        const reachable_node = try self.gpa.alloc(bool, self.nodes.items.len);
        @memset(reachable_node, false);
        const reachable_init = try self.gpa.alloc(bool, self.inits.items.len);
        @memset(reachable_init, false);

        var worklist = std.ArrayListUnmanaged(usize).empty;
        for (self.outputs.items) |go| {
            if (producer.get(go.name)) |pidx| {
                if (!reachable_node[pidx]) {
                    reachable_node[pidx] = true;
                    try worklist.append(self.gpa, pidx);
                }
            }
        }

        while (worklist.items.len > 0) {
            const idx = worklist.pop().?;
            const n = &self.nodes.items[idx];
            for (n.inputs.items) |inp| {
                if (self.init_index.get(inp)) |iidx| {
                    reachable_init[iidx] = true;
                }
                if (producer.get(inp)) |pidx| {
                    if (!reachable_node[pidx]) {
                        reachable_node[pidx] = true;
                        try worklist.append(self.gpa, pidx);
                    }
                }
            }
        }

        var pruned: u64 = 0;
        for (self.nodes.items, 0..) |*n, i| {
            if (n.alive and !reachable_node[i]) {
                n.alive = false;
                pruned += 1;
            }
        }
        for (self.inits.items, 0..) |*ini, i| {
            if (ini.alive and !reachable_init[i]) {
                ini.alive = false;
            }
        }
        return pruned;
    }

    /// Pass 3: Kahn's Algorithm Topological Sort of live nodes
    pub fn topologicalSort(self: *OnnxGraph) ![]usize {
        var live_indices = std.ArrayListUnmanaged(usize).empty;
        var producer = std.StringHashMapUnmanaged(usize).empty;
        for (self.nodes.items, 0..) |*n, idx| {
            if (!n.alive) continue;
            const local_id = live_indices.items.len;
            try live_indices.append(self.gpa, idx);
            for (n.outputs.items) |o| {
                try producer.put(self.gpa, o, local_id);
            }
        }

        const n_live = live_indices.items.len;
        const indeg = try self.gpa.alloc(u32, n_live);
        @memset(indeg, 0);
        const adj = try self.gpa.alloc(std.ArrayListUnmanaged(usize), n_live);
        for (adj) |*a| a.* = .empty;

        for (live_indices.items, 0..) |orig_idx, u| {
            const node = &self.nodes.items[orig_idx];
            for (node.inputs.items) |inp| {
                if (producer.get(inp)) |p_local| {
                    if (p_local != u) {
                        try adj[p_local].append(self.gpa, u);
                        indeg[u] += 1;
                    }
                }
            }
        }

        var queue = std.ArrayListUnmanaged(usize).empty;
        for (0..n_live) |i| {
            if (indeg[i] == 0) try queue.append(self.gpa, i);
        }

        var ordered = std.ArrayListUnmanaged(usize).empty;
        var q_head: usize = 0;
        while (q_head < queue.items.len) {
            const u = queue.items[q_head];
            q_head += 1;
            try ordered.append(self.gpa, live_indices.items[u]);
            for (adj[u].items) |v| {
                indeg[v] -= 1;
                if (indeg[v] == 0) try queue.append(self.gpa, v);
            }
        }
        if (ordered.items.len != n_live) return error.CycleDetectedInGraph;
        return ordered.items;
    }

    /// Quantize all live initializers, pack raw weights 64-byte-aligned into memory64,
    /// and serialize the complete ONNX ModelProto to Protobuf v3 wire format!
    pub fn packAndSerialize(
        self: *OnnxGraph,
        packer: *tensor.WeightSlabPacker,
        stats: *GraphStats,
    ) ![]const u8 {
        stats.folded_bn_count = try self.foldConvBatchNorm();
        stats.dce_pruned_nodes = try self.eliminateDeadCode();
        const topo = try self.topologicalSort();
        stats.topo_nodes = @intCast(topo.len);

        var err_hash: u64 = 0xcbf29ce484222325;

        // Pack all live initializers into 64-byte aligned memory64 slab
        for (self.inits.items) |*ini| {
            if (!ini.alive) continue;
            switch (ini.quant_mode) {
                .fp32 => {
                    const byte_len = ini.data.len * 4;
                    const res = try packer.reserveAligned(byte_len);
                    for (ini.data, 0..) |v, i| {
                        std.mem.writeInt(u32, res.slice[i * 4 ..][0..4], @bitCast(v), .little);
                    }
                    _ = try packer.commitTensor(ini.name, .float32, ini.dims, res.offset, res.slice, ini.use_external);
                    stats.packed_tensors += 1;
                },
                .fp16 => {
                    const byte_len = ini.data.len * 2;
                    const res = try packer.reserveAligned(byte_len);
                    const qres = quantize.quantizeF32ToF16(ini.data, res.slice);
                    _ = try packer.commitTensor(ini.name, .float16, ini.dims, res.offset, res.slice, ini.use_external);
                    const rmse_bits: u32 = @bitCast(qres.rmse);
                    err_hash = (err_hash ^ qres.checksum ^ @as(u64, rmse_bits)) *% 0x100000001b3;
                    stats.packed_tensors += 1;
                    stats.fp16_tensors += 1;
                },
                .int8_per_channel => {
                    const byte_len = ini.data.len;
                    const res = try packer.reserveAligned(byte_len);
                    const out_ch: usize = @intCast(ini.dims[0]);
                    const qp = try quantize.quantizePerChannelInt8(self.gpa, ini.data, out_ch, res.slice);
                    _ = try packer.commitTensor(ini.name, .int8, ini.dims, res.offset, res.slice, ini.use_external);
                    stats.packed_tensors += 1;
                    stats.int8_tensors += 1;

                    // Also pack companion per-channel scale tensor (FP32) into slab
                    const scale_name = try self.fmtName(ini.name, 0, ".scale");
                    const scale_dims = try self.gpa.dupe(i64, &.{ini.dims[0]});
                    const sres = try packer.reserveAligned(qp.scales.len * 4);
                    for (qp.scales, 0..) |sv, i| {
                        std.mem.writeInt(u32, sres.slice[i * 4 ..][0..4], @bitCast(sv), .little);
                    }
                    _ = try packer.commitTensor(scale_name, .float32, scale_dims, sres.offset, sres.slice, false);
                    stats.packed_tensors += 1;

                    const rbits: u32 = @bitCast(qp.rmse);
                    const mbits: u32 = @bitCast(qp.max_abs_err);
                    err_hash = (err_hash ^ (@as(u64, rbits) | (@as(u64, mbits) << 32))) *% 0x100000001b3;
                },
            }
        }
        stats.quant_err_hash = err_hash;

        // Serialize GraphProto
        var gw = proto.ProtoWriter.init(self.gpa);
        try gw.writeStringField(2, self.name);

        // field 1: repeated NodeProto node (in strict topological order!)
        for (topo) |node_idx| {
            const n = &self.nodes.items[node_idx];
            var nw = proto.ProtoWriter.init(self.gpa);
            for (n.inputs.items) |inp| try nw.writeStringField(1, inp);
            for (n.outputs.items) |outp| try nw.writeStringField(2, outp);
            try nw.writeStringField(3, n.name);
            try nw.writeStringField(4, n.op_type);
            if (n.domain.len > 0) try nw.writeStringField(7, n.domain);

            for (n.attrs.items) |attr| {
                var aw = proto.ProtoWriter.init(self.gpa);
                try aw.writeStringField(1, attr.name);
                try aw.writeInt32Field(20, @intFromEnum(attr.kind));
                switch (attr.kind) {
                    .float => try aw.writeFloatField(2, attr.f_val),
                    .int => try aw.writeInt64Field(3, attr.i_val),
                    .string => try aw.writeStringField(4, attr.s_val),
                    .floats => try aw.writePackedFloatField(7, attr.floats_val),
                    .ints => try aw.writePackedInt64Field(8, attr.ints_val),
                    else => {},
                }
                try nw.writeSubmessage(5, &aw);
            }
            try gw.writeSubmessage(1, &nw);
        }

        // field 5: repeated TensorProto initializer
        for (packer.records.items) |rec| {
            var tw = proto.ProtoWriter.init(self.gpa);
            try packer.serializeTensorProto(&tw, rec);
            try gw.writeSubmessage(5, &tw);
        }

        // field 11: repeated ValueInfoProto input
        for (self.inputs.items) |vi| {
            var vw = proto.ProtoWriter.init(self.gpa);
            try serializeValueInfo(&vw, vi);
            try gw.writeSubmessage(11, &vw);
        }

        // field 12: repeated ValueInfoProto output
        for (self.outputs.items) |vi| {
            var vw = proto.ProtoWriter.init(self.gpa);
            try serializeValueInfo(&vw, vi);
            try gw.writeSubmessage(12, &vw);
        }

        // Serialize ModelProto
        var mw = proto.ProtoWriter.init(self.gpa);
        try mw.writeInt64Field(1, 9); // ir_version = 9 (ONNX 1.15+)
        try mw.writeStringField(2, "glorp-onnx-packer");
        try mw.writeStringField(3, "1.0.0");
        try mw.writeStringField(4, "ai.onnx");
        try mw.writeInt64Field(5, 1); // model_version
        try mw.writeStringField(6, "Hybrid ViT ONNX ModelProto with 64-byte aligned memory64 weights");

        // field 8: OperatorSetIdProto opset_import
        var opset = proto.ProtoWriter.init(self.gpa);
        try opset.writeStringField(1, "");
        try opset.writeInt64Field(2, 20);
        try mw.writeSubmessage(8, &opset);

        // field 7: GraphProto graph
        try mw.writeSubmessage(7, &gw);

        // field 14: metadata_props
        try tensor.writeKvEntry(&mw, 14, "weight_alignment", "64");
        try tensor.writeKvEntry(&mw, 14, "address_space", "wasm64");

        return mw.bytes();
    }
};

fn serializeValueInfo(vw: *proto.ProtoWriter, vi: ValueInfo) !void {
    try vw.writeStringField(1, vi.name);
    var shape_w = proto.ProtoWriter.init(vw.gpa);
    for (vi.dims) |d| {
        var dim_w = proto.ProtoWriter.init(vw.gpa);
        try dim_w.writeInt64Field(1, d); // dim_value = 1
        try shape_w.writeSubmessage(1, &dim_w);
    }
    var tensor_type_w = proto.ProtoWriter.init(vw.gpa);
    try tensor_type_w.writeInt32Field(1, @intFromEnum(vi.dtype));
    try tensor_type_w.writeSubmessage(2, &shape_w);

    var type_w = proto.ProtoWriter.init(vw.gpa);
    try type_w.writeSubmessage(1, &tensor_type_w);
    try vw.writeSubmessage(2, &type_w);
}
