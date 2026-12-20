module main;

import forth;

extern(C) @nogc nothrow:

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

private ulong hash_forth_state(ulong h) {
    h = fnv1a64_u64(h, cast(ulong)g_vm.dsp);
    for (uint i = 0; i < g_vm.dsp; i++) {
        h = fnv1a64_u64(h, cast(ulong)cast(long)g_vm.ds[i]);
    }
    h = fnv1a64_u64(h, cast(ulong)g_vm.out_len);
    for (uint i = 0; i < g_vm.out_len; i++) {
        h ^= cast(ulong)g_vm.out_buf[i];
        h *= 1099511628211UL;
    }
    h = fnv1a64_u64(h, cast(ulong)g_vm.here);
    return h;
}

ulong benchmark() {
    ulong acc = 14695981039346656037UL;

    // 1. Core stack primitives, DO..LOOP, nested I/J, BEGIN..WHILE..REPEAT, RECURSE
    forth_init();
    if (!forth_eval(
        "10 20 30 ROT SWAP DUP + >R - R> + " ~
        ": SQ DUP * ; " ~
        ": SUMSQ 0 SWAP 1+ 1 DO I SQ + LOOP ; " ~
        ": MATSUM 0 10 1 DO 10 1 DO I J * + LOOP LOOP ; " ~
        ": GCD BEGIN DUP 0= 0= WHILE SWAP OVER MOD REPEAT DROP ; " ~
        ": FIB 0 1 ROT 0 DO OVER + SWAP LOOP DROP ; " ~
        ": FACT DUP 1 > IF DUP 1- RECURSE * ELSE DROP 1 THEN ; " ~
        "10 SUMSQ MATSUM 1071 462 GCD 20 FIB 8 FACT"
    )) return 0xDEAD0001UL;

    if (g_vm.dsp != 6) return 0xDEAD0002UL;
    if (g_vm.ds[0] != 70 || g_vm.ds[1] != 385 || g_vm.ds[2] != 2025 ||
        g_vm.ds[3] != 21 || g_vm.ds[4] != 6765 || g_vm.ds[5] != 40320) {
        return 0xDEAD0003UL;
    }
    acc = hash_forth_state(acc);

    // 2. Sieve of Eratosthenes + +LOOP + EXECUTE indirect word vector + EMIT
    forth_init();
    if (!forth_eval(
        "200 CONSTANT LIMIT " ~
        "VARIABLE FLAGS LIMIT ALLOT " ~
        ": CLEAR FLAGS LIMIT 0 DO 1 OVER I + ! LOOP DROP ; " ~
        ": SIEVE CLEAR 0 LIMIT 2 DO " ~
        "  FLAGS I + @ IF " ~
        "    1+ " ~
        "    I DUP + LIMIT < IF " ~
        "      LIMIT I DUP + DO 0 FLAGS I + ! J +LOOP " ~
        "    THEN " ~
        "  THEN " ~
        "LOOP ; " ~
        ": POWMOD 1 SWAP 0 DO OVER * 10007 MOD LOOP SWAP DROP ; " ~
        ": HASHSTEP 131 * 17 XOR 65535 AND ; " ~
        "' HASHSTEP CONSTANT HXT " ~
        ": RUNHASH 0 32 0 DO I + HXT EXECUTE LOOP ; " ~
        ": TAG 65 EMIT 66 EMIT 67 EMIT ; " ~
        "SIEVE 3 12 POWMOD RUNHASH TAG"
    )) return 0xDEAD0010UL;

    if (g_vm.dsp != 3 || g_vm.ds[0] != 46 || g_vm.out_len != 3) return 0xDEAD0011UL;
    acc = hash_forth_state(acc);

    // 3. Multi-round deterministic Forth colon program evaluation
    for (int round = 1; round <= 6; round++) {
        forth_init();
        g_vm.ds[g_vm.dsp++] = 20 + round * 3;
        g_vm.ds[g_vm.dsp++] = 100 + round * 17;
        g_vm.ds[g_vm.dsp++] = 40 + round * 7;
        if (!forth_eval(
            ": ACCUM >R 0 SWAP 0 DO I 7 * 3 + + R@ XOR LOOP R> DROP ; " ~
            ": MIX 31 * 17 + 65521 MOD ; " ~
            ": KERNEL SWAP ACCUM MIX SWAP 1+ 1 DO I DUP * + 65521 MOD LOOP ; " ~
            "KERNEL"
        )) return 0xDEAD0020UL + cast(ulong)round;
        acc = hash_forth_state(acc);
    }

    return acc;
}
