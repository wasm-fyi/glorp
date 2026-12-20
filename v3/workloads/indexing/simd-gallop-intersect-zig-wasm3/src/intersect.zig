const Vec4u = @Vector(4, u32);

/// Classic scalar two-pointer intersection used as ground-truth oracle and tail fallback.
pub fn intersectScalar(a: []const u32, b: []const u32, out: []u32) usize {
    var ia: usize = 0;
    var ib: usize = 0;
    var k: usize = 0;
    while (ia < a.len and ib < b.len) {
        const va = a[ia];
        const vb = b[ib];
        if (va < vb) {
            ia += 1;
        } else if (vb < va) {
            ib += 1;
        } else {
            out[k] = va;
            k += 1;
            ia += 1;
            ib += 1;
        }
    }
    return k;
}

/// SIMD128 all-pairs 4x4 broadcast/rotate compare intersection for strictly sorted u32 arrays.
pub fn intersectSimd4x4(a: []const u32, b: []const u32, out: []u32) usize {
    var ia: usize = 0;
    var ib: usize = 0;
    var k: usize = 0;

    while (ia + 4 <= a.len and ib + 4 <= b.len) {
        const va: Vec4u = a[ia..][0..4].*;
        const vb0: Vec4u = b[ib..][0..4].*;
        const vb1 = @shuffle(u32, vb0, undefined, [4]i32{ 1, 2, 3, 0 });
        const vb2 = @shuffle(u32, vb0, undefined, [4]i32{ 2, 3, 0, 1 });
        const vb3 = @shuffle(u32, vb0, undefined, [4]i32{ 3, 0, 1, 2 });

        const eq_mask = @select(bool, va == vb0, @as(@Vector(4, bool), @splat(true)), @as(@Vector(4, bool), @splat(false)));
        const eq_all = @intFromBool(eq_mask) |
            @intFromBool(va == vb1) |
            @intFromBool(va == vb2) |
            @intFromBool(va == vb3);

        var bits: u4 = @bitCast(eq_all);
        while (bits != 0) {
            const lane: u2 = @intCast(@ctz(bits));
            out[k] = a[ia + lane];
            k += 1;
            bits &= bits - 1;
        }

        const a_max = a[ia + 3];
        const b_max = b[ib + 3];
        if (a_max <= b_max) ia += 4;
        if (b_max <= a_max) ib += 4;
    }

    if (ia < a.len and ib < b.len) {
        k += intersectScalar(a[ia..], b[ib..], out[k..]);
    }
    return k;
}

/// Exponential galloping search + SIMD128 4-lane linear finish in sorted slice `haystack`.
inline fn gallopFind(haystack: []const u32, start: usize, needle: u32) struct { pos: usize, found: bool } {
    const n = haystack.len;
    if (start >= n) return .{ .pos = n, .found = false };
    if (haystack[start] >= needle) {
        return .{ .pos = start, .found = (haystack[start] == needle) };
    }

    var lo: usize = start;
    var step: usize = 1;
    var hi: usize = start + step;
    while (hi < n and haystack[hi] < needle) {
        lo = hi + 1;
        step <<= 1;
        hi = start + step;
    }
    if (hi >= n) hi = n;

    // Binary search down to a <= 8-element window, then SIMD128 4-lane check.
    while (hi - lo > 8) {
        const mid = lo + ((hi - lo) >> 1);
        if (haystack[mid] < needle) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }

    const v_needle: Vec4u = @splat(needle);
    while (lo + 4 <= hi) {
        const v: Vec4u = haystack[lo..][0..4].*;
        const cmp_eq = v == v_needle;
        const eq_bits: u4 = @bitCast(cmp_eq);
        if (eq_bits != 0) {
            return .{ .pos = lo + @ctz(eq_bits), .found = true };
        }
        if (haystack[lo + 3] > needle) {
            // needle would fall inside [lo .. lo+3], not present
            var p = lo;
            while (p < lo + 4 and haystack[p] < needle) : (p += 1) {}
            return .{ .pos = p, .found = false };
        }
        lo += 4;
    }

    while (lo < hi and haystack[lo] < needle) : (lo += 1) {}
    return .{ .pos = lo, .found = (lo < n and haystack[lo] == needle) };
}

/// Vectorized galloping intersection for skewed posting lists.
pub fn intersectGallopSimd(a: []const u32, b: []const u32, out: []u32) usize {
    if (a.len == 0 or b.len == 0) return 0;
    const small = if (a.len <= b.len) a else b;
    const large = if (a.len <= b.len) b else a;

    var pos: usize = 0;
    var k: usize = 0;
    for (small) |x| {
        const res = gallopFind(large, pos, x);
        pos = res.pos;
        if (res.found) {
            out[k] = x;
            k += 1;
            pos += 1;
        }
        if (pos >= large.len) break;
    }
    return k;
}

/// Adaptive intersection selecting SIMD128 4x4 for balanced lists and galloping for skewed lists.
pub fn intersectAdaptive(a: []const u32, b: []const u32, out: []u32) usize {
    if (a.len == 0 or b.len == 0) return 0;
    const min_l = @min(a.len, b.len);
    const max_l = @max(a.len, b.len);
    if (max_l >= min_l * 8) {
        return intersectGallopSimd(a, b, out);
    }
    return intersectSimd4x4(a, b, out);
}
