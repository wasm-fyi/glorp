int popcnt32(int x) {
    int c = 0;
    for (int i = 0; i < 32; i++) {
        c += (x >> i) & 1;
    }
    return c;
}

extern int benchmark() {
    int *arr_a = (int *)1024;
    int *arr_b = (int *)2048;
    int *arr_out = (int *)3072;
    int *bmp_a = (int *)6144;
    int *bmp_b = (int *)7168;
    int *bmp_out = (int *)8192;
    int seed = 192837465;
    int acc = 216613626;

    for (int r = 0; r < 16; r++) {
        int na = 160;
        int nb = 160;
        int va = 3;
        int vb = 5;
        for (int i = 0; i < na; i++) {
            seed = seed * 1664525 + 1013904223;
            va += 1 + ((seed >> 16) & 31);
            arr_a[i] = va & 8191;
        }
        for (int i = 0; i < nb; i++) {
            seed = seed * 1664525 + 1013904223;
            vb += 1 + ((seed >> 16) & 31);
            arr_b[i] = vb & 8191;
        }

        int ia = 0;
        int ib = 0;
        int nu = 0;
        int ni = 0;
        for (; ia < na && ib < nb; ) {
            if (arr_a[ia] < arr_b[ib]) {
                arr_out[nu] = arr_a[ia];
                nu++; ia++;
            } else if (arr_b[ib] < arr_a[ia]) {
                arr_out[nu] = arr_b[ib];
                nu++; ib++;
            } else {
                arr_out[nu] = arr_a[ia];
                nu++; ni++; ia++; ib++;
            }
        }
        for (; ia < na; ) { arr_out[nu] = arr_a[ia]; nu++; ia++; }
        for (; ib < nb; ) { arr_out[nu] = arr_b[ib]; nu++; ib++; }

        for (int w = 0; w < 256; w++) {
            seed = seed * 1664525 + 1013904223;
            bmp_a[w] = seed;
            seed = seed * 1664525 + 1013904223;
            bmp_b[w] = seed;
            bmp_out[w] = bmp_a[w] | bmp_b[w];
        }

        for (int i = 0; i < na; i++) {
            int val = arr_a[i];
            int word = (val >> 5) & 255;
            int bit = 1 << (val & 31);
            bmp_out[word] = bmp_out[word] | bit;
        }

        int card_u = 0;
        int card_i = 0;
        for (int w = 0; w < 256; w++) {
            card_u += popcnt32(bmp_out[w]);
            card_i += popcnt32(bmp_a[w] & bmp_b[w]);
        }

        acc = (acc ^ (nu * 131 + ni * 17 + card_u + card_i)) * 16777619;
    }

    return acc;
}
