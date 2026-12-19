module main;

import sv32;
import tlb;
import mmu;

extern(C) @nogc nothrow:

__gshared Sv32Mmu g_mmu;

private ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

// Physical page allocator layout in 4MB RAM (pages 0..1023):
// Pages 1..3: Root L1 page tables for ASID 1, 2, 3
// Pages 4..9: L0 page tables (2 per ASID)
// Pages 16..255: Data/Code physical pages
// Pages 0..1023 also allow superpage alias testing within physical RAM bounds (PPN1 = 0 -> 0..4MB)
private void setupPageTables(Sv32Mmu* m) {
    // Common kernel global 4MB superpage at VA 0xC0000000 -> PA 0x00000000 (ppn1=0, ppn0=0)
    uint kernMegaPte = makeLeafPte(0u, PTE_V | PTE_R | PTE_W | PTE_X | PTE_G | PTE_A | PTE_D);
    // Misaligned superpage test entry at VA 0xD0000000 (ppn0=3 != 0)
    uint badMegaPte = makeLeafPte(3u, PTE_V | PTE_R | PTE_W | PTE_G | PTE_A | PTE_D);

    for (uint asid = 1; asid <= 3; asid++) {
        uint rootPpn = asid; // pages 1, 2, 3
        uint l0DataPpn = 2 + asid * 2; // pages 4, 6, 8
        uint l0ExecPpn = 3 + asid * 2; // pages 5, 7, 9

        // VA 0xC0000000 -> vpn1 = 768 (0x300): Global 4MB superpage
        m.writePte(rootPpn, 0x300u, kernMegaPte);
        // VA 0xD0000000 -> vpn1 = 832 (0x340): Misaligned 4MB superpage (must fault!)
        m.writePte(rootPpn, 0x340u, badMegaPte);

        // VA 0x00400000 -> vpn1 = 1: user code/exec L0 table
        m.writePte(rootPpn, 1u, makePtrPte(l0ExecPpn));
        // VA 0x10000000 -> vpn1 = 64: user data L0 table
        m.writePte(rootPpn, 64u, makePtrPte(l0DataPpn));

        // Map 16 code pages (X only, U=1, A=1) at 0x00400000..0x0040F000
        for (uint p = 0; p < 16; p++) {
            uint physPage = 16u + (asid - 1) * 64u + p;
            m.writePte(l0ExecPpn, p, makeLeafPte(physPage, PTE_V | PTE_X | PTE_U | PTE_A));
        }

        // Map 32 data pages (R/W, U=1, A=1, D=1 except page 0 starts with A=0, D=0 to test A/D faults!)
        for (uint p = 0; p < 32; p++) {
            uint physPage = 32u + (asid - 1) * 64u + p;
            uint ad = (p == 0) ? 0u : (PTE_A | PTE_D);
            m.writePte(l0DataPpn, p, makeLeafPte(physPage, PTE_V | PTE_R | PTE_W | PTE_U | ad));
        }
    }
}

private ulong verifyKat(Sv32Mmu* m) {
    uint pa;
    uint val;

    // 1) ASID 1 User mode: page 0 of 0x10000000 has A=0,D=0 -> Load must fault with PageFaultLoad!
    m.priv = PrivMode.User;
    m.satp = makeSatp(1u, 1u);
    m.mstatus = 0;
    FaultKind fk = m.load32(0x10000000u, val);
    if (fk != FaultKind.PageFaultLoad) return 0xDEAD0001UL;

    // OS page fault handler sets A=1 on page 0 PTE, retries Load -> succeeds, then Store faults on D=0!
    uint l0DataPpn = 4u;
    uint pte = m.readPte(l0DataPpn, 0u);
    m.writePte(l0DataPpn, 0u, pte | PTE_A);
    fk = m.load32(0x10000000u, val);
    if (fk != FaultKind.None) return 0xDEAD0002UL;

    fk = m.store32(0x10000000u, 0xCAFEBABEu);
    if (fk != FaultKind.PageFaultStore) return 0xDEAD0003UL;

    // Handler sets D=1 and executes sfence.vma for VA -> Store succeeds and readback matches!
    m.writePte(l0DataPpn, 0u, pte | PTE_A | PTE_D);
    m.tlb.sfenceVma(true, 0x10000000u, true, 1);
    fk = m.store32(0x10000000u, 0xCAFEBABEu);
    if (fk != FaultKind.None) return 0xDEAD0004UL;
    if (m.load32(0x10000000u, val) != FaultKind.None || val != 0xCAFEBABEu) return 0xDEAD0005UL;

    // 2) Execute-only page at 0x00400000: Fetch succeeds; Load fails without MXR, succeeds with MXR!
    if (m.translate(0x00400010u, AccessType.Fetch, pa) != FaultKind.None) return 0xDEAD0006UL;
    if (m.load32(0x00400010u, val) != FaultKind.PageFaultLoad) return 0xDEAD0007UL;
    m.mstatus = MSTATUS_MXR;
    if (m.load32(0x00400010u, val) != FaultKind.None) return 0xDEAD0008UL;
    m.mstatus = 0;

    // 3) Supervisor accessing User page: fails without SUM, succeeds with SUM
    m.priv = PrivMode.Supervisor;
    if (m.load32(0x10000000u, val) != FaultKind.PageFaultLoad) return 0xDEAD0009UL;
    m.mstatus = MSTATUS_SUM;
    if (m.load32(0x10000000u, val) != FaultKind.None || val != 0xCAFEBABEu) return 0xDEAD000AUL;
    m.mstatus = 0;

    // 4) Global 4MB superpage at 0xC0000000 + misaligned superpage at 0xD0000000
    if (m.translate(0xC0055124u, AccessType.Load, pa) != FaultKind.None || pa != 0x00055124u) {
        return 0xDEAD000BUL;
    }
    if (m.translate(0xD0000000u, AccessType.Load, pa) != FaultKind.PageFaultLoad) {
        return 0xDEAD000CUL;
    }

    // 5) ASID isolation + sfence.vma preserving global superpage
    // Page 1 of ASID 1 vs ASID 2 map to different physical pages!
    m.priv = PrivMode.User;
    m.satp = makeSatp(1u, 1u);
    if (m.store32(0x10001000u, 0x11112222u) != FaultKind.None) return 0xDEAD000DUL;
    m.satp = makeSatp(2u, 2u);
    if (m.store32(0x10001000u, 0x33334444u) != FaultKind.None) return 0xDEAD000EUL;
    m.satp = makeSatp(1u, 1u);
    if (m.load32(0x10001000u, val) != FaultKind.None || val != 0x11112222u) return 0xDEAD000FUL;

    // sfence ASID 1 only: ASID 1 misses next time, ASID 2 and Global superpage remain in TLB!
    ulong missesBefore = m.tlb.misses;
    m.tlb.sfenceVma(false, 0u, true, 1);
    m.satp = makeSatp(2u, 2u);
    if (m.load32(0x10001000u, val) != FaultKind.None || val != 0x33334444u) return 0xDEAD0010UL;
    if (m.tlb.misses != missesBefore) return 0xDEAD0011UL; // ASID 2 must still be a TLB hit!

    m.priv = PrivMode.Supervisor;
    if (m.translate(0xC0055124u, AccessType.Load, pa) != FaultKind.None) return 0xDEAD0012UL;
    if (m.tlb.misses != missesBefore) return 0xDEAD0013UL; // Global superpage must still be a TLB hit!

    return 0;
}

ulong benchmark() {
    g_mmu.reset();
    setupPageTables(&g_mmu);

    ulong err = verifyKat(&g_mmu);
    if (err != 0) return err;

    ulong h = 14695981039346656037UL;
    uint rng = 0x51A7F00Du;

    // Multi-process workload: 3 ASIDs executing working-set loads/stores/fetches,
    // superpage kernel calls, PLRU set conflicts (>4 pages mapping to same TLB set),
    // and periodic selective sfence.vma invalidations.
    for (uint step = 0; step < 3000; step++) {
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;

        uint asid = (rng % 3u) + 1u;
        g_mmu.satp = makeSatp(asid, asid);

        if ((rng & 15u) == 0u) {
            // Kernel syscall touching global 4MB superpage
            g_mmu.priv = PrivMode.Supervisor;
            uint kva = 0xC0000000u | ((rng >> 4) & 0x3EFFCu);
            uint pa;
            FaultKind fk = g_mmu.translate(kva, AccessType.Load, pa);
            if (fk != FaultKind.None) return 0xDEAD0100UL;
            h = fnv1a64(h, pa);
        } else if ((rng & 7u) == 1u) {
            // Instruction fetch from code pages 0..15
            g_mmu.priv = PrivMode.User;
            uint page = (rng >> 8) & 15u;
            uint fva = 0x00400000u | (page << 12) | (rng & 0xFFCu);
            uint pa;
            FaultKind fk = g_mmu.translate(fva, AccessType.Fetch, pa);
            if (fk != FaultKind.None) return 0xDEAD0101UL;
            h = fnv1a64(h, pa);
        } else {
            // User data store & load across 32 pages (pages p and p+16 collide in TLB sets -> PLRU evictions!)
            g_mmu.priv = PrivMode.User;
            uint page = (rng >> 10) & 31u;
            uint off = (rng >> 2) & 0xFFCu;
            uint dva = 0x10000000u | (page << 12) | off;
            uint payload = rng ^ (step * 2654435761u);
            FaultKind sfk = g_mmu.store32(dva, payload);
            if (sfk == FaultKind.PageFaultStore && page == 0u) {
                // OS A/D bit trap handler: set A+D in L0 PTE, flush VA in TLB, retry store
                uint l0DataPpn = 2u + asid * 2u;
                uint pte = g_mmu.readPte(l0DataPpn, 0u);
                g_mmu.writePte(l0DataPpn, 0u, pte | PTE_A | PTE_D);
                g_mmu.tlb.sfenceVma(true, dva, true, cast(ushort)asid);
                sfk = g_mmu.store32(dva, payload);
            }
            if (sfk != FaultKind.None) return 0xDEAD0102UL;
            uint got = 0;
            if (g_mmu.load32(dva, got) != FaultKind.None || got != payload) return 0xDEAD0103UL;
            h = fnv1a64(h, got);
        }

        if ((step % 500u) == 499u) {
            // Selective VA+ASID sfence or ASID-wide flush
            if ((step & 1u) == 1u) {
                g_mmu.tlb.sfenceVma(true, 0x10000000u | ((step & 15u) << 12), true, cast(ushort)asid);
            } else {
                g_mmu.tlb.sfenceVma(false, 0u, true, cast(ushort)asid);
            }
        }
    }

    h = fnv1a64(h, g_mmu.translations);
    h = fnv1a64(h, g_mmu.ptwWalks);
    h = fnv1a64(h, g_mmu.tlb.hits);
    h = fnv1a64(h, g_mmu.tlb.misses);
    h = fnv1a64(h, g_mmu.tlb.flushes);
    h = fnv1a64(h, g_mmu.superpageHits);
    h = fnv1a64(h, g_mmu.adFaults);
    h = fnv1a64(h, g_mmu.permFaults);
    h = fnv1a64(h, g_mmu.invalidPteFaults);
    return h;
}
