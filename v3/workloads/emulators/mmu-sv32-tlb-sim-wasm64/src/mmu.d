module mmu;

import sv32;
import tlb;

extern(C) @nogc nothrow void* memset(void* dst, int c, size_t n);

extern(C) @nogc nothrow:

enum uint PHYS_PAGES = 1024; // 4MB simulated physical RAM
enum uint PHYS_RAM_BYTES = PHYS_PAGES * PAGE_SIZE;

struct Sv32Mmu {
    @nogc nothrow:
    ubyte[PHYS_RAM_BYTES] ram;
    Sv32Tlb tlb;

    uint satp;
    uint mstatus;
    PrivMode priv;

    // Telemetry
    ulong translations;
    ulong ptwWalks;
    ulong superpageHits;
    ulong adFaults;
    ulong permFaults;
    ulong invalidPteFaults;
    ulong lastFaultVa;
    FaultKind lastFaultKind;

    void reset() {
        memset(ram.ptr, 0, PHYS_RAM_BYTES);
        tlb.reset();
        satp = 0;
        mstatus = 0;
        priv = PrivMode.Machine;
        translations = 0;
        ptwWalks = 0;
        superpageHits = 0;
        adFaults = 0;
        permFaults = 0;
        invalidPteFaults = 0;
        lastFaultVa = 0;
        lastFaultKind = FaultKind.None;
    }

    uint readPhys32(uint paddr) {
        if (paddr + 4 > PHYS_RAM_BYTES) return 0;
        return cast(uint)ram[paddr] |
               (cast(uint)ram[paddr + 1] << 8) |
               (cast(uint)ram[paddr + 2] << 16) |
               (cast(uint)ram[paddr + 3] << 24);
    }

    void writePhys32(uint paddr, uint val) {
        if (paddr + 4 > PHYS_RAM_BYTES) return;
        ram[paddr]     = cast(ubyte)(val & 0xFFu);
        ram[paddr + 1] = cast(ubyte)((val >> 8) & 0xFFu);
        ram[paddr + 2] = cast(ubyte)((val >> 16) & 0xFFu);
        ram[paddr + 3] = cast(ubyte)((val >> 24) & 0xFFu);
    }

    void writePte(uint ptPpn, uint index, uint pte) {
        uint addr = (ptPpn << PAGE_SHIFT) + (index & 0x3FFu) * 4u;
        writePhys32(addr, pte);
    }

    uint readPte(uint ptPpn, uint index) {
        uint addr = (ptPpn << PAGE_SHIFT) + (index & 0x3FFu) * 4u;
        return readPhys32(addr);
    }

    FaultKind translate(uint va, AccessType acc, out uint outPaddr) {
        translations++;
        if (priv == PrivMode.Machine || !satpEnabled(satp)) {
            outPaddr = va;
            return FaultKind.None;
        }

        uint asid = satpAsid(satp);
        TlbEntry entry;
        if (tlb.lookup(va, asid, entry)) {
            uint synthPte = (entry.ppn << 10) | entry.permFlags | PTE_V;
            if (!checkPtePermissions(synthPte, acc, priv, mstatus)) {
                return classifyFault(synthPte, acc);
            }
            if (entry.isMega != 0) {
                superpageHits++;
                outPaddr = ((entry.ppn >> 10) << MEGA_SHIFT) | (va & 0x3FFFFFu);
            } else {
                outPaddr = (entry.ppn << PAGE_SHIFT) | vaOffset(va);
            }
            return FaultKind.None;
        }

        // Hardware 2-level Sv32 Page Table Walk
        ptwWalks++;
        uint rootPpn = satpPpn(satp);
        uint l1Addr = (rootPpn << PAGE_SHIFT) + vaVpn1(va) * 4u;
        if (l1Addr + 4 > PHYS_RAM_BYTES) {
            lastFaultVa = va;
            lastFaultKind = FaultKind.AccessFault;
            return FaultKind.AccessFault;
        }

        uint pte1 = readPhys32(l1Addr);
        if ((pte1 & PTE_V) == 0 || ((pte1 & PTE_R) == 0 && (pte1 & PTE_W) != 0)) {
            invalidPteFaults++;
            return recordFault(va, pageFaultFor(acc));
        }

        bool isLeaf1 = ((pte1 & PTE_R) != 0) || ((pte1 & PTE_X) != 0);
        if (isLeaf1) {
            // Level 1 leaf = 4MB Superpage! Must have ppn[0] == 0
            if (ptePpn0(pte1) != 0) {
                invalidPteFaults++;
                return recordFault(va, pageFaultFor(acc));
            }
            if (!checkPtePermissions(pte1, acc, priv, mstatus)) {
                return classifyAndRecord(va, pte1, acc);
            }
            uint ppn = ptePpn(pte1);
            tlb.insert(va, asid, ppn, cast(ubyte)(pte1 & 0xFFu), true);
            superpageHits++;
            outPaddr = (ptePpn1(pte1) << MEGA_SHIFT) | (va & 0x3FFFFFu);
            return FaultKind.None;
        }

        // Non-leaf pointer PTE: Sv32 requires D=A=U=0 on non-leaf (or at least valid pointer)
        uint l0Ppn = ptePpn(pte1);
        uint l0Addr = (l0Ppn << PAGE_SHIFT) + vaVpn0(va) * 4u;
        if (l0Addr + 4 > PHYS_RAM_BYTES) {
            lastFaultVa = va;
            lastFaultKind = FaultKind.AccessFault;
            return FaultKind.AccessFault;
        }

        uint pte0 = readPhys32(l0Addr);
        if ((pte0 & PTE_V) == 0 || ((pte0 & PTE_R) == 0 && (pte0 & PTE_W) != 0)) {
            invalidPteFaults++;
            return recordFault(va, pageFaultFor(acc));
        }
        bool isLeaf0 = ((pte0 & PTE_R) != 0) || ((pte0 & PTE_X) != 0);
        if (!isLeaf0) {
            // Level 0 cannot be a non-leaf pointer in Sv32!
            invalidPteFaults++;
            return recordFault(va, pageFaultFor(acc));
        }

        if (!checkPtePermissions(pte0, acc, priv, mstatus)) {
            return classifyAndRecord(va, pte0, acc);
        }

        uint ppn0 = ptePpn(pte0);
        tlb.insert(va, asid, ppn0, cast(ubyte)(pte0 & 0xFFu), false);
        outPaddr = (ppn0 << PAGE_SHIFT) | vaOffset(va);
        return FaultKind.None;
    }

    private FaultKind classifyFault(uint pte, AccessType acc) {
        if ((pte & PTE_A) == 0 || (acc == AccessType.Store && (pte & PTE_D) == 0)) {
            adFaults++;
        } else {
            permFaults++;
        }
        return pageFaultFor(acc);
    }

    private FaultKind classifyAndRecord(uint va, uint pte, AccessType acc) {
        FaultKind fk = classifyFault(pte, acc);
        return recordFault(va, fk);
    }

    private FaultKind recordFault(uint va, FaultKind fk) {
        lastFaultVa = va;
        lastFaultKind = fk;
        return fk;
    }

    FaultKind load32(uint va, out uint val) {
        uint pa;
        FaultKind fk = translate(va, AccessType.Load, pa);
        if (fk != FaultKind.None) return fk;
        if (pa + 4 > PHYS_RAM_BYTES) return FaultKind.AccessFault;
        val = readPhys32(pa);
        return FaultKind.None;
    }

    FaultKind store32(uint va, uint val) {
        uint pa;
        FaultKind fk = translate(va, AccessType.Store, pa);
        if (fk != FaultKind.None) return fk;
        if (pa + 4 > PHYS_RAM_BYTES) return FaultKind.AccessFault;
        writePhys32(pa, val);
        return FaultKind.None;
    }
}
