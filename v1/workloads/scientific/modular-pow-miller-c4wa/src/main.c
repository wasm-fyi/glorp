int mod_pow(int base, int exp, int mod) {
    int res = 1;
    int b = base % mod;
    for (; exp > 0; ) {
        if (exp & 1) {
            res = (res * b) % mod;
        }
        b = (b * b) % mod;
        exp = exp >> 1;
    }
    return res;
}

int miller_witness(int a, int n) {
    int d = n - 1;
    int s = 0;
    int x;
    int r;
    for (; (d & 1) == 0; ) {
        d = d >> 1;
        s++;
    }
    x = mod_pow(a, d, n);
    if (x == 1 || x == n - 1) return 1;
    for (r = 1; r < s; r++) {
        x = (x * x) % n;
        if (x == n - 1) return 1;
    }
    return 0;
}

int is_probable_prime(int n) {
    if (n < 2) return 0;
    if (n == 2 || n == 3 || n == 5 || n == 7) return 1;
    if ((n & 1) == 0) return 0;
    if (!miller_witness(2, n)) return 0;
    if (!miller_witness(3, n)) return 0;
    if (!miller_witness(5, n)) return 0;
    if (!miller_witness(7, n)) return 0;
    return 1;
}

extern int benchmark() {
    int *primes = (int *)1024;
    int count = 0;
    int n;
    int acc = -2128831035;

    for (n = 3; n < 32768; n += 2) {
        if (is_probable_prime(n)) {
            if (count < 4096) {
                primes[count] = n;
            }
            count++;
            acc = (acc ^ n) * 16777619;
        }
    }
    acc = (acc ^ count) * 16777619;
    return acc;
}
