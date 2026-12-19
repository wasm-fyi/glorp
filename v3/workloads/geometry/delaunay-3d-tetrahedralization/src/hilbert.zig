const std = @import("std");
const pred = @import("predicates.zig");
const Vec3 = pred.Vec3;

/// Expand a 21-bit integer by inserting 2 zero bits between every bit (for 3D Morton Z-order).
inline fn splitBy3(a: u32) u64 {
    var x: u64 = a & 0x1FFFFF;
    x = (x | (x << 32)) & 0x001F00000000FFFF;
    x = (x | (x << 16)) & 0x001F0000FF0000FF;
    x = (x | (x << 8)) & 0x100F00F00F00F00F;
    x = (x | (x << 4)) & 0x10C30C30C30C30C3;
    x = (x | (x << 2)) & 0x1249249249249249;
    return x;
}

/// 3D Hilbert-like Gray-code curve index (Skilling 2004 transpose + Morton interleave)
/// for cache-coherent spatial ordering of 3D points prior to Bowyer-Watson insertion.
fn hilbert3DKey(ix_in: u32, iy_in: u32, iz_in: u32) u64 {
    var x = [3]u32{ ix_in, iy_in, iz_in };
    // Inverse Skilling Gray-code transform for 16-bit coordinates
    var q: u32 = 1 << 15;
    while (q > 1) : (q >>= 1) {
        const p = q - 1;
        for (0..3) |i| {
            if ((x[i] & q) != 0) {
                x[0] ^= p;
            } else {
                const t = (x[0] ^ x[i]) & p;
                x[0] ^= t;
                x[i] ^= t;
            }
        }
    }
    // Gray encode across axes
    x[1] ^= x[0];
    x[2] ^= x[1];
    var t: u32 = 0;
    q = 1 << 15;
    while (q > 1) : (q >>= 1) {
        if ((x[2] & q) != 0) t ^= (q - 1);
    }
    x[0] ^= t;
    x[1] ^= t;
    x[2] ^= t;

    return splitBy3(x[0]) | (splitBy3(x[1]) << 1) | (splitBy3(x[2]) << 2);
}

const KeyedIdx = struct {
    key: u64,
    vid: u32,
};

/// Compute a 3D Hilbert curve insertion order for vertex indices [start..end)
/// so sequential Bowyer-Watson point-location walks execute in O(1) expected steps.
pub fn computeHilbertOrder(
    alloc: std.mem.Allocator,
    pts: []const Vec3,
    start_vid: u32,
    end_vid: u32,
) ![]u32 {
    const count = end_vid - start_vid;
    var min_p = pts[start_vid];
    var max_p = pts[start_vid];
    for (start_vid..end_vid) |i| {
        const p = pts[i];
        if (p.x < min_p.x) min_p.x = p.x;
        if (p.y < min_p.y) min_p.y = p.y;
        if (p.z < min_p.z) min_p.z = p.z;
        if (p.x > max_p.x) max_p.x = p.x;
        if (p.y > max_p.y) max_p.y = p.y;
        if (p.z > max_p.z) max_p.z = p.z;
    }

    const inv_x = 65535.0 / @max(1e-12, max_p.x - min_p.x);
    const inv_y = 65535.0 / @max(1e-12, max_p.y - min_p.y);
    const inv_z = 65535.0 / @max(1e-12, max_p.z - min_p.z);

    const keyed = try alloc.alloc(KeyedIdx, count);
    for (0..count) |k| {
        const vid: u32 = start_vid + @as(u32, @intCast(k));
        const p = pts[vid];
        const ix: u32 = @intFromFloat(@min(65535.0, @max(0.0, (p.x - min_p.x) * inv_x)));
        const iy: u32 = @intFromFloat(@min(65535.0, @max(0.0, (p.y - min_p.y) * inv_y)));
        const iz: u32 = @intFromFloat(@min(65535.0, @max(0.0, (p.z - min_p.z) * inv_z)));
        keyed[k] = .{
            .key = hilbert3DKey(ix, iy, iz),
            .vid = vid,
        };
    }

    std.sort.pdq(KeyedIdx, keyed, {}, struct {
        fn less(_: void, a: KeyedIdx, b: KeyedIdx) bool {
            if (a.key != b.key) return a.key < b.key;
            return a.vid < b.vid;
        }
    }.less);

    const order = try alloc.alloc(u32, count);
    for (0..count) |k| {
        order[k] = keyed[k].vid;
    }
    return order;
}
