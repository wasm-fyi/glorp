extern int benchmark() {
    int *p_sparse = (int *)1024;
    int *p_ent = (int *)2048;
    int *px = (int *)3072;
    int *py = (int *)4096;
    int *v_sparse = (int *)5120;
    int *v_ent = (int *)6144;
    int *vx = (int *)7168;
    int *vy = (int *)8192;
    int max_ent = 256;
    int p_cnt = 0;
    int v_cnt = 0;
    int i;
    int tick;
    int e;
    int pi;
    int nx;
    int ny;
    int rng = 741852963;
    int checksum = 223606797;

    for (i = 0; i < max_ent; i = i + 1) {
        p_sparse[i] = -1;
        v_sparse[i] = -1;
    }

    for (i = 0; i < max_ent; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        if (((rng >> 24) & 3) != 0) {
            p_sparse[i] = p_cnt;
            p_ent[p_cnt] = i;
            px[p_cnt] = ((rng >> 12) & 1023) - 512;
            py[p_cnt] = ((rng >> 4) & 1023) - 512;
            p_cnt = p_cnt + 1;
        }
        rng = rng * 1664525 + 1013904223;
        if (((rng >> 24) & 7) < 5) {
            v_sparse[i] = v_cnt;
            v_ent[v_cnt] = i;
            vx[v_cnt] = ((rng >> 16) & 31) - 16;
            vy[v_cnt] = ((rng >> 8) & 31) - 16;
            v_cnt = v_cnt + 1;
        }
    }

    for (tick = 0; tick < 32; tick = tick + 1) {
        for (i = 0; i < v_cnt; i = i + 1) {
            e = v_ent[i];
            pi = p_sparse[e];
            if (pi >= 0) {
                nx = px[pi] + vx[i];
                ny = py[pi] + vy[i];
                if (nx > 512 || nx < -512) {
                    vx[i] = -vx[i];
                    nx = px[pi] + vx[i];
                }
                if (ny > 512 || ny < -512) {
                    vy[i] = -vy[i];
                    ny = py[pi] + vy[i];
                }
                px[pi] = nx;
                py[pi] = ny;
            }
        }
    }

    for (i = 0; i < p_cnt; i = i + 1) {
        checksum = (checksum * 16777619) ^ (p_ent[i] * 31 + px[i] * 7 + py[i]);
    }
    return checksum;
}
