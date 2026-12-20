#include "dsp56k.hpp"
#include <wasm_simd128.h>

namespace dsp56k {

void Dsp56001::pushStack(uint16_t hi, uint16_t lo) {
    sp = static_cast<uint8_t>((sp + 1) & 0x0F);
    ssh[sp] = hi;
    ssl[sp] = lo;
}

void Dsp56001::popStack(uint16_t& hi, uint16_t& lo) {
    hi = ssh[sp];
    lo = ssl[sp];
    sp = static_cast<uint8_t>((sp - 1) & 0x0F);
}

bool Dsp56001::evalCond(uint8_t cc) const {
    bool c = (sr & CCR_C) != 0;
    bool v = (sr & CCR_V) != 0;
    bool z = (sr & CCR_Z) != 0;
    bool n = (sr & CCR_N) != 0;
    switch (cc & 0x0F) {
        case 0x0: return !c;            // CC (HS)
        case 0x1: return !v;            // VC
        case 0x2: return !z;            // NE
        case 0x3: return !n;            // PL
        case 0x4: return !(n ^ v);      // GE
        case 0x5: return !((n ^ v) || z); // GT
        case 0x6: return !(c || z);     // HI
        case 0x8: return c;             // CS (LO)
        case 0x9: return v;             // VS
        case 0xA: return z;             // EQ
        case 0xB: return n;             // MI
        case 0xC: return (n ^ v);       // LT
        case 0xD: return (n ^ v) || z;  // LE
        case 0xE: return c || z;        // LS
        default:  return true;
    }
}

// Parallel move encoding (16 bits = instruction bits [23..8]):
// Class 0b0000 (0x0): No parallel move
// Class 0b0001 (0x1): Dual X/Y read: [11]=eaX mode bit (0:(Rx)+,1:(Rx)+Nx), [10..9]=Rx(0..3), [8..7]=destX(X0/X1/A/B),
//                     [6]=eaY mode, [5..4]=Ry(4..7), [3..2]=destY(Y0/Y1/A/B)
// Class 0b0010 (0x2): X memory move: [11]=W(0:write X,1:read X), [10..8]=ea_mode, [7..5]=reg_idx(0..7), [4..0]=reg_id
// Class 0b0011 (0x3): Y memory move: [11]=W(0:write Y,1:read Y), [10..8]=ea_mode, [7..5]=reg_idx(0..7), [4..0]=reg_id
// Class 0b0100 (0x4): Register-to-register MOVE: [11..6]=src reg_id, [5..0]=dst reg_id
// Class 0b0101 (0x5): 8-bit signed/unsigned immediate to register: [11..8]=dst reg_id, [7..0]=imm8
// Class 0b0110 (0x6): Dual X read + Y write: Rx(0..3)->dx, Ry(4..7)<-sy
// Class 0b0111 (0x7): X write + Y read: Rx(0..3)<-sx, Ry(4..7)->dy
void Dsp56001::execParallelMove(uint16_t pm) {
    uint8_t cls = static_cast<uint8_t>((pm >> 12) & 0x0F);
    if (cls == 0) return;

    parallel_moves++;
    switch (cls) {
        case 0x1: {
            // Dual X/Y read: X:(Rx)+[Nx],dx  Y:(Ry)+[Ny],dy
            uint8_t rx = static_cast<uint8_t>((pm >> 9) & 0x03);
            uint8_t mode_x = (pm & (1u << 11)) ? 1 : 3;
            uint8_t dx_sel = static_cast<uint8_t>((pm >> 7) & 0x03);
            static constexpr uint8_t dx_map[4] = { REG_X0, REG_X1, REG_A, REG_B };

            uint8_t ry = static_cast<uint8_t>(4u + ((pm >> 4) & 0x03));
            uint8_t mode_y = (pm & (1u << 6)) ? 1 : 3;
            uint8_t dy_sel = static_cast<uint8_t>((pm >> 2) & 0x03);
            static constexpr uint8_t dy_map[4] = { REG_Y0, REG_Y1, REG_A, REG_B };

            uint16_t eax = evalEa(mode_x, rx, 0);
            uint16_t eay = evalEa(mode_y, ry, 0);
            writeReg24(dx_map[dx_sel], x_mem[eax]);
            writeReg24(dy_map[dy_sel], y_mem[eay]);
            break;
        }
        case 0x2: {
            bool read_mem = (pm & (1u << 11)) != 0;
            uint8_t mode = static_cast<uint8_t>((pm >> 8) & 0x07);
            uint8_t ridx = static_cast<uint8_t>((pm >> 5) & 0x07);
            uint8_t rid = static_cast<uint8_t>(pm & 0x1Fu);
            uint16_t ea = evalEa(mode, ridx, 0);
            if (read_mem) {
                writeReg24(rid, x_mem[ea]);
            } else {
                x_mem[ea] = readReg24(rid);
            }
            break;
        }
        case 0x3: {
            bool read_mem = (pm & (1u << 11)) != 0;
            uint8_t mode = static_cast<uint8_t>((pm >> 8) & 0x07);
            uint8_t ridx = static_cast<uint8_t>((pm >> 5) & 0x07);
            uint8_t rid = static_cast<uint8_t>(pm & 0x1Fu);
            uint16_t ea = evalEa(mode, ridx, 0);
            if (read_mem) {
                writeReg24(rid, y_mem[ea]);
            } else {
                y_mem[ea] = readReg24(rid);
            }
            break;
        }
        case 0x4: {
            uint8_t src = static_cast<uint8_t>((pm >> 6) & 0x3Fu);
            uint8_t dst = static_cast<uint8_t>(pm & 0x3Fu);
            writeReg24(dst, readReg24(src));
            break;
        }
        case 0x5: {
            uint8_t dst = static_cast<uint8_t>((pm >> 8) & 0x0Fu);
            uint32_t imm8 = pm & 0xFFu;
            writeReg24(dst, imm8);
            break;
        }
        case 0x6: {
            // Dual X read + Y write: X:(Rx)+,dx  sy,Y:(Ry)+
            uint8_t rx = static_cast<uint8_t>((pm >> 9) & 0x03);
            uint8_t dx_sel = static_cast<uint8_t>((pm >> 7) & 0x03);
            uint8_t ry = static_cast<uint8_t>(4u + ((pm >> 4) & 0x03));
            uint8_t sy_sel = static_cast<uint8_t>((pm >> 2) & 0x03);
            static constexpr uint8_t dmap[4] = { REG_X0, REG_X1, REG_A, REG_B };
            static constexpr uint8_t smap[4] = { REG_Y0, REG_Y1, REG_A, REG_B };
            uint16_t eax = evalEa((pm & (1u << 11)) ? 1 : 3, rx, 0);
            uint16_t eay = evalEa((pm & (1u << 6)) ? 1 : 3, ry, 0);
            uint32_t sv = readReg24(smap[sy_sel]);
            writeReg24(dmap[dx_sel], x_mem[eax]);
            y_mem[eay] = sv;
            break;
        }
        case 0x7: {
            // Dual X write + Y read: sx,X:(Rx)+  Y:(Ry)+,dy
            uint8_t rx = static_cast<uint8_t>((pm >> 9) & 0x03);
            uint8_t sx_sel = static_cast<uint8_t>((pm >> 7) & 0x03);
            uint8_t ry = static_cast<uint8_t>(4u + ((pm >> 4) & 0x03));
            uint8_t dy_sel = static_cast<uint8_t>((pm >> 2) & 0x03);
            static constexpr uint8_t smap[4] = { REG_X0, REG_X1, REG_A, REG_B };
            static constexpr uint8_t dmap[4] = { REG_Y0, REG_Y1, REG_A, REG_B };
            uint16_t eax = evalEa((pm & (1u << 11)) ? 1 : 3, rx, 0);
            uint16_t eay = evalEa((pm & (1u << 6)) ? 1 : 3, ry, 0);
            uint32_t sv = readReg24(smap[sx_sel]);
            x_mem[eax] = sv;
            writeReg24(dmap[dy_sel], y_mem[eay]);
            break;
        }
        default:
            break;
    }
}

// Control / Immediate encoding (bits [23..20] == 0x0 or 0x1):
// 0x000000: NOP
// 0x000001: HALT
// 0x000002: RTS
// 0x000003: ENDO
// 0x01xxxx: REP #imm12 (bits [11..0])
// 0x02xxxx: DO #imm12, next_word_la (bits [11..0] = count)
// 0x03xxxx: JMP addr12
// 0x04xxxx: JSR addr12
// 0x05ccaa: Jcc addr12 ([15..12]=cc, [11..0]=addr)
// 0x06ccaa: JScc addr12
// 0x1000rr: MOVE #imm24 (next P-word), reg_id ([7..0])
// 0x11rrmm: MOVE (Rn)+Nn -> X/Y or AGU update: [15..8]=offset_imm8, [7..0]=reg_id
// 0x12aa rr: MOVE X:(imm12) <-> reg: [19]=read, [15..12]=reg_id, [11..0]=addr12
// 0x13aa rr: MOVE Y:(imm12) <-> reg
// 0x14rrmm: LUA (Rn)+Nn, Rd: [15..12]=dst_r, [11..8]=src_r, [7..0]=signed imm8
void Dsp56001::execControlOp(uint32_t word) {
    uint8_t top = static_cast<uint8_t>((word >> 20) & 0x0F);
    if (top == 0x1) {
        uint8_t sub = static_cast<uint8_t>((word >> 16) & 0x0F);
        switch (sub) {
            case 0x0: {
                uint32_t imm24 = p_mem[pc & (MEM_SIZE - 1)] & WORD24_MASK;
                pc = static_cast<uint16_t>((pc + 1) & (MEM_SIZE - 1));
                uint8_t rid = static_cast<uint8_t>(word & 0xFFu);
                writeReg24(rid, imm24);
                break;
            }
            case 0x1: {
                // DO X:(reg) or Y:(reg) count from memory? Or AGU add immediate
                uint8_t rid = static_cast<uint8_t>(word & 0x3Fu);
                int8_t imm8 = static_cast<int8_t>((word >> 8) & 0xFFu);
                writeReg24(rid, static_cast<uint32_t>(static_cast<int32_t>(readReg24(rid)) + imm8));
                break;
            }
            case 0x2: {
                bool read_mem = (word & (1u << 15)) != 0;
                uint8_t rid = static_cast<uint8_t>((word >> 12) & 0x07u);
                uint16_t addr = static_cast<uint16_t>(word & 0x0FFFu);
                if (read_mem) writeReg24(rid, x_mem[addr]);
                else x_mem[addr] = readReg24(rid);
                break;
            }
            case 0x3: {
                bool read_mem = (word & (1u << 15)) != 0;
                uint8_t rid = static_cast<uint8_t>((word >> 12) & 0x07u);
                uint16_t addr = static_cast<uint16_t>(word & 0x0FFFu);
                if (read_mem) writeReg24(rid, y_mem[addr]);
                else y_mem[addr] = readReg24(rid);
                break;
            }
            case 0x4: {
                // LUA (Rsrc)+imm8, Rdst
                uint8_t dst_r = static_cast<uint8_t>((word >> 12) & 0x07u);
                uint8_t src_r = static_cast<uint8_t>((word >> 8) & 0x07u);
                int8_t disp = static_cast<int8_t>(word & 0xFFu);
                r[dst_r] = aguUpdate(src_r, disp);
                break;
            }
            default:
                break;
        }
        return;
    }

    // top == 0x0
    uint8_t sub = static_cast<uint8_t>((word >> 16) & 0x0F);
    switch (sub) {
        case 0x0: {
            uint8_t op = static_cast<uint8_t>(word & 0xFFu);
            if (op == 0x01) {
                halted = true;
            } else if (op == 0x02) {
                uint16_t ret_pc = 0, ret_sr = 0;
                popStack(ret_pc, ret_sr);
                pc = ret_pc;
                sr = ret_sr;
            } else if (op == 0x03) {
                // ENDO: exit active hardware DO loop early
                uint16_t old_la = 0, old_lc = 0;
                popStack(old_la, old_lc);
                la = old_la;
                lc = old_lc;
                uint16_t dummy = 0, old_sr = 0;
                popStack(dummy, old_sr);
                sr = (sr & ~MR_LF) | (old_sr & MR_LF);
            }
            break;
        }
        case 0x1: {
            // REP #imm12
            rep_count = static_cast<uint16_t>(word & 0x0FFFu);
            if (rep_count > 0) {
                rep_active = true;
            }
            break;
        }
        case 0x2: {
            // DO #imm12, next_word_la
            uint16_t count = static_cast<uint16_t>(word & 0x0FFFu);
            uint16_t end_addr = static_cast<uint16_t>(p_mem[pc & (MEM_SIZE - 1)] & 0x0FFFu);
            pc = static_cast<uint16_t>((pc + 1) & (MEM_SIZE - 1));
            if (count == 0) {
                pc = static_cast<uint16_t>((end_addr + 1) & (MEM_SIZE - 1));
            } else {
                pushStack(la, lc);
                pushStack(pc, sr);
                la = end_addr;
                lc = count;
                sr |= MR_LF;
            }
            break;
        }
        case 0x3: // JMP addr12
            pc = static_cast<uint16_t>(word & 0x0FFFu);
            break;
        case 0x4: // JSR addr12
            pushStack(pc, sr);
            pc = static_cast<uint16_t>(word & 0x0FFFu);
            break;
        case 0x5: // Jcc addr12
            if (evalCond(static_cast<uint8_t>((word >> 12) & 0x0Fu))) {
                pc = static_cast<uint16_t>(word & 0x0FFFu);
            }
            break;
        case 0x6: // JScc addr12
            if (evalCond(static_cast<uint8_t>((word >> 12) & 0x0Fu))) {
                pushStack(pc, sr);
                pc = static_cast<uint16_t>(word & 0x0FFFu);
            }
            break;
        default:
            break;
    }
}

void Dsp56001::step() {
    if (halted) return;

    uint16_t cur_pc = pc & (MEM_SIZE - 1);
    uint32_t word = p_mem[cur_pc] & WORD24_MASK;
    bool in_rep = rep_active;
    if (!in_rep) {
        pc = static_cast<uint16_t>((cur_pc + 1) & (MEM_SIZE - 1));
    } else {
        if (rep_count <= 1) {
            rep_active = false;
            rep_count = 0;
            pc = static_cast<uint16_t>((cur_pc + 1) & (MEM_SIZE - 1));
        } else {
            rep_count--;
        }
    }

    uint8_t cls = static_cast<uint8_t>((word >> 20) & 0x0F);
    if (cls <= 0x1) {
        execControlOp(word);
    } else {
        // Simultaneous Parallel Move + 56-bit Data ALU execution!
        // Note: on DSP56001, ALU reads operands BEFORE parallel move writes destination,
        // and parallel move reads old accumulator value BEFORE ALU overwrites accumulator!
        uint16_t pm = static_cast<uint16_t>((word >> 8) & 0xFFFFu);
        uint8_t alu_op = static_cast<uint8_t>(word & 0xFFu);
        // Snapshot Data ALU operands & accumulators? Actually DSP56001 evaluates ALU
        // and parallel move in parallel using pre-instruction register values:
        uint32_t saved_x0 = x0, saved_x1 = x1, saved_y0 = y0, saved_y1 = y1;
        int64_t saved_a = a, saved_b = b;
        execParallelMove(pm);
        // Temporarily swap pre-instruction inputs if ALU op executes
        if (alu_op != 0) {
            uint32_t post_x0 = x0, post_x1 = x1, post_y0 = y0, post_y1 = y1;
            int64_t post_a = a, post_b = b;
            x0 = saved_x0; x1 = saved_x1; y0 = saved_y0; y1 = saved_y1;
            // Keep accumulator target unless parallel move targeted it
            uint8_t dst_b = (alu_op & 0x08u) ? 1 : 0;
            a = saved_a; b = saved_b;
            execAluOp(alu_op);
            // Restore parallel-move destinations for non-ALU target regs
            x0 = post_x0; x1 = post_x1; y0 = post_y0; y1 = post_y1;
            if (dst_b) {
                a = post_a;
            } else {
                b = post_b;
            }
        }
    }

    cycles++;

    // Hardware DO-loop end check (only when not repeating via REP)
    if (!rep_active && (sr & MR_LF) && !halted && cur_pc == la) {
        if (lc > 1) {
            lc--;
            // Top of hardware stack holds loop start PC
            pc = ssh[sp];
        } else {
            uint16_t start_pc = 0, old_sr = 0;
            popStack(start_pc, old_sr);
            uint16_t old_la = 0, old_lc = 0;
            popStack(old_la, old_lc);
            la = old_la;
            lc = old_lc;
            sr = (sr & ~MR_LF) | (old_sr & MR_LF);
        }
    }
}

uint64_t Dsp56001::run(uint32_t max_cycles) {
    uint64_t start = cycles;
    while (!halted && (cycles - start) < max_cycles) {
        step();
    }
    return cycles - start;
}

void simdPackStereo24To16(const uint32_t* x_buf, const uint32_t* y_buf, int16_t* stereo_out, uint32_t count) {
    // Sign-extend 24-bit words, saturate/shift to 16-bit PCM in 4-sample SIMD batches
    uint32_t i = 0;
    const v128_t sh8 = wasm_i32x4_splat(8);
    const v128_t v_min = wasm_i32x4_splat(-32768);
    const v128_t v_max = wasm_i32x4_splat(32767);
    for (; i + 4 <= count; i += 4) {
        v128_t vx = wasm_v128_load(&x_buf[i]);
        v128_t vy = wasm_v128_load(&y_buf[i]);
        // Sign-extend 24->32 and shift down 16 -> top 16 bits
        vx = wasm_i32x4_shr(wasm_i32x4_shl(vx, 8), 16);
        vy = wasm_i32x4_shr(wasm_i32x4_shl(vy, 8), 16);
        (void)sh8;
        vx = wasm_i32x4_min(wasm_i32x4_max(vx, v_min), v_max);
        vy = wasm_i32x4_min(wasm_i32x4_max(vy, v_min), v_max);
        int32_t lx[4], ly[4];
        wasm_v128_store(lx, vx);
        wasm_v128_store(ly, vy);
        for (int k = 0; k < 4; k++) {
            stereo_out[(i + k) * 2 + 0] = static_cast<int16_t>(lx[k]);
            stereo_out[(i + k) * 2 + 1] = static_cast<int16_t>(ly[k]);
        }
    }
    for (; i < count; i++) {
        int32_t sx = Dsp56001::signExtend24(x_buf[i]) >> 8;
        int32_t sy = Dsp56001::signExtend24(y_buf[i]) >> 8;
        if (sx < -32768) sx = -32768; else if (sx > 32767) sx = 32767;
        if (sy < -32768) sy = -32768; else if (sy > 32767) sy = 32767;
        stereo_out[i * 2 + 0] = static_cast<int16_t>(sx);
        stereo_out[i * 2 + 1] = static_cast<int16_t>(sy);
    }
}

} // namespace dsp56k
