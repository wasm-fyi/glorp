void build_sine_lut(int *lut) {
    int i;
    int x;
    int val;
    for (i = 0; i < 256; i = i + 1) {
        if (i < 128) {
            x = i;
            val = (x * (128 - x)) >> 2;
        } else {
            x = i - 128;
            val = -((x * (128 - x)) >> 2);
        }
        lut[i] = val;
    }
}

int synth_bell_strike(int *lut, int c_inc, int m_inc, int mod_depth, int c_decay, int m_decay, int samples) {
    int n;
    int c_phase = 0;
    int m_phase = 0;
    int c_env = 4096;
    int m_env = 4096;
    int mod_sig;
    int c_idx;
    int sample;
    int hash = 216613626;

    for (n = 0; n < samples; n = n + 1) {
        mod_sig = (lut[(m_phase >> 8) & 255] * m_env) >> 12;
        c_idx = ((c_phase >> 8) + ((mod_sig * mod_depth) >> 10)) & 255;
        sample = (lut[c_idx] * c_env) >> 12;

        hash = (hash * 33) ^ sample;

        c_phase = (c_phase + c_inc) & 65535;
        m_phase = (m_phase + m_inc) & 65535;
        if ((n & 7) == 7) {
            c_env = (c_env * c_decay) >> 12;
            m_env = (m_env * m_decay) >> 12;
        }
    }
    return hash;
}

extern int benchmark() {
    int *lut = (int *)1024;
    int checksum = 610800471;

    build_sine_lut(lut);

    checksum = checksum ^ synth_bell_strike(lut, 312, 441, 900, 4050, 3980, 1024);
    checksum = (checksum * 16777619) ^ synth_bell_strike(lut, 468, 1291, 720, 4030, 3940, 1024);
    checksum = (checksum * 16777619) ^ synth_bell_strike(lut, 624, 3369, 540, 4010, 3890, 1024);
    checksum = (checksum * 16777619) ^ synth_bell_strike(lut, 234, 646, 1020, 4065, 4000, 1024);

    return checksum;
}
