extern int benchmark() {
    int *debit = (int *)1024;
    int *credit = (int *)2048;
    int *atype = (int *)3072;
    int accts = 64;
    int i;

    for (i = 0; i < accts; i = i + 1) {
        debit[i] = 0;
        credit[i] = 0;
        atype[i] = i & 3;
    }

    int seed = 77331;
    int batch_hash = 0;
    for (i = 0; i < 640; i = i + 1) {
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int a1 = (seed >> 16) & 63;
        int a2 = (seed >> 10) & 63;
        int a3 = (seed >> 4) & 63;
        int amt1 = 10 + ((seed >> 12) & 255);
        int amt2 = 5 + ((seed >> 2) & 127);
        int total = amt1 + amt2;

        debit[a1] = debit[a1] + amt1;
        debit[a2] = debit[a2] + amt2;
        credit[a3] = credit[a3] + total;

        batch_hash = (batch_hash * 33 + a1 + a2 + a3 + total) & 2147483647;
    }

    int sum_d = 0;
    int sum_c = 0;
    int net_assets = 0;
    int acc = batch_hash;

    for (i = 0; i < accts; i = i + 1) {
        sum_d = sum_d + debit[i];
        sum_c = sum_c + credit[i];
        int bal = debit[i] - credit[i];
        if (atype[i] == 0 || atype[i] == 3) {
            net_assets = net_assets + bal;
        } else {
            net_assets = net_assets - bal;
        }
        acc = acc ^ (bal * (i + 7));
    }

    int zero_check = sum_d - sum_c;
    if (zero_check != 0) {
        return 0;
    }
    return acc ^ (sum_d * 5) ^ net_assets;
}
