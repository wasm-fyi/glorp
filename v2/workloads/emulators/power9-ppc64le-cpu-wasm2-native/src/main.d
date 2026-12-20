module main;

import ppc_state;
import ppc_exec;
import ppc_asm;

@nogc nothrow:

/// Independent host-side IEEE CRC-32 check for Program 1 verification.
uint hostCrc32(const(ubyte)* data, size_t len) {
    uint crc = 0xFFFF_FFFFu;
    for (size_t i = 0; i < len; i++) {
        crc ^= cast(uint) data[i];
        for (int b = 0; b < 8; b++) {
            if ((crc & 1u) != 0u) crc = (crc >> 1) ^ 0xEDB8_8320u;
            else crc >>= 1;
        }
    }
    return crc ^ 0xFFFF_FFFFu;
}

extern (C) @nogc nothrow ulong benchmark() {
    // Reset freestanding wasm64 heap for strict double-invocation idempotency
    glorp_heap_reset();

    ubyte* ram = cast(ubyte*) glorp_malloc(GUEST_RAM_SIZE);
    if (ram is null) return 0xDEAD_0000_0000_0001UL;

    PpcState st;
    st.initWithRam(ram, GUEST_RAM_SIZE);

    // Assemble all 3 cleanroom ppc64le guest programs into guest RAM
    assembleProgram1(&st);
    assembleProgram2(&st);
    assembleProgram3(&st);

    ulong digest = 0xcbf29ce484222325UL;

    // -----------------------------------------------------------------
    // Run Program 1: Bitfield Packer + Base64 Codec + IEEE CRC-32
    // -----------------------------------------------------------------
    st.resetRegs();
    runProgram(st, ADDR_PROG1);
    if (!st.halted || st.haltCode != HALT_OK || st.gpr[3] != 1UL) {
        return 0xDEAD_0001_0000_0000UL | cast(ulong) st.haltCode;
    }
    ulong guestCrc = st.readU64(P1_SUMMARY);
    uint expectedCrc = hostCrc32(ram + P1_B64_OUT, 128);
    if (guestCrc != cast(ulong) expectedCrc) {
        return 0xDEAD_0001_0000_0100UL;
    }
    digest = fnvMix(digest, guestCrc);
    digest = fnvMix(digest, st.readU64(P1_SUMMARY + 8));
    digest = fnvMix(digest, st.readU64(P1_SUMMARY + 16));
    digest = fnvMix(digest, st.readU64(P1_SUMMARY + 24));
    digest = fnvMix(digest, st.readU64(P1_SUMMARY + 32));
    digest = fnvMix(digest, st.insnCount);
    digest = fnvMix(digest, st.cr);
    digest = fnvMix(digest, st.xer);

    // -----------------------------------------------------------------
    // Run Program 2: Recursive QuickSort + Binary Search
    // -----------------------------------------------------------------
    st.resetRegs();
    runProgram(st, ADDR_PROG2);
    if (!st.halted || st.haltCode != HALT_OK || st.gpr[3] != 1UL) {
        return 0xDEAD_0002_0000_0000UL | cast(ulong) st.haltCode;
    }
    // Host-side sanity verify sorted order of all 256 signed 64-bit elements
    for (uint i = 0; i < 255u; i++) {
        long a = cast(long) st.readU64(P2_ARRAY_BASE + i * 8u);
        long b = cast(long) st.readU64(P2_ARRAY_BASE + (i + 1u) * 8u);
        if (a > b) return 0xDEAD_0002_0000_0200UL;
    }
    digest = fnvMix(digest, st.readU64(P2_SUMMARY));
    digest = fnvMix(digest, st.readU64(P2_SUMMARY + 8));
    digest = fnvMix(digest, st.readU64(P2_SUMMARY + 16));
    digest = fnvMix(digest, st.insnCount);
    digest = fnvMix(digest, st.cr);

    // -----------------------------------------------------------------
    // Run Program 3: Vectorized Dot-Product + 16-Tap FIR Filter (VSX/VMX)
    // -----------------------------------------------------------------
    st.resetRegs();
    runProgram(st, ADDR_PROG3);
    if (!st.halted || st.haltCode != HALT_OK || st.gpr[3] != 1UL) {
        return 0xDEAD_0003_0000_0000UL | cast(ulong) st.haltCode;
    }
    // Independently compute 256-element 32-bit dot product on host and compare
    uint hostDot = 0;
    for (uint i = 0; i < 256u; i++) {
        hostDot += st.readU32(P3_SIG_BASE + i * 4u) * st.readU32(P3_WGT_BASE + i * 4u);
    }
    uint guestDot = st.readU32(P3_SUMMARY);
    if (guestDot != hostDot || st.readU64(P3_SUMMARY + 40) != 8UL) {
        return 0xDEAD_0003_0000_0300UL;
    }
    digest = fnvMix(digest, guestDot);
    digest = fnvMix(digest, st.readU64(P3_SUMMARY + 16));
    digest = fnvMix(digest, st.readU64(P3_SUMMARY + 24));
    digest = fnvMix(digest, st.insnCount);
    digest = fnvMix(digest, st.ctr);

    // Hash full guest RAM and architectural state with vendored XXH64
    ulong ramHash = XXH64(ram, GUEST_RAM_SIZE, 0x517cc1b727220a95UL);
    ulong gprHash = XXH64(st.gpr.ptr, st.gpr.sizeof, ramHash);
    ulong vsrHash = XXH64(st.vsr.ptr, st.vsr.sizeof, gprHash);

    digest = fnvMix(digest, ramHash);
    digest = fnvMix(digest, vsrHash);
    digest = fnvMix(digest, size_t.sizeof); // 8 under Wasm 3.0 memory64
    return digest;
}
