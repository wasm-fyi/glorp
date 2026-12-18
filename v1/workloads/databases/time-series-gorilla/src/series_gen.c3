module series_gen;

fn ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15ul;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ul;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebul;
    return z ^ (z >> 31);
}

// Profile 0: Jittered 60s server metrics (small delta-of-delta + gradual CPU drift)
fn void gen_cpu_metrics(long* ts, double* vals, usz n, ulong seed) {
    ulong rng = seed;
    long t = 1734500000;
    double v = 42.5;
    for (usz i = 0; i < n; i++) {
        long jitter = (long)(splitmix64(&rng) % 7) - 3;
        t += 60 + jitter;
        if ((i & 7) == 0) {
            long dv_q = (long)(splitmix64(&rng) % 21) - 10;
            v += (double)dv_q * 0.125;
        }
        ts[i] = t;
        vals[i] = v;
    }
}

// Profile 1: 10ms sensor telemetry with sinusoidal variation + step jumps
fn void gen_sensor_wave(long* ts, double* vals, usz n, ulong seed) {
    ulong rng = seed ^ 0xA5A5_5A5A_1234_5678ul;
    long t = 1734500000000;
    double acc = 100.0;
    for (usz i = 0; i < n; i++) {
        long jitter = (long)(splitmix64(&rng) % 101) - 50;
        t += 10000 + jitter;
        if ((i % 64) == 32) {
            acc += 12.75;
        } else {
            long noise = (long)(splitmix64(&rng) % 33) - 16;
            acc += (double)noise * 0.03125;
        }
        ts[i] = t;
        vals[i] = acc;
    }
}

// Profile 2: Gauge with long constant plateaus + occasional burst timestamps
fn void gen_plateau_gauge(long* ts, double* vals, usz n, ulong seed) {
    ulong rng = seed ^ 0xDEAD_BEEF_CAFE_BABEul;
    long t = 1734600000;
    double v = 1024.0;
    for (usz i = 0; i < n; i++) {
        if ((i % 48) == 0 && i > 0) {
            t += 1500 + (long)(splitmix64(&rng) % 1200);
            v = (double)((splitmix64(&rng) % 500) + 500) * 0.5;
        } else {
            t += 10;
        }
        ts[i] = t;
        vals[i] = v;
    }
}

// Profile 3: Adversarial mixed-sign, zero, large-gap, and bit-diverse doubles
fn void gen_adversarial_series(long* ts, double* vals, usz n, ulong seed) {
    ulong rng = seed ^ 0x0123_4567_89AB_CDEFul;
    long t = 1700000000;
    for (usz i = 0; i < n; i++) {
        ulong r = splitmix64(&rng);
        if ((i % 19) == 0) {
            t += 500000 + (long)(r % 100000);
        } else {
            t += 100 + (long)(r % 500);
        }
        ts[i] = t;
        if ((i % 13) == 0) {
            vals[i] = 0.0;
        } else if ((i % 7) == 0) {
            vals[i] = -((double)(r & 0xFFFFul) / 256.0);
        } else {
            vals[i] = (double)(r & 0xFF_FFFFul) * 0.00390625;
        }
    }
}
