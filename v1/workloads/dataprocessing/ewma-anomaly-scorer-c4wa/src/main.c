extern int benchmark() {
    int *ewma = (int *)1024;
    int *edev = (int *)1280;
    int *spikes = (int *)1536;
    int ch = 8;
    int steps = 512;
    int c;
    int t;
    int x;
    int diff;
    int adiff;
    int z;
    int rng = 246813579;
    int checksum = 141421356;

    for (c = 0; c < ch; c = c + 1) {
        ewma[c] = 512 * 16;
        edev[c] = 64 * 16;
        spikes[c] = 0;
    }

    for (t = 0; t < steps; t = t + 1) {
        for (c = 0; c < ch; c = c + 1) {
            rng = rng * 1664525 + 1013904223;
            x = (512 + ((rng >> 20) & 127) - 64 + ((t + c * 7) & 31)) << 4;
            if (((t + c * 19) & 63) == 11) {
                x = x + (380 << 4);
            }
            diff = x - ewma[c];
            adiff = diff;
            if (adiff < 0) {
                adiff = -adiff;
            }
            z = (adiff << 6) / (edev[c] + 256);
            if (z > 192) {
                spikes[c] = spikes[c] + 1;
                checksum = (checksum * 31) ^ (t * 17 + c * 3 + z);
            }
            ewma[c] = ewma[c] + (diff >> 3);
            edev[c] = edev[c] + ((adiff - edev[c]) >> 3);
        }
    }

    for (c = 0; c < ch; c = c + 1) {
        checksum = (checksum * 16777619) ^ (ewma[c] + edev[c] * 7 + spikes[c] * 1009);
    }
    return checksum;
}
