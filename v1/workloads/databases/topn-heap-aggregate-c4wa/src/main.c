void heap_sift_down(int *hk, int *hv, int n, int idx) {
    int left;
    int right;
    int smallest;
    int tk;
    int tv;
    for (; ; ) {
        left = idx * 2 + 1;
        right = left + 1;
        smallest = idx;
        if (left < n && (hv[left] < hv[smallest] || (hv[left] == hv[smallest] && hk[left] < hk[smallest]))) {
            smallest = left;
        }
        if (right < n && (hv[right] < hv[smallest] || (hv[right] == hv[smallest] && hk[right] < hk[smallest]))) {
            smallest = right;
        }
        if (smallest == idx) {
            break;
        }
        tk = hk[idx];
        tv = hv[idx];
        hk[idx] = hk[smallest];
        hv[idx] = hv[smallest];
        hk[smallest] = tk;
        hv[smallest] = tv;
        idx = smallest;
    }
}

void heap_sift_up(int *hk, int *hv, int idx) {
    int p;
    int tk;
    int tv;
    for (; idx > 0; ) {
        p = (idx - 1) >> 1;
        if (hv[idx] < hv[p] || (hv[idx] == hv[p] && hk[idx] < hk[p])) {
            tk = hk[idx];
            tv = hv[idx];
            hk[idx] = hk[p];
            hv[idx] = hv[p];
            hk[p] = tk;
            hv[p] = tv;
            idx = p;
        } else {
            break;
        }
    }
}

extern int benchmark() {
    int *rev = (int *)1024;
    int *hk = (int *)4096;
    int *hv = (int *)4352;
    int groups = 256;
    int k = 16;
    int hsize = 0;
    int i;
    int g;
    int amt;
    int rng = 404040404;
    int checksum = 192837465;

    for (i = 0; i < groups; i = i + 1) {
        rev[i] = 0;
    }

    for (i = 0; i < 2048; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        g = (int)((rng >> 20) & 255);
        amt = (int)((rng >> 10) & 511) + 10;
        if ((g & 15) == 3) {
            amt = amt * 3;
        }
        rev[g] = rev[g] + amt;
    }

    for (i = 0; i < groups; i = i + 1) {
        if (hsize < k) {
            hk[hsize] = i;
            hv[hsize] = rev[i];
            heap_sift_up(hk, hv, hsize);
            hsize = hsize + 1;
        } else if (rev[i] > hv[0]) {
            hk[0] = i;
            hv[0] = rev[i];
            heap_sift_down(hk, hv, hsize, 0);
        }
    }

    for (; hsize > 0; ) {
        checksum = (checksum * 16777619) ^ (hk[0] * 1009 + hv[0]);
        hsize = hsize - 1;
        hk[0] = hk[hsize];
        hv[0] = hv[hsize];
        heap_sift_down(hk, hv, hsize, 0);
    }
    return checksum;
}
