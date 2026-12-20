module cb_opcodes;

import cpu;

void exec_cb(ref Lr35902 c) nothrow @nogc {
    ubyte cb = c.fetch8();
    ubyte reg = cb & 7;
    ubyte bit = (cb >> 3) & 7;
    ubyte group = (cb >> 6) & 3;

    ubyte v = c.get_r8(reg);

    if (group == 1) {
        // BIT b, r
        ubyte nf = cast(ubyte)((c.f & FLAG_C) | FLAG_H);
        if ((v & (1 << bit)) == 0) nf |= FLAG_Z;
        c.f = nf;
        return;
    }

    if (group == 2) {
        // RES b, r
        v &= ~cast(ubyte)(1 << bit);
        c.set_r8(reg, v);
        return;
    }

    if (group == 3) {
        // SET b, r
        v |= cast(ubyte)(1 << bit);
        c.set_r8(reg, v);
        return;
    }

    // group == 0: Rotates & shifts
    ubyte res = 0;
    ubyte carry = 0;
    final switch (bit) {
        case 0: // RLC
            carry = (v >> 7) & 1;
            res = cast(ubyte)((v << 1) | carry);
            break;
        case 1: // RRC
            carry = v & 1;
            res = cast(ubyte)((v >> 1) | (carry << 7));
            break;
        case 2: // RL
            carry = (v >> 7) & 1;
            res = cast(ubyte)((v << 1) | ((c.f & FLAG_C) ? 1 : 0));
            break;
        case 3: // RR
            carry = v & 1;
            res = cast(ubyte)((v >> 1) | ((c.f & FLAG_C) ? 0x80 : 0));
            break;
        case 4: // SLA
            carry = (v >> 7) & 1;
            res = cast(ubyte)(v << 1);
            break;
        case 5: // SRA
            carry = v & 1;
            res = cast(ubyte)((v >> 1) | (v & 0x80));
            break;
        case 6: // SWAP
            carry = 0;
            res = cast(ubyte)(((v & 0x0F) << 4) | ((v & 0xF0) >> 4));
            break;
        case 7: // SRL
            carry = v & 1;
            res = cast(ubyte)(v >> 1);
            break;
    }
    c.f = cast(ubyte)((res == 0 ? FLAG_Z : 0) | (carry ? FLAG_C : 0));
    c.set_r8(reg, res);
}
