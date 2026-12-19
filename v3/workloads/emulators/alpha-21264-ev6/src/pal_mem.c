#include "alpha.h"

static void swap_pal_shadows(AlphaEv6Cpu *cpu) {
    for (uint32_t i = 0; i < 4u; i++) {
        uint64_t tmp = cpu->r[4u + i];
        cpu->r[4u + i] = cpu->pal_shadow[i];
        cpu->pal_shadow[i] = tmp;
    }
}

void ev6_enter_pal(AlphaEv6Cpu *cpu, uint64_t vector_addr, uint64_t exc_pc) {
    if (!cpu->pal_mode) {
        swap_pal_shadows(cpu);
        cpu->pal_mode = 1u;
    }
    cpu->exc_addr = exc_pc;
    cpu->lock_flag = 0u;
    cpu->pc = vector_addr;
    cpu->fetch_cycle += 2ULL;
}

void ev6_exit_pal(AlphaEv6Cpu *cpu) {
    if (cpu->pal_mode) {
        swap_pal_shadows(cpu);
        cpu->pal_mode = 0u;
    }
    cpu->lock_flag = 0u;
    cpu->pc = cpu->exc_addr;
    cpu->fetch_cycle += 2ULL;
}

void ev6_snoop_invalidate(AlphaEv6Cpu *cpu, uint64_t paddr) {
    if (cpu->lock_flag && (paddr & ~63ULL) == cpu->lock_addr) {
        cpu->lock_flag = 0u;
    }
}

static int ev6_translate(AlphaEv6Cpu *cpu, uint64_t vaddr, uint64_t cur_pc, uint64_t *out_paddr) {
    /* Physical / PALmode bypasses DTB */
    if (cpu->pal_mode || vaddr < 0x80000000ULL) {
        *out_paddr = vaddr;
        return 1;
    }
    uint64_t vpn = vaddr >> 12;
    for (uint32_t i = 0; i < ALPHA_DTB_SIZE; i++) {
        if (cpu->dtb_valid[i] && cpu->dtb_vpn[i] == vpn) {
            *out_paddr = (cpu->dtb_pfn[i] << 12) | (vaddr & 0xFFFULL);
            return 1;
        }
    }
    /* DTB Miss Trap -> enter PALcode DTB_MISS vector (palbr + 0x0080) */
    cpu->tlb_misses++;
    cpu->va_fault = vaddr;
    ev6_enter_pal(cpu, cpu->palbr + 0x0080ULL, cur_pc);
    return 0;
}

static void ev6_dtb_insert(AlphaEv6Cpu *cpu, uint64_t vpn, uint64_t pfn) {
    for (uint32_t i = 0; i < ALPHA_DTB_SIZE; i++) {
        if (cpu->dtb_valid[i] && cpu->dtb_vpn[i] == vpn) {
            cpu->dtb_pfn[i] = pfn;
            return;
        }
    }
    uint32_t idx = cpu->dtb_next & (ALPHA_DTB_SIZE - 1u);
    cpu->dtb_vpn[idx] = vpn;
    cpu->dtb_pfn[idx] = pfn;
    cpu->dtb_valid[idx] = 1u;
    cpu->dtb_next = (idx + 1u) & (ALPHA_DTB_SIZE - 1u);
}

static void ev6_dtb_flush(AlphaEv6Cpu *cpu) {
    for (uint32_t i = 0; i < ALPHA_DTB_SIZE; i++) {
        cpu->dtb_valid[i] = 0u;
    }
    cpu->dtb_next = 0u;
}

int ev6_exec_mem_pal(AlphaEv6Cpu *cpu, uint32_t insn, uint64_t cur_pc, uint64_t next_pc) {
    uint32_t op = (insn >> 26) & 0x3Fu;
    uint32_t ra = (insn >> 21) & 0x1Fu;
    uint32_t rb = (insn >> 16) & 0x1Fu;
    int64_t disp16 = ev6_sext(insn & 0xFFFFu, 16);

    /* ---- CALL_PAL (0x00) ---- */
    if (op == 0x00u) {
        uint32_t func = insn & 0x03FFFFFFu;
        cpu->pal_calls++;
        switch (func) {
            case PAL_HALT:
                cpu->halted = 1;
                cpu->pc = next_pc;
                return 1;
            case PAL_RDUNIQ:
                ev6_schedule_int(cpu, 31u, 31u, 0u, 1u, 0u);
                ev6_set_r(cpu, 0u, cpu->uniq);
                cpu->pc = next_pc;
                return 1;
            case PAL_WRUNIQ:
                ev6_schedule_int(cpu, 16u, 31u, 31u, 1u, 0u);
                cpu->uniq = ev6_get_r(cpu, 16u);
                cpu->pc = next_pc;
                return 1;
            case PAL_REI:
                ev6_exit_pal(cpu);
                return 1;
            case PAL_CALLSYS:
                ev6_enter_pal(cpu, cpu->palbr + 0x0100ULL, next_pc);
                return 1;
            case PAL_SWPPAL: {
                uint64_t old_pcb = ev6_get_r(cpu, 16u);
                uint64_t new_pcb = ev6_get_r(cpu, 17u);
                if (old_pcb != 0ULL) {
                    ev6_phys_write64(cpu, old_pcb + 0ULL, next_pc);
                    ev6_phys_write64(cpu, old_pcb + 8ULL, ev6_get_r(cpu, 30u));
                    ev6_phys_write64(cpu, old_pcb + 16ULL, cpu->ptbr);
                    ev6_phys_write64(cpu, old_pcb + 24ULL, cpu->uniq);
                    ev6_phys_write64(cpu, old_pcb + 32ULL, (uint64_t)cpu->ps);
                }
                cpu->pc = ev6_phys_read64(cpu, new_pcb + 0ULL);
                ev6_set_r(cpu, 30u, ev6_phys_read64(cpu, new_pcb + 8ULL));
                cpu->ptbr = ev6_phys_read64(cpu, new_pcb + 16ULL);
                cpu->uniq = ev6_phys_read64(cpu, new_pcb + 24ULL);
                cpu->ps   = (uint16_t)ev6_phys_read64(cpu, new_pcb + 32ULL);
                cpu->lock_flag = 0u;
                ev6_dtb_flush(cpu);
                cpu->fetch_cycle += 4ULL;
                return 1;
            }
            case PAL_DTB_INSERT: {
                uint64_t vpn = ev6_get_r(cpu, 16u) >> 12;
                uint64_t pfn = ev6_get_r(cpu, 17u);
                ev6_dtb_insert(cpu, vpn, pfn);
                cpu->pc = next_pc;
                return 1;
            }
            default:
                cpu->fault_code = 7;
                cpu->halted = 1;
                return 0;
        }
    }

    /* ---- HW_MFPR (0x19) / HW_MTPR (0x1D) (PALmode privileged IPR ops) ---- */
    if (op == 0x19u || op == 0x1Du) {
        if (!cpu->pal_mode) {
            cpu->fault_code = 8;
            cpu->halted = 1;
            return 0;
        }
        uint32_t ipr = insn & 0xFFFFu;
        if (op == 0x19u) { /* HW_MFPR Ra, #ipr */
            uint64_t val = 0ULL;
            switch (ipr) {
                case IPR_VA:       val = cpu->va_fault; break;
                case IPR_PTBR:     val = cpu->ptbr; break;
                case IPR_EXC_ADDR: val = cpu->exc_addr; break;
                case IPR_PALBR:    val = cpu->palbr; break;
                case IPR_DTB_TAG:  val = cpu->dtb_tag_latch; break;
                case IPR_PS:       val = (uint64_t)cpu->ps; break;
                default: break;
            }
            ev6_schedule_int(cpu, 31u, 31u, ra, 1u, 0u);
            ev6_set_r(cpu, ra, val);
        } else { /* HW_MTPR Ra, #ipr */
            uint64_t val = ev6_get_r(cpu, ra);
            ev6_schedule_int(cpu, ra, 31u, 31u, 1u, 0u);
            switch (ipr) {
                case IPR_PTBR:     cpu->ptbr = val; break;
                case IPR_EXC_ADDR: cpu->exc_addr = val; break;
                case IPR_PALBR:    cpu->palbr = val; break;
                case IPR_DTB_TAG:  cpu->dtb_tag_latch = val >> 12; break;
                case IPR_DTB_PTE:  ev6_dtb_insert(cpu, cpu->dtb_tag_latch, val); break;
                case IPR_PS:       cpu->ps = (uint16_t)val; break;
                default: break;
            }
        }
        cpu->pc = next_pc;
        return 1;
    }

    /* ---- Address Calculation (LDA / LDAH) ---- */
    if (op == 0x08u || op == 0x09u) {
        int64_t offset = (op == 0x09u) ? (disp16 << 16) : disp16;
        uint64_t base = ev6_get_r(cpu, rb);
        ev6_schedule_int(cpu, rb, 31u, ra, 1u, 0u);
        ev6_set_r(cpu, ra, (uint64_t)((int64_t)base + offset));
        cpu->pc = next_pc;
        return 1;
    }

    /* ---- Memory Loads & Stores ---- */
    cpu->mem_ops++;
    uint64_t base = ev6_get_r(cpu, rb);
    uint64_t vaddr = (uint64_t)((int64_t)base + disp16);
    uint64_t paddr = 0ULL;
    if (!ev6_translate(cpu, vaddr, cur_pc, &paddr)) {
        return 1; /* Trapped to DTB_MISS handler; instruction will re-run on REI */
    }

    switch (op) {
        case 0x0Au: /* LDBU */
            ev6_schedule_int(cpu, rb, 31u, ra, 3u, 0u);
            ev6_set_r(cpu, ra, (uint64_t)ev6_phys_read8(cpu, paddr));
            break;
        case 0x0Cu: /* LDWU */
            ev6_schedule_int(cpu, rb, 31u, ra, 3u, 0u);
            ev6_set_r(cpu, ra, (uint64_t)ev6_phys_read16(cpu, paddr));
            break;
        case 0x0Du: /* STW */
            ev6_schedule_int(cpu, ra, rb, 31u, 1u, 1u);
            ev6_phys_write16(cpu, paddr, (uint16_t)ev6_get_r(cpu, ra));
            ev6_snoop_invalidate(cpu, paddr);
            break;
        case 0x0Eu: /* STB */
            ev6_schedule_int(cpu, ra, rb, 31u, 1u, 1u);
            ev6_phys_write8(cpu, paddr, (uint8_t)ev6_get_r(cpu, ra));
            ev6_snoop_invalidate(cpu, paddr);
            break;
        case 0x28u: /* LDL */
            ev6_schedule_int(cpu, rb, 31u, ra, 3u, 0u);
            ev6_set_r(cpu, ra, (uint64_t)(int64_t)(int32_t)ev6_phys_read32(cpu, paddr));
            break;
        case 0x29u: /* LDQ */
            ev6_schedule_int(cpu, rb, 31u, ra, 3u, 0u);
            ev6_set_r(cpu, ra, ev6_phys_read64(cpu, paddr));
            break;
        case 0x2Au: /* LDL_L */
            ev6_schedule_int(cpu, rb, 31u, ra, 3u, 0u);
            ev6_set_r(cpu, ra, (uint64_t)(int64_t)(int32_t)ev6_phys_read32(cpu, paddr));
            cpu->lock_flag = 1u;
            cpu->lock_addr = paddr & ~63ULL;
            break;
        case 0x2Bu: /* LDQ_L */
            ev6_schedule_int(cpu, rb, 31u, ra, 3u, 0u);
            ev6_set_r(cpu, ra, ev6_phys_read64(cpu, paddr));
            cpu->lock_flag = 1u;
            cpu->lock_addr = paddr & ~63ULL;
            break;
        case 0x2Cu: /* STL */
            ev6_schedule_int(cpu, ra, rb, 31u, 1u, 1u);
            ev6_phys_write32(cpu, paddr, (uint32_t)ev6_get_r(cpu, ra));
            ev6_snoop_invalidate(cpu, paddr);
            break;
        case 0x2Du: /* STQ */
            ev6_schedule_int(cpu, ra, rb, 31u, 1u, 1u);
            ev6_phys_write64(cpu, paddr, ev6_get_r(cpu, ra));
            ev6_snoop_invalidate(cpu, paddr);
            break;
        case 0x2Eu: /* STL_C */
            cpu->ll_sc_attempts++;
            ev6_schedule_int(cpu, ra, rb, ra, 4u, 1u);
            if (cpu->lock_flag && (paddr & ~63ULL) == cpu->lock_addr) {
                ev6_phys_write32(cpu, paddr, (uint32_t)ev6_get_r(cpu, ra));
                ev6_set_r(cpu, ra, 1ULL);
                cpu->ll_sc_successes++;
            } else {
                ev6_set_r(cpu, ra, 0ULL);
            }
            cpu->lock_flag = 0u;
            break;
        case 0x2Fu: /* STQ_C */
            cpu->ll_sc_attempts++;
            ev6_schedule_int(cpu, ra, rb, ra, 4u, 1u);
            if (cpu->lock_flag && (paddr & ~63ULL) == cpu->lock_addr) {
                ev6_phys_write64(cpu, paddr, ev6_get_r(cpu, ra));
                ev6_set_r(cpu, ra, 1ULL);
                cpu->ll_sc_successes++;
            } else {
                ev6_set_r(cpu, ra, 0ULL);
            }
            cpu->lock_flag = 0u;
            break;
        case 0x23u: /* LDT */
            ev6_schedule_int(cpu, rb, 31u, 31u, 3u, 0u);
            ev6_set_f(cpu, ra, ev6_phys_read64(cpu, paddr));
            break;
        case 0x27u: /* STT */
            ev6_schedule_int(cpu, rb, 31u, 31u, 1u, 1u);
            ev6_phys_write64(cpu, paddr, ev6_get_f(cpu, ra));
            break;
        case 0x1Eu: /* VLDV (128-bit vector load) */
            ev6_schedule_int(cpu, rb, 31u, 31u, 3u, 0u);
            if (ra != 31u) cpu->v[ra] = ev6_phys_read128(cpu, paddr);
            break;
        case 0x1Fu: /* VSTV (128-bit vector store) */
            ev6_schedule_int(cpu, rb, 31u, 31u, 1u, 1u);
            ev6_phys_write128(cpu, paddr, (ra == 31u) ? wasm_i32x4_splat(0) : cpu->v[ra]);
            break;
        default:
            cpu->fault_code = 9;
            cpu->halted = 1;
            return 0;
    }

    cpu->pc = next_pc;
    return 1;
}

void ev6_step(AlphaEv6Cpu *cpu) {
    if (cpu->halted) return;
    uint64_t cur_pc = cpu->pc;
    uint64_t phys_pc = cur_pc;
    if (!cpu->pal_mode && cur_pc >= 0x80000000ULL) {
        if (!ev6_translate(cpu, cur_pc, cur_pc, &phys_pc)) {
            return;
        }
    }
    uint32_t insn = ev6_phys_read32(cpu, phys_pc);
    uint64_t next_pc = cur_pc + 4ULL;
    cpu->insn_count++;

    uint32_t op = (insn >> 26) & 0x3Fu;
    if (op >= 0x10u && op <= 0x13u) {
        ev6_exec_int(cpu, insn, next_pc);
        cpu->pc = next_pc;
    } else if (op == 0x1Au || (op >= 0x30u && op <= 0x3Fu)) {
        ev6_exec_branch(cpu, insn, next_pc);
    } else if (op == 0x1Cu) {
        ev6_exec_mvi(cpu, insn);
        cpu->pc = next_pc;
    } else {
        ev6_exec_mem_pal(cpu, insn, cur_pc, next_pc);
    }
}

uint64_t ev6_run(AlphaEv6Cpu *cpu, uint64_t max_insns, uint32_t snoop_period, uint64_t snoop_addr) {
    uint64_t ran = 0ULL;
    while (!cpu->halted && ran < max_insns) {
        ev6_step(cpu);
        ran++;
        if (snoop_period != 0u && (ran % snoop_period) == 0u) {
            ev6_snoop_invalidate(cpu, snoop_addr);
        }
    }
    if (!cpu->halted) {
        cpu->fault_code = 99; /* timeout guard */
    }
    return ran;
}
