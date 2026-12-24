int rdv_hash(int a, int b) {
    int x = a ^ (b * 26544357);
    x = (x ^ (x >> 16)) * 45679;
    x = (x ^ (x >> 13)) * 12347;
    return (x ^ (x >> 16)) & 65535;
}

extern int benchmark() {
    int *weight = (int *)1024;
    int *pool_id = (int *)2048;
    int *hits = (int *)3072;
    int pools = 12;
    int i;
    int p;

    for (i = 0; i < pools; i = i + 1) {
        weight[i] = 10 + (i * i * 3) + (i & 3) * 15;
        pool_id[i] = 1000 + i * 7919;
        hits[i] = 0;
    }

    int acc = 0;
    for (i = 0; i < 768; i = i + 1) {
        int req_hash = rdv_hash(i + 17, i * 31 + 5);
        int best_p = 0;
        int best_score = -1;

        for (p = 0; p < pools; p = p + 1) {
            int h = rdv_hash(req_hash, pool_id[p]);
            int score = (h * weight[p]) >> 4;
            if (score > best_score) {
                best_score = score;
                best_p = p;
            }
        }

        hits[best_p] = hits[best_p] + 1;
        acc = (acc * 31 + best_p + (best_score & 255)) & 2147483647;
    }

    for (p = 0; p < pools; p = p + 1) {
        acc = acc ^ (hits[p] * (p + 19));
    }
    return acc;
}
