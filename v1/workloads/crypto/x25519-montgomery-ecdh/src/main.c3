module main;
import x25519;
import vectors;

fn ulong fnv1a64(ulong h, char* data, usz len) {
    for (usz i = 0; i < len; i++) {
        h ^= (ulong)data[i];
        h *= 0x100000001b3;
    }
    return h;
}

fn void derive_scalar(char* dst, ulong seed) {
    ulong s = seed ^ 0x9e3779b97f4a7c15;
    for (int i = 0; i < 32; i++) {
        s ^= s << 13;
        s ^= s >> 7;
        s ^= s << 17;
        dst[i] = (char)(s >> 24);
    }
}

fn ulong benchmark() @export("benchmark") {
    if (!vectors::verify_rfc7748()) {
        return 0xDEAD000500000001;
    }

    ulong checksum = 0xcbf29ce484222325;

    // Phase 1: 100-iteration RFC 7748 Section 5.2 ladder chain
    char[32] k;
    char[32] u;
    char[32] r;
    for (int i = 0; i < 32; i++) {
        k[i] = 0;
        u[i] = 0;
    }
    k[0] = 9;
    u[0] = 9;
    for (int step = 0; step < 100; step++) {
        x25519::x25519_scalarmult(&r[0], &k[0], &u[0]);
        for (int i = 0; i < 32; i++) {
            u[i] = k[i];
            k[i] = r[i];
        }
    }
    char[32] exp_iter100 = {
        0xb1, 0xa5, 0xa7, 0x31, 0x58, 0x90, 0x4c, 0x02,
        0x08, 0x66, 0xc1, 0x39, 0x39, 0xdd, 0x7e, 0x1a,
        0xa2, 0x68, 0x52, 0xee, 0x1d, 0x26, 0x09, 0xc9,
        0x2e, 0x5a, 0x8f, 0x1d, 0xeb, 0xe2, 0x15, 0x0a
    };
    if (!vectors::eq32(&k[0], &exp_iter100[0])) {
        return 0xDEAD000500000002;
    }
    checksum = fnv1a64(checksum, &k[0], 32);

    // Phase 2: Multi-session Noise-style Triple-DH (ee, es, se) + DH ratchet
    char[32] sa;
    char[32] sb;
    char[32] ea;
    char[32] eb;
    char[32] pa;
    char[32] pb;
    char[32] qa;
    char[32] qb;
    char[32] ss1a;
    char[32] ss1b;
    char[32] ss2a;
    char[32] ss2b;
    char[32] ss3a;
    char[32] ss3b;

    for (ulong sess = 0; sess < 12; sess++) {
        derive_scalar(&sa[0], 0x11110001 + sess * 101);
        derive_scalar(&sb[0], 0x22220003 + sess * 137);
        derive_scalar(&ea[0], 0x33330007 + sess * 179);
        derive_scalar(&eb[0], 0x44440009 + sess * 211);

        x25519::x25519_base(&pa[0], &sa[0]);
        x25519::x25519_base(&pb[0], &sb[0]);
        x25519::x25519_base(&qa[0], &ea[0]);
        x25519::x25519_base(&qb[0], &eb[0]);

        // ee: DH(ea, qb) == DH(eb, qa)
        x25519::x25519_scalarmult(&ss1a[0], &ea[0], &qb[0]);
        x25519::x25519_scalarmult(&ss1b[0], &eb[0], &qa[0]);
        if (!vectors::eq32(&ss1a[0], &ss1b[0]) || x25519::is_all_zero(&ss1a[0])) {
            return 0xDEAD000500000003;
        }

        // es: DH(ea, pb) == DH(sb, qa)
        x25519::x25519_scalarmult(&ss2a[0], &ea[0], &pb[0]);
        x25519::x25519_scalarmult(&ss2b[0], &sb[0], &qa[0]);
        if (!vectors::eq32(&ss2a[0], &ss2b[0]) || x25519::is_all_zero(&ss2a[0])) {
            return 0xDEAD000500000004;
        }

        // se: DH(sa, qb) == DH(eb, pa)
        x25519::x25519_scalarmult(&ss3a[0], &sa[0], &qb[0]);
        x25519::x25519_scalarmult(&ss3b[0], &eb[0], &pa[0]);
        if (!vectors::eq32(&ss3a[0], &ss3b[0]) || x25519::is_all_zero(&ss3a[0])) {
            return 0xDEAD000500000005;
        }

        // Ratchet step: DH(ss1a, qb) vs DH(eb, X25519_base(ss1a))
        char[32] rat_pub;
        char[32] rat_a;
        char[32] rat_b;
        x25519::x25519_base(&rat_pub[0], &ss1a[0]);
        x25519::x25519_scalarmult(&rat_a[0], &ss1a[0], &qb[0]);
        x25519::x25519_scalarmult(&rat_b[0], &eb[0], &rat_pub[0]);
        if (!vectors::eq32(&rat_a[0], &rat_b[0])) {
            return 0xDEAD000500000006;
        }

        checksum = fnv1a64(checksum, &ss1a[0], 32);
        checksum = fnv1a64(checksum, &ss2a[0], 32);
        checksum = fnv1a64(checksum, &ss3a[0], 32);
        checksum = fnv1a64(checksum, &rat_a[0], 32);
    }

    return checksum;
}
