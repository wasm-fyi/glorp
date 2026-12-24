int r_imm_i(int ins) {
    int v = (ins >> 20) & 4095;
    if ((v & 2048) != 0) {
        v = v - 4096;
    }
    return v;
}

extern int benchmark() {
    int *x = (int *)1024;
    int *ram = (int *)4096;
    int *prog = (int *)24576;
    int i;

    for (i = 0; i < 32; i = i + 1) {
        x[i] = 0;
    }
    for (i = 0; i < 4096; i = i + 1) {
        ram[i] = (i * 17 + 3) & 1023;
    }

    prog[0] = (40 << 20) | (0 << 15) | (0 << 12) | (1 << 7) | 19;
    prog[1] = (1 << 20) | (0 << 15) | (0 << 12) | (2 << 7) | 19;
    prog[2] = (0 << 20) | (0 << 15) | (0 << 12) | (3 << 7) | 19;
    prog[3] = (0 << 20) | (3 << 15) | (2 << 12) | (4 << 7) | 3;
    prog[4] = (4 << 20) | (5 << 15) | (0 << 12) | (5 << 7) | 51;
    prog[5] = (4 << 20) | (5 << 15) | (4 << 12) | (6 << 7) | 51;
    prog[6] = (6 << 20) | (3 << 15) | (2 << 12) | (16 << 7) | 35;
    prog[7] = (4 << 20) | (3 << 15) | (0 << 12) | (3 << 7) | 19;
    prog[8] = (2 << 20) | (1 << 15) | (0 << 12) | (1 << 7) | 51 | (32 << 25);
    prog[9] = (0 << 20) | (1 << 15) | (1 << 12) | (6 << 7) | 99;
    prog[10] = 0;

    int pc = 0;
    int step;
    for (step = 0; step < 400; step = step + 1) {
        int ins = prog[pc];
        if (ins == 0) {
            break;
        }
        int op = ins & 127;
        int rd = (ins >> 7) & 31;
        int f3 = (ins >> 12) & 7;
        int rs1 = (ins >> 15) & 31;
        int rs2 = (ins >> 20) & 31;
        int f7 = (ins >> 25) & 127;
        int next_pc = pc + 1;

        if (op == 19) {
            x[rd] = x[rs1] + r_imm_i(ins);
        } else if (op == 51) {
            if (f3 == 0 && f7 == 32) {
                x[rd] = x[rs1] - x[rs2];
            } else if (f3 == 0) {
                x[rd] = x[rs1] + x[rs2];
            } else if (f3 == 4) {
                x[rd] = x[rs1] ^ x[rs2];
            }
        } else if (op == 3) {
            int addr = ((x[rs1] + r_imm_i(ins)) >> 2) & 4095;
            x[rd] = ram[addr];
        } else if (op == 35) {
            int off = rd;
            int addr = ((x[rs1] + off) >> 2) & 4095;
            ram[addr] = x[rs2];
        } else if (op == 99) {
            if (f3 == 1 && x[rs1] != x[rs2]) {
                next_pc = pc - rd;
            }
        }
        x[0] = 0;
        pc = next_pc;
    }

    int acc = 0;
    for (i = 0; i < 32; i = i + 1) {
        acc = (acc * 31 + x[i]) & 2147483647;
    }
    for (i = 0; i < 64; i = i + 1) {
        acc = acc ^ (ram[i] * (i + 7));
    }
    return acc;
}
