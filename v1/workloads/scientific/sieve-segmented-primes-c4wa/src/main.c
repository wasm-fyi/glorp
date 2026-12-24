extern int benchmark() {
    char *small_sieve = (char *)1024;
    int *base_primes = (int *)2048;
    char *seg = (char *)4096;
    int limit = 65536;
    int seg_odds = 2048;
    int bp_count = 0;
    int i;
    int j;
    int low;
    int prev_prime = 2;
    int prime_count = 1;
    int acc = -2128831035;

    for (i = 0; i < 260; i++) {
        small_sieve[i] = 0;
    }
    for (i = 3; i * i <= 256; i += 2) {
        if (small_sieve[i] == 0) {
            for (j = i * i; j <= 256; j += i + i) {
                small_sieve[j] = 1;
            }
        }
    }
    for (i = 3; i <= 256; i += 2) {
        if (small_sieve[i] == 0) {
            base_primes[bp_count] = i;
            bp_count++;
        }
    }

    for (low = 3; low < limit; low += seg_odds * 2) {
        int high = low + seg_odds * 2;
        if (high > limit) high = limit;
        int count = (high - low + 1) >> 1;
        for (i = 0; i < count; i++) {
            seg[i] = 0;
        }
        for (i = 0; i < bp_count; i++) {
            int p = base_primes[i];
            int start = p * p;
            if (start >= high) break;
            if (start < low) {
                int rem = low % p;
                start = rem == 0 ? low : low + (p - rem);
                if ((start & 1) == 0) start += p;
            }
            for (j = start; j < high; j += p + p) {
                seg[(j - low) >> 1] = 1;
            }
        }
        for (i = 0; i < count; i++) {
            if (seg[i] == 0) {
                int pr = low + (i << 1);
                int gap = pr - prev_prime;
                prev_prime = pr;
                prime_count++;
                acc = (acc ^ (gap * 131 + pr)) * 16777619;
            }
        }
    }
    acc = (acc ^ prime_count) * 16777619;
    return (int)acc;
}
