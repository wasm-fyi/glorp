extern int benchmark() {
    int *role_allow = (int *)1024;
    int *role_deny = (int *)2048;
    int *rule_pfx = (int *)3072;
    int *rule_mask = (int *)4096;
    int *rule_perm = (int *)5120;
    int i;
    int r;

    for (i = 0; i < 16; i = i + 1) {
        role_allow[i] = ((i * 29 + 7) & 255) | (1 << (i & 7));
        role_deny[i] = ((i * 13 + 3) & 15) << (i & 3);
    }

    for (i = 0; i < 24; i = i + 1) {
        int shift = 4 + (i & 3) * 2;
        rule_mask[i] = 65535 ^ ((1 << shift) - 1);
        rule_pfx[i] = ((i * 257 + 41) & 65535) & rule_mask[i];
        rule_perm[i] = 1 << (i & 7);
    }

    int seed = 424242;
    int allowed_cnt = 0;
    int denied_cnt = 0;
    int acc = 0;

    for (i = 0; i < 1024; i = i + 1) {
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int role_set = (seed >> 16) & 65535;
        int resource = (seed >> 8) & 65535;
        int req_perm = 1 << ((seed >> 4) & 7);

        int eff_allow = 0;
        int eff_deny = 0;
        for (r = 0; r < 16; r = r + 1) {
            if ((role_set & (1 << r)) != 0) {
                eff_allow = eff_allow | role_allow[r];
                eff_deny = eff_deny | role_deny[r];
            }
        }

        int ok = 0;
        if (((eff_allow & req_perm) != 0) && ((eff_deny & req_perm) == 0)) {
            ok = 1;
            for (r = 0; r < 24; r = r + 1) {
                if (((resource & rule_mask[r]) == rule_pfx[r]) && ((req_perm & rule_perm[r]) != 0)) {
                    ok = 0;
                }
            }
        }

        if (ok != 0) {
            allowed_cnt = allowed_cnt + 1;
            acc = (acc * 31 + resource + req_perm) & 2147483647;
        } else {
            denied_cnt = denied_cnt + 1;
            acc = acc ^ (resource + denied_cnt);
        }
    }

    return acc ^ (allowed_cnt * 131) ^ (denied_cnt * 17);
}
