int is_tx_visible(int tx, int snap_wm, int *tx_status, int *tx_cts) {
    if (tx <= 0) {
        return 0;
    }
    if (tx_status[tx] != 1) {
        return 0;
    }
    if (tx_cts[tx] <= snap_wm) {
        return 1;
    }
    return 0;
}

extern int benchmark() {
    int *tx_status = (int *)1024;
    int *tx_cts = (int *)2048;
    int *head = (int *)3072;
    int *v_xmin = (int *)4096;
    int *v_xmax = (int *)8192;
    int *v_val = (int *)12288;
    int *v_next = (int *)16384;
    int n_tx = 200;
    int n_tup = 128;
    int n_ver = 0;
    int i;
    int j;
    int chain_len;
    int prev;
    int snap;
    int wm;
    int cur;
    int vis_sum;
    int vis_cnt;
    int rng = 123498765;
    int checksum = 87654321;

    tx_status[0] = 0;
    tx_cts[0] = 0;
    for (i = 1; i < n_tx; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        if (((rng >> 24) & 7) == 0) {
            tx_status[i] = 2;
            tx_cts[i] = 0;
        } else if (((rng >> 24) & 7) == 1) {
            tx_status[i] = 0;
            tx_cts[i] = 0;
        } else {
            tx_status[i] = 1;
            tx_cts[i] = i * 3 + (int)((rng >> 20) & 7);
        }
    }

    for (i = 0; i < n_tup; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        chain_len = 2 + (int)((rng >> 24) & 3);
        prev = -1;
        for (j = 0; j < chain_len; j = j + 1) {
            rng = rng * 1664525 + 1013904223;
            v_xmin[n_ver] = 1 + (int)(((rng >> 18) & 65535) % 180);
            if (j < chain_len - 1) {
                v_xmax[n_ver] = v_xmin[n_ver] + 5 + (int)((rng >> 12) & 15);
                if (v_xmax[n_ver] >= n_tx) {
                    v_xmax[n_ver] = 0;
                }
            } else {
                v_xmax[n_ver] = 0;
            }
            v_val[n_ver] = (int)((rng >> 8) & 1023) + i;
            v_next[n_ver] = prev;
            prev = n_ver;
            n_ver = n_ver + 1;
        }
        head[i] = prev;
    }

    for (snap = 1; snap <= 16; snap = snap + 1) {
        wm = snap * 36;
        vis_sum = 0;
        vis_cnt = 0;
        for (i = 0; i < n_tup; i = i + 1) {
            cur = head[i];
            for (; cur >= 0; ) {
                if (is_tx_visible(v_xmin[cur], wm, tx_status, tx_cts)) {
                    if (!is_tx_visible(v_xmax[cur], wm, tx_status, tx_cts)) {
                        vis_sum = vis_sum + v_val[cur];
                        vis_cnt = vis_cnt + 1;
                        break;
                    }
                }
                cur = v_next[cur];
            }
        }
        checksum = (checksum * 16777619) ^ (vis_sum * 13 + vis_cnt);
    }
    return checksum;
}
