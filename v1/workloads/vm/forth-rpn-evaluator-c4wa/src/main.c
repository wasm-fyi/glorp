int run_forth(int *prog, int entry, int *ds, int *rs, int init_val) {
    int ip = entry;
    int dsp = 0;
    int rsp = 0;
    int steps = 0;

    ds[dsp] = init_val;
    dsp++;

    for (; steps < 4096; steps++) {
        int op = prog[ip];
        ip++;
        if (op == 0) break;
        else if (op == 1) { ds[dsp] = prog[ip]; dsp++; ip++; }
        else if (op == 2) { ds[dsp] = ds[dsp - 1]; dsp++; }
        else if (op == 3) { int t = ds[dsp - 1]; ds[dsp - 1] = ds[dsp - 2]; ds[dsp - 2] = t; }
        else if (op == 4) { ds[dsp] = ds[dsp - 2]; dsp++; }
        else if (op == 5) { dsp--; ds[dsp - 1] = ds[dsp - 1] + ds[dsp]; }
        else if (op == 6) { dsp--; ds[dsp - 1] = ds[dsp - 1] - ds[dsp]; }
        else if (op == 7) { dsp--; ds[dsp - 1] = ds[dsp - 1] * ds[dsp]; }
        else if (op == 8) { rs[rsp] = ip + 1; rsp++; ip = prog[ip]; }
        else if (op == 9) { if (rsp == 0) break; rsp--; ip = rs[rsp]; }
        else if (op == 10) { int tgt = prog[ip]; ip++; dsp--; if (ds[dsp] == 0) ip = tgt; }
        else if (op == 11) { dsp--; }
    }
    return dsp > 0 ? ds[dsp - 1] : 0;
}

extern int benchmark() {
    int *prog = (int *)1024;
    int *ds = (int *)4096;
    int *rs = (int *)8192;
    int i;
    int acc = -2128831035;

    prog[0] = 2; prog[1] = 7; prog[2] = 9;
    prog[4] = 2; prog[5] = 8; prog[6] = 0; prog[7] = 3;
    prog[8] = 1; prog[9] = 3; prog[10] = 7; prog[11] = 5;
    prog[12] = 1; prog[13] = 7; prog[14] = 5; prog[15] = 9;

    prog[20] = 8; prog[21] = 4;
    prog[22] = 2; prog[23] = 1; prog[24] = 1; prog[25] = 6;
    prog[26] = 8; prog[27] = 4;
    prog[28] = 5; prog[29] = 0;

    for (i = 1; i <= 180; i++) {
        int res = run_forth(prog, 20, ds, rs, i);
        acc = (acc ^ res) * 16777619;
    }
    return acc;
}
