const std = @import("std");

pub const MAX_VARS = 48;
pub const MAX_INIT_ROWS = 48;
pub const MAX_TOTAL_ROWS = 128;

pub const VarType = enum(u8) {
    continuous = 0,
    integer = 1,
    binary = 2,
};

pub const MipProblem = struct {
    name: []const u8,
    n_vars: usize,
    n_rows: usize,
    c: [MAX_VARS]f64,
    lb: [MAX_VARS]f64,
    ub: [MAX_VARS]f64,
    vtype: [MAX_VARS]VarType,
    /// Constraint rows: A[r][0..n_vars] * x <= b[r]
    a: [MAX_INIT_ROWS][MAX_VARS]f64,
    b: [MAX_INIT_ROWS]f64,

    pub fn initEmpty(name: []const u8, n_vars: usize) MipProblem {
        return MipProblem{
            .name = name,
            .n_vars = n_vars,
            .n_rows = 0,
            .c = @splat(0.0),
            .lb = @splat(0.0),
            .ub = @splat(1.0),
            .vtype = @splat(.binary),
            .a = @splat(@splat(0.0)),
            .b = @splat(0.0),
        };
    }

    pub fn addRow(self: *MipProblem, coeffs: []const f64, rhs: f64) void {
        const r = self.n_rows;
        for (0..self.n_vars) |j| {
            self.a[r][j] = coeffs[j];
        }
        self.b[r] = rhs;
        self.n_rows += 1;
    }

    pub fn isIntegerVar(self: *const MipProblem, j: usize) bool {
        return self.vtype[j] != .continuous;
    }

    pub fn evalObj(self: *const MipProblem, x: []const f64) f64 {
        var sum: f64 = 0.0;
        for (0..self.n_vars) |j| {
            sum += self.c[j] * x[j];
        }
        return sum;
    }

    pub fn verifySolution(self: *const MipProblem, x: []const f64, tol: f64) bool {
        for (0..self.n_vars) |j| {
            if (x[j] < self.lb[j] - tol or x[j] > self.ub[j] + tol) return false;
            if (self.isIntegerVar(j)) {
                const r = @round(x[j]);
                if (@abs(x[j] - r) > tol) return false;
            }
        }
        for (0..self.n_rows) |i| {
            var lhs: f64 = 0.0;
            for (0..self.n_vars) |j| {
                lhs += self.a[i][j] * x[j];
            }
            if (lhs > self.b[i] + tol) return false;
        }
        return true;
    }
};

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn randInt(state: *u64, lo: i32, hi: i32) i32 {
    const span: u64 = @intCast(hi - lo + 1);
    return lo + @as(i32, @intCast(splitmix64(state) % span));
}

pub const NUM_MIP_INSTANCES: usize = 6;

pub fn buildInstance(idx: usize) MipProblem {
    return switch (idx) {
        0 => genMultiKnapsack(),
        1 => genCapacitatedFacility(),
        2 => genLotSizing(),
        3 => genGeneralIntegerPack(),
        4 => genSetPackingSched(),
        else => genFixedChargeNetwork(),
    };
}

/// Instance 0: Multi-Dimensional 0-1 Knapsack / Capital Budgeting MIP
/// 24 binary projects, 8 coupled resource constraints (strong cover + GMI + MIR gap closure)
fn genMultiKnapsack() MipProblem {
    var rng: u64 = 0x51A1C00112345678;
    const n: usize = 24;
    const m: usize = 8;
    var prob = MipProblem.initEmpty("mkp_capital_budget", n);

    for (0..n) |j| {
        prob.vtype[j] = .binary;
        prob.lb[j] = 0.0;
        prob.ub[j] = 1.0;
        // Minimize negative profit (correlated with weights -> hard LP relaxation!)
        prob.c[j] = -@as(f64, @floatFromInt(randInt(&rng, 18, 55)));
    }

    for (0..m) |i| {
        var row: [MAX_VARS]f64 = @splat(0.0);
        var sum_w: f64 = 0.0;
        for (0..n) |j| {
            const w: f64 = @floatFromInt(randInt(&rng, 4, 24));
            row[j] = w;
            sum_w += w;
        }
        // Correlate profit slightly with average weight so LP is heavily fractional
        if (i == 0) {
            for (0..n) |j| {
                prob.c[j] -= 0.75 * row[j];
            }
        }
        const cap = @floor(sum_w * (0.36 + 0.03 * @as(f64, @floatFromInt(i % 4))));
        prob.addRow(row[0..n], cap);
    }
    return prob;
}

/// Instance 1: Capacitated Facility Location Mixed-Integer Program (CFLP)
/// 6 binary facility opening decisions + 18 continuous demand flow vars (24 vars, 21 rows)
fn genCapacitatedFacility() MipProblem {
    var rng: u64 = 0xCF190022AABBCCDD;
    const F: usize = 6; // facilities (binary 0..5)
    const C: usize = 6; // customers; each served by 3 candidate facilities -> 18 flow vars
    const n: usize = F + C * 3; // 24 vars
    var prob = MipProblem.initEmpty("cflp_facility_loc", n);

    const caps = [F]f64{ 17.0, 19.0, 15.0, 21.0, 16.0, 18.0 };
    const demands = [C]f64{ 7.0, 9.0, 6.0, 8.0, 7.5, 6.5 };

    for (0..F) |f| {
        prob.vtype[f] = .binary;
        prob.lb[f] = 0.0;
        prob.ub[f] = 1.0;
        prob.c[f] = @floatFromInt(randInt(&rng, 32, 58));
    }
    for (0..C) |c_idx| {
        for (0..3) |k| {
            const v = F + c_idx * 3 + k;
            prob.vtype[v] = .continuous;
            prob.lb[v] = 0.0;
            prob.ub[v] = demands[c_idx];
            prob.c[v] = @as(f64, @floatFromInt(randInt(&rng, 3, 14))) * 0.5;
        }
    }

    // Demand satisfaction: -sum_k x_{c,k} <= -demand[c]
    for (0..C) |c_idx| {
        var row: [MAX_VARS]f64 = @splat(0.0);
        for (0..3) |k| {
            row[F + c_idx * 3 + k] = -1.0;
        }
        prob.addRow(row[0..n], -demands[c_idx]);
    }

    // Facility capacity linking: sum_{c served by f} x_{c,k} - cap[f] * y_f <= 0
    for (0..F) |f| {
        var row: [MAX_VARS]f64 = @splat(0.0);
        row[f] = -caps[f];
        for (0..C) |c_idx| {
            for (0..3) |k| {
                const assigned_f = (c_idx + k * 2) % F;
                if (assigned_f == f) {
                    row[F + c_idx * 3 + k] = 1.0;
                }
            }
        }
        prob.addRow(row[0..n], 0.0);
    }

    // Valid tightening / side budget constraints on facilities: sum y_f <= 4, at least 2 from first 4
    {
        var row: [MAX_VARS]f64 = @splat(0.0);
        for (0..F) |f| row[f] = 1.0;
        prob.addRow(row[0..n], 4.0);
    }
    // Pairwise variable upper bounds (partial): x_{c,0} - demand[c]*y_f <= 0 for first 6
    for (0..C) |c_idx| {
        var row: [MAX_VARS]f64 = @splat(0.0);
        const f = c_idx % F;
        row[F + c_idx * 3] = 1.0;
        row[f] = -demands[c_idx];
        prob.addRow(row[0..n], 0.0);
    }

    return prob;
}

/// Instance 2: Capacitated Multi-Period Lot-Sizing MIP (classic MIR benchmark!)
/// T = 7 periods: 7 binary setup vars y_t + 7 continuous production p_t + 7 continuous inventory s_t
fn genLotSizing() MipProblem {
    var rng: u64 = 0x1075123499887766;
    const T: usize = 7;
    const n: usize = T * 3; // 0..6: y_t (binary), 7..13: p_t (cont), 14..20: s_t (cont)
    var prob = MipProblem.initEmpty("lot_sizing_prod", n);

    const demand = [T]f64{ 6.0, 9.0, 5.0, 11.0, 7.0, 10.0, 8.0 };
    const cap = [T]f64{ 16.0, 15.0, 17.0, 16.0, 15.0, 17.0, 16.0 };

    for (0..T) |t| {
        // Binary setup y_t
        prob.vtype[t] = .binary;
        prob.lb[t] = 0.0;
        prob.ub[t] = 1.0;
        prob.c[t] = @floatFromInt(randInt(&rng, 35, 62));

        // Continuous production p_t
        prob.vtype[T + t] = .continuous;
        prob.lb[T + t] = 0.0;
        prob.ub[T + t] = cap[t];
        prob.c[T + t] = @as(f64, @floatFromInt(randInt(&rng, 4, 11))) * 0.5;

        // Continuous ending inventory s_t
        prob.vtype[2 * T + t] = .continuous;
        prob.lb[2 * T + t] = 0.0;
        prob.ub[2 * T + t] = 28.0;
        prob.c[2 * T + t] = 1.2 + 0.15 * @as(f64, @floatFromInt(t));
    }

    // Inventory balance: s_{t-1} + p_t - s_t >= demand[t]  ==>  -s_{t-1} - p_t + s_t <= -demand[t]
    // Plus cumulative demand coverage (helps avoid unnecessary waste)
    for (0..T) |t| {
        var row: [MAX_VARS]f64 = @splat(0.0);
        if (t > 0) row[2 * T + (t - 1)] = -1.0;
        row[T + t] = -1.0;
        row[2 * T + t] = 1.0;
        prob.addRow(row[0..n], -demand[t]);
    }

    // Big-M Setup Capacity: p_t - cap[t] * y_t <= 0
    for (0..T) |t| {
        var row: [MAX_VARS]f64 = @splat(0.0);
        row[T + t] = 1.0;
        row[t] = -cap[t];
        prob.addRow(row[0..n], 0.0);
    }

    // Smoothing constraint: no 3 consecutive zero setups (sum_{k=0..2} -y_{t+k} <= -1)
    for (0..T - 2) |t| {
        var row: [MAX_VARS]f64 = @splat(0.0);
        row[t] = -1.0;
        row[t + 1] = -1.0;
        row[t + 2] = -1.0;
        prob.addRow(row[0..n], -1.0);
    }

    return prob;
}

/// Instance 3: General Integer Production / Cutting-Stock MIP (non-binary integers 0..5!)
/// Exercises general-integer Gomory fractional & GMI cuts where x_j in {0..5}
fn genGeneralIntegerPack() MipProblem {
    var rng: u64 = 0x6E107E6E44332211;
    const n: usize = 12;
    const m: usize = 10;
    var prob = MipProblem.initEmpty("general_int_pack", n);

    for (0..n) |j| {
        prob.vtype[j] = .integer;
        prob.lb[j] = 0.0;
        prob.ub[j] = @floatFromInt(randInt(&rng, 3, 5));
        prob.c[j] = -@as(f64, @floatFromInt(randInt(&rng, 11, 31))) * 0.5;
    }

    for (0..m) |i| {
        var row: [MAX_VARS]f64 = @splat(0.0);
        var max_lhs: f64 = 0.0;
        for (0..n) |j| {
            if ((i + j) % 3 == 0 or (i * 5 + j * 3) % 7 < 3) {
                const coeff = @as(f64, @floatFromInt(randInt(&rng, 3, 13))) * 0.5;
                row[j] = coeff;
                max_lhs += coeff * prob.ub[j];
            }
        }
        // Fractional RHS to guarantee heavily fractional LP vertices -> rich GMI cuts
        const rhs = @floor(max_lhs * 0.34) + 0.5;
        prob.addRow(row[0..n], rhs);
    }
    return prob;
}

/// Instance 4: Weighted Set-Packing & Conflict Graph Scheduling MIP
/// 26 binary tasks, 18 clique/overlap & resource packing constraints
fn genSetPackingSched() MipProblem {
    var rng: u64 = 0x5E79AC1199AABBCC;
    const n: usize = 26;
    var prob = MipProblem.initEmpty("set_packing_sched", n);

    for (0..n) |j| {
        prob.vtype[j] = .binary;
        prob.lb[j] = 0.0;
        prob.ub[j] = 1.0;
        prob.c[j] = -@as(f64, @floatFromInt(randInt(&rng, 14, 42)));
    }

    // 14 overlapping conflict cliques of size 4..5: sum_{j in clique} x_j <= 1 or 2
    for (0..14) |i| {
        var row: [MAX_VARS]f64 = @splat(0.0);
        const k_sz: usize = 4 + (i % 2);
        for (0..k_sz) |t| {
            const j = (i * 2 + t * 5 + (i % 3)) % n;
            row[j] = 1.0;
        }
        const rhs: f64 = if (i % 3 == 0) 2.0 else 1.0;
        prob.addRow(row[0..n], rhs);
    }

    // 4 global weighted budget knapsack rows
    for (0..4) |i| {
        var row: [MAX_VARS]f64 = @splat(0.0);
        var sum_w: f64 = 0.0;
        for (0..n) |j| {
            const w: f64 = @floatFromInt(randInt(&rng, 2, 11));
            row[j] = w;
            sum_w += w;
        }
        prob.addRow(row[0..n], @floor(sum_w * (0.28 + 0.02 * @as(f64, @floatFromInt(i)))));
    }
    return prob;
}

/// Instance 5: Fixed-Charge Capacitated Network Design MIP
/// 8 binary arc-open variables + 16 continuous flow/recourse variables (24 vars, 20 rows)
fn genFixedChargeNetwork() MipProblem {
    var rng: u64 = 0xFC0E7D0155667788;
    const A: usize = 8; // binary arcs 0..7
    const n: usize = 24; // 0..7 binary, 8..15 primary flow, 16..23 secondary flow
    var prob = MipProblem.initEmpty("fixed_charge_net", n);

    for (0..A) |a| {
        prob.vtype[a] = .binary;
        prob.lb[a] = 0.0;
        prob.ub[a] = 1.0;
        prob.c[a] = @floatFromInt(randInt(&rng, 25, 52));
    }
    for (A..n) |j| {
        prob.vtype[j] = .continuous;
        prob.lb[j] = 0.0;
        prob.ub[j] = 14.0;
        prob.c[j] = @as(f64, @floatFromInt(randInt(&rng, 2, 12))) * 0.5;
    }

    // 8 arc capacity linking rows: f1_a + f2_a - cap_a * y_a <= 0
    for (0..A) |a| {
        var row: [MAX_VARS]f64 = @splat(0.0);
        const cap_a: f64 = @floatFromInt(randInt(&rng, 10, 16));
        row[A + a] = 1.0;
        row[2 * A + a] = 1.0;
        row[a] = -cap_a;
        prob.addRow(row[0..n], 0.0);
    }

    // 8 demand-cut inequalities across overlapping arc groups: -sum flows <= -demand
    for (0..8) |g| {
        var row: [MAX_VARS]f64 = @splat(0.0);
        for (0..3) |k| {
            const a = (g + k * 2) % A;
            row[A + a] = -1.0;
            row[2 * A + ((a + 1) % A)] = -0.8;
        }
        const dem = 9.5 + @as(f64, @floatFromInt(g % 4)) * 1.5;
        prob.addRow(row[0..n], -dem);
    }

    // 4 survivability / degree constraints on binary arcs
    for (0..4) |g| {
        var row: [MAX_VARS]f64 = @splat(0.0);
        row[g * 2] = -1.0;
        row[g * 2 + 1] = -1.0;
        row[(g * 2 + 3) % A] = -1.0;
        prob.addRow(row[0..n], -1.0);
    }

    return prob;
}
