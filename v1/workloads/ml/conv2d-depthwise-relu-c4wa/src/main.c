int relu6_q(int x) {
    if (x < 0) return 0;
    if (x > 384) return 384;
    return x;
}

extern int benchmark() {
    int *inp = (int *)1024;
    int *ker = (int *)12288;
    int *mid = (int *)14336;
    int *out = (int *)24576;
    int C = 4;
    int H = 24;
    int W = 24;
    int MH = 22;
    int MW = 22;
    int OH = 11;
    int OW = 11;
    int seed = 44556677;

    for (int i = 0; i < C * H * W; i++) {
        seed = seed * 1664525 + 1013904223;
        inp[i] = ((seed >> 18) & 511) - 128;
    }
    for (int i = 0; i < C * 9; i++) {
        seed = seed * 1664525 + 1013904223;
        ker[i] = ((seed >> 20) & 63) - 24;
    }

    for (int c = 0; c < C; c++) {
        int ibase = c * H * W;
        int kbase = c * 9;
        int mbase = c * MH * MW;
        for (int y = 0; y < MH; y++) {
            for (int x = 0; x < MW; x++) {
                int acc = 0;
                for (int ky = 0; ky < 3; ky++) {
                    int row = ibase + (y + ky) * W + x;
                    for (int kx = 0; kx < 3; kx++) {
                        acc += inp[row + kx] * ker[kbase + ky * 3 + kx];
                    }
                }
                mid[mbase + y * MW + x] = relu6_q(acc >> 6);
            }
        }

        int obase = c * OH * OW;
        for (int y = 0; y < OH; y++) {
            for (int x = 0; x < OW; x++) {
                int r0 = mbase + (y * 2) * MW + (x * 2);
                int r1 = r0 + MW;
                int mx = mid[r0];
                if (mid[r0 + 1] > mx) mx = mid[r0 + 1];
                if (mid[r1] > mx) mx = mid[r1];
                if (mid[r1 + 1] > mx) mx = mid[r1 + 1];
                out[obase + y * OW + x] = mx;
            }
        }
    }

    int digest = 216613626;
    for (int i = 0; i < C * OH * OW; i++) {
        digest = (digest ^ out[i]) * 16777619;
    }
    return digest;
}
