extern int benchmark() {
    int *op = (int *)1024;
    int *a1 = (int *)2048;
    int *a2 = (int *)3072;
    int *lat = (int *)4096;
    int *val = (int *)5120;
    int *dead = (int *)6144;
    int n = 256;
    int i;
    int pass;
    int changed;
    int o;
    int x;
    int y;
    int nl;
    int nv;
    int dead_branches = 0;
    int rng = (-1737075662);
    int checksum = 287454020;

    for (i = 0; i < n; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        lat[i] = 0;
        val[i] = 0;
        dead[i] = 0;
        if (i < 16) {
            op[i] = 0;
            a1[i] = (int)((rng >> 16) & 255) - 128;
            a2[i] = 0;
            if ((i & 3) == 3) {
                lat[i] = 2;
            } else {
                lat[i] = 1;
                val[i] = a1[i];
            }
        } else {
            o = (int)(((rng >> 24) & 65535) % 6) + 1;
            op[i] = o;
            rng = rng * 1664525 + 1013904223;
            a1[i] = (int)(((rng >> 16) & 65535) % (int)i);
            rng = rng * 1664525 + 1013904223;
            a2[i] = (int)(((rng >> 16) & 65535) % (int)i);
        }
    }

    changed = 1;
    pass = 0;
    for (; changed && pass < 16; ) {
        changed = 0;
        pass = pass + 1;
        for (i = 16; i < n; i = i + 1) {
            o = op[i];
            x = a1[i];
            y = a2[i];
            nl = lat[i];
            nv = val[i];

            if (o == 6) {
                if (lat[x] == 1) {
                    if (val[x] == 0) {
                        dead[i] = 1;
                    } else {
                        dead[i] = 2;
                    }
                    nl = 1;
                    if (val[x] != 0) { nv = val[y]; } else { nv = 0; }
                } else if (lat[x] == 2) {
                    nl = 2;
                }
            } else if (o == 5) {
                if (lat[x] == 2 || lat[y] == 2) {
                    nl = 2;
                } else if (lat[x] == 1 && lat[y] == 1) {
                    if (val[x] == val[y]) {
                        nl = 1;
                        nv = val[x];
                    } else {
                        nl = 2;
                    }
                } else if (lat[x] == 1) {
                    nl = 1;
                    nv = val[x];
                } else if (lat[y] == 1) {
                    nl = 1;
                    nv = val[y];
                }
            } else {
                if (lat[x] == 2 || lat[y] == 2) {
                    nl = 2;
                } else if (lat[x] == 1 && lat[y] == 1) {
                    nl = 1;
                    if (o == 1) {
                        nv = val[x] + val[y];
                    } else if (o == 2) {
                        nv = val[x] - val[y];
                    } else if (o == 3) {
                        nv = val[x] * val[y];
                    } else {
                        nv = val[x] ^ val[y];
                    }
                }
            }

            if (nl != lat[i] || nv != val[i]) {
                lat[i] = nl;
                val[i] = nv;
                changed = 1;
            }
        }
    }

    for (i = 0; i < n; i = i + 1) {
        if (dead[i] != 0) {
            dead_branches = dead_branches + 1;
        }
        checksum = (checksum * 16777619) ^ (lat[i] * 997 + val[i] + dead[i] * 13);
    }
    return checksum ^ (dead_branches * 4099);
}
