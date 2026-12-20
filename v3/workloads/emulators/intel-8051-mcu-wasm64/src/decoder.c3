module decoder;

import mcs51;

fn void alu_add(Mcs51* m, char val, bool with_carry) @inline
{
    char a = m.acc();
    char cy = (with_carry && (m.sfr[mcs51::SFR_PSW - 0x80] & mcs51::PSW_CY) != 0) ? 1 : 0;
    uint sum = (uint)a + (uint)val + (uint)cy;
    char res = (char)(sum & 0xFF);
    char psw = m.sfr[mcs51::SFR_PSW - 0x80] & (char)(~(mcs51::PSW_CY | mcs51::PSW_AC | mcs51::PSW_OV));
    if (sum > 0xFF) psw |= mcs51::PSW_CY;
    if (((uint)(a & 0x0F) + (uint)(val & 0x0F) + (uint)cy) > 0x0F) psw |= mcs51::PSW_AC;
    if ((((~(a ^ val)) & (a ^ res)) & 0x80) != 0) psw |= mcs51::PSW_OV;
    m.sfr[mcs51::SFR_PSW - 0x80] = psw;
    m.set_acc(res);
}

fn void alu_subb(Mcs51* m, char val) @inline
{
    char a = m.acc();
    char cy = (m.sfr[mcs51::SFR_PSW - 0x80] & mcs51::PSW_CY) != 0 ? 1 : 0;
    int diff = (int)a - (int)val - (int)cy;
    char res = (char)(diff & 0xFF);
    char psw = m.sfr[mcs51::SFR_PSW - 0x80] & (char)(~(mcs51::PSW_CY | mcs51::PSW_AC | mcs51::PSW_OV));
    if (diff < 0) psw |= mcs51::PSW_CY;
    if (((int)(a & 0x0F) - (int)(val & 0x0F) - (int)cy) < 0) psw |= mcs51::PSW_AC;
    if ((((a ^ val) & (a ^ res)) & 0x80) != 0) psw |= mcs51::PSW_OV;
    m.sfr[mcs51::SFR_PSW - 0x80] = psw;
    m.set_acc(res);
}

fn void rel_branch(Mcs51* m, char disp) @inline
{
    int off = (disp & 0x80) != 0 ? ((int)disp - 256) : (int)disp;
    m.pc = (ushort)((int)m.pc + off);
}

fn void step_mcu(Mcs51* m)
{
    if (m.halted) return;
    if (m.dispatch_interrupts()) return;

    char op = m.fetch8();
    uint cycles = 1;

    switch (op)
    {
        case 0x00: break; // NOP
        case 0x01: case 0x21: case 0x41: case 0x61:
        case 0x81: case 0xA1: case 0xC1: case 0xE1: // AJMP addr11
        {
            char lo = m.fetch8();
            m.pc = (ushort)((m.pc & 0xF800) | (((ushort)op & 0xE0) << 3) | (ushort)lo);
            cycles = 2;
            break;
        }
        case 0x11: case 0x31: case 0x51: case 0x71:
        case 0x91: case 0xB1: case 0xD1: case 0xF1: // ACALL addr11
        {
            char lo = m.fetch8();
            m.push8((char)(m.pc & 0xFF));
            m.push8((char)(m.pc >> 8));
            m.pc = (ushort)((m.pc & 0xF800) | (((ushort)op & 0xE0) << 3) | (ushort)lo);
            cycles = 2;
            break;
        }
        case 0x02: // LJMP addr16
        {
            char hi = m.fetch8();
            char lo = m.fetch8();
            m.pc = ((ushort)hi << 8) | (ushort)lo;
            cycles = 2;
            break;
        }
        case 0x12: // LCALL addr16
        {
            char hi = m.fetch8();
            char lo = m.fetch8();
            m.push8((char)(m.pc & 0xFF));
            m.push8((char)(m.pc >> 8));
            m.pc = ((ushort)hi << 8) | (ushort)lo;
            cycles = 2;
            break;
        }
        case 0x22: // RET
        {
            char hi = m.pop8();
            char lo = m.pop8();
            m.pc = ((ushort)hi << 8) | (ushort)lo;
            cycles = 2;
            break;
        }
        case 0x32: // RETI
        {
            char hi = m.pop8();
            char lo = m.pop8();
            m.pc = ((ushort)hi << 8) | (ushort)lo;
            if (m.irq_prio_active[1] != 0) { m.irq_prio_active[1] = 0; }
            else { m.irq_prio_active[0] = 0; }
            cycles = 2;
            break;
        }
        case 0x03: { char a = m.acc(); m.set_acc((char)((a >> 1) | (a << 7))); break; } // RR A
        case 0x13: // RRC A
        {
            char a = m.acc();
            char c_in = (m.sfr[mcs51::SFR_PSW - 0x80] & mcs51::PSW_CY) != 0 ? 0x80 : 0;
            if ((a & 0x01) != 0) { m.sfr[mcs51::SFR_PSW - 0x80] |= mcs51::PSW_CY; }
            else { m.sfr[mcs51::SFR_PSW - 0x80] &= (char)(~mcs51::PSW_CY); }
            m.set_acc((char)((a >> 1) | c_in));
            break;
        }
        case 0x23: { char a = m.acc(); m.set_acc((char)((a << 1) | (a >> 7))); break; } // RL A
        case 0x33: // RLC A
        {
            char a = m.acc();
            char c_in = (m.sfr[mcs51::SFR_PSW - 0x80] & mcs51::PSW_CY) != 0 ? 1 : 0;
            if ((a & 0x80) != 0) { m.sfr[mcs51::SFR_PSW - 0x80] |= mcs51::PSW_CY; }
            else { m.sfr[mcs51::SFR_PSW - 0x80] &= (char)(~mcs51::PSW_CY); }
            m.set_acc((char)((a << 1) | c_in));
            break;
        }
        case 0x04: m.set_acc((char)(m.acc() + 1)); break; // INC A
        case 0x14: m.set_acc((char)(m.acc() - 1)); break; // DEC A
        case 0x05: { char d = m.fetch8(); m.write_direct(d, (char)(m.read_direct(d) + 1)); break; }
        case 0x15: { char d = m.fetch8(); m.write_direct(d, (char)(m.read_direct(d) - 1)); break; }
        case 0x06: case 0x07: { char addr = m.iram[m.reg_addr(op & 1)]; m.write_indirect(addr, (char)(m.read_indirect(addr) + 1)); break; }
        case 0x16: case 0x17: { char addr = m.iram[m.reg_addr(op & 1)]; m.write_indirect(addr, (char)(m.read_indirect(addr) - 1)); break; }
        case 0x08..0x0F: { char addr = m.reg_addr(op & 7); m.iram[addr]++; break; } // INC Rn
        case 0x18..0x1F: { char addr = m.reg_addr(op & 7); m.iram[addr]--; break; } // DEC Rn

        case 0x10: // JBC bit, rel
        {
            char b = m.fetch8(); char rel = m.fetch8();
            if (m.read_bit(b) != 0) { m.write_bit(b, 0); rel_branch(m, rel); }
            cycles = 2;
            break;
        }
        case 0x20: // JB bit, rel
        {
            char b = m.fetch8(); char rel = m.fetch8();
            if (m.read_bit(b) != 0) rel_branch(m, rel);
            cycles = 2;
            break;
        }
        case 0x30: // JNB bit, rel
        {
            char b = m.fetch8(); char rel = m.fetch8();
            if (m.read_bit(b) == 0) rel_branch(m, rel);
            cycles = 2;
            break;
        }
        case 0x40: { char rel = m.fetch8(); if ((m.sfr[mcs51::SFR_PSW - 0x80] & mcs51::PSW_CY) != 0) rel_branch(m, rel); cycles = 2; break; } // JC
        case 0x50: { char rel = m.fetch8(); if ((m.sfr[mcs51::SFR_PSW - 0x80] & mcs51::PSW_CY) == 0) rel_branch(m, rel); cycles = 2; break; } // JNC
        case 0x60: { char rel = m.fetch8(); if (m.acc() == 0) rel_branch(m, rel); cycles = 2; break; } // JZ
        case 0x70: { char rel = m.fetch8(); if (m.acc() != 0) rel_branch(m, rel); cycles = 2; break; } // JNZ
        case 0x80: { char rel = m.fetch8(); rel_branch(m, rel); cycles = 2; break; } // SJMP

        // ADD / ADDC / SUBB
        case 0x24: alu_add(m, m.fetch8(), false); break;
        case 0x25: alu_add(m, m.read_direct(m.fetch8()), false); break;
        case 0x26: case 0x27: alu_add(m, m.read_indirect(m.iram[m.reg_addr(op & 1)]), false); break;
        case 0x28..0x2F: alu_add(m, m.iram[m.reg_addr(op & 7)], false); break;

        case 0x34: alu_add(m, m.fetch8(), true); break;
        case 0x35: alu_add(m, m.read_direct(m.fetch8()), true); break;
        case 0x36: case 0x37: alu_add(m, m.read_indirect(m.iram[m.reg_addr(op & 1)]), true); break;
        case 0x38..0x3F: alu_add(m, m.iram[m.reg_addr(op & 7)], true); break;

        case 0x94: alu_subb(m, m.fetch8()); break;
        case 0x95: alu_subb(m, m.read_direct(m.fetch8())); break;
        case 0x96: case 0x97: alu_subb(m, m.read_indirect(m.iram[m.reg_addr(op & 1)])); break;
        case 0x98..0x9F: alu_subb(m, m.iram[m.reg_addr(op & 7)]); break;

        // ORL / ANL / XRL
        case 0x42: { char d = m.fetch8(); m.write_direct(d, m.read_direct(d) | m.acc()); break; }
        case 0x43: { char d = m.fetch8(); char k = m.fetch8(); m.write_direct(d, m.read_direct(d) | k); cycles = 2; break; }
        case 0x44: m.set_acc(m.acc() | m.fetch8()); break;
        case 0x45: m.set_acc(m.acc() | m.read_direct(m.fetch8())); break;
        case 0x46: case 0x47: m.set_acc(m.acc() | m.read_indirect(m.iram[m.reg_addr(op & 1)])); break;
        case 0x48..0x4F: m.set_acc(m.acc() | m.iram[m.reg_addr(op & 7)]); break;

        case 0x52: { char d = m.fetch8(); m.write_direct(d, m.read_direct(d) & m.acc()); break; }
        case 0x53: { char d = m.fetch8(); char k = m.fetch8(); m.write_direct(d, m.read_direct(d) & k); cycles = 2; break; }
        case 0x54: m.set_acc(m.acc() & m.fetch8()); break;
        case 0x55: m.set_acc(m.acc() & m.read_direct(m.fetch8())); break;
        case 0x56: case 0x57: m.set_acc(m.acc() & m.read_indirect(m.iram[m.reg_addr(op & 1)])); break;
        case 0x58..0x5F: m.set_acc(m.acc() & m.iram[m.reg_addr(op & 7)]); break;

        case 0x62: { char d = m.fetch8(); m.write_direct(d, m.read_direct(d) ^ m.acc()); break; }
        case 0x63: { char d = m.fetch8(); char k = m.fetch8(); m.write_direct(d, m.read_direct(d) ^ k); cycles = 2; break; }
        case 0x64: m.set_acc(m.acc() ^ m.fetch8()); break;
        case 0x65: m.set_acc(m.acc() ^ m.read_direct(m.fetch8())); break;
        case 0x66: case 0x67: m.set_acc(m.acc() ^ m.read_indirect(m.iram[m.reg_addr(op & 1)])); break;
        case 0x68..0x6F: m.set_acc(m.acc() ^ m.iram[m.reg_addr(op & 7)]); break;

        // Bit ops
        case 0x72: // ORL C, bit
        {
            char b = m.read_bit(m.fetch8());
            if (b != 0) m.sfr[mcs51::SFR_PSW - 0x80] |= mcs51::PSW_CY;
            cycles = 2;
            break;
        }
        case 0x82: // ANL C, bit
        {
            char b = m.read_bit(m.fetch8());
            if (b == 0) m.sfr[mcs51::SFR_PSW - 0x80] &= (char)(~mcs51::PSW_CY);
            cycles = 2;
            break;
        }
        case 0x92: // MOV bit, C
        {
            char b = m.fetch8();
            char c_bit = (m.sfr[mcs51::SFR_PSW - 0x80] & mcs51::PSW_CY) != 0 ? 1 : 0;
            m.write_bit(b, c_bit);
            cycles = 2;
            break;
        }
        case 0xA2: // MOV C, bit
        {
            char b = m.read_bit(m.fetch8());
            if (b != 0) { m.sfr[mcs51::SFR_PSW - 0x80] |= mcs51::PSW_CY; }
            else { m.sfr[mcs51::SFR_PSW - 0x80] &= (char)(~mcs51::PSW_CY); }
            break;
        }
        case 0xB2: { char b = m.fetch8(); m.write_bit(b, m.read_bit(b) ^ 1); break; } // CPL bit
        case 0xC2: m.write_bit(m.fetch8(), 0); break; // CLR bit
        case 0xD2: m.write_bit(m.fetch8(), 1); break; // SETB bit
        case 0xB3: m.sfr[mcs51::SFR_PSW - 0x80] ^= mcs51::PSW_CY; break; // CPL C
        case 0xC3: m.sfr[mcs51::SFR_PSW - 0x80] &= (char)(~mcs51::PSW_CY); break; // CLR C
        case 0xD3: m.sfr[mcs51::SFR_PSW - 0x80] |= mcs51::PSW_CY; break; // SETB C

        // Special DPTR / JMP / MUL / DIV / DA / SWAP / XCH
        case 0x73: m.pc = (ushort)(m.dptr() + (ushort)m.acc()); cycles = 2; break; // JMP @A+DPTR
        case 0x83: m.set_acc(m.code[(ushort)(m.pc + (ushort)m.acc())]); cycles = 2; break; // MOVC A, @A+PC
        case 0x93: m.set_acc(m.code[(ushort)(m.dptr() + (ushort)m.acc())]); cycles = 2; break; // MOVC A, @A+DPTR
        case 0x90: // MOV DPTR, #data16
        {
            char hi = m.fetch8(); char lo = m.fetch8();
            m.set_dptr(((ushort)hi << 8) | (ushort)lo);
            cycles = 2;
            break;
        }
        case 0xA3: m.set_dptr((ushort)(m.dptr() + 1)); cycles = 2; break; // INC DPTR

        case 0x84: // DIV AB
        {
            char a = m.acc();
            char b = m.sfr[mcs51::SFR_B - 0x80];
            m.sfr[mcs51::SFR_PSW - 0x80] &= (char)(~(mcs51::PSW_CY | mcs51::PSW_OV));
            if (b == 0)
            {
                m.sfr[mcs51::SFR_PSW - 0x80] |= mcs51::PSW_OV;
            }
            else
            {
                m.set_acc((char)(a / b));
                m.sfr[mcs51::SFR_B - 0x80] = (char)(a % b);
            }
            cycles = 4;
            break;
        }
        case 0xA4: // MUL AB
        {
            ushort prod = (ushort)m.acc() * (ushort)m.sfr[mcs51::SFR_B - 0x80];
            m.sfr[mcs51::SFR_PSW - 0x80] &= (char)(~(mcs51::PSW_CY | mcs51::PSW_OV));
            m.set_acc((char)(prod & 0xFF));
            m.sfr[mcs51::SFR_B - 0x80] = (char)(prod >> 8);
            if (prod > 0xFF) m.sfr[mcs51::SFR_PSW - 0x80] |= mcs51::PSW_OV;
            cycles = 4;
            break;
        }
        case 0xD4: // DA A
        {
            uint a = (uint)m.acc();
            char psw = m.sfr[mcs51::SFR_PSW - 0x80];
            if ((a & 0x0F) > 9 || (psw & mcs51::PSW_AC) != 0) a += 6;
            if ((a & 0xF0) > 0x90 || (psw & mcs51::PSW_CY) != 0 || a > 0xFF)
            {
                a += 0x60;
                psw |= mcs51::PSW_CY;
            }
            m.sfr[mcs51::SFR_PSW - 0x80] = psw;
            m.set_acc((char)(a & 0xFF));
            break;
        }
        case 0xC4: { char a = m.acc(); m.set_acc((char)(((a & 0x0F) << 4) | (a >> 4))); break; } // SWAP A
        case 0xE4: m.set_acc(0); break; // CLR A
        case 0xF4: m.set_acc(~m.acc()); break; // CPL A
        case 0xA5: m.halted = true; break; // Reserved 0xA5 used as test-end halt sentinel

        // MOV variants
        case 0x74: m.set_acc(m.fetch8()); break;
        case 0x75: { char d = m.fetch8(); char k = m.fetch8(); m.write_direct(d, k); cycles = 2; break; }
        case 0x76: case 0x77: { m.write_indirect(m.iram[m.reg_addr(op & 1)], m.fetch8()); break; }
        case 0x78..0x7F: m.iram[m.reg_addr(op & 7)] = m.fetch8(); break;

        case 0x85: { char src = m.fetch8(); char dst = m.fetch8(); m.write_direct(dst, m.read_direct(src)); cycles = 2; break; }
        case 0x86: case 0x87: { char d = m.fetch8(); m.write_direct(d, m.read_indirect(m.iram[m.reg_addr(op & 1)])); cycles = 2; break; }
        case 0x88..0x8F: { char d = m.fetch8(); m.write_direct(d, m.iram[m.reg_addr(op & 7)]); cycles = 2; break; }

        case 0xA6: case 0xA7: { char d = m.fetch8(); m.write_indirect(m.iram[m.reg_addr(op & 1)], m.read_direct(d)); cycles = 2; break; }
        case 0xA8..0xAF: { char d = m.fetch8(); m.iram[m.reg_addr(op & 7)] = m.read_direct(d); cycles = 2; break; }

        case 0xE5: m.set_acc(m.read_direct(m.fetch8())); break;
        case 0xE6: case 0xE7: m.set_acc(m.read_indirect(m.iram[m.reg_addr(op & 1)])); break;
        case 0xE8..0xEF: m.set_acc(m.iram[m.reg_addr(op & 7)]); break;

        case 0xF5: m.write_direct(m.fetch8(), m.acc()); break;
        case 0xF6: case 0xF7: m.write_indirect(m.iram[m.reg_addr(op & 1)], m.acc()); break;
        case 0xF8..0xFF: m.iram[m.reg_addr(op & 7)] = m.acc(); break;

        // PUSH / POP
        case 0xC0: m.push8(m.read_direct(m.fetch8())); cycles = 2; break;
        case 0xD0: m.write_direct(m.fetch8(), m.pop8()); cycles = 2; break;

        // XCH / XCHD
        case 0xC5: { char d = m.fetch8(); char tmp = m.read_direct(d); m.write_direct(d, m.acc()); m.set_acc(tmp); break; }
        case 0xC6: case 0xC7: { char addr = m.iram[m.reg_addr(op & 1)]; char tmp = m.read_indirect(addr); m.write_indirect(addr, m.acc()); m.set_acc(tmp); break; }
        case 0xC8..0xCF: { char ra = m.reg_addr(op & 7); char tmp = m.iram[ra]; m.iram[ra] = m.acc(); m.set_acc(tmp); break; }
        case 0xD6: case 0xD7: // XCHD A, @Ri
        {
            char addr = m.iram[m.reg_addr(op & 1)];
            char mem_v = m.read_indirect(addr);
            char a = m.acc();
            m.write_indirect(addr, (char)((mem_v & 0xF0) | (a & 0x0F)));
            m.set_acc((char)((a & 0xF0) | (mem_v & 0x0F)));
            break;
        }

        // MOVX
        case 0xE0: m.set_acc(m.xdata[m.dptr()]); cycles = 2; break;
        case 0xE2: case 0xE3: { ushort p = ((ushort)m.sfr[mcs51::SFR_P2 - 0x80] << 8) | (ushort)m.iram[m.reg_addr(op & 1)]; m.set_acc(m.xdata[p]); cycles = 2; break; }
        case 0xF0: m.xdata[m.dptr()] = m.acc(); cycles = 2; break;
        case 0xF2: case 0xF3: { ushort p = ((ushort)m.sfr[mcs51::SFR_P2 - 0x80] << 8) | (ushort)m.iram[m.reg_addr(op & 1)]; m.xdata[p] = m.acc(); cycles = 2; break; }

        // CJNE / DJNZ
        case 0xB4: // CJNE A, #data, rel
        {
            char imm = m.fetch8(); char rel = m.fetch8();
            char a = m.acc();
            if (a < imm) { m.sfr[mcs51::SFR_PSW - 0x80] |= mcs51::PSW_CY; }
            else { m.sfr[mcs51::SFR_PSW - 0x80] &= (char)(~mcs51::PSW_CY); }
            if (a != imm) rel_branch(m, rel);
            cycles = 2;
            break;
        }
        case 0xB5: // CJNE A, direct, rel
        {
            char val = m.read_direct(m.fetch8()); char rel = m.fetch8();
            char a = m.acc();
            if (a < val) { m.sfr[mcs51::SFR_PSW - 0x80] |= mcs51::PSW_CY; }
            else { m.sfr[mcs51::SFR_PSW - 0x80] &= (char)(~mcs51::PSW_CY); }
            if (a != val) rel_branch(m, rel);
            cycles = 2;
            break;
        }
        case 0xB6: case 0xB7: // CJNE @Ri, #data, rel
        {
            char val = m.read_indirect(m.iram[m.reg_addr(op & 1)]);
            char imm = m.fetch8(); char rel = m.fetch8();
            if (val < imm) { m.sfr[mcs51::SFR_PSW - 0x80] |= mcs51::PSW_CY; }
            else { m.sfr[mcs51::SFR_PSW - 0x80] &= (char)(~mcs51::PSW_CY); }
            if (val != imm) rel_branch(m, rel);
            cycles = 2;
            break;
        }
        case 0xB8..0xBF: // CJNE Rn, #data, rel
        {
            char val = m.iram[m.reg_addr(op & 7)];
            char imm = m.fetch8(); char rel = m.fetch8();
            if (val < imm) { m.sfr[mcs51::SFR_PSW - 0x80] |= mcs51::PSW_CY; }
            else { m.sfr[mcs51::SFR_PSW - 0x80] &= (char)(~mcs51::PSW_CY); }
            if (val != imm) rel_branch(m, rel);
            cycles = 2;
            break;
        }
        case 0xD5: // DJNZ direct, rel
        {
            char d = m.fetch8(); char rel = m.fetch8();
            char v = (char)(m.read_direct(d) - 1);
            m.write_direct(d, v);
            if (v != 0) rel_branch(m, rel);
            cycles = 2;
            break;
        }
        case 0xD8..0xDF: // DJNZ Rn, rel
        {
            char ra = m.reg_addr(op & 7);
            char rel = m.fetch8();
            m.iram[ra]--;
            if (m.iram[ra] != 0) rel_branch(m, rel);
            cycles = 2;
            break;
        }
        default: break;
    }

    m.advance_cycles(cycles);
}
