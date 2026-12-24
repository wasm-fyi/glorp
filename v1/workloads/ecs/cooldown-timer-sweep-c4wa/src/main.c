extern int benchmark() {
    int *cd = (int *)1024;
    int *base_cd = (int *)6144;
    int *state = (int *)11264;
    int *charges = (int *)16384;
    int total = 1024;
    int i;
    int tick;
    int transitions = 0;
    int rng = 159265358;
    int checksum = 331662479;

    for (i = 0; i < total; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        base_cd[i] = 4 + ((rng >> 20) & 15);
        cd[i] = (rng >> 14) & 15;
        state[i] = (rng >> 12) & 3;
        charges[i] = 1 + ((rng >> 10) & 3);
    }

    for (tick = 0; tick < 40; tick = tick + 1) {
        for (i = 0; i < total; i = i + 1) {
            if (cd[i] > 0) {
                cd[i] = cd[i] - 1;
                if (cd[i] == 0) {
                    transitions = transitions + 1;
                    if (state[i] == 0) {
                        state[i] = 1;
                        cd[i] = 3;
                    } else if (state[i] == 1) {
                        state[i] = 2;
                        if (charges[i] > 1) {
                            charges[i] = charges[i] - 1;
                            cd[i] = base_cd[i] >> 1;
                        } else {
                            cd[i] = base_cd[i];
                        }
                    } else if (state[i] == 2) {
                        state[i] = 0;
                        charges[i] = charges[i] + 1;
                        if (charges[i] > 4) {
                            charges[i] = 4;
                        }
                        cd[i] = 2 + (tick & 3);
                    } else {
                        state[i] = 0;
                        cd[i] = base_cd[i];
                    }
                }
            } else {
                state[i] = (state[i] + 1) & 3;
                cd[i] = base_cd[i];
                transitions = transitions + 1;
            }
        }
    }

    for (i = 0; i < total; i = i + 1) {
        checksum = (checksum * 16777619) ^ (state[i] * 257 + cd[i] * 13 + charges[i]);
    }
    return checksum ^ (transitions * 65521);
}
