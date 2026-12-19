#include "rsp.h"
#include <string.h>

void rsp_reset(rsp_state_t *rsp) {
    memset(rsp, 0, sizeof(*rsp));
    rsp->next_pc = 4;
}

static inline uint32_t fetch_imem(const rsp_state_t *r, uint32_t pc) {
    uint32_t a = pc & 0xFFCu;
    return ((uint32_t)r->imem[a] << 24) |
           ((uint32_t)r->imem[a + 1u] << 16) |
           ((uint32_t)r->imem[a + 2u] << 8) |
           (uint32_t)r->imem[a + 3u];
}

void rsp_run(rsp_state_t *rsp, uint32_t max_steps) {
    for (uint32_t step = 0; step < max_steps && !rsp->halted; step++) {
        uint32_t cur_pc = rsp->pc & 0xFFCu;
        uint32_t instr = fetch_imem(rsp, cur_pc);
        rsp->pc = rsp->next_pc & 0xFFCu;
        rsp->next_pc = (rsp->pc + 4u) & 0xFFCu;
        rsp->su_cycles++;

        uint32_t op = instr >> 26;
        uint32_t rs = (instr >> 21) & 0x1Fu;
        uint32_t rt = (instr >> 16) & 0x1Fu;
        uint32_t rd = (instr >> 11) & 0x1Fu;
        uint32_t sh = (instr >> 6) & 0x1Fu;
        uint32_t funct = instr & 0x3Fu;
        uint16_t imm = (uint16_t)(instr & 0xFFFFu);
        int32_t simm = (int32_t)(int16_t)imm;

        uint32_t rsv = rsp->gpr[rs];
        uint32_t rtv = rsp->gpr[rt];

        switch (op) {
            case 0x00: /* SPECIAL */
                switch (funct) {
                    case 0x00: rsp->gpr[rd] = rtv << sh; break;
                    case 0x02: rsp->gpr[rd] = rtv >> sh; break;
                    case 0x03: rsp->gpr[rd] = (uint32_t)((int32_t)rtv >> sh); break;
                    case 0x04: rsp->gpr[rd] = rtv << (rsv & 31u); break;
                    case 0x06: rsp->gpr[rd] = rtv >> (rsv & 31u); break;
                    case 0x07: rsp->gpr[rd] = (uint32_t)((int32_t)rtv >> (rsv & 31u)); break;
                    case 0x08: rsp->next_pc = rsv & 0xFFCu; break; /* JR */
                    case 0x09: rsp->gpr[rd] = (cur_pc + 8u) & 0xFFCu; rsp->next_pc = rsv & 0xFFCu; break; /* JALR */
                    case 0x0D: rsp->halted = true; break; /* BREAK */
                    case 0x20: case 0x21: rsp->gpr[rd] = rsv + rtv; break;
                    case 0x22: case 0x23: rsp->gpr[rd] = rsv - rtv; break;
                    case 0x24: rsp->gpr[rd] = rsv & rtv; break;
                    case 0x25: rsp->gpr[rd] = rsv | rtv; break;
                    case 0x26: rsp->gpr[rd] = rsv ^ rtv; break;
                    case 0x27: rsp->gpr[rd] = ~(rsv | rtv); break;
                    case 0x2A: rsp->gpr[rd] = ((int32_t)rsv < (int32_t)rtv) ? 1u : 0u; break;
                    case 0x2B: rsp->gpr[rd] = (rsv < rtv) ? 1u : 0u; break;
                    default: break;
                }
                break;
            case 0x01: /* REGIMM */
                if ((rt == 0 && (int32_t)rsv < 0) || (rt == 1 && (int32_t)rsv >= 0)) {
                    rsp->next_pc = (rsp->pc + (uint32_t)(simm << 2)) & 0xFFCu;
                }
                break;
            case 0x02: /* J */
                rsp->next_pc = (instr << 2) & 0xFFCu;
                break;
            case 0x03: /* JAL */
                rsp->gpr[31] = (cur_pc + 8u) & 0xFFCu;
                rsp->next_pc = (instr << 2) & 0xFFCu;
                break;
            case 0x04: if (rsv == rtv) rsp->next_pc = (rsp->pc + (uint32_t)(simm << 2)) & 0xFFCu; break;
            case 0x05: if (rsv != rtv) rsp->next_pc = (rsp->pc + (uint32_t)(simm << 2)) & 0xFFCu; break;
            case 0x06: if ((int32_t)rsv <= 0) rsp->next_pc = (rsp->pc + (uint32_t)(simm << 2)) & 0xFFCu; break;
            case 0x07: if ((int32_t)rsv > 0) rsp->next_pc = (rsp->pc + (uint32_t)(simm << 2)) & 0xFFCu; break;
            case 0x08: case 0x09: rsp->gpr[rt] = rsv + (uint32_t)simm; break;
            case 0x0A: rsp->gpr[rt] = ((int32_t)rsv < simm) ? 1u : 0u; break;
            case 0x0B: rsp->gpr[rt] = (rsv < (uint32_t)simm) ? 1u : 0u; break;
            case 0x0C: rsp->gpr[rt] = rsv & imm; break;
            case 0x0D: rsp->gpr[rt] = rsv | imm; break;
            case 0x0E: rsp->gpr[rt] = rsv ^ imm; break;
            case 0x0F: rsp->gpr[rt] = (uint32_t)imm << 16; break;
            case 0x12: /* COP2 (Vector Unit) */
                if ((instr & (1u << 25)) != 0) {
                    rsp_vu_exec(rsp, instr);
                } else {
                    uint32_t sub = (instr >> 21) & 0x1Fu;
                    uint32_t e = (instr >> 7) & 0xFu;
                    if (sub == 0x00) rsp->gpr[rt] = rsp_mfc2(rsp, rd, e);
                    else if (sub == 0x02) rsp->gpr[rt] = rsp_cfc2(rsp, rd);
                    else if (sub == 0x04) rsp_mtc2(rsp, rd, e, rtv);
                    else if (sub == 0x06) rsp_ctc2(rsp, rd, rtv);
                }
                break;
            case 0x20: rsp->gpr[rt] = (uint32_t)(int32_t)(int8_t)rsp_dmem_r8(rsp, rsv + (uint32_t)simm); break;
            case 0x21: rsp->gpr[rt] = (uint32_t)(int32_t)(int16_t)rsp_dmem_r16(rsp, rsv + (uint32_t)simm); break;
            case 0x23: rsp->gpr[rt] = rsp_dmem_r32(rsp, rsv + (uint32_t)simm); break;
            case 0x24: rsp->gpr[rt] = rsp_dmem_r8(rsp, rsv + (uint32_t)simm); break;
            case 0x25: rsp->gpr[rt] = rsp_dmem_r16(rsp, rsv + (uint32_t)simm); break;
            case 0x28: rsp_dmem_w8(rsp, rsv + (uint32_t)simm, (uint8_t)rtv); break;
            case 0x29: rsp_dmem_w16(rsp, rsv + (uint32_t)simm, (uint16_t)rtv); break;
            case 0x2B: rsp_dmem_w32(rsp, rsv + (uint32_t)simm, rtv); break;
            case 0x32: rsp_lwc2(rsp, instr); break;
            case 0x3A: rsp_swc2(rsp, instr); break;
            default: break;
        }
        rsp->gpr[0] = 0;
    }
}
