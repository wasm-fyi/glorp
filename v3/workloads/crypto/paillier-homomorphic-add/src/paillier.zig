const std = @import("std");
const ff = std.crypto.ff;
const big = std.math.big.int;

pub const ModN = ff.Modulus(1024);
pub const ModN2 = ff.Modulus(2048);

pub const P_BYTES = [64]u8{
    0xea, 0x0e, 0x2b, 0xf7, 0x16, 0x51, 0x76, 0x5a, 0x63, 0x92, 0x4e, 0x3a, 0x07, 0xd3, 0xcf, 0x68,
    0x33, 0x1a, 0x77, 0xbc, 0x99, 0x28, 0x0b, 0x0e, 0x6c, 0xc4, 0xc2, 0xb5, 0x88, 0xfb, 0x28, 0x64,
    0xa9, 0xda, 0xf5, 0xf6, 0x7b, 0xa9, 0x93, 0xc8, 0x18, 0x0a, 0x79, 0x4c, 0x87, 0x7b, 0x36, 0x2d,
    0x95, 0x42, 0xd1, 0xe1, 0x87, 0x65, 0x5f, 0x31, 0xc2, 0x4b, 0x99, 0x70, 0x4e, 0xfb, 0x56, 0x43,
};

pub const Q_BYTES = [64]u8{
    0xf6, 0x1b, 0x20, 0x8b, 0x27, 0x5b, 0xc3, 0x5b, 0x5a, 0x30, 0xfe, 0x46, 0xa5, 0x93, 0x00, 0x7b,
    0x75, 0x08, 0xd6, 0xa0, 0xb9, 0x07, 0x49, 0xc7, 0x31, 0x01, 0x63, 0x6c, 0xe3, 0x4c, 0x16, 0x13,
    0xe7, 0x40, 0x94, 0x89, 0xcf, 0x56, 0xa1, 0x73, 0xa3, 0xa8, 0xe6, 0x40, 0x02, 0xc4, 0xa0, 0xac,
    0x76, 0xf6, 0xf9, 0x4a, 0xb0, 0xaa, 0xc0, 0x92, 0x72, 0x0b, 0x96, 0xa7, 0xb7, 0x8d, 0xbc, 0xa7,
};

pub const PaillierKey = struct {
    mod_n: ModN,
    mod_n2: ModN2,
    n_bytes: [128]u8,
    n2_bytes: [256]u8,
    lambda_bytes: [128]u8,
    mu_fe: ModN.Fe,
    n_fe_in_n2: ModN2.Fe,
    one_in_n2: ModN2.Fe,
};

fn modSub(res: *big.Managed, a: *const big.Managed, b: *const big.Managed, mod_m: *const big.Managed) !void {
    if (a.order(b.*) != .lt) {
        try res.sub(a, b);
    } else {
        try res.add(a, mod_m);
        try res.sub(res, b);
    }
}

fn modHalveOdd(x: *big.Managed, mod_m: *const big.Managed) !void {
    if (!x.isEven()) {
        try x.add(x, mod_m);
    }
    try x.shiftRight(x, 1);
}

/// Binary extended GCD modular inverse: returns a^(-1) mod m for odd m and gcd(a, m) == 1.
fn modInverseOdd(alloc: std.mem.Allocator, a_in: *const big.Managed, m: *const big.Managed) !big.Managed {
    var u = try big.Managed.init(alloc);
    try u.copy(a_in.toConst());
    var v = try big.Managed.init(alloc);
    try v.copy(m.toConst());

    var x1 = try big.Managed.initSet(alloc, 1);
    var x2 = try big.Managed.initSet(alloc, 0);
    var tmp = try big.Managed.init(alloc);

    while (!u.eqlZero() and !v.eqlZero()) {
        while (u.isEven() and !u.eqlZero()) {
            try u.shiftRight(&u, 1);
            try modHalveOdd(&x1, m);
        }
        while (v.isEven() and !v.eqlZero()) {
            try v.shiftRight(&v, 1);
            try modHalveOdd(&x2, m);
        }
        if (u.order(v) != .lt) {
            try u.sub(&u, &v);
            try modSub(&tmp, &x1, &x2, m);
            try x1.copy(tmp.toConst());
        } else {
            try v.sub(&v, &u);
            try modSub(&tmp, &x2, &x1, m);
            try x2.copy(tmp.toConst());
        }
    }

    if (u.toConst().eql(big.Const{ .limbs = &.{1}, .positive = true })) {
        return x1;
    }
    return x2;
}

fn managedToBigEndian(m: big.Const, out: []u8) void {
    @memset(out, 0);
    const bits_per_limb = @bitSizeOf(std.math.big.Limb);
    const bytes_per_limb = bits_per_limb / 8;
    var out_idx: usize = out.len;
    for (m.limbs) |limb| {
        var x = limb;
        var b: usize = 0;
        while (b < bytes_per_limb and out_idx > 0) : (b += 1) {
            out_idx -= 1;
            out[out_idx] = @truncate(x);
            x >>= 8;
        }
    }
}

fn bigEndianToManaged(alloc: std.mem.Allocator, bytes: []const u8) !big.Managed {
    var acc = try big.Managed.initSet(alloc, 0);
    for (bytes) |byte| {
        try acc.shiftLeft(&acc, 8);
        try acc.addScalar(&acc, byte);
    }
    return acc;
}

pub fn generateKey(alloc: std.mem.Allocator) !PaillierKey {
    var p = try bigEndianToManaged(alloc, &P_BYTES);
    var q = try bigEndianToManaged(alloc, &Q_BYTES);

    var n = try big.Managed.init(alloc);
    try n.mul(&p, &q);

    var n2 = try big.Managed.init(alloc);
    try n2.mul(&n, &n);

    var one = try big.Managed.initSet(alloc, 1);
    var p1 = try big.Managed.init(alloc);
    try p1.sub(&p, &one);
    var q1 = try big.Managed.init(alloc);
    try q1.sub(&q, &one);

    // lambda = (p - 1) * (q - 1)
    var lam = try big.Managed.init(alloc);
    try lam.mul(&p1, &q1);

    // mu = lambda^(-1) mod n
    var mu = try modInverseOdd(alloc, &lam, &n);

    var n_bytes: [128]u8 = undefined;
    var n2_bytes: [256]u8 = undefined;
    var lam_bytes: [128]u8 = undefined;
    var mu_bytes: [128]u8 = undefined;
    managedToBigEndian(n.toConst(), &n_bytes);
    managedToBigEndian(n2.toConst(), &n2_bytes);
    managedToBigEndian(lam.toConst(), &lam_bytes);
    managedToBigEndian(mu.toConst(), &mu_bytes);

    const mod_n = try ModN.fromBytes(&n_bytes, .big);
    const mod_n2 = try ModN2.fromBytes(&n2_bytes, .big);
    var mu_fe = try ModN.Fe.fromBytes(mod_n, &mu_bytes, .big);
    try mod_n.toMontgomery(&mu_fe);

    var n_fe_in_n2 = try ModN2.Fe.fromBytes(mod_n2, &n_bytes, .big);
    try mod_n2.toMontgomery(&n_fe_in_n2);

    var one_in_n2 = mod_n2.one();
    try mod_n2.toMontgomery(&one_in_n2);

    return PaillierKey{
        .mod_n = mod_n,
        .mod_n2 = mod_n2,
        .n_bytes = n_bytes,
        .n2_bytes = n2_bytes,
        .lambda_bytes = lam_bytes,
        .mu_fe = mu_fe,
        .n_fe_in_n2 = n_fe_in_n2,
        .one_in_n2 = one_in_n2,
    };
}

/// Encrypts m (0 <= m < 2^64) using g = n + 1:
/// E(m, r) = (1 + m * n) * r^n mod n^2
pub fn encryptU64(key: *const PaillierKey, m_val: u64, r_bytes: *const [128]u8) !ModN2.Fe {
    // Reduce r into [1, n-1] in 2048-bit modulus
    var r_buf: [256]u8 = @splat(0);
    @memcpy(r_buf[128..256], r_bytes);
    var r_fe = try ModN2.Fe.fromBytes(key.mod_n2, &r_buf, .big);
    // Ensure r is non-zero
    if (r_fe.isZero()) {
        r_fe = key.mod_n2.one();
    }
    const r_pow_n = try key.mod_n2.powWithEncodedPublicExponent(r_fe, &key.n_bytes, .big);
    var r_pow_n_mont = r_pow_n;
    try key.mod_n2.toMontgomery(&r_pow_n_mont);

    // g^m mod n^2 = (1 + m * n) mod n^2
    var m_fe = try ModN2.Fe.fromPrimitive(u64, key.mod_n2, m_val);
    try key.mod_n2.toMontgomery(&m_fe);
    const mn_mont = key.mod_n2.mul(m_fe, key.n_fe_in_n2);
    const gm_mont = key.mod_n2.add(key.one_in_n2, mn_mont);

    return key.mod_n2.mul(gm_mont, r_pow_n_mont);
}

/// Homomorphic addition: E(m1 + m2 mod n) = c1 * c2 mod n^2
pub fn addCiphertexts(key: *const PaillierKey, c1: ModN2.Fe, c2: ModN2.Fe) ModN2.Fe {
    return key.mod_n2.mul(c1, c2);
}

/// Homomorphic scalar multiplication: E(w * m mod n) = c^w mod n^2
pub fn scaleCiphertext(key: *const PaillierKey, c: ModN2.Fe, scalar: u64) !ModN2.Fe {
    var s_bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &s_bytes, scalar, .big);
    return key.mod_n2.powWithEncodedPublicExponent(c, &s_bytes, .big);
}

/// Decrypts ciphertext in Montgomery form: m = L(c^lambda mod n^2) * mu mod n
pub fn decryptU64(alloc: std.mem.Allocator, key: *const PaillierKey, c_mont: ModN2.Fe) !u64 {
    var c_plain = c_mont;
    try key.mod_n2.fromMontgomery(&c_plain);

    const u = try key.mod_n2.powWithEncodedExponent(c_plain, &key.lambda_bytes, .big);
    var u_bytes: [256]u8 = undefined;
    try u.toBytes(&u_bytes, .big);

    var one = try big.Managed.initSet(alloc, 1);
    var u_big = try bigEndianToManaged(alloc, &u_bytes);
    try u_big.sub(&u_big, &one);

    const n_big = try bigEndianToManaged(alloc, &key.n_bytes);
    var q = try big.Managed.init(alloc);
    var rem = try big.Managed.init(alloc);
    try q.divFloor(&rem, &u_big, &n_big);

    if (!rem.eqlZero()) {
        return error.InvalidPaillierL;
    }

    var l_bytes: [128]u8 = undefined;
    managedToBigEndian(q.toConst(), &l_bytes);

    var l_fe = try ModN.Fe.fromBytes(key.mod_n, &l_bytes, .big);
    try key.mod_n.toMontgomery(&l_fe);
    var m_mont = key.mod_n.mul(l_fe, key.mu_fe);
    try key.mod_n.fromMontgomery(&m_mont);

    return try m_mont.toPrimitive(u64);
}
