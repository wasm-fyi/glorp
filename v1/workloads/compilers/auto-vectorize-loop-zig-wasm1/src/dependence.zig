const ir = @import("ir.zig");

pub const DepKind = enum(u8) {
    none = 0,
    raw = 1, // read-after-write
    war = 2, // write-after-read
    waw = 3, // write-after-write
};

pub const DepResult = struct {
    has_dep: bool,
    kind: DepKind,
    disproved_gcd: bool,
    disproved_banerjee: bool,
    min_distance: i32, // 0 = loop-independent or none; >0 = loop-carried distance; -1 = unknown
    direction: i8, // -1 = '<' (forward carried), 0 = '=', 1 = '>' (backward), 2 = '*'
};

fn absI32(x: i32) i32 {
    return if (x < 0) -x else x;
}

/// Extended Euclidean algorithm: returns gcd(|a|, |b|) and Bezout coeffs (x, y)
/// such that a*x + b*y = gcd.
pub fn extendedGcd(a_in: i32, b_in: i32) struct { g: i32, x: i32, y: i32 } {
    var old_r: i32 = a_in;
    var r: i32 = b_in;
    var old_s: i32 = 1;
    var s: i32 = 0;
    var old_t: i32 = 0;
    var t: i32 = 1;

    while (r != 0) {
        const q = @divTrunc(old_r, r);
        const nr = old_r - q * r;
        old_r = r;
        r = nr;
        const ns = old_s - q * s;
        old_s = s;
        s = ns;
        const nt = old_t - q * t;
        old_t = t;
        t = nt;
    }

    if (old_r < 0) {
        return .{ .g = -old_r, .x = -old_s, .y = -old_t };
    }
    return .{ .g = old_r, .x = old_s, .y = old_t };
}

inline fn posPart(x: i32) i32 {
    return if (x > 0) x else 0;
}

inline fn negPart(x: i32) i32 {
    return if (x < 0) -x else 0;
}

/// Exact affine dependence test between subscript1 (a1*i1 + c1) and subscript2 (a2*i2 + c2)
/// over loop bounds [lo, hi - 1].
/// Checks equation: a1*i1 - a2*i2 = c2 - c1
pub fn testAffineDependence(
    r1: ir.ArrayRef,
    r2: ir.ArrayRef,
    idx1: u8,
    idx2: u8,
    lo: i32,
    hi: i32,
) DepResult {
    var res = DepResult{
        .has_dep = false,
        .kind = .none,
        .disproved_gcd = false,
        .disproved_banerjee = false,
        .min_distance = -1,
        .direction = 0,
    };

    if (r1.array_id != r2.array_id) return res;
    if (r1.kind == .read and r2.kind == .read) return res;
    if (hi <= lo) return res;

    // Determine kind ordered by lexical reference order
    const kind: DepKind = if (r1.kind == .write and r2.kind == .read)
        .raw
    else if (r1.kind == .read and r2.kind == .write)
        .war
    else
        .waw;
    res.kind = kind;

    const a1 = r1.stride;
    const a2 = r2.stride;
    const rhs = r2.offset - r1.offset; // a1*i1 - a2*i2 = rhs

    // Both constant subscripts (stride 0)
    if (a1 == 0 and a2 == 0) {
        if (rhs == 0) {
            res.has_dep = true;
            res.min_distance = if (idx1 < idx2) 0 else 1;
            res.direction = if (idx1 < idx2) 0 else -1;
        } else {
            res.disproved_gcd = true;
        }
        return res;
    }

    // Step 1: GCD Test: gcd(|a1|, |a2|) must divide rhs
    const eg = extendedGcd(a1, -a2);
    if (@rem(rhs, eg.g) != 0) {
        res.disproved_gcd = true;
        return res;
    }

    // Step 2: Banerjee Inequality over box i1, i2 in [lo, hi - 1]
    // Let f(i1, i2) = a1*i1 - a2*i2.
    // Lower bound L = a1 * lo_eff - a2 * hi_eff ... using positive/negative parts:
    // min(a1*i1) = a1^+ * lo - a1^- * u
    // max(a1*i1) = a1^+ * u  - a1^- * lo
    const u = hi - 1;
    const b2 = -a2;
    const min_val = posPart(a1) * lo - negPart(a1) * u + posPart(b2) * lo - negPart(b2) * u;
    const max_val = posPart(a1) * u - negPart(a1) * lo + posPart(b2) * u - negPart(b2) * lo;

    if (rhs < min_val or rhs > max_val) {
        res.disproved_banerjee = true;
        return res;
    }

    // Step 3: Exact distance vector analysis for uniform/coupled affine subscripts
    if (a1 == a2 and a1 != 0) {
        // a1 * (i1 - i2) = c2 - c1 => i2 - i1 = (c1 - c2) / a1
        const diff = r1.offset - r2.offset;
        if (@rem(diff, a1) != 0) {
            res.disproved_gcd = true;
            return res;
        }
        const d = @divExact(diff, a1); // i2 - i1 = d
        // Positive distance means iteration i2 = i1 + d depends on earlier iteration i1.
        // Wait: if r1 is at idx1 and r2 is at idx2:
        // If d == 0: same iteration. Only loop-independent if idx1 < idx2, not carried.
        if (d == 0) {
            if (idx1 == idx2) return res; // self
            res.has_dep = true;
            res.min_distance = 0;
            res.direction = 0;
            return res;
        }

        // Check if [lo, u] actually contains i1, i2 with i2 - i1 = d
        const abs_d = absI32(d);
        if (abs_d > u - lo) {
            res.disproved_banerjee = true;
            return res;
        }

        // If d > 0: i2 = i1 + d -> r1 executes at i1, r2 executes later at i1 + d (carried '<')
        // If d < 0: i1 = i2 + (-d) -> r2 executes at i2, r1 executes later at i2 + (-d) (carried '<' from r2 to r1)
        res.has_dep = true;
        res.min_distance = abs_d;
        res.direction = if (d > 0) -1 else 1;
        return res;
    }

    // Non-equal strides: solve Diophantine family (i1, i2) = (i1_0 + k*(a2/g), i2_0 + k*(a1/g))
    const scale = @divExact(rhs, eg.g);
    const i1_0 = eg.x * scale;
    const i2_0 = eg.y * scale;
    const step1 = @divExact(-a2, eg.g);
    const step2 = @divExact(-a1, eg.g);

    var found = false;
    var best_dist: i32 = 0x7FFFFFFF;
    var dir_seen: i8 = 0;

    // Scan parameter k within bounded window around [lo, u]
    var k: i32 = -512;
    while (k <= 512) : (k += 1) {
        const iter1 = i1_0 + k * step1;
        const iter2 = i2_0 + k * step2;
        if (iter1 >= lo and iter1 <= u and iter2 >= lo and iter2 <= u) {
            if (iter1 == iter2 and idx1 == idx2) continue;
            found = true;
            const d = absI32(iter2 - iter1);
            if (d < best_dist) best_dist = d;
            if (iter2 > iter1) dir_seen |= 1 else if (iter2 < iter1) dir_seen |= 2;
        }
    }

    if (!found) {
        res.disproved_banerjee = true;
        return res;
    }

    res.has_dep = true;
    res.min_distance = best_dist;
    res.direction = if (dir_seen == 3) 2 else if (dir_seen == 1) -1 else if (dir_seen == 2) 1 else 0;
    return res;
}

pub const LoopDepSummary = struct {
    safe_width: u8,
    min_carried_dist: i32,
    disproved_gcd_count: u8,
    disproved_banerjee_count: u8,
    carried_dep_count: u8,
    unit_stride_all: bool,
};

/// Analyze all ref pairs in a loop and determine maximum safe SIMD width (4, 2, or 1).
pub fn analyzeLoop(loop: *const ir.LoopIR) LoopDepSummary {
    var summary = LoopDepSummary{
        .safe_width = 4,
        .min_carried_dist = 0,
        .disproved_gcd_count = 0,
        .disproved_banerjee_count = 0,
        .carried_dep_count = 0,
        .unit_stride_all = true,
    };

    var r: u8 = 0;
    while (r < loop.num_refs) : (r += 1) {
        if (loop.refs[r].stride != 1) {
            summary.unit_stride_all = false;
        }
    }

    if (!summary.unit_stride_all or loop.has_reduction) {
        summary.safe_width = 1;
    }

    var i: u8 = 0;
    while (i < loop.num_refs) : (i += 1) {
        var j: u8 = 0;
        while (j < loop.num_refs) : (j += 1) {
            if (i == j) continue;
            const d = testAffineDependence(loop.refs[i], loop.refs[j], i, j, loop.lo, loop.hi);
            if (d.disproved_gcd) summary.disproved_gcd_count +|= 1;
            if (d.disproved_banerjee) summary.disproved_banerjee_count +|= 1;
            if (d.has_dep and d.min_distance > 0) {
                // A forward-in-time loop-carried dependence from ref[i] (at iter1) to ref[j] (at iter2 > iter1)
                // has direction == -1 (or direction == 2 for bidirectional non-uniform strides).
                // RAW and WAW carried dependences with distance < VF prevent SIMD vectorization of width VF;
                // WAR (read before write) is safe when vector loads precede vector stores.
                if ((d.kind == .raw or d.kind == .waw) and (d.direction == -1 or d.direction == 2)) {
                    summary.carried_dep_count +|= 1;
                    if (summary.min_carried_dist == 0 or d.min_distance < summary.min_carried_dist) {
                        summary.min_carried_dist = d.min_distance;
                    }
                    if (d.min_distance < 4) {
                        summary.safe_width = 1;
                    }
                }
            }
        }
    }

    return summary;
}
