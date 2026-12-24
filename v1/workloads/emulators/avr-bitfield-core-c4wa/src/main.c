extern int benchmark() {
    int *r = (int *)1024;
    int *sram = (int *)2048;
    int i;

    for (i = 0; i < 32; i = i + 1) {
        r[i] = (i * 19 + 5) & 255;
    }
    for (i = 0; i < 128; i = i + 1) {
        sram[i] = (i * 7 + 3) & 255;
    }

    int carry = 0;
    int zero = 0;
    int neg = 0;
    int cyc;

    for (cyc = 0; cyc < 512; cyc = cyc + 1) {
        int op = cyc & 7;
        int rd = (cyc * 3 + 1) & 31;
        int rr = (cyc * 5 + 7) & 31;
        int res = 0;

        if (op == 0) {
            int s = r[rd] + r[rr];
            carry = (s >> 8) & 1;
            res = s & 255;
            r[rd] = res;
        } else if (op == 1) {
            int s = r[rd] + r[rr] + carry;
            carry = (s >> 8) & 1;
            res = s & 255;
            r[rd] = res;
        } else if (op == 2) {
            int d = r[rd] - r[rr];
            if (d < 0) {
                carry = 1;
            } else {
                carry = 0;
            }
            res = d & 255;
            r[rd] = res;
        } else if (op == 3) {
            carry = (r[rd] >> 7) & 1;
            res = (r[rd] << 1) & 255;
            r[rd] = res;
        } else if (op == 4) {
            int nc = r[rd] & 1;
            res = ((r[rd] >> 1) | (carry << 7)) & 255;
            carry = nc;
            r[rd] = res;
        } else if (op == 5) {
            res = (r[rd] ^ r[rr]) & 255;
            r[rd] = res;
        } else if (op == 6) {
            int addr = (r[rr] ^ cyc) & 127;
            res = (r[rd] + sram[addr]) & 255;
            sram[addr] = res;
        } else {
            int addr = (r[rd] + cyc) & 127;
            res = (r[rd] & sram[addr]) | (carry << 4);
            r[rd] = res & 255;
        }

        if (res == 0) {
            zero = 1;
        } else {
            zero = 0;
        }
        neg = (res >> 7) & 1;
    }

    int acc = (carry << 2) | (zero << 1) | neg;
    for (i = 0; i < 32; i = i + 1) {
        acc = (acc * 33 + r[i]) & 2147483647;
    }
    for (i = 0; i < 128; i = i + 1) {
        acc = acc ^ (sram[i] * (i + 13));
    }
    return acc;
}
