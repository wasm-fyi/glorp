app [main!] { pf: platform "./platform/main.roc" }

# 64-bit left rotation by k bits using power-of-two multipliers/divisors
rotl64 : U64, U64, U64 -> U64
rotl64 = |x, mul_p, div_q|
    U64.bitwise_or(U64.times_wrap(x, mul_p), x // div_q)

# One SipRound on (v0, v1, v2, v3)
# Rotations: 13 (8192, 2^51=2251799813685248), 16 (65536, 2^48=281474976710656),
# 32 (4294967296, 4294967296), 17 (131072, 2^47=140737488355328), 21 (2097152, 2^43=8796093022208)
sip_round : U64, U64, U64, U64 -> (U64, U64, U64, U64)
sip_round = |v0, v1, v2, v3| {
    a0 = U64.plus_wrap(v0, v1)
    a1 = U64.bitwise_xor(rotl64(v1, 8192, 2251799813685248), a0)
    a0r = rotl64(a0, 4294967296, 4294967296)
    a2 = U64.plus_wrap(v2, v3)
    a3 = U64.bitwise_xor(rotl64(v3, 65536, 281474976710656), a2)

    b0 = U64.plus_wrap(a0r, a3)
    b3 = U64.bitwise_xor(rotl64(a3, 2097152, 8796093022208), b0)
    b2 = U64.plus_wrap(a2, a1)
    b1 = U64.bitwise_xor(rotl64(a1, 131072, 140737488355328), b2)
    b2r = rotl64(b2, 4294967296, 4294967296)
    (b0, b1, b2r, b3)
}

sip_rounds : I32, U64, U64, U64, U64 -> (U64, U64, U64, U64)
sip_rounds = |r, v0, v1, v2, v3|
    if r <= 0 {
        (v0, v1, v2, v3)
    } else {
        (n0, n1, n2, n3) = sip_round(v0, v1, v2, v3)
        sip_rounds(r - 1, n0, n1, n2, n3)
    }

# Absorb N synthetic 64-bit message blocks with SipHash-2-4
absorb : I32, I32, U64, U64, U64, U64, U64 -> U64
absorb = |i, n, m, v0, v1, v2, v3|
    if i >= n {
        # Finalization: v2 ^= 0xff, 4 SipRounds
        (f0, f1, f2, f3) = sip_rounds(4, v0, v1, U64.bitwise_xor(v2, 255), v3)
        U64.bitwise_xor(U64.bitwise_xor(f0, f1), U64.bitwise_xor(f2, f3))
    } else {
        m_next = U64.plus_wrap(U64.times_wrap(m, 6364136223846793005), 1442695040888963407)
        (a0, a1, a2, a3) = sip_rounds(2, v0, v1, v2, U64.bitwise_xor(v3, m_next))
        absorb(i + 1, n, m_next, U64.bitwise_xor(a0, m_next), a1, a2, a3)
    }

siphash24 : U64, U64, U64, I32 -> U64
siphash24 = |k0, k1, seed, blocks| {
    v0 = U64.bitwise_xor(8317987319222330741, k0)
    v1 = U64.bitwise_xor(7237128888997146477, k1)
    v2 = U64.bitwise_xor(7816392313619706465, k0)
    v3 = U64.bitwise_xor(8387220255154660723, k1)
    absorb(0, blocks, seed, v0, v1, v2, v3)
}

run_messages : I32, U64 -> I32
run_messages = |msg, acc|
    if msg >= 24 {
        U64.to_i32_wrap(acc % 16777213)
    } else {
        m_u = I32.to_u64_wrap(msg)
        k0 = U64.plus_wrap(12345678901234567, U64.times_wrap(m_u, 999983))
        k1 = U64.plus_wrap(98765432109876543, U64.times_wrap(m_u, 777767))
        d = siphash24(k0, k1, U64.plus_wrap(acc, m_u + 1), 16)
        run_messages(msg + 1, U64.bitwise_xor(U64.plus_wrap(acc, d), d // 65536))
    }

main! = || run_messages(0, 17)
