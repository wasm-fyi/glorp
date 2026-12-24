// Deterministic modular exponentiation and Miller-Rabin primality witness checks.

fn mulMod(a: u32, b: u32, m: u32) u32 {
    const prod: u64 = @as(u64, a) *% @as(u64, b);
    return @intCast(prod % @as(u64, m));
}

fn powMod(base: u32, exp_in: u32, m: u32) u32 {
    var result: u32 = 1;
    var b: u32 = base % m;
    var e: u32 = exp_in;
    while (e > 0) {
        if ((e & 1) != 0) result = mulMod(result, b, m);
        b = mulMod(b, b, m);
        e >>= 1;
    }
    return result;
}

fn isPrimeMR(n: u32, witnesses: []const u32) bool {
    if (n < 2) return false;
    if (n == 2 or n == 3) return true;
    if ((n & 1) == 0) return false;

    var d = n - 1;
    var s: u32 = 0;
    while ((d & 1) == 0) {
        d >>= 1;
        s += 1;
    }

    for (witnesses) |a| {
        if (a >= n) continue;
        var x = powMod(a, d, n);
        if (x == 1 or x == n - 1) continue;
        var composite = true;
        var r: u32 = 1;
        while (r < s) : (r += 1) {
            x = mulMod(x, x, n);
            if (x == n - 1) {
                composite = false;
                break;
            }
        }
        if (composite) return false;
    }
    return true;
}

export fn benchmark() u32 {
    const base_witnesses = [4]u32{ 2, 7, 61, 13 };
    var witnesses: [4]u32 = undefined;
    @memcpy(witnesses[0..4], base_witnesses[0..4]);

    var found: [256]u32 = undefined;
    var found_copy: [256]u32 = undefined;
    var count: usize = 0;
    var hash: u32 = 0xDEAD_BEEF;

    var n: u32 = 100001;
    while (n < 106001) : (n += 2) {
        if (isPrimeMR(n, witnesses[0..3])) {
            hash = (hash *% 31) ^ n;
            if (count < 256) {
                found[count] = n;
                count += 1;
            }
        }
    }

    @memcpy(found_copy[0..count], found[0..count]);
    for (0..count) |i| {
        hash +%= powMod(witnesses[3], found_copy[i] & 255, found_copy[i]);
    }
    return hash ^ @as(u32, @intCast(count));
}
