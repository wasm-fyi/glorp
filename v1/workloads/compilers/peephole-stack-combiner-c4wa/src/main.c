extern int benchmark() {
    int *op = (int *)1024;
    int *arg = (int *)4096;
    int n = 512;
    int i;
    int pass;
    int w;
    int rewrites = 0;
    int rng = (-889275714);
    int checksum = (-1694144372);

    for (i = 0; i < n; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        op[i] = (int)(((rng >> 24) & 65535) % 6) + 1;
        rng = rng * 1664525 + 1013904223;
        arg[i] = (int)((rng >> 20) & 7);
    }

    for (pass = 0; pass < 4; pass = pass + 1) {
        for (i = 0; i < n - 1; i = i + 1) {
            if (op[i] == 1 && op[i + 1] == 2) {
                op[i] = 0;
                op[i + 1] = 0;
                rewrites = rewrites + 1;
            } else if (op[i] == 1 && arg[i] == 0 && op[i + 1] == 3) {
                op[i] = 0;
                op[i + 1] = 0;
                rewrites = rewrites + 1;
            } else if (op[i] == 1 && arg[i] == 1 && op[i + 1] == 4) {
                op[i] = 0;
                op[i + 1] = 0;
                rewrites = rewrites + 1;
            } else if (op[i] == 1 && arg[i] == 2 && op[i + 1] == 4) {
                arg[i] = 1;
                op[i + 1] = 5;
                rewrites = rewrites + 1;
            } else if (op[i] == 1 && arg[i] == 4 && op[i + 1] == 4) {
                arg[i] = 2;
                op[i + 1] = 5;
                rewrites = rewrites + 1;
            } else if (i + 2 < n && op[i] == 1 && op[i + 1] == 1 && op[i + 2] == 3) {
                arg[i] = arg[i] + arg[i + 1];
                op[i + 1] = 0;
                op[i + 2] = 0;
                rewrites = rewrites + 1;
            }
        }
        w = 0;
        for (i = 0; i < n; i = i + 1) {
            if (op[i] != 0) {
                op[w] = op[i];
                arg[w] = arg[i];
                w = w + 1;
            }
        }
        n = w;
    }

    for (i = 0; i < n; i = i + 1) {
        checksum = (checksum * 16777619) ^ (op[i] * 37 + arg[i]);
    }
    return checksum ^ (rewrites * 65521 + n);
}
