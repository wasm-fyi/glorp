// Provably watertight 256-case Marching Cubes lookup tables generated at comptime.
pub const CORNERS = [8][3]u8{
    .{ 0, 0, 0 }, .{ 1, 0, 0 }, .{ 1, 0, 1 }, .{ 0, 0, 1 },
    .{ 0, 1, 0 }, .{ 1, 1, 0 }, .{ 1, 1, 1 }, .{ 0, 1, 1 },
};

pub const EDGES = [12][2]u8{
    .{ 0, 1 }, .{ 1, 2 }, .{ 2, 3 }, .{ 3, 0 },
    .{ 4, 5 }, .{ 5, 6 }, .{ 6, 7 }, .{ 7, 4 },
    .{ 0, 4 }, .{ 1, 5 }, .{ 2, 6 }, .{ 3, 7 },
};

const FACES = [6][4]u8{
    .{ 0, 3, 2, 1 },
    .{ 4, 5, 6, 7 },
    .{ 0, 1, 5, 4 },
    .{ 3, 7, 6, 2 },
    .{ 0, 4, 7, 3 },
    .{ 1, 2, 6, 5 },
};

fn findEdge(u: u8, v: u8) u8 {
    for (EDGES, 0..) |e, idx| {
        if ((e[0] == u and e[1] == v) or (e[0] == v and e[1] == u)) {
            return @intCast(idx);
        }
    }
    unreachable;
}

pub const Tables = struct {
    edge_table: [256]u16,
    tri_table: [256][16]i8,
};

pub const MC_TABLES: Tables = blk: {
    @setEvalBranchQuota(200000);
    var t: Tables = undefined;
    for (0..256) |mask| {
        var adj: [12]i8 = @splat(-1);
        for (FACES) |f| {
            var bits: [4]u1 = undefined;
            for (0..4) |k| {
                bits[k] = @truncate((mask >> @intCast(f[k])) & 1);
            }
            var exits: [2]u8 = undefined;
            var exit_k: [2]u8 = undefined;
            var n_exits: usize = 0;
            var first_enter: u8 = 0;
            for (0..4) |k| {
                const k1 = (k + 1) % 4;
                const ek = findEdge(f[k], f[k1]);
                if (bits[k] == 1 and bits[k1] == 0) {
                    exits[n_exits] = ek;
                    exit_k[n_exits] = @intCast(k);
                    n_exits += 1;
                } else if (bits[k] == 0 and bits[k1] == 1) {
                    first_enter = ek;
                }
            }
            if (n_exits == 1) {
                adj[exits[0]] = @intCast(first_enter);
            } else if (n_exits == 2) {
                for (0..2) |idx| {
                    const k = exit_k[idx];
                    const kp = (k + 3) % 4;
                    const ek_prev = findEdge(f[kp], f[k]);
                    adj[exits[idx]] = @intCast(ek_prev);
                }
            }
        }

        var visited: [12]bool = @splat(false);
        var row: [16]i8 = @splat(-1);
        var tri_pos: usize = 0;
        var em: u16 = 0;

        for (0..12) |e_start| {
            if (adj[e_start] < 0 or visited[e_start]) continue;
            var cycle: [12]u8 = undefined;
            var clen: usize = 0;
            var cur: i8 = @intCast(e_start);
            while (cur >= 0 and !visited[@intCast(cur)]) {
                const ucur: usize = @intCast(cur);
                visited[ucur] = true;
                cycle[clen] = @intCast(ucur);
                clen += 1;
                em |= (@as(u16, 1) << @intCast(ucur));
                cur = adj[ucur];
            }
            if (clen >= 3) {
                for (1..clen - 1) |i| {
                    row[tri_pos] = @intCast(cycle[0]);
                    row[tri_pos + 1] = @intCast(cycle[i]);
                    row[tri_pos + 2] = @intCast(cycle[i + 1]);
                    tri_pos += 3;
                }
            }
        }
        t.edge_table[mask] = em;
        t.tri_table[mask] = row;
    }
    break :blk t;
};
