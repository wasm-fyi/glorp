int schoolbook_mul(int *a, int *b, int *out, int n) {
    int i;
    int j;
    for (i = 0; i < 2 * n; i++) out[i] = 0;
    for (i = 0; i < n; i++) {
        int ai = a[i];
        int carry = 0;
        for (j = 0; j < n; j++) {
            int sum = out[i + j] + ai * b[j] + carry;
            out[i + j] = sum & 32767;
            carry = sum >> 15;
        }
        out[i + n] += carry;
    }
    return 0;
}

int karatsuba_mul(int *a, int *b, int *out, int *scratch, int n) {
    int half = n >> 1;
    int *z0 = out;
    int *z2 = out + n;
    int *a_sum = scratch;
    int *b_sum = scratch + half + 1;
    int *z1 = scratch + n + 2;
    int *next_scratch = scratch + 2 * n + 4;
    int i;
    int carry;

    if (n <= 8) {
        return schoolbook_mul(a, b, out, n);
    }

    karatsuba_mul(a, b, z0, next_scratch, half);
    karatsuba_mul(a + half, b + half, z2, next_scratch, half);

    for (i = 0; i < half; i++) {
        a_sum[i] = a[i] + a[half + i];
        b_sum[i] = b[i] + b[half + i];
    }
    karatsuba_mul(a_sum, b_sum, z1, next_scratch, half);

    for (i = 0; i < n; i++) {
        z1[i] = z1[i] - z0[i] - z2[i];
    }
    for (i = 0; i < n; i++) {
        out[half + i] += z1[i];
    }

    carry = 0;
    for (i = 0; i < 2 * n; i++) {
        int v = out[i] + carry;
        int q = v >> 15;
        int r = v - (q << 15);
        out[i] = r;
        carry = q;
    }
    return 0;
}

extern int benchmark() {
    int *a = (int *)1024;
    int *b = (int *)2048;
    int *out = (int *)3072;
    int *scratch = (int *)5120;
    int n = 32;
    int iter;
    int i;
    int seed = 11223344;
    int acc = -2128831035;

    for (iter = 0; iter < 40; iter++) {
        for (i = 0; i < n; i++) {
            seed = seed * 1664525 + 1013904223;
            a[i] = (int)((seed >> 16) & 32767);
            seed = seed * 1664525 + 1013904223;
            b[i] = (int)((seed >> 16) & 32767);
        }
        karatsuba_mul(a, b, out, scratch, n);
        for (i = 0; i < 2 * n; i++) {
            acc = (acc ^ out[i]) * 16777619;
        }
    }
    return (int)acc;
}
