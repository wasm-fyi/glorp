extern int benchmark() {
    int *v = (int *)1024;
    int *fb = (int *)2048;
    int *mem = (int *)4096;
    int i;

    for (i = 0; i < 16; i = i + 1) {
        v[i] = 0;
    }
    for (i = 0; i < 256; i = i + 1) {
        fb[i] = 0;
    }
    for (i = 0; i < 4096; i = i + 1) {
        mem[i] = 0;
    }

    mem[600] = 240;
    mem[601] = 144;
    mem[602] = 144;
    mem[603] = 240;

    int pc = 512;
    mem[pc] = 96; mem[pc + 1] = 1;
    mem[pc + 2] = 97; mem[pc + 3] = 2;
    mem[pc + 4] = 98; mem[pc + 5] = 0;
    mem[pc + 6] = 162; mem[pc + 7] = 88;
    mem[pc + 8] = 208; mem[pc + 9] = 20;
    mem[pc + 10] = 112; mem[pc + 11] = 3;
    mem[pc + 12] = 113; mem[pc + 13] = 5;
    mem[pc + 14] = 128; mem[pc + 15] = 20;
    mem[pc + 16] = 130; mem[pc + 17] = 3;
    mem[pc + 18] = 114; mem[pc + 19] = 1;
    mem[pc + 20] = 50; mem[pc + 21] = 40;
    mem[pc + 22] = 18; mem[pc + 23] = 8;
    mem[pc + 24] = 18; mem[pc + 25] = 24;

    int reg_i = 0;
    int step;
    for (step = 0; step < 360; step = step + 1) {
        int hi = mem[pc] & 255;
        int lo = mem[pc + 1] & 255;
        int op = (hi << 8) | lo;
        pc = pc + 2;

        int top = (op >> 12) & 15;
        int x = (op >> 8) & 15;
        int y = (op >> 4) & 15;
        int kk = op & 255;
        int nnn = op & 4095;

        if (top == 1) {
            pc = nnn;
        } else if (top == 3) {
            if (v[x] == kk) {
                pc = pc + 2;
            }
        } else if (top == 6) {
            v[x] = kk;
        } else if (top == 7) {
            v[x] = (v[x] + kk) & 255;
        } else if (top == 8) {
            int sub = op & 15;
            if (sub == 3) {
                v[x] = (v[x] ^ v[y]) & 255;
            } else if (sub == 4) {
                int s = v[x] + v[y];
                v[15] = s >> 8;
                v[x] = s & 255;
            }
        } else if (top == 10) {
            reg_i = nnn;
        } else if (top == 13) {
            int rows = op & 15;
            int px = v[x] & 63;
            int py = v[y] & 31;
            int r;
            v[15] = 0;
            for (r = 0; r < rows; r = r + 1) {
                int spr = mem[(reg_i + r) & 4095] & 255;
                int idx = (((py + r) & 31) * 8) + (px >> 3);
                if ((fb[idx] & spr) != 0) {
                    v[15] = 1;
                }
                fb[idx] = fb[idx] ^ spr;
            }
        }
    }

    int acc = 0;
    for (i = 0; i < 16; i = i + 1) {
        acc = (acc * 31 + v[i]) & 2147483647;
    }
    for (i = 0; i < 256; i = i + 1) {
        acc = acc ^ (fb[i] * (i + 3));
    }
    return acc;
}
