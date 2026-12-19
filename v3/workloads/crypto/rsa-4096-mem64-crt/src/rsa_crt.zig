const mont = @import("mont64.zig");

pub const Mont2048 = mont.MontCtx(32);
pub const Mont4096 = mont.MontCtx(64);

pub const P_LIMBS = [32]u64{
    0x556f7a3d6d1fd1db, 0x606e9ae4bb299928, 0x3f340be0d621217d, 0xd578ff3d46b35bcc,
    0x6108a70ad1bae24c, 0x3c79b7c4ac9be77f, 0x353ef1eb9d80d51f, 0xbe8012dc9cea68c4,
    0x922ff2bba993bb18, 0xe9083e7d3df81859, 0x5b2fea2f2a0f0d4e, 0xe351aff482ce01ba,
    0x07fe3129264000b4, 0x91d5fa6845ed1119, 0xc44cd6b7301a99db, 0x3aeb33079a7b18c6,
    0xe0f3cf1dbcf43c00, 0x0bfb47f9951c8ecd, 0x9644f7f2db8f9428, 0xd9f589c9361c7ec0,
    0x24c7c3120529d116, 0x1284b515578ac90b, 0x4d07b92198b770e8, 0x23a3f0ab6f26eef8,
    0xe5d550d17af5a8ab, 0x9db636add980f81a, 0x6e666d6a8cb2c085, 0x87fd215cf39d401c,
    0xe56039231b2e6938, 0x2048feb02482744a, 0x01aabf003db2aeb0, 0xe400ea4f50f28282,
};

pub const Q_LIMBS = [32]u64{
    0x15b18729e6cf22e3, 0xabc92699099c67b7, 0xeb4c3c0cb2b98510, 0x014d5dff5283ac9a,
    0x9cdf3d6ef6091512, 0x275e5a719a6b461b, 0xb5cbec58843a202f, 0xc6438f2b176f1076,
    0x768f7020db941e15, 0x81d34cdd33c0cf2f, 0xef3c85175a44705d, 0x959ca927eb193324,
    0x62fedc100f72bebb, 0x0ac7d0ed7be30c68, 0x2e1c2f3c675b8e86, 0xab04d9db5256fe06,
    0xced660908fa18763, 0x506733ce2395cfd3, 0xad22fcdf9f22b8ba, 0xe5f99d8a52883517,
    0x100a83d014fd8feb, 0x8b50848640b417c5, 0x4a0c11bb5ffcb4d3, 0x5546bec3726b2a5d,
    0x33575eb0a0e783f5, 0x7ca55b506059f895, 0x15a42168066f713b, 0x188165b3cd08d53a,
    0x7467d9bcd75ab9d9, 0xf38365a3e24c05a8, 0x1bb0b55a7eba0be3, 0xc9a9c007955ed0b5,
};

pub const DP_LIMBS = [32]u64{
    0x35feb686f814bbcd, 0x68bd7e05b737f7f6, 0xaa18390a04ffe4a7, 0x5ae79abcc1a78cd3,
    0xdaacfcfb4549cf26, 0xd8eeb62b2a35d454, 0xb33818872790eb01, 0x54a31265767071a2,
    0x24ef77da4532bfe9, 0x662a4b2280e3d261, 0x4b817d74446c1f8e, 0x03e5edd83d384c0a,
    0x9bc3f1433958aa4e, 0x128c4d158b0e5c7f, 0xc73c1f15e1056f2d, 0xf1fd655614e489b1,
    0x8406de9d1f50a29b, 0xa0154598cb17e639, 0x4893cae975a5c82a, 0x9c60f2ebc1d46a0e,
    0x1d8751e14295648e, 0xa34c1964cce97280, 0x3cbf9008ed1d1cd9, 0x7546932a35847fc9,
    0xa899eac440a4d342, 0xb612c6b27a3627d7, 0xa141e9d7c4ea5c5c, 0xfba257460719f321,
    0xa74fe227eda20901, 0x562905bd28b174a8, 0x75eacb190418775e, 0x30c139596897d2ec,
};

pub const DQ_LIMBS = [32]u64{
    0xce0dc9990ce49bbb, 0x7af681a7918a4413, 0x4e1f0b5a81511795, 0x5b8c7bd2aa815cb5,
    0x9aeded25fcde4355, 0xb8862ae04d24ed53, 0x5320f2e4597ee872, 0x7ff88fc256b8f3de,
    0x6ece692a658cc80e, 0x05422e382a2b20d6, 0x755aed96543c3baf, 0x31e563cf54b1dfe7,
    0x826a439743bda67b, 0x1680dcb1aa492a75, 0xdc05c4f2cd98caff, 0xd4aee72930be3275,
    0x30483e9659eedd07, 0x18c4e0e7c3ee00df, 0x310d83601a94fe44, 0x6097880e58b72e78,
    0x549c47d67f4cd98a, 0xc6cb0f5a2de262dd, 0xe0f9c8e988e4861f, 0xf617fe692ff6f334,
    0xa8377d4b70605bff, 0xf09b0bc146713749, 0xd1df6260c873ba80, 0xebf6a7cc40bca741,
    0xe1fcc731819d51b1, 0xcd5f5fb4c1bde4bc, 0x61acd045e86ed6d1, 0x6f3582656c350e69,
};

pub const QINV_LIMBS = [32]u64{
    0x12bc04bb1a801829, 0x5850e41904dbccd1, 0x2dff2060c614340b, 0xad97151b7dfebde5,
    0xc97423d362438cfe, 0x75777f7a404792fe, 0xf4d9d76e20afb128, 0x94cdc8438a064594,
    0x25efdf51ba2ed619, 0x2edd0cfeae064a2f, 0x6d848d708c211958, 0x9a820090c17a79a7,
    0x00c7bf7a4a5a0c29, 0x288583859f0fd518, 0xf4a17f3fecd4e4b2, 0x4464e4857c45a2af,
    0x7a4606dff371a203, 0x6321a4f171acd8cd, 0x7168c8c0dd7f6755, 0x29345e44f3c5c26f,
    0x3cf4a6607eee2708, 0x811d767b56f5ecca, 0x4b5aabb9e43c687f, 0x7a1c6dc974fd4407,
    0x36b36af74730c2e9, 0x49ed5313a67ac6d1, 0x2eafb00ba03c67ab, 0xf00b662c339d4b48,
    0x846df3fc13407673, 0x1b5cd6342ea04f2d, 0x06c8a8a9ddc8b6c4, 0x71cd482dc2f802b2,
};

pub const N_LIMBS = [64]u64{
    0xe8f9794e6f2b2b31, 0xa1551800faf88f39, 0x12969103cbd8a26d, 0x5d626e3f89a6d24f,
    0xcfc48c770cdbb1f6, 0xa02311e82993fa42, 0x68046366660dc978, 0xdf2e2c892e7361d9,
    0x08edf3d9ad659101, 0x962c350f62c1d026, 0x2d7c6184cbf6b3c9, 0xba7994cf914d4ba2,
    0x954eefc6e8d17fb9, 0x919192479b911d5c, 0x1d98cde0bd8b6c79, 0xa2fbd69365f9e040,
    0xcd6112efcd3c4b71, 0x19eb240b5e29c3c6, 0x704b0cb0b3b23898, 0xbc0873830d4cb101,
    0x716ee8865fc167e1, 0x7ca352ce791a0a92, 0xa562046de5b148b5, 0x70f306eaaef99035,
    0x06914b488914ea82, 0x13777e4d9d758900, 0x7f3f43919969cbac, 0x5133b0d59e09beb8,
    0x4792f70dc32adbb5, 0xa4589aa8dbea0566, 0x05885f8d7e499f16, 0xfbd70f6dd3bc6902,
    0xc1f749723b0a4fed, 0xf40b9a4eff1e6de1, 0xf097b0051b0f9f41, 0x918ace435d860f17,
    0xad16cb571acaabda, 0xd08c745a1853f8f9, 0x7c02df0e2c4c14a3, 0x9865ec8962996ac9,
    0xeca26da69d9d1148, 0xdb4690ee7c15290e, 0x1aa60dd51087da30, 0x16aa2787604e2c3f,
    0xed54296b390425a7, 0x7e4996c50ca39952, 0x039dcdd661a664ff, 0x982b6e802a3c9a30,
    0xf4d72891c5b4811a, 0xc74dfc8e4210a353, 0x76a4c7cb7fc8e309, 0x9cfa76fc419e0009,
    0xf1d51e42d1719f1f, 0x1851a0dc9031adb1, 0x8f119fc1a94c6419, 0xaaa6e37992c0ea5c,
    0x1848faa348788518, 0xf6daf1ac782f70a9, 0x05b935d38ba9fa51, 0xba30f0d717cdb249,
    0x08a37e21666c01c1, 0x2fbf96d5af5b4f65, 0x9291b234f1a627b8, 0xb39be79a65b5b809,
};

pub const Rsa4096Crt = struct {
    ctx_p: Mont2048,
    ctx_q: Mont2048,
    ctx_n: Mont4096,
    win_p: [32][32]u64,
    win_q: [32][32]u64,

    pub fn init() Rsa4096Crt {
        return .{
            .ctx_p = Mont2048.init(P_LIMBS),
            .ctx_q = Mont2048.init(Q_LIMBS),
            .ctx_n = Mont4096.init(N_LIMBS),
            .win_p = @splat(@splat(0)),
            .win_q = @splat(@splat(0)),
        };
    }

    /// Reduces 4096-bit x (< n) modulo 2048-bit prime modulus ctx:
    /// x = x_lo + x_hi * R -> montMul(x_lo, R^2) + montMul(x_hi, R^2 * R)
    /// Wait: fromMont(toMont(x_lo) + montMul(x_hi, r2_of_r?)) ->
    /// Simply: x_lo mod p = fromMont(toMont(x_lo))? Even simpler:
    /// x_lo_m = montMul(x_lo_reduced?, r2) -> wait: x_lo might be >= p, and montMul handles any inputs < 2^2048?
    /// Let's check CIOS condition: CIOS handles inputs < 2 * p (or < R if we do one final conditional sub? Actually if x_lo < 2^2048 and p > 2^2047, x_lo < 2*p is ALWAYS true because p > 0xc9a9... * 2^1984 > 2^2047!).
    fn reduce4096To2048(ctx: *const Mont2048, x: [64]u64) [32]u64 {
        var lo: [32]u64 = undefined;
        var hi: [32]u64 = undefined;
        @memcpy(&lo, x[0..32]);
        @memcpy(&hi, x[32..64]);

        // Subtract p once if >= p so inputs are < p
        if (Mont2048.gte(lo, ctx.mod)) {
            lo = ctx.subMod(lo, ctx.mod);
        }
        if (Mont2048.gte(hi, ctx.mod)) {
            hi = ctx.subMod(hi, ctx.mod);
        }
        // lo_m = lo * R mod p, hi_m = hi * R mod p
        const lo_m = ctx.toMont(lo);
        // hi * R^2 mod p in normal domain = montMul(toMont(hi), r2_mont) = hi * R^2 mod p!
        const hi_r_m = ctx.toMont(ctx.toMont(hi));
        // sum in Montgomery domain = (lo + hi * R) * R mod p
        return ctx.fromMont(ctx.addMod(lo_m, hi_r_m));
    }

    pub fn signCrt(self: *Rsa4096Crt, msg: [64]u64) ?[64]u64 {
        // 1. Reduce message modulo p and q
        const cp = reduce4096To2048(&self.ctx_p, msg);
        const cq = reduce4096To2048(&self.ctx_q, msg);

        // 2. Compute mp = cp^dp mod p, mq = cq^dq mod q using memory64 5-bit window tables
        const mp = self.ctx_p.powWindow5(cp, DP_LIMBS, &self.win_p);
        const mq = self.ctx_q.powWindow5(cq, DQ_LIMBS, &self.win_q);

        // 3. Garner recombination:
        //    mq_mod_p = mq mod p (since p > q, mq < q < p!)
        const mq_mod_p = if (Mont2048.gte(mq, self.ctx_p.mod)) self.ctx_p.subMod(mq, self.ctx_p.mod) else mq;
        const diff = self.ctx_p.subMod(mp, mq_mod_p);
        const diff_m = self.ctx_p.toMont(diff);
        const qinv_m = self.ctx_p.toMont(QINV_LIMBS);
        const h = self.ctx_p.fromMont(self.ctx_p.montMul(diff_m, qinv_m));

        const hq = mont.mul32x32To64(h, Q_LIMBS);
        var sig: [64]u64 = undefined;
        var carry: u64 = 0;
        for (0..32) |i| {
            const s: u128 = @as(u128, hq[i]) + mq[i] + carry;
            sig[i] = @truncate(s);
            carry = @truncate(s >> 64);
        }
        for (32..64) |i| {
            const s: u128 = @as(u128, hq[i]) + carry;
            sig[i] = @truncate(s);
            carry = @truncate(s >> 64);
        }

        // 4. Bellcore fault-attack check: sig^65537 mod n == msg mod n
        const check = self.ctx_n.pow65537(sig);
        const msg_norm = if (Mont4096.gte(msg, self.ctx_n.mod)) self.ctx_n.subMod(msg, self.ctx_n.mod) else msg;
        for (0..64) |i| {
            if (check[i] != msg_norm[i]) return null;
        }
        return sig;
    }
};
