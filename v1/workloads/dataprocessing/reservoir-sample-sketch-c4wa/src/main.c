extern int benchmark() {
    int *res = (int *)1024;
    int k = 64;
    int n = 2048;
    int trial;
    int i;
    int j;
    int item;
    int r;
    int rng = 135792468;
    int checksum = 161803398;

    for (trial = 0; trial < 4; trial = trial + 1) {
        for (i = 0; i < n; i = i + 1) {
            rng = rng * 1664525 + 1013904223;
            item = ((rng >> 12) & 65535) ^ (i * 31 + trial * 997);
            if (i < k) {
                res[i] = item;
            } else {
                rng = rng * 1664525 + 1013904223;
                r = (rng >> 8) & 16777215;
                j = r % (i + 1);
                if (j < k) {
                    res[j] = item;
                }
            }
        }
        for (i = 0; i < k; i = i + 1) {
            checksum = (checksum * 16777619) ^ res[i];
        }
    }
    return checksum;
}
