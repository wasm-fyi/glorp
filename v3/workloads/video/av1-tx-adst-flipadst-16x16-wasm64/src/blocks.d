module blocks;

import av1_tx_const;
import tx16_simd;

@nogc nothrow:

enum int NUM_BLOCKS = 96;

__gshared int[256] gResidual = void;
__gshared int[256] gCoeff = void;
__gshared int[256] gQuant = void;
__gshared int[256] gRecon = void;

void generateResidualBlock(int blkIdx, out TxType bestHint) {
    int mode = blkIdx % 14;
    bestHint = cast(TxType)mode;

    uint seed = cast(uint)(blkIdx * 2654435761U + 0x9E3779B9U);
    for (int y = 0; y < 16; ++y) {
        for (int x = 0; x < 16; ++x) {
            seed ^= seed << 13;
            seed ^= seed >> 17;
            seed ^= seed << 5;
            int noise = (cast(int)(seed & 15U)) - 7;

            int val = 0;
            if (mode == TxType.DCT_DCT) {
                // Smooth symmetric gradient
                val = (x - 8) * 3 + (y - 8) * 2 + noise;
            } else if (mode == TxType.ADST_DCT || mode == TxType.ADST_ADST) {
                // Boundary-growing residual (top/left boundary predicted accurately -> bottom/right larger)
                val = ((x + 1) * (y + 1)) / 3 - 40 + noise;
            } else if (mode == TxType.FLIPADST_DCT || mode == TxType.FLIPADST_ADST || mode == TxType.FLIPADST_FLIPADST) {
                // Reverse boundary-growing residual (right/bottom edge well-predicted -> top/left larger)
                val = ((16 - x) * (16 - y)) / 3 - 40 + noise;
            } else if (mode == TxType.V_DCT || mode == TxType.V_ADST) {
                // Vertical directional prediction residual
                val = ((y + 1) * 5 - 40) + (noise >> 1);
            } else if (mode == TxType.H_DCT || mode == TxType.H_ADST) {
                // Horizontal directional prediction residual
                val = ((x + 1) * 5 - 40) + (noise >> 1);
            } else {
                // Sharp edge / screen-content residual (IDTX / hybrid)
                val = ((x ^ y) & 4) != 0 ? 48 : -48;
                val += noise;
            }
            gResidual[y * 16 + x] = val;
        }
    }
}

ulong runTransformBench() {
    ulong h = fnv1aInit();

    for (int b = 0; b < NUM_BLOCKS; ++b) {
        TxType tx;
        generateResidualBlock(b, tx);

        // Forward 16x16 hybrid transform
        fwdTx2D16x16(tx, &gResidual, &gCoeff);

        // Deadzone quantization + dequantization
        int qStep = (b & 1) == 0 ? 12 : 24;
        int dz = qStep / 3;
        int nzCount = 0;
        long lowFreqEnergy = 0;
        long totalEnergy = 0;

        for (int y = 0; y < 16; ++y) {
            for (int x = 0; x < 16; ++x) {
                int idx = y * 16 + x;
                int c = gCoeff[idx];
                long c2 = cast(long)c * cast(long)c;
                totalEnergy += c2;
                if (x < 4 && y < 4) lowFreqEnergy += c2;

                int ac = c < 0 ? -c : c;
                int q = 0;
                if (ac > dz) {
                    q = (ac - dz + (qStep >> 1)) / qStep;
                    if (c < 0) q = -q;
                }
                if (q != 0) nzCount++;
                gQuant[idx] = q * qStep;
            }
        }

        // Inverse 16x16 hybrid transform
        invTx2D16x16(tx, &gQuant, &gRecon);

        long sse = 0;
        long sad = 0;
        for (int i = 0; i < 256; ++i) {
            int d = gResidual[i] - gRecon[i];
            sse += cast(long)d * cast(long)d;
            sad += d < 0 ? -d : d;
        }

        h = fnv1aU64(h, cast(ulong)tx);
        h = fnv1aU64(h, cast(ulong)nzCount);
        h = fnv1aU64(h, cast(ulong)lowFreqEnergy);
        h = fnv1aU64(h, cast(ulong)totalEnergy);
        h = fnv1aU64(h, cast(ulong)sse);
        h = fnv1aU64(h, cast(ulong)sad);

        // Sample transform coefficients & reconstructed pixels
        for (int i = 0; i < 256; i += 16) {
            h = fnv1aU64(h, cast(ulong)gCoeff[i]);
            h = fnv1aU64(h, cast(ulong)gRecon[i]);
        }
    }

    return h;
}
