module av1_tx_const;

@nogc nothrow:

// AV1 12-bit trigonometric fixed-point constants: round(4096 * cos(k * pi / 64))
enum int COS_BIT = 12;

enum int cospi_1_64  = 4091;
enum int cospi_2_64  = 4076;
enum int cospi_3_64  = 4052;
enum int cospi_4_64  = 4017;
enum int cospi_5_64  = 3973;
enum int cospi_6_64  = 3920;
enum int cospi_7_64  = 3857;
enum int cospi_8_64  = 3784;
enum int cospi_9_64  = 3703;
enum int cospi_10_64 = 3612;
enum int cospi_11_64 = 3513;
enum int cospi_12_64 = 3406;
enum int cospi_13_64 = 3290;
enum int cospi_14_64 = 3166;
enum int cospi_15_64 = 3035;
enum int cospi_16_64 = 2896;
enum int cospi_17_64 = 2751;
enum int cospi_18_64 = 2598;
enum int cospi_19_64 = 2440;
enum int cospi_20_64 = 2276;
enum int cospi_21_64 = 2106;
enum int cospi_22_64 = 1931;
enum int cospi_23_64 = 1751;
enum int cospi_24_64 = 1567;
enum int cospi_25_64 = 1380;
enum int cospi_26_64 = 1189;
enum int cospi_27_64 = 995;
enum int cospi_28_64 = 799;
enum int cospi_29_64 = 601;
enum int cospi_30_64 = 401;
enum int cospi_31_64 = 201;

// sinpi_k_64 == cospi_(32-k)_64
enum int sinpi_1_64  = cospi_31_64;
enum int sinpi_2_64  = cospi_30_64;
enum int sinpi_3_64  = cospi_29_64;
enum int sinpi_4_64  = cospi_28_64;
enum int sinpi_5_64  = cospi_27_64;
enum int sinpi_6_64  = cospi_26_64;
enum int sinpi_7_64  = cospi_25_64;
enum int sinpi_8_64  = cospi_24_64;
enum int sinpi_9_64  = cospi_23_64;
enum int sinpi_10_64 = cospi_22_64;
enum int sinpi_11_64 = cospi_21_64;
enum int sinpi_12_64 = cospi_20_64;
enum int sinpi_13_64 = cospi_19_64;
enum int sinpi_14_64 = cospi_18_64;
enum int sinpi_15_64 = cospi_17_64;
enum int sinpi_16_64 = cospi_16_64;
enum int sinpi_17_64 = cospi_15_64;
enum int sinpi_18_64 = cospi_14_64;
enum int sinpi_19_64 = cospi_13_64;
enum int sinpi_20_64 = cospi_12_64;
enum int sinpi_21_64 = cospi_11_64;
enum int sinpi_22_64 = cospi_10_64;
enum int sinpi_23_64 = cospi_9_64;
enum int sinpi_24_64 = cospi_8_64;
enum int sinpi_25_64 = cospi_7_64;
enum int sinpi_26_64 = cospi_6_64;
enum int sinpi_27_64 = cospi_5_64;
enum int sinpi_28_64 = cospi_4_64;
enum int sinpi_29_64 = cospi_3_64;
enum int sinpi_30_64 = cospi_2_64;
enum int sinpi_31_64 = cospi_1_64;

enum Tx1DType : ubyte {
    DCT,
    ADST,
    FLIPADST,
    IDTX,
}

enum TxType : ubyte {
    DCT_DCT = 0,
    ADST_DCT = 1,
    DCT_ADST = 2,
    ADST_ADST = 3,
    FLIPADST_DCT = 4,
    DCT_FLIPADST = 5,
    FLIPADST_ADST = 6,
    ADST_FLIPADST = 7,
    FLIPADST_FLIPADST = 8,
    IDTX = 9,
    V_DCT = 10,
    H_DCT = 11,
    V_ADST = 12,
    H_ADST = 13,
}

pragma(inline, true)
ulong fnv1aInit() {
    return 14695981039346656037UL;
}

pragma(inline, true)
ulong fnv1aU64(ulong h, ulong v) {
    foreach (s; 0 .. 8) {
        h ^= (v >> (s * 8)) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}
