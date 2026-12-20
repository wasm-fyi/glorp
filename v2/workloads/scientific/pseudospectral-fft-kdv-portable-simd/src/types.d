module types;

enum size_t N_GRID = 256;
enum double DOMAIN_L = 64.0;
enum double TWO_PI = 6.28318530717958647692;

struct C64 {
    double re;
    double im;
}

struct KdvWorkspace {
    C64[N_GRID] u_phys;
    C64[N_GRID] u_hat;
    C64[N_GRID] tmp_phys;
    C64[N_GRID] tmp_hat;

    // IFRK4 stage buffers in Fourier space
    C64[N_GRID] k1;
    C64[N_GRID] k2;
    C64[N_GRID] k3;
    C64[N_GRID] k4;
    C64[N_GRID] stage_hat;

    // Precomputed spectral operators
    double[N_GRID] k_wave;
    C64[N_GRID] exp_half; // exp(+i * k^3 * dt / 2)
    C64[N_GRID] exp_full; // exp(+i * k^3 * dt)
    ubyte[N_GRID] dealias_mask; // 1 if |mode| < N/3, else 0

    // Precomputed radix-2 FFT twiddles & bit-reversal
    C64[N_GRID / 2] tw_fwd;
    C64[N_GRID / 2] tw_inv;
    ushort[N_GRID] bitrev;
}

struct KdvInvariants {
    double mass_i1;
    double momentum_i2;
    double hamiltonian_i3;
    double peak_u;
}
