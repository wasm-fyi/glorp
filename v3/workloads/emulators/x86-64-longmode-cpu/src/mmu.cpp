#include "mmu.hpp"
#include <string.h>

namespace x64 {

static inline uint64_t phys_load64(const Cpu& cpu, uint32_t pa) {
    uint64_t v = 0;
    memcpy(&v, cpu.phys_mem + (pa & (PHYS_MEM_SIZE - 8u)), 8);
    return v;
}

static inline void phys_store64(Cpu& cpu, uint32_t pa, uint64_t v) {
    memcpy(cpu.phys_mem + (pa & (PHYS_MEM_SIZE - 8u)), &v, 8);
}

void mmu_flush_tlb(Cpu& cpu) {
    memset(cpu.tlb, 0, sizeof(cpu.tlb));
}

void mmu_invlpg(Cpu& cpu, uint64_t va) {
    uint64_t vpn = (va >> 12) & 0x000FFFFFFFFFULL;
    uint32_t set_idx = (uint32_t)(vpn & (TLB_SETS - 1u));
    uint32_t lo = (uint32_t)vpn;
    uint32_t hi = (uint32_t)(vpn >> 32) | 0x80000000u;
    TlbSet& s = cpu.tlb[set_idx];
    for (uint32_t w = 0; w < TLB_WAYS; w++) {
        if (s.vpn_lo[w] == lo && s.vpn_hi[w] == hi) {
            s.vpn_hi[w] = 0;
        }
    }
}

uint64_t mmu_alloc_frame(Cpu& cpu) {
    if (cpu.next_free_frame >= PHYS_MEM_PAGES) {
        return 0;
    }
    uint32_t pa = cpu.next_free_frame * PAGE_SIZE;
    cpu.next_free_frame++;
    memset(cpu.phys_mem + pa, 0, PAGE_SIZE);
    return (uint64_t)pa;
}

void mmu_init(Cpu& cpu, uint8_t* phys_mem) {
    memset(&cpu, 0, sizeof(Cpu));
    cpu.phys_mem = phys_mem;
    memset(phys_mem, 0, PHYS_MEM_SIZE);
    cpu.next_free_frame = 1; // Reserve frame 0 as null guard page
    cpu.cr3 = mmu_alloc_frame(cpu); // Allocate root PML4 table
    cpu.cr0 = 0x80050033ULL; // PE | MP | ET | NE | WP | AM | PG
    cpu.cr4 = 0x00000620ULL; // PAE | OSFXSR | OSXMMEXCPT
    cpu.efer = 0x00000D01ULL; // SCE | LME | LMA | NXE
    cpu.rflags = 0x00000002ULL;
}

// Construct authentic 4-level x86-64 page table entries (PML4 -> PDPT -> PD -> PT)
void mmu_map_page(Cpu& cpu, uint64_t va, uint64_t pa, uint64_t flags) {
    const uint32_t idx4 = (uint32_t)((va >> 39) & 0x1FFu);
    const uint32_t idx3 = (uint32_t)((va >> 30) & 0x1FFu);
    const uint32_t idx2 = (uint32_t)((va >> 21) & 0x1FFu);
    const uint32_t idx1 = (uint32_t)((va >> 12) & 0x1FFu);

    uint32_t pml4_pa = (uint32_t)(cpu.cr3 & PTE_ADDR_MASK);
    uint64_t pml4e = phys_load64(cpu, pml4_pa + idx4 * 8u);
    if (!(pml4e & PTE_P)) {
        uint64_t pdpt = mmu_alloc_frame(cpu);
        pml4e = (pdpt & PTE_ADDR_MASK) | PTE_P | PTE_RW | PTE_US;
        phys_store64(cpu, pml4_pa + idx4 * 8u, pml4e);
    }

    uint32_t pdpt_pa = (uint32_t)(pml4e & PTE_ADDR_MASK);
    uint64_t pdpte = phys_load64(cpu, pdpt_pa + idx3 * 8u);
    if (!(pdpte & PTE_P)) {
        uint64_t pd = mmu_alloc_frame(cpu);
        pdpte = (pd & PTE_ADDR_MASK) | PTE_P | PTE_RW | PTE_US;
        phys_store64(cpu, pdpt_pa + idx3 * 8u, pdpte);
    }

    uint32_t pd_pa = (uint32_t)(pdpte & PTE_ADDR_MASK);
    uint64_t pde = phys_load64(cpu, pd_pa + idx2 * 8u);
    if (!(pde & PTE_P)) {
        uint64_t pt = mmu_alloc_frame(cpu);
        pde = (pt & PTE_ADDR_MASK) | PTE_P | PTE_RW | PTE_US;
        phys_store64(cpu, pd_pa + idx2 * 8u, pde);
    }

    uint32_t pt_pa = (uint32_t)(pde & PTE_ADDR_MASK);
    uint64_t pte = (pa & PTE_ADDR_MASK) | (flags | PTE_P);
    phys_store64(cpu, pt_pa + idx1 * 8u, pte);
    mmu_invlpg(cpu, va);
}

static inline bool is_canonical_va(uint64_t va) {
    uint64_t top = va >> 47;
    return (top == 0ULL || top == 0x1FFFFULL);
}

static inline void raise_fault(Cpu& cpu, uint32_t vec, uint32_t err, uint64_t addr) {
    cpu.fault_pending = true;
    cpu.fault_vector = vec;
    cpu.fault_error = err;
    if (vec == VEC_PF) {
        cpu.cr2 = addr;
    }
}

bool mmu_translate(Cpu& cpu, uint64_t va, AccessType access, uint32_t& out_pa) {
    if (!is_canonical_va(va)) {
        raise_fault(cpu, VEC_GP, 0, va);
        return false;
    }

    const uint64_t vpn = (va >> 12) & 0x000FFFFFFFFFULL;
    const uint32_t set_idx = (uint32_t)(vpn & (TLB_SETS - 1u));
    const uint32_t tag_lo = (uint32_t)vpn;
    const uint32_t tag_hi = (uint32_t)(vpn >> 32) | 0x80000000u;

    // 4-way parallel TLB tag match using Wasm 3.0 Relaxed SIMD laneselect
    TlbSet& set = cpu.tlb[set_idx];
    const v128_t v_lo = wasm_v128_load(set.vpn_lo);
    const v128_t v_hi = wasm_v128_load(set.vpn_hi);
    const v128_t match = wasm_v128_and(
        wasm_i32x4_eq(v_lo, wasm_i32x4_splat((int32_t)tag_lo)),
        wasm_i32x4_eq(v_hi, wasm_i32x4_splat((int32_t)tag_hi))
    );
    const int mask = wasm_i32x4_bitmask(match);
    if (mask != 0) {
        const v128_t v_pfn = wasm_v128_load(set.pfn);
        const v128_t v_perms = wasm_v128_load(set.perms);
        const v128_t zero = wasm_i32x4_splat(0);
        const v128_t sel_pfn = wasm_i32x4_relaxed_laneselect(v_pfn, zero, match);
        const v128_t sel_perms = wasm_i32x4_relaxed_laneselect(v_perms, zero, match);
        // Exactly one way matches (invariant maintained by invlpg/insert)
        uint32_t pfn = (uint32_t)(
            wasm_i32x4_extract_lane(sel_pfn, 0) |
            wasm_i32x4_extract_lane(sel_pfn, 1) |
            wasm_i32x4_extract_lane(sel_pfn, 2) |
            wasm_i32x4_extract_lane(sel_pfn, 3)
        );
        uint32_t perms = (uint32_t)(
            wasm_i32x4_extract_lane(sel_perms, 0) |
            wasm_i32x4_extract_lane(sel_perms, 1) |
            wasm_i32x4_extract_lane(sel_perms, 2) |
            wasm_i32x4_extract_lane(sel_perms, 3)
        );
        if ((perms & (uint32_t)access) == (uint32_t)access) {
            cpu.tlb_hits++;
            out_pa = pfn | (uint32_t)(va & 0xFFFu);
            return true;
        }
    }

    // TLB miss: Perform full 4-level x86-64 Page Table Walk (PML4 -> PDPT -> PD -> PT)
    cpu.tlb_misses++;
    cpu.page_walks++;

    uint32_t err_base = (access == ACCESS_WRITE ? 2u : 0u) | (access == ACCESS_EXEC ? 16u : 0u);

    // Level 4: PML4
    const uint32_t idx4 = (uint32_t)((va >> 39) & 0x1FFu);
    const uint32_t pml4e_pa = (uint32_t)(cpu.cr3 & PTE_ADDR_MASK) + idx4 * 8u;
    uint64_t pml4e = phys_load64(cpu, pml4e_pa);
    if (!(pml4e & PTE_P)) {
        raise_fault(cpu, VEC_PF, err_base, va);
        return false;
    }

    // Level 3: PDPT
    const uint32_t idx3 = (uint32_t)((va >> 30) & 0x1FFu);
    const uint32_t pdpte_pa = (uint32_t)(pml4e & PTE_ADDR_MASK) + idx3 * 8u;
    uint64_t pdpte = phys_load64(cpu, pdpte_pa);
    if (!(pdpte & PTE_P)) {
        raise_fault(cpu, VEC_PF, err_base, va);
        return false;
    }

    // Level 2: PD
    const uint32_t idx2 = (uint32_t)((va >> 21) & 0x1FFu);
    const uint32_t pde_pa = (uint32_t)(pdpte & PTE_ADDR_MASK) + idx2 * 8u;
    uint64_t pde = phys_load64(cpu, pde_pa);
    if (!(pde & PTE_P)) {
        raise_fault(cpu, VEC_PF, err_base, va);
        return false;
    }

    // Level 1: PT (4 KiB page)
    const uint32_t idx1 = (uint32_t)((va >> 12) & 0x1FFu);
    const uint32_t pte_pa = (uint32_t)(pde & PTE_ADDR_MASK) + idx1 * 8u;
    uint64_t pte = phys_load64(cpu, pte_pa);
    if (!(pte & PTE_P)) {
        raise_fault(cpu, VEC_PF, err_base, va);
        return false;
    }

    // Permission checks
    bool writable = ((pml4e & pdpte & pde & pte) & PTE_RW) != 0;
    bool no_exec = ((pml4e | pdpte | pde | pte) & PTE_NX) != 0;
    if (access == ACCESS_WRITE && !writable) {
        raise_fault(cpu, VEC_PF, err_base | 1u, va);
        return false;
    }
    if (access == ACCESS_EXEC && no_exec) {
        raise_fault(cpu, VEC_PF, err_base | 1u, va);
        return false;
    }

    // Update Accessed and Dirty bits in guest PTE
    uint64_t new_pte = pte | PTE_A | (access == ACCESS_WRITE ? PTE_D : 0ULL);
    if (new_pte != pte) {
        phys_store64(cpu, pte_pa, new_pte);
    }

    uint32_t pfn = (uint32_t)(pte & PTE_ADDR_MASK);
    uint32_t perms = ACCESS_READ | (writable ? ACCESS_WRITE : 0u) | (!no_exec ? ACCESS_EXEC : 0u);

    // Insert into 4-way TLB (invalidate any stale duplicate first)
    mmu_invlpg(cpu, va);
    uint32_t way = set.next_victim & (TLB_WAYS - 1u);
    set.next_victim = (uint8_t)((way + 1u) & (TLB_WAYS - 1u));
    set.vpn_lo[way] = tag_lo;
    set.vpn_hi[way] = tag_hi;
    set.pfn[way] = pfn;
    set.perms[way] = perms;

    out_pa = pfn | (uint32_t)(va & 0xFFFu);
    return true;
}

bool vmem_read8(Cpu& cpu, uint64_t va, uint8_t& out, AccessType acc) {
    uint32_t pa = 0;
    if (!mmu_translate(cpu, va, acc, pa)) return false;
    out = cpu.phys_mem[pa & (PHYS_MEM_SIZE - 1u)];
    return true;
}

bool vmem_read16(Cpu& cpu, uint64_t va, uint16_t& out) {
    if ((va & 0xFFFu) <= PAGE_SIZE - 2u) {
        uint32_t pa = 0;
        if (!mmu_translate(cpu, va, ACCESS_READ, pa)) return false;
        memcpy(&out, cpu.phys_mem + (pa & (PHYS_MEM_SIZE - 1u)), 2);
        return true;
    }
    uint8_t b0 = 0, b1 = 0;
    if (!vmem_read8(cpu, va, b0) || !vmem_read8(cpu, va + 1, b1)) return false;
    out = (uint16_t)b0 | ((uint16_t)b1 << 8);
    return true;
}

bool vmem_read32(Cpu& cpu, uint64_t va, uint32_t& out) {
    if ((va & 0xFFFu) <= PAGE_SIZE - 4u) {
        uint32_t pa = 0;
        if (!mmu_translate(cpu, va, ACCESS_READ, pa)) return false;
        memcpy(&out, cpu.phys_mem + (pa & (PHYS_MEM_SIZE - 1u)), 4);
        return true;
    }
    uint8_t b[4];
    for (uint32_t i = 0; i < 4; i++) {
        if (!vmem_read8(cpu, va + i, b[i])) return false;
    }
    memcpy(&out, b, 4);
    return true;
}

bool vmem_read64(Cpu& cpu, uint64_t va, uint64_t& out) {
    if ((va & 0xFFFu) <= PAGE_SIZE - 8u) {
        uint32_t pa = 0;
        if (!mmu_translate(cpu, va, ACCESS_READ, pa)) return false;
        memcpy(&out, cpu.phys_mem + (pa & (PHYS_MEM_SIZE - 1u)), 8);
        return true;
    }
    uint8_t b[8];
    for (uint32_t i = 0; i < 8; i++) {
        if (!vmem_read8(cpu, va + i, b[i])) return false;
    }
    memcpy(&out, b, 8);
    return true;
}

bool vmem_write8(Cpu& cpu, uint64_t va, uint8_t val) {
    uint32_t pa = 0;
    if (!mmu_translate(cpu, va, ACCESS_WRITE, pa)) return false;
    cpu.phys_mem[pa & (PHYS_MEM_SIZE - 1u)] = val;
    return true;
}

bool vmem_write16(Cpu& cpu, uint64_t va, uint16_t val) {
    if ((va & 0xFFFu) <= PAGE_SIZE - 2u) {
        uint32_t pa = 0;
        if (!mmu_translate(cpu, va, ACCESS_WRITE, pa)) return false;
        memcpy(cpu.phys_mem + (pa & (PHYS_MEM_SIZE - 1u)), &val, 2);
        return true;
    }
    return vmem_write8(cpu, va, (uint8_t)val) && vmem_write8(cpu, va + 1, (uint8_t)(val >> 8));
}

bool vmem_write32(Cpu& cpu, uint64_t va, uint32_t val) {
    if ((va & 0xFFFu) <= PAGE_SIZE - 4u) {
        uint32_t pa = 0;
        if (!mmu_translate(cpu, va, ACCESS_WRITE, pa)) return false;
        memcpy(cpu.phys_mem + (pa & (PHYS_MEM_SIZE - 1u)), &val, 4);
        return true;
    }
    uint8_t b[4];
    memcpy(b, &val, 4);
    for (uint32_t i = 0; i < 4; i++) {
        if (!vmem_write8(cpu, va + i, b[i])) return false;
    }
    return true;
}

bool vmem_write64(Cpu& cpu, uint64_t va, uint64_t val) {
    if ((va & 0xFFFu) <= PAGE_SIZE - 8u) {
        uint32_t pa = 0;
        if (!mmu_translate(cpu, va, ACCESS_WRITE, pa)) return false;
        memcpy(cpu.phys_mem + (pa & (PHYS_MEM_SIZE - 1u)), &val, 8);
        return true;
    }
    uint8_t b[8];
    memcpy(b, &val, 8);
    for (uint32_t i = 0; i < 8; i++) {
        if (!vmem_write8(cpu, va + i, b[i])) return false;
    }
    return true;
}

} // namespace x64
