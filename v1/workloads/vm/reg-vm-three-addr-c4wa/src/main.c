int run_reg_vm(int *prog, int *regs, int *mem) {
    int pc = 0;
    int steps = 0;
    for (; steps < 8192; steps++) {
        int ins = prog[pc];
        int op = (ins >> 24) & 255;
        int rd = (ins >> 16) & 15;
        int r1 = (ins >> 8) & 15;
        int r2 = ins & 255;
        pc++;
        if (op == 0) break;
        else if (op == 1) regs[rd] = r2;
        else if (op == 2) regs[rd] = regs[r1] + regs[r2 & 15];
        else if (op == 3) regs[rd] = regs[r1] - regs[r2 & 15];
        else if (op == 4) regs[rd] = regs[r1] * regs[r2 & 15];
        else if (op == 5) regs[rd] = regs[r1] ^ regs[r2 & 15];
        else if (op == 6) regs[rd] = mem[regs[r1] & 255];
        else if (op == 7) mem[regs[r1] & 255] = regs[rd];
        else if (op == 8) { if (regs[rd] < regs[r1]) pc = r2; }
        else if (op == 9) regs[rd] = regs[r1] + r2;
    }
    return regs[0];
}

int enc_ins(int op, int rd, int r1, int r2) {
    return (op << 24) | ((rd & 15) << 16) | ((r1 & 15) << 8) | (r2 & 255);
}

extern int benchmark() {
    int *prog = (int *)1024;
    int *regs = (int *)4096;
    int *mem = (int *)8192;
    int round;
    int i;
    int seed = 11335577;
    int acc = -2128831035;

    prog[0] = enc_ins(1, 0, 0, 0);
    prog[1] = enc_ins(1, 1, 0, 0);
    prog[2] = enc_ins(1, 2, 0, 128);
    prog[3] = enc_ins(1, 5, 0, 3);
    prog[4] = enc_ins(6, 3, 1, 0);
    prog[5] = enc_ins(4, 4, 3, 5);
    prog[6] = enc_ins(2, 0, 0, 4);
    prog[7] = enc_ins(5, 0, 0, 3);
    prog[8] = enc_ins(7, 4, 1, 0);
    prog[9] = enc_ins(9, 1, 1, 1);
    prog[10] = enc_ins(8, 1, 2, 4);
    prog[11] = enc_ins(0, 0, 0, 0);

    for (round = 0; round < 32; round++) {
        int res;
        for (i = 0; i < 16; i++) regs[i] = 0;
        for (i = 0; i < 128; i++) {
            seed = seed * 1664525 + 1013904223;
            mem[i] = (seed >> 16) & 1023;
        }
        res = run_reg_vm(prog, regs, mem);
        acc = (acc ^ (res + mem[round & 127])) * 16777619;
    }
    return acc;
}
