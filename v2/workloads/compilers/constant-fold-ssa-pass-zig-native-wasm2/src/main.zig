// Lattice constant propagation and dead-branch folding across a synthetic SSA instruction stream.

const Inst = struct {
    op: u8, // 0=const, 1=add, 2=sub, 3=mul, 4=xor, 5=branch_eq, 6=param
    a: u8,
    b: u8,
    imm: i32,
};

export fn benchmark() u32 {
    const n_inst: usize = 96;
    var ir: [n_inst]Inst = undefined;
    var ir_work: [n_inst]Inst = undefined;

    var rng: u32 = 0x1020_3040;
    for (0..n_inst) |i| {
        rng = rng *% 1664525 +% 1013904223;
        if (i < 8) {
            ir[i] = .{ .op = if ((i & 1) == 0) 0 else 6, .a = 0, .b = 0, .imm = @as(i32, @intCast(i * 7 + 3)) };
        } else {
            const op: u8 = @intCast((rng >> 24) % 6);
            const a: u8 = @intCast((rng >> 16) % i);
            const b: u8 = @intCast((rng >> 8) % i);
            const imm: i32 = @as(i32, @intCast((rng & 255))) -% 128;
            ir[i] = .{ .op = op, .a = a, .b = b, .imm = imm };
        }
    }

    @memcpy(&ir_work, &ir);

    // Lattice state: 0 = undef, 1 = constant, 2 = overdefined (non-const)
    var lat_state: [n_inst]u8 = @splat(0);
    var lat_val: [n_inst]i32 = @splat(0);
    var folded_branches: u32 = 0;

    for (0..4) |_| {
        for (0..n_inst) |i| {
            const ins = ir_work[i];
            switch (ins.op) {
                0 => {
                    lat_state[i] = 1;
                    lat_val[i] = ins.imm;
                },
                6 => {
                    lat_state[i] = 2;
                },
                1, 2, 3, 4 => {
                    const sa = lat_state[ins.a];
                    const sb = lat_state[ins.b];
                    if (sa == 1 and sb == 1) {
                        lat_state[i] = 1;
                        const va = lat_val[ins.a];
                        const vb = lat_val[ins.b];
                        lat_val[i] = switch (ins.op) {
                            1 => va +% vb,
                            2 => va -% vb,
                            3 => va *% vb,
                            else => va ^ vb,
                        };
                        // Rewrite folded instruction to const
                        ir_work[i].op = 0;
                        ir_work[i].imm = lat_val[i];
                    } else if (sa == 2 or sb == 2) {
                        lat_state[i] = 2;
                    }
                },
                5 => {
                    if (lat_state[ins.a] == 1 and lat_state[ins.b] == 1) {
                        const taken: i32 = if (lat_val[ins.a] == lat_val[ins.b]) 1 else 0;
                        lat_state[i] = 1;
                        lat_val[i] = taken;
                        folded_branches +%= 1;
                    } else {
                        lat_state[i] = 2;
                    }
                },
                else => {
                    lat_state[i] = 2;
                },
            }
        }
    }

    var hash: u32 = folded_branches *% 0x9E37_79B9;
    for (0..n_inst) |i| {
        hash ^= @as(u32, lat_state[i]) +% @as(u32, @bitCast(lat_val[i])) +% @as(u32, ir_work[i].op);
        hash *%= 0x0100_0193;
    }
    return hash;
}
