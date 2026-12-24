extern int benchmark() {
    int *lo = (int *)1024;
    int *hi = (int *)2048;
    int max_blk = 64;
    int seed = 71829304;
    int digest = 5381;

    for (int conn = 0; conn < 8; conn++) {
        int rcv_nxt = 1000;
        int nblk = 0;

        for (int ev = 0; ev < 220; ev++) {
            seed = seed * 1664525 + 1013904223;
            int offset = ((seed >> 16) & 63) * 16;
            if ((ev & 3) == 0) offset = 0;
            int seg_len = 16 + (((seed >> 22) & 3) * 16);
            int s = rcv_nxt + offset;
            int e = s + seg_len;

            if (e <= rcv_nxt) continue;
            if (s < rcv_nxt) s = rcv_nxt;

            int pos = 0;
            for (; pos < nblk && hi[pos] < s; ) {
                pos++;
            }

            int m_lo = s;
            int m_hi = e;
            int end_pos = pos;
            for (; end_pos < nblk && lo[end_pos] <= m_hi; ) {
                if (lo[end_pos] < m_lo) m_lo = lo[end_pos];
                if (hi[end_pos] > m_hi) m_hi = hi[end_pos];
                end_pos++;
            }

            int removed = end_pos - pos;
            if (removed == 0) {
                if (nblk < max_blk) {
                    for (int k = nblk; k > pos; k--) {
                        lo[k] = lo[k - 1];
                        hi[k] = hi[k - 1];
                    }
                    lo[pos] = m_lo;
                    hi[pos] = m_hi;
                    nblk++;
                }
            } else {
                lo[pos] = m_lo;
                hi[pos] = m_hi;
                int shift = removed - 1;
                if (shift > 0) {
                    for (int k = pos + 1; k + shift < nblk; k++) {
                        lo[k] = lo[k + shift];
                        hi[k] = hi[k + shift];
                    }
                    nblk -= shift;
                }
            }

            if (nblk > 0 && lo[0] == rcv_nxt) {
                rcv_nxt = hi[0];
                for (int k = 1; k < nblk; k++) {
                    lo[k - 1] = lo[k];
                    hi[k - 1] = hi[k];
                }
                nblk--;
            }

            digest = ((digest << 5) + digest) ^ (rcv_nxt + nblk * 13);
        }
    }

    return digest;
}
