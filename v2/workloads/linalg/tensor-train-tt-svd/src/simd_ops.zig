//! SIMD128 `f64x2` vector primitives for column-major linear algebra and tensor norms.

const Vec2 = @Vector(2, f64);

pub inline fn dot(a: []const f64, b: []const f64) f64 {
    const n = @min(a.len, b.len);
    var acc0: Vec2 = @splat(0.0);
    var acc1: Vec2 = @splat(0.0);
    var i: usize = 0;
    while (i + 4 <= n) : (i += 4) {
        const va0: Vec2 = a[i..][0..2].*;
        const vb0: Vec2 = b[i..][0..2].*;
        const va1: Vec2 = a[i + 2 ..][0..2].*;
        const vb1: Vec2 = b[i + 2 ..][0..2].*;
        acc0 += va0 * vb0;
        acc1 += va1 * vb1;
    }
    if (i + 2 <= n) {
        const va: Vec2 = a[i..][0..2].*;
        const vb: Vec2 = b[i..][0..2].*;
        acc0 += va * vb;
        i += 2;
    }
    var sum = @reduce(.Add, acc0 + acc1);
    while (i < n) : (i += 1) {
        sum += a[i] * b[i];
    }
    return sum;
}

pub inline fn norm2Sq(a: []const f64) f64 {
    return dot(a, a);
}

pub inline fn gram3(p: []const f64, q: []const f64) struct { pp: f64, qq: f64, pq: f64 } {
    const n = @min(p.len, q.len);
    var app: Vec2 = @splat(0.0);
    var aqq: Vec2 = @splat(0.0);
    var apq: Vec2 = @splat(0.0);
    var i: usize = 0;
    while (i + 2 <= n) : (i += 2) {
        const vp: Vec2 = p[i..][0..2].*;
        const vq: Vec2 = q[i..][0..2].*;
        app += vp * vp;
        aqq += vq * vq;
        apq += vp * vq;
    }
    var pp = @reduce(.Add, app);
    var qq = @reduce(.Add, aqq);
    var pq = @reduce(.Add, apq);
    while (i < n) : (i += 1) {
        const xp = p[i];
        const xq = q[i];
        pp += xp * xp;
        qq += xq * xq;
        pq += xp * xq;
    }
    return .{ .pp = pp, .qq = qq, .pq = pq };
}

pub inline fn rotatePair(p: []f64, q: []f64, c: f64, s: f64) void {
    const n = @min(p.len, q.len);
    const vc: Vec2 = @splat(c);
    const vs: Vec2 = @splat(s);
    var i: usize = 0;
    while (i + 2 <= n) : (i += 2) {
        const vp: Vec2 = p[i..][0..2].*;
        const vq: Vec2 = q[i..][0..2].*;
        p[i..][0..2].* = vc * vp - vs * vq;
        q[i..][0..2].* = vs * vp + vc * vq;
    }
    while (i < n) : (i += 1) {
        const xp = p[i];
        const xq = q[i];
        p[i] = c * xp - s * xq;
        q[i] = s * xp + c * xq;
    }
}

pub inline fn scaleSlice(p: []f64, alpha: f64) void {
    const va: Vec2 = @splat(alpha);
    var i: usize = 0;
    while (i + 2 <= p.len) : (i += 2) {
        const vp: Vec2 = p[i..][0..2].*;
        p[i..][0..2].* = vp * va;
    }
    while (i < p.len) : (i += 1) {
        p[i] *= alpha;
    }
}

pub inline fn l2Diff(a: []const f64, b: []const f64) f64 {
    const n = @min(a.len, b.len);
    var acc: Vec2 = @splat(0.0);
    var i: usize = 0;
    while (i + 2 <= n) : (i += 2) {
        const va: Vec2 = a[i..][0..2].*;
        const vb: Vec2 = b[i..][0..2].*;
        const d = va - vb;
        acc += d * d;
    }
    var sum = @reduce(.Add, acc);
    while (i < n) : (i += 1) {
        const d = a[i] - b[i];
        sum += d * d;
    }
    return @sqrt(sum);
}
