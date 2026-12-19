const std = @import("std");
const rsa = @import("rsa_crt.zig");

pub export fn benchmark() u64 {
    var engine = rsa.Rsa4096Crt.init();
    var hasher = std.crypto.hash.Blake3.init(.{});

    // Verify n == p * q
    const prod = @import("mont64.zig").mul32x32To64(rsa.P_LIMBS, rsa.Q_LIMBS);
    for (0..64) |i| {
        if (prod[i] != rsa.N_LIMBS[i]) return 0;
    }

    var rng = std.Random.SplitMix64.init(0x40960000cafe1337);

    for (0..4) |round| {
        var msg: [64]u64 = undefined;
        for (0..64) |i| {
            msg[i] = rng.next();
        }
        // Ensure msg < n by clearing top 2 bits of top limb
        msg[63] &= 0x3fffffffffffffff;

        const sig = engine.signCrt(msg) orelse return 0;

        // Also test RSA blinding: sig_blinded == sig for r = 3 + round
        var r_limbs: [64]u64 = @splat(0);
        r_limbs[0] = 3 + @as(u64, round);
        const r_e = engine.ctx_n.pow65537(r_limbs);
        const blinded_msg = engine.ctx_n.fromMont(
            engine.ctx_n.montMul(engine.ctx_n.toMont(msg), engine.ctx_n.toMont(r_e)),
        );
        const blinded_sig = engine.signCrt(blinded_msg) orelse return 0;
        const r_sig = engine.ctx_n.fromMont(
            engine.ctx_n.montMul(engine.ctx_n.toMont(r_limbs), engine.ctx_n.toMont(sig)),
        );
        for (0..64) |i| {
            if (blinded_sig[i] != r_sig[i]) return 0;
        }

        const bytes = std.mem.asBytes(&sig);
        hasher.update(bytes);
    }

    // Hash memory64 sliding-window table state as well
    const win_bytes = std.mem.asBytes(&engine.win_p);
    hasher.update(win_bytes[0..512]);

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
