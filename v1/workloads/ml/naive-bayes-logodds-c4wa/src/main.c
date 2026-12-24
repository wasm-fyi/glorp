extern int benchmark() {
    int *prior = (int *)1024;
    int *loglik = (int *)2048;
    int *doc = (int *)5120;
    int C = 8;
    int V = 64;
    int seed = 88112233;

    for (int c = 0; c < C; c++) {
        prior[c] = -200 - (c * 17);
        for (int f = 0; f < V; f++) {
            seed = seed * 1664525 + 1013904223;
            int base = -600 + ((seed >> 20) & 255);
            if ((f & 7) == c) base += 220;
            loglik[c * V + f] = base;
        }
    }

    int digest = 5381;
    for (int d = 0; d < 128; d++) {
        for (int f = 0; f < V; f++) doc[f] = 0;
        int ntok = 16 + (d & 15);
        for (int t = 0; t < ntok; t++) {
            seed = seed * 1664525 + 1013904223;
            int feat = (seed >> 18) & 63;
            doc[feat] = doc[feat] + 1;
        }

        int best_c = 0;
        int best_s = -2000000000;
        int second_s = -2000000000;
        for (int c = 0; c < C; c++) {
            int s = prior[c];
            int row = c * V;
            for (int f = 0; f < V; f++) {
                int cnt = doc[f];
                if (cnt != 0) {
                    s += cnt * loglik[row + f];
                }
            }
            if (s > best_s) {
                second_s = best_s;
                best_s = s;
                best_c = c;
            } else if (s > second_s) {
                second_s = s;
            }
        }

        int margin = best_s - second_s;
        digest = ((digest << 5) + digest) ^ (best_c * 31 + (margin & 255));
    }

    return digest;
}
