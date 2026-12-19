module tables;

const double PI = 3.14159265358979323846;
const double TAU = 6.28318530717958647692;
const double HALF_PI = 1.57079632679489661923;

fn double sin_d(double x_in) {
    double x = x_in;
    long k = (long)(x * (1.0 / TAU));
    x -= (double)k * TAU;
    if (x > PI) x -= TAU;
    if (x < -PI) x += TAU;
    if (x > HALF_PI) {
        x = PI - x;
    } else if (x < -HALF_PI) {
        x = -PI - x;
    }
    double x2 = x * x;
    double r = 1.0;
    r = 1.0 - x2 * r / 110.0;
    r = 1.0 - x2 * r / 72.0;
    r = 1.0 - x2 * r / 42.0;
    r = 1.0 - x2 * r / 20.0;
    r = 1.0 - x2 * r / 6.0;
    return x * r;
}

fn double cos_d(double x) {
    return sin_d(x + HALF_PI);
}

// Bluetooth A2DP Table 12.10: 8-subband 80-tap prototype half-window (indices 0..39, symmetric around 40).
const float[40] PROTO_8_HALF = {
     0.00000000e+00,  1.56575398e-04,  3.43256425e-04,  5.54620202e-04,
     8.23919506e-04,  1.13992507e-03,  1.47640169e-03,  1.78371725e-03,
     2.01182542e-03,  2.10371989e-03,  1.99454554e-03,  1.61656283e-03,
     9.02154502e-04, -1.78805361e-04, -1.64973098e-03, -3.49717454e-03,
    -5.65949473e-03, -8.02941163e-03, -1.04584443e-02, -1.27472335e-02,
    -1.46525263e-02, -1.59045603e-02, -1.62208471e-02, -1.53184106e-02,
    -1.29371806e-02, -8.85757540e-03, -2.92408442e-03,  4.91578024e-03,
     1.46404076e-02,  2.61098752e-02,  3.90751381e-02,  5.31873032e-02,
     6.79989431e-02,  8.29847578e-02,  9.75753918e-02,  1.11196689e-01,
     1.23264548e-01,  1.33264415e-01,  1.40753505e-01,  1.45389847e-01,
};

// A2DP Table 12.6: Loudness offset table for 8 subbands across 4 sample rates (16k, 32k, 44.1k, 48k)
const int[8] SBC_OFFSET_8_44K = { -2, 0, 0, 0, 0, 0, 0, 1 };

struct SbcTables {
    float[80] proto_ana;
    float[80] proto_syn;
    float[16][8] cos_ana;
    float[8][16] cos_syn;
    char[256] crc_table;
}

fn void init_tables(SbcTables* tbl) {
    for (int i = 0; i < 80; i++) {
        float c;
        if (i < 40) {
            c = PROTO_8_HALF[i];
        } else if (i == 40) {
            c = 0.14697265625f;
        } else {
            c = PROTO_8_HALF[80 - i];
        }
        // Apply PQMF (-1)^floor(i/16) sign alternation per A2DP spec
        float sgn = ((i >> 4) & 1) != 0 ? -1.0f : 1.0f;
        tbl.proto_ana[i] = c * sgn;
        tbl.proto_syn[i] = -8.0f * c * sgn;
    }

    for (int i = 0; i < 8; i++) {
        for (int k = 0; k < 16; k++) {
            tbl.cos_ana[i][k] = (float)cos_d(((double)i + 0.5) * (double)(k - 4) * (PI / 8.0));
            tbl.cos_syn[k][i] = (float)cos_d(((double)i + 0.5) * (double)(k + 4) * (PI / 8.0));
        }
    }

    // CRC-8 table with generator polynomial 0x1D (x^8 + x^4 + x^3 + x^2 + 1)
    for (int i = 0; i < 256; i++) {
        uint crc = (uint)i;
        for (int b = 0; b < 8; b++) {
            if ((crc & 0x80) != 0) {
                crc = ((crc << 1) ^ 0x1D) & 0xFF;
            } else {
                crc = (crc << 1) & 0xFF;
            }
        }
        tbl.crc_table[i] = (char)crc;
    }
}
