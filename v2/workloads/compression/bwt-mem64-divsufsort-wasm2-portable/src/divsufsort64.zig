const std = @import("std");

pub const ALPHABET_SIZE: usize = 256;
pub const BUCKET_A_SIZE: usize = ALPHABET_SIZE;
pub const BUCKET_B_SIZE: usize = ALPHABET_SIZE * ALPHABET_SIZE;
const SS_INSERTIONSORT_THRESHOLD: usize = 8;
const SS_BLOCKSIZE: usize = 1024;
const TR_INSERTIONSORT_THRESHOLD: usize = 8;

inline fn bucketA(c0: u8) usize {
    return @as(usize, c0);
}

inline fn bucketB(c0: u8, c1: u8) usize {
    return (@as(usize, c1) << 8) | @as(usize, c0);
}

inline fn bucketBStar(c0: u8, c1: u8) usize {
    return (@as(usize, c0) << 8) | @as(usize, c1);
}

inline fn lg2(n_in: usize) usize {
    if (n_in == 0) return 0;
    return 63 - @clz(@as(u64, n_in));
}

fn swapElements(arr: []i64, a: usize, b: usize) void {
    const tmp = arr[a];
    arr[a] = arr[b];
    arr[b] = tmp;
}

fn swapRanges(arr: []i64, first1: usize, first2: usize, count: usize) void {
    for (0..count) |i| {
        const tmp = arr[first1 + i];
        arr[first1 + i] = arr[first2 + i];
        arr[first2 + i] = tmp;
    }
}

// ---------------------------------------------------------------------------
// Substring sort (ssSort) for B*-suffixes
// ---------------------------------------------------------------------------

fn ssCompareDirect(T: []const u8, pa: []const i64, p1_idx: i64, p2_idx: i64, depth: usize, n: usize) i32 {
    const a_off: usize = @intCast(if (p1_idx < 0) ~p1_idx else p1_idx);
    const b_off: usize = @intCast(if (p2_idx < 0) ~p2_idx else p2_idx);
    var s1: usize = @intCast(pa[a_off]);
    var s2: usize = @intCast(pa[b_off]);
    const s1n: usize = @intCast(pa[a_off + 1] + 2);
    const s2n: usize = @intCast(pa[b_off + 1] + 2);
    s1 += depth;
    s2 += depth;
    const lim1 = @min(s1n, n);
    const lim2 = @min(s2n, n);
    while (s1 < lim1 and s2 < lim2 and T[s1] == T[s2]) {
        s1 += 1;
        s2 += 1;
    }
    if (s1 < lim1) {
        if (s2 < lim2) {
            return @as(i32, T[s1]) - @as(i32, T[s2]);
        }
        return 1;
    }
    if (s2 < lim2) return -1;
    return 0;
}

// Clean, bug-free ssInsertionSort matching Yuta Mori's exact invariant
fn ssInsertionSortExact(T: []const u8, pa: []const i64, sa: []i64, first: usize, last: usize, depth: usize, n: usize) void {
    if (last <= first + 1) return;
    var i: usize = last - 2;
    while (true) {
        const t = sa[i];
        var j = i + 1;
        var placed = false;
        while (j < last) {
            const r = ssCompareDirect(T, pa, t, sa[j], depth, n);
            if (r < 0) {
                sa[j - 1] = t;
                placed = true;
                break;
            } else if (r == 0) {
                sa[j - 1] = ~t;
                placed = true;
                break;
            }
            sa[j - 1] = sa[j];
            j += 1;
        }
        if (!placed) {
            sa[last - 1] = t;
        }
        if (i == first) break;
        i -= 1;
    }
}

inline fn ssChar(T: []const u8, pa: []const i64, sa_val: i64, depth: usize, n: usize) i32 {
    const idx: usize = @intCast(if (sa_val < 0) ~sa_val else sa_val);
    const pos: usize = @intCast(pa[idx]);
    const lim: usize = @min(@as(usize, @intCast(pa[idx + 1])) + 2, n);
    if (pos + depth >= lim) return -1;
    return @as(i32, T[pos + depth]);
}

fn ssMedian3(T: []const u8, pa: []const i64, sa: []i64, v1: usize, v2: usize, v3: usize, depth: usize, n: usize) usize {
    var a = v1;
    var b = v2;
    const ca = ssChar(T, pa, sa[a], depth, n);
    const cb = ssChar(T, pa, sa[b], depth, n);
    const cc = ssChar(T, pa, sa[v3], depth, n);
    if (ca > cb) {
        const t = a;
        a = b;
        b = t;
    }
    const ca2 = ssChar(T, pa, sa[a], depth, n);
    const cb2 = ssChar(T, pa, sa[b], depth, n);
    if (cb2 > cc) {
        if (ca2 > cc) return a;
        return v3;
    }
    return b;
}

fn ssMedian5(T: []const u8, pa: []const i64, sa: []i64, v1_in: usize, v2_in: usize, v3_in: usize, v4_in: usize, v5_in: usize, depth: usize, n: usize) usize {
    var v1 = v1_in;
    var v2 = v2_in;
    var v3 = v3_in;
    var v4 = v4_in;
    var v5 = v5_in;
    if (ssChar(T, pa, sa[v2], depth, n) > ssChar(T, pa, sa[v3], depth, n)) {
        const t = v2;
        v2 = v3;
        v3 = t;
    }
    if (ssChar(T, pa, sa[v4], depth, n) > ssChar(T, pa, sa[v5], depth, n)) {
        const t = v4;
        v4 = v5;
        v5 = t;
    }
    if (ssChar(T, pa, sa[v2], depth, n) > ssChar(T, pa, sa[v4], depth, n)) {
        const t = v2;
        v2 = v4;
        v4 = t;
        const u = v3;
        v3 = v5;
        v5 = u;
    }
    if (ssChar(T, pa, sa[v1], depth, n) > ssChar(T, pa, sa[v3], depth, n)) {
        const t = v1;
        v1 = v3;
        v3 = t;
    }
    if (ssChar(T, pa, sa[v1], depth, n) > ssChar(T, pa, sa[v4], depth, n)) {
        const t = v1;
        v1 = v4;
        v4 = t;
        v3 = v5;
    }
    if (ssChar(T, pa, sa[v3], depth, n) > ssChar(T, pa, sa[v4], depth, n)) return v4;
    return v3;
}

fn ssPivot(T: []const u8, pa: []const i64, sa: []i64, first: usize, last: usize, depth: usize, n: usize) usize {
    var t = last - first;
    const middle = first + (t >> 1);
    if (t <= 512) {
        if (t <= 32) {
            return ssMedian3(T, pa, sa, first, middle, last - 1, depth, n);
        }
        t >>= 2;
        return ssMedian5(T, pa, sa, first, first + t, middle, last - 1 - t, last - 1, depth, n);
    }
    t >>= 3;
    const f = ssMedian3(T, pa, sa, first, first + t, first + (t << 1), depth, n);
    const m = ssMedian3(T, pa, sa, middle - t, middle, middle + t, depth, n);
    const l = ssMedian3(T, pa, sa, last - 1 - (t << 1), last - 1 - t, last - 1, depth, n);
    return ssMedian3(T, pa, sa, f, m, l, depth, n);
}

fn ssFixdown(T: []const u8, pa: []const i64, sa: []i64, base: usize, idx_in: usize, size: usize, depth: usize, n: usize) void {
    var i = idx_in;
    const v = sa[base + i];
    const c = ssChar(T, pa, v, depth, n);
    var j: usize = (i << 1) + 1;
    while (j < size) {
        var k = j;
        var d = ssChar(T, pa, sa[base + k], depth, n);
        if (k + 1 < size) {
            const e = ssChar(T, pa, sa[base + k + 1], depth, n);
            if (d < e) {
                k += 1;
                d = e;
            }
        }
        if (d <= c) break;
        sa[base + i] = sa[base + k];
        i = k;
        j = (i << 1) + 1;
    }
    sa[base + i] = v;
}

fn ssHeapSort(T: []const u8, pa: []const i64, sa: []i64, first: usize, size: usize, depth: usize, n: usize) void {
    if (size <= 1) return;
    var i: usize = size >> 1;
    while (i > 0) {
        i -= 1;
        ssFixdown(T, pa, sa, first, i, size, depth, n);
    }
    var m: usize = size - 1;
    while (m > 0) {
        swapElements(sa, first, first + m);
        ssFixdown(T, pa, sa, first, 0, m, depth, n);
        m -= 1;
    }
}

fn ssMultiKeyIntroSort(
    T: []const u8,
    pa: []const i64,
    sa: []i64,
    first_in: usize,
    last_in: usize,
    depth_in: usize,
    n: usize,
    limit_in: usize,
) void {
    const first = first_in;
    const last = last_in;
    const depth = depth_in;
    var limit = limit_in;

    while (last - first > SS_INSERTIONSORT_THRESHOLD) {
        if (limit == 0) {
            ssHeapSort(T, pa, sa, first, last - first, depth, n);
            // Mark equal groups via direct comparison
            var i = first;
            while (i + 1 < last) : (i += 1) {
                if (ssCompareDirect(T, pa, sa[i], sa[i + 1], depth, n) == 0) {
                    sa[i] = ~sa[i];
                }
            }
            return;
        }
        limit -= 1;

        const piv_idx = ssPivot(T, pa, sa, first, last, depth, n);
        const pivot = ssChar(T, pa, sa[piv_idx], depth, n);
        swapElements(sa, first, piv_idx);

        // 3-way Dutch National Flag partition on char at `depth`
        var a = first + 1;
        var b = a;
        var c = last - 1;
        var d = c;

        while (true) {
            while (b <= c) {
                const x = ssChar(T, pa, sa[b], depth, n) - pivot;
                if (x > 0) break;
                if (x == 0) {
                    swapElements(sa, a, b);
                    a += 1;
                }
                b += 1;
            }
            while (b <= c) {
                const x = ssChar(T, pa, sa[c], depth, n) - pivot;
                if (x < 0) break;
                if (x == 0) {
                    swapElements(sa, c, d);
                    d -= 1;
                }
                c -= 1;
            }
            if (b > c) break;
            swapElements(sa, b, c);
            b += 1;
            c -= 1;
        }

        const r1 = @min(a - first, b - a);
        swapRanges(sa, first, b - r1, r1);
        const r2 = @min(d - c, last - 1 - d);
        swapRanges(sa, b, last - r2, r2);

        const eq_lo = first + (b - a);
        const eq_hi = last - (d - c);

        // Recurse on smaller partitions and tail-recurse/loop on largest
        if (eq_lo > first) {
            ssMultiKeyIntroSort(T, pa, sa, first, eq_lo, depth, n, limit);
        }
        if (eq_hi < last) {
            ssMultiKeyIntroSort(T, pa, sa, eq_hi, last, depth, n, limit);
        }

        if (pivot < 0) {
            // Equal strings terminated at depth -> mark group duplicates
            var k = eq_lo;
            while (k + 1 < eq_hi) : (k += 1) {
                sa[k] = ~sa[k];
            }
            return;
        }

        if (eq_hi - eq_lo <= 1) return;
        // Tail-call advance to depth + 1 on the equal middle slice!
        return @call(.always_tail, ssMultiKeyIntroSort, .{ T, pa, sa, eq_lo, eq_hi, depth + 1, n, limit });
    }

    ssInsertionSortExact(T, pa, sa, first, last, depth, n);
}

fn ssSort(T: []const u8, pa: []const i64, sa: []i64, first: usize, last: usize, depth: usize, n: usize) void {
    if (last <= first + 1) return;
    const limit = lg2(last - first) * 2 + 4;
    ssMultiKeyIntroSort(T, pa, sa, first, last, depth, n, limit);
}

// ---------------------------------------------------------------------------
// Tandem Repeat Sort (trSort) for reduced ISA problem
// ---------------------------------------------------------------------------

inline fn trGetC(isa: []const i64, p: i64, depth: usize) i64 {
    const idx: usize = @intCast(if (p < 0) ~p else p);
    if (idx + depth >= isa.len) return -1;
    return isa[idx + depth];
}

fn trInsertionSort(isa: []const i64, sa: []i64, first: usize, last: usize, depth: usize) void {
    if (last <= first + 1) return;
    var i: usize = first + 1;
    while (i < last) : (i += 1) {
        const t = sa[i];
        var j = i;
        var r = trGetC(isa, t, depth) - trGetC(isa, sa[j - 1], depth);
        while (r < 0) {
            sa[j] = sa[j - 1];
            j -= 1;
            if (j == first) break;
            r = trGetC(isa, t, depth) - trGetC(isa, sa[j - 1], depth);
        }
        sa[j] = t;
    }
}

fn trFixdown(isa: []const i64, sa: []i64, base: usize, idx_in: usize, size: usize, depth: usize) void {
    var i = idx_in;
    const v = sa[base + i];
    const c = trGetC(isa, v, depth);
    var j: usize = (i << 1) + 1;
    while (j < size) {
        var k = j;
        var d = trGetC(isa, sa[base + k], depth);
        if (k + 1 < size) {
            const e = trGetC(isa, sa[base + k + 1], depth);
            if (d < e) {
                k += 1;
                d = e;
            }
        }
        if (d <= c) break;
        sa[base + i] = sa[base + k];
        i = k;
        j = (i << 1) + 1;
    }
    sa[base + i] = v;
}

fn trHeapSort(isa: []const i64, sa: []i64, first: usize, size: usize, depth: usize) void {
    if (size <= 1) return;
    var i: usize = size >> 1;
    while (i > 0) {
        i -= 1;
        trFixdown(isa, sa, first, i, size, depth);
    }
    var m: usize = size - 1;
    while (m > 0) {
        swapElements(sa, first, first + m);
        trFixdown(isa, sa, first, 0, m, depth);
        m -= 1;
    }
}

fn trMedian3(isa: []const i64, sa: []i64, v1: usize, v2: usize, v3: usize, depth: usize) usize {
    var a = v1;
    var b = v2;
    if (trGetC(isa, sa[a], depth) > trGetC(isa, sa[b], depth)) {
        const t = a;
        a = b;
        b = t;
    }
    if (trGetC(isa, sa[b], depth) > trGetC(isa, sa[v3], depth)) {
        if (trGetC(isa, sa[a], depth) > trGetC(isa, sa[v3], depth)) return a;
        return v3;
    }
    return b;
}

fn trMedian5(isa: []const i64, sa: []i64, v1_in: usize, v2_in: usize, v3_in: usize, v4_in: usize, v5_in: usize, depth: usize) usize {
    var v1 = v1_in;
    var v2 = v2_in;
    var v3 = v3_in;
    var v4 = v4_in;
    var v5 = v5_in;
    if (trGetC(isa, sa[v2], depth) > trGetC(isa, sa[v3], depth)) {
        const t = v2;
        v2 = v3;
        v3 = t;
    }
    if (trGetC(isa, sa[v4], depth) > trGetC(isa, sa[v5], depth)) {
        const t = v4;
        v4 = v5;
        v5 = t;
    }
    if (trGetC(isa, sa[v2], depth) > trGetC(isa, sa[v4], depth)) {
        const t = v2;
        v2 = v4;
        v4 = t;
        const u = v3;
        v3 = v5;
        v5 = u;
    }
    if (trGetC(isa, sa[v1], depth) > trGetC(isa, sa[v3], depth)) {
        const t = v1;
        v1 = v3;
        v3 = t;
    }
    if (trGetC(isa, sa[v1], depth) > trGetC(isa, sa[v4], depth)) {
        const t = v1;
        v1 = v4;
        v4 = t;
        v3 = v5;
    }
    if (trGetC(isa, sa[v3], depth) > trGetC(isa, sa[v4], depth)) return v4;
    return v3;
}

fn trPivot(isa: []const i64, sa: []i64, first: usize, last: usize, depth: usize) usize {
    var t = last - first;
    const middle = first + (t >> 1);
    if (t <= 512) {
        if (t <= 32) {
            return trMedian3(isa, sa, first, middle, last - 1, depth);
        }
        t >>= 2;
        return trMedian5(isa, sa, first, first + t, middle, last - 1 - t, last - 1, depth);
    }
    t >>= 3;
    const f = trMedian3(isa, sa, first, first + t, first + (t << 1), depth);
    const m = trMedian3(isa, sa, middle - t, middle, middle + t, depth);
    const l = trMedian3(isa, sa, last - 1 - (t << 1), last - 1 - t, last - 1, depth);
    return trMedian3(isa, sa, f, m, l, depth);
}

fn trPartition(isa: []const i64, sa: []i64, first: usize, middle: usize, last: usize, depth: usize, v: i64) struct { a: usize, b: usize } {
    var a = middle;
    var b = middle;
    var c = last - 1;
    var d = last - 1;
    var pa = first;

    while (pa < a) {
        const x = trGetC(isa, sa[pa], depth) - v;
        if (x == 0) {
            pa += 1;
        } else if (x < 0) {
            swapElements(sa, pa, a - 1);
            a -= 1;
        } else {
            break;
        }
    }
    _ = &b;
    _ = &c;
    _ = &d;

    // Clean standard 3-way partition around pivot value v
    var i = first;
    var lt = first;
    var gt = last;
    while (i < gt) {
        const x = trGetC(isa, sa[i], depth) - v;
        if (x < 0) {
            swapElements(sa, lt, i);
            lt += 1;
            i += 1;
        } else if (x > 0) {
            gt -= 1;
            swapElements(sa, i, gt);
        } else {
            i += 1;
        }
    }
    return .{ .a = lt, .b = gt };
}

fn trIntroSort(isa: []i64, sa: []i64, first_in: usize, last_in: usize, depth: usize, limit_in: usize) void {
    var first = first_in;
    var last = last_in;
    var limit = limit_in;

    while (last - first > TR_INSERTIONSORT_THRESHOLD) {
        if (limit == 0) {
            trHeapSort(isa, sa, first, last - first, depth);
            break;
        }
        limit -= 1;
        const piv_idx = trPivot(isa, sa, first, last, depth);
        const v = trGetC(isa, sa[piv_idx], depth);
        const part = trPartition(isa, sa, first, first, last, depth, v);

        if (part.a - first < last - part.b) {
            if (part.a > first + 1) {
                trIntroSort(isa, sa, first, part.a, depth, limit);
            }
            if (part.b - part.a > 1) {
                // Equal slice keeps same rank or marks unsorted sub-bucket; handled below
            }
            if (last - part.b <= 1) {
                break;
            }
            first = part.b;
        } else {
            if (last - part.b > 1) {
                trIntroSort(isa, sa, part.b, last, depth, limit);
            }
            if (part.a - first <= 1) {
                break;
            }
            last = part.a;
        }
    }
    if (last - first <= TR_INSERTIONSORT_THRESHOLD and last > first + 1) {
        trInsertionSort(isa, sa, first, last, depth);
    }
}

fn trUpdateRanks(isa: []i64, sa: []i64, first: usize, last: usize, depth: usize) bool {
    var all_unique = true;
    var i = first;
    while (i < last) {
        var j = i + 1;
        const key = trGetC(isa, sa[i], depth);
        while (j < last and trGetC(isa, sa[j], depth) == key) {
            j += 1;
        }
        const rank: i64 = @intCast(j - 1);
        for (i..j) |k| {
            const idx: usize = @intCast(sa[k]);
            isa[idx] = rank;
        }
        if (j - i > 1) {
            all_unique = false;
        } else {
            // Mark singleton as finished with negative
            sa[i] = ~sa[i];
        }
        i = j;
    }
    return all_unique;
}

fn trSort(alloc: std.mem.Allocator, isa: []i64, sa: []i64, m: usize) !void {
    if (m <= 1) return;
    const next_isa = try alloc.alloc(i64, isa.len);
    defer alloc.free(next_isa);
    @memcpy(next_isa, isa);

    var depth: usize = 1;
    while (true) {
        var any_unsorted = false;
        var i: usize = 0;
        while (i < m) {
            if (sa[i] < 0) {
                i += 1;
                continue;
            }
            var j = i + 1;
            const grp_rank = isa[@intCast(sa[i])];
            while (j < m and sa[j] >= 0 and isa[@intCast(sa[j])] == grp_rank) {
                j += 1;
            }
            if (j - i > 1) {
                const limit = lg2(j - i) * 2 + 4;
                trIntroSort(isa, sa, i, j, depth, limit);
                var k = i;
                while (k < j) {
                    var l = k + 1;
                    const key = trGetC(isa, sa[k], depth);
                    while (l < j and trGetC(isa, sa[l], depth) == key) {
                        l += 1;
                    }
                    const new_rank: i64 = @intCast(l - 1);
                    for (k..l) |p| {
                        const sidx: usize = @intCast(sa[p]);
                        next_isa[sidx] = new_rank;
                    }
                    if (l - k == 1) {
                        sa[k] = ~sa[k];
                    } else {
                        any_unsorted = true;
                    }
                    k = l;
                }
            } else {
                sa[i] = ~sa[i];
            }
            i = j;
        }
        @memcpy(isa[0..m], next_isa[0..m]);
        if (!any_unsorted) break;
        depth <<= 1;
    }
    for (0..m) |i| {
        if (sa[i] < 0) sa[i] = ~sa[i];
    }
}

// ---------------------------------------------------------------------------
// Stage 1 + Stage 2: sortTypeBstar & constructBWT
// ---------------------------------------------------------------------------

fn sortTypeBstar(
    alloc: std.mem.Allocator,
    T: []const u8,
    sa: []i64,
    bucket_a: []i64,
    bucket_b: []i64,
    n: usize,
) !usize {
    @memset(bucket_a, 0);
    @memset(bucket_b, 0);

    var i: usize = n - 1;
    var m: usize = n;
    var c0: u8 = T[n - 1];
    var c1: u8 = 0;

    // Right-to-left scan classifying Type-A, Type-B, and Type-B* suffixes
    while (i > 0) {
        c1 = c0;
        // Type-A run (T[i-1] >= T[i] or equal run descending)
        while (i > 0) {
            c0 = T[i - 1];
            if (c0 < c1) break;
            bucket_a[bucketA(c1)] += 1;
            c1 = c0;
            i -= 1;
        }
        if (i == 0) {
            bucket_a[bucketA(c1)] += 1;
            break;
        }
        // Transition into Type-B (c0 < c1)
        bucket_b[bucketBStar(c0, c1)] += 1;
        m -= 1;
        sa[m] = @intCast(i - 1);
        i -= 1;
        c1 = c0;

        // Continue Type-B run while T[i-1] <= T[i]
        while (i > 0) {
            c0 = T[i - 1];
            if (c0 > c1) break;
            bucket_b[bucketB(c0, c1)] += 1;
            c1 = c0;
            i -= 1;
        }
        if (i == 0) break;
    }

    const num_bstar = n - m;
    if (num_bstar == 0) return 0;

    // Prefix sums for bucket_a and bucket_b
    var t_sum: i64 = 0;
    var j: usize = 0;
    for (0..ALPHABET_SIZE) |ca| {
        const tmp = t_sum + bucket_a[bucketA(@intCast(ca))];
        bucket_a[bucketA(@intCast(ca))] = t_sum + 1;
        t_sum = tmp + bucket_b[bucketB(@intCast(ca), @intCast(ca))];
        var cb = ca + 1;
        while (cb < ALPHABET_SIZE) : (cb += 1) {
            j += @as(usize, @intCast(bucket_b[bucketBStar(@intCast(ca), @intCast(cb))]));
            bucket_b[bucketBStar(@intCast(ca), @intCast(cb))] = @intCast(j);
            t_sum += bucket_b[bucketB(@intCast(ca), @intCast(cb))];
        }
    }

    // Place B* suffixes into SA[0..num_bstar-1] in bucket order
    const p_ab = sa[m .. n + 1];
    var k: usize = 0;
    while (k < num_bstar) : (k += 1) {
        const p: usize = @intCast(p_ab[k]);
        const b0 = T[p];
        const b1 = T[p + 1];
        bucket_b[bucketBStar(b0, b1)] -= 1;
        const pos: usize = @intCast(bucket_b[bucketBStar(b0, b1)]);
        sa[pos] = @intCast(k);
    }

    // Count B* occurrences in `p_ab` using `bucket_b` so bucket boundaries are 100% exact
    @memset(bucket_b, 0);
    for (0..num_bstar) |idx_b| {
        const p: usize = @intCast(p_ab[idx_b]);
        bucket_b[bucketBStar(T[p], T[p + 1])] += 1;
    }
    var run_pos: usize = 0;
    for (0..ALPHABET_SIZE) |ca| {
        var cb = ca + 1;
        while (cb < ALPHABET_SIZE) : (cb += 1) {
            const cnt: usize = @intCast(bucket_b[bucketBStar(@intCast(ca), @intCast(cb))]);
            if (cnt > 1) {
                ssSort(T, p_ab, sa, run_pos, run_pos + cnt, 2, n);
            }
            run_pos += cnt;
        }
    }

    // Assign compressed ranks into `isa` (stored in `sa[n + 1 ..]` with -1 padding for trSort)
    const isa = sa[n + 1 ..];
    @memset(isa, -1);
    var q: usize = 0;
    var need_tr_sort = false;
    while (q < num_bstar) {
        var r_end = q;
        while (sa[r_end] < 0) : (r_end += 1) {
            sa[r_end] = ~sa[r_end];
        }
        const grp_rank: i64 = @intCast(r_end);
        for (q..r_end + 1) |pos_k| {
            const raw_k: usize = @intCast(sa[pos_k]);
            isa[raw_k] = grp_rank;
        }
        if (r_end > q) need_tr_sort = true;
        q = r_end + 1;
    }

    if (need_tr_sort) {
        try trSort(alloc, isa, sa, num_bstar);
    }

    // Recompute B* text positions into p_ab[0..num_bstar-1] and map sa[0..num_bstar-1] back to text offsets
    i = n - 1;
    var write_k = num_bstar;
    c0 = T[n - 1];
    while (i > 0) {
        c1 = c0;
        while (i > 0) {
            c0 = T[i - 1];
            if (c0 < c1) break;
            c1 = c0;
            i -= 1;
        }
        if (i == 0) break;
        write_k -= 1;
        p_ab[write_k] = @intCast(i - 1);
        i -= 1;
        c1 = c0;
        while (i > 0) {
            c0 = T[i - 1];
            if (c0 > c1) break;
            c1 = c0;
            i -= 1;
        }
    }

    for (0..num_bstar) |qk| {
        const b_idx: usize = @intCast(sa[qk]);
        sa[qk] = p_ab[b_idx];
    }

    return num_bstar;
}

pub fn divbwt(
    alloc: std.mem.Allocator,
    T: []const u8,
    bwt_out: []u8,
) !usize {
    const n = T.len;
    if (n == 0) return 0;
    if (n == 1) {
        bwt_out[0] = T[0];
        return 0;
    }

    // Allocate SA + padding for trSort depth lookahead + sentinel
    const sa_buf = try alloc.alloc(i64, n * 2 + 16);
    defer alloc.free(sa_buf);
    @memset(sa_buf, 0);
    sa_buf[n] = @intCast(n);

    const bucket_a = try alloc.alloc(i64, BUCKET_A_SIZE);
    defer alloc.free(bucket_a);
    const bucket_b = try alloc.alloc(i64, BUCKET_B_SIZE);
    defer alloc.free(bucket_b);

    const m = try sortTypeBstar(alloc, T, sa_buf, bucket_a, bucket_b, n);

    const bstar_sorted = try alloc.alloc(i64, m);
    defer alloc.free(bstar_sorted);
    @memcpy(bstar_sorted, sa_buf[0..m]);

    const is_b = try alloc.alloc(bool, n);
    defer alloc.free(is_b);
    is_b[n - 1] = false;
    var idx: usize = n - 1;
    while (idx > 0) {
        idx -= 1;
        if (T[idx] < T[idx + 1]) {
            is_b[idx] = true;
        } else if (T[idx] > T[idx + 1]) {
            is_b[idx] = false;
        } else {
            is_b[idx] = is_b[idx + 1];
        }
    }

    var char_counts: [ALPHABET_SIZE]usize = @splat(0);
    for (T) |ch| char_counts[ch] += 1;

    var head: [ALPHABET_SIZE]usize = @splat(0);
    var run: usize = 0;
    for (0..ALPHABET_SIZE) |c| {
        head[c] = run;
        run += char_counts[c];
    }

    @memset(sa_buf[0..n], -1);

    const b2_counts = try alloc.alloc(usize, BUCKET_B_SIZE);
    defer alloc.free(b2_counts);
    @memset(b2_counts, 0);
    var a_counts: [ALPHABET_SIZE]usize = @splat(0);
    for (0..n) |p| {
        if (is_b[p]) {
            b2_counts[bucketB(T[p], T[p + 1])] += 1;
        } else {
            a_counts[T[p]] += 1;
        }
    }

    const b_tail = try alloc.alloc(usize, BUCKET_B_SIZE);
    defer alloc.free(b_tail);
    @memset(b_tail, 0);
    const b_head = try alloc.alloc(usize, BUCKET_B_SIZE);
    defer alloc.free(b_head);
    @memset(b_head, 0);

    for (0..ALPHABET_SIZE) |c| {
        var off = head[c] + a_counts[c];
        var d = c;
        while (d < ALPHABET_SIZE) : (d += 1) {
            const bk = bucketB(@intCast(c), @intCast(d));
            b_head[bk] = off;
            off += b2_counts[bk];
            b_tail[bk] = off;
        }
    }

    // Place sorted B* suffixes at the FRONT of their (T[p], T[p+1]) buckets (preserving sorted order!)
    for (bstar_sorted) |p_i64| {
        const p: usize = @intCast(p_i64);
        const bk = bucketB(T[p], T[p + 1]);
        sa_buf[b_head[bk]] = p_i64;
        b_head[bk] += 1;
    }

    // Now induce all non-B* Type-B suffixes right-to-left!
    // Wait: why right-to-left? Because any Type-B suffix `p` that is NOT B* has `p+1` ALSO Type-B, and `T[p] <= T[p+1]`.
    // In `bucketB(T[p], T[p+1])`, `p+1` is at a strictly LATER position in SA than `p` when `T[p] < T[p+1]`!
    // What if `T[p] == T[p+1]` (i.e. `p` is in `B(c, c)`)? Then `p` is STILL in `B(c, c)`, which is BEFORE `B(c, d)` for `d > c`,
    // and inside `B(c, c)` `p+1` has a longer run of `c`s before rising, so `p+1` > `p`! Wait:
    // If T[p..p+k] = "aaac", then:
    //   p+2 = "ac" (in B*(a, c))
    //   p+1 = "aac" (in B(a, a))
    //   p   = "aaac" (in B(a, a))
    // Look! "aac" > "aaac" (because at pos 2, 'c' > 'a')!
    // So `p+1` is ALWAYS at a HIGHER SA index than `p`!
    // Therefore scanning SA from `n-1` down to `0`, whenever `sa[i] > 0` and `is_b[sa[i] - 1]`,
    // placing `sa[i] - 1` at `--b_tail[bucketB(T[sa[i]-1], T[sa[i]])]` induces EVERY non-B* Type-B suffix in exact sorted order!
    // Wait: must we avoid overwriting B* suffixes we already placed at `b_head`?
    // Every `bucketB(c0, c1)` has total size `b2_counts`, of which `bstar_counts` are B* at the front and `b2_counts - bstar_counts` are non-B* Type-B at the back!
    // So `--b_tail` fills ONLY the back slots `[front + bstar_count .. tail)` and NEVER touches B*!
    var sa_i: usize = n;
    while (sa_i > 0) {
        sa_i -= 1;
        const p_val = sa_buf[sa_i];
        if (p_val > 0) {
            const prev: usize = @intCast(p_val - 1);
            if (is_b[prev]) {
                // Only place if prev is NOT B* (B* already placed!)
                if (is_b[prev + 1]) {
                    const bk = bucketB(T[prev], T[prev + 1]);
                    b_tail[bk] -= 1;
                    sa_buf[b_tail[bk]] = @intCast(prev);
                }
            }
        }
    }

    // Finally, induce all Type-A (L-type) suffixes left-to-right!
    // Remember: `n - 1` is Type-A (followed by sentinel < everything), so seed it at head[T[n-1]]!
    var a_head: [ALPHABET_SIZE]usize = head;
    sa_buf[a_head[T[n - 1]]] = @intCast(n - 1);
    a_head[T[n - 1]] += 1;

    for (0..n) |pos| {
        const p_val = sa_buf[pos];
        if (p_val > 0) {
            const prev: usize = @intCast(p_val - 1);
            if (!is_b[prev]) {
                const c = T[prev];
                sa_buf[a_head[c]] = @intCast(prev);
                a_head[c] += 1;
            }
        }
    }

    // Construct BWT with virtual '$' sentinel at SA^-1[n] (position 0 in T+$)
    // Virtual index 0 has L[0] = T[n - 1].
    // For pos in 0..n-1: if SA[pos] == 0, pid = pos + 1 (where '$' sits); else L[pos + 1] = T[SA[pos] - 1].
    // Compact into bwt_out[0..n-1] by omitting '$'.
    bwt_out[0] = T[n - 1];
    var pid: usize = 0;
    var out_w: usize = 1;
    for (0..n) |pos| {
        const p: usize = @intCast(sa_buf[pos]);
        if (p == 0) {
            pid = pos + 1;
        } else {
            bwt_out[out_w] = T[p - 1];
            out_w += 1;
        }
    }
    return pid;
}

pub fn inverseBwt(alloc: std.mem.Allocator, bwt: []const u8, pid: usize, out: []u8) !void {
    const n = bwt.len;
    if (n == 0) return;

    var counts: [ALPHABET_SIZE]usize = @splat(0);
    for (bwt) |ch| counts[ch] += 1;

    // Position 0 in sorted counts is reserved for the unique '$' sentinel
    var cumul: [ALPHABET_SIZE]usize = @splat(0);
    var sum: usize = 1;
    for (0..ALPHABET_SIZE) |c| {
        cumul[c] = sum;
        sum += counts[c];
    }

    const lf = try alloc.alloc(usize, n + 1);
    defer alloc.free(lf);
    for (0..n + 1) |i| {
        if (i == pid) {
            lf[i] = 0;
        } else {
            const ch = bwt[if (i < pid) i else i - 1];
            lf[i] = cumul[ch];
            cumul[ch] += 1;
        }
    }

    var pos: usize = 0;
    var i: usize = n;
    while (i > 0) {
        i -= 1;
        out[i] = bwt[if (pos < pid) pos else pos - 1];
        pos = lf[pos];
    }
}
