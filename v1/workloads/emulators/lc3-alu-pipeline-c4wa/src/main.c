int sext(int val, int bits) {
    int sign = 1 << (bits - 1);
    int mask = (1 << bits) - 1;
    val = val & mask;
    if ((val & sign) != 0) {
        val = val - (1 << bits);
    }
    return val;
}

extern int benchmark() {
    int *reg = (int *)1024;
    int *mem = (int *)2048;
    int i;

    for (i = 0; i < 8; i = i + 1) {
        reg[i] = 0;
    }
    for (i = 0; i < 256; i = i + 1) {
        mem[i] = (i * 37 + 11) & 65535;
    }

    mem[0] = (1 << 12) | (1 << 9) | (1 << 6) | 32 | 12;
    mem[1] = (1 << 12) | (2 << 9) | (2 << 6) | 32 | 1;
    mem[2] = (1 << 12) | (3 << 9) | (3 << 6) | 32 | 15;
    mem[3] = (6 << 12) | (4 << 9) | (1 << 6) | 0;
    mem[4] = (1 << 12) | (0 << 9) | (0 << 6) | 4;
    mem[5] = (9 << 12) | (5 << 9) | (4 << 6) | 63;
    mem[6] = (5 << 12) | (5 << 9) | (5 << 6) | 32 | 15;
    mem[7] = (1 << 12) | (0 << 9) | (0 << 6) | 5;
    mem[8] = (7 << 12) | (0 << 9) | (1 << 6) | 16;
    mem[9] = (1 << 12) | (1 << 9) | (1 << 6) | 2;
    mem[10] = (1 << 12) | (3 << 9) | (3 << 6) | 32 | 31;
    mem[11] = (0 << 12) | (1 << 9) | (512 - 9);
    mem[12] = (0 << 12) | (7 << 9) | (512 - 1);

    int pc = 0;
    int cc = 2;
    int step;
    for (step = 0; step < 300; step = step + 1) {
        int instr = mem[pc & 255];
        pc = (pc + 1) & 255;
        int op = (instr >> 12) & 15;
        int dr = (instr >> 9) & 7;
        int sr1 = (instr >> 6) & 7;
        int res = -1;

        if (op == 1) {
            if ((instr & 32) != 0) {
                res = (reg[sr1] + sext(instr, 5)) & 65535;
            } else {
                res = (reg[sr1] + reg[instr & 7]) & 65535;
            }
            reg[dr] = res;
        } else if (op == 5) {
            if ((instr & 32) != 0) {
                res = (reg[sr1] & sext(instr, 5)) & 65535;
            } else {
                res = (reg[sr1] & reg[instr & 7]) & 65535;
            }
            reg[dr] = res;
        } else if (op == 9) {
            res = (~reg[sr1]) & 65535;
            reg[dr] = res;
        } else if (op == 6) {
            int addr = (reg[sr1] + sext(instr, 6)) & 255;
            res = mem[addr];
            reg[dr] = res;
        } else if (op == 7) {
            int addr = (reg[sr1] + sext(instr, 6)) & 255;
            mem[addr] = reg[dr];
        } else if (op == 0) {
            if ((dr & cc) != 0) {
                pc = (pc + sext(instr, 9)) & 255;
            }
        }

        if (res >= 0) {
            if (res == 0) {
                cc = 2;
            } else if ((res & 32768) != 0) {
                cc = 4;
            } else {
                cc = 1;
            }
        }
    }

    int acc = cc;
    for (i = 0; i < 8; i = i + 1) {
        acc = (acc * 31 + reg[i]) & 2147483647;
    }
    for (i = 16; i < 64; i = i + 1) {
        acc = acc ^ (mem[i] * (i + 1));
    }
    return acc;
}
