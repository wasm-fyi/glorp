#pragma once

#include "cpu.hpp"

namespace x64 {

enum AccessType : uint32_t {
    ACCESS_READ  = 1u,
    ACCESS_WRITE = 2u,
    ACCESS_EXEC  = 4u
};

void mmu_init(Cpu& cpu, uint8_t* phys_mem);
void mmu_flush_tlb(Cpu& cpu);
void mmu_invlpg(Cpu& cpu, uint64_t va);
uint64_t mmu_alloc_frame(Cpu& cpu);
void mmu_map_page(Cpu& cpu, uint64_t va, uint64_t pa, uint64_t flags);

// Translate 48-bit canonical VA -> PA via 4-way Relaxed-SIMD TLB + 4-level PML4 walk
bool mmu_translate(Cpu& cpu, uint64_t va, AccessType access, uint32_t& out_pa);

// Virtual memory accessors (handle unaligned + cross-4KiB-page-boundary accesses!)
bool vmem_read8(Cpu& cpu, uint64_t va, uint8_t& out, AccessType acc = ACCESS_READ);
bool vmem_read16(Cpu& cpu, uint64_t va, uint16_t& out);
bool vmem_read32(Cpu& cpu, uint64_t va, uint32_t& out);
bool vmem_read64(Cpu& cpu, uint64_t va, uint64_t& out);

bool vmem_write8(Cpu& cpu, uint64_t va, uint8_t val);
bool vmem_write16(Cpu& cpu, uint64_t va, uint16_t val);
bool vmem_write32(Cpu& cpu, uint64_t va, uint32_t val);
bool vmem_write64(Cpu& cpu, uint64_t va, uint64_t val);

} // namespace x64
