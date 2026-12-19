module main;

import math_fixed;
import lstm;
import context_models;
import mixer;
import arith_coder;
import corpus;

@nogc nothrow:

/* Static memory64-resident predictor & buffers (100% reset on each benchmark() call) */
__gshared MultiContextSuite gCtx;
__gshared ByteLstm          gLstm;
__gshared LogisticMixer     gMixer;

__gshared ubyte[BLOCK_SIZE]     gRaw;
__gshared ubyte[BLOCK_SIZE * 2] gComp;
__gshared ubyte[BLOCK_SIZE]     gDec;

private size_t compressBlock(const(ubyte)* input, size_t len, ubyte* output, size_t out_cap, ulong seed) {
    gCtx.reset();
    gLstm.reset(seed);
    gMixer.reset();

    ArithEncoder enc;
    enc.reset(output, out_cap);

    int[8] ctx_probs;

    for (size_t i = 0; i < len; i++) {
        ubyte b = input[i];
        gCtx.startByte();

        int c0 = 1;
        for (int bpos = 7; bpos >= 0; bpos--) {
            int bit = (cast(int)b >> bpos) & 1;

            gCtx.predictAll(c0, bpos, ctx_probs);
            int p_lstm = gLstm.predictBit(c0);
            int mix_ctx = gCtx.mixerContext(bpos);
            int apm_ctx = ((cast(int)gCtx.c1 & 7) << 3) | (bpos & 7);
            int p_final = gMixer.predict(ctx_probs, p_lstm, mix_ctx, apm_ctx);

            enc.encodeBit(bit, p_final);

            gMixer.update(bit);
            gLstm.updateBit(c0, bit, p_lstm);
            gCtx.updateBit(bit);

            c0 = (c0 << 1) | bit;
        }

        gCtx.finishByte(b);
        gLstm.backpropByte();
        gLstm.forwardByte(b);
    }

    return enc.finish();
}

private void decompressBlock(const(ubyte)* comp, size_t comp_len, ubyte* output, size_t raw_len, ulong seed) {
    gCtx.reset();
    gLstm.reset(seed);
    gMixer.reset();

    ArithDecoder dec;
    dec.reset(comp, comp_len);

    int[8] ctx_probs;

    for (size_t i = 0; i < raw_len; i++) {
        gCtx.startByte();

        int c0 = 1;
        for (int bpos = 7; bpos >= 0; bpos--) {
            gCtx.predictAll(c0, bpos, ctx_probs);
            int p_lstm = gLstm.predictBit(c0);
            int mix_ctx = gCtx.mixerContext(bpos);
            int apm_ctx = ((cast(int)gCtx.c1 & 7) << 3) | (bpos & 7);
            int p_final = gMixer.predict(ctx_probs, p_lstm, mix_ctx, apm_ctx);

            int bit = dec.decodeBit(p_final);

            gMixer.update(bit);
            gLstm.updateBit(c0, bit, p_lstm);
            gCtx.updateBit(bit);

            c0 = (c0 << 1) | bit;
        }

        ubyte b = cast(ubyte)(c0 & 0xFF);
        output[i] = b;

        gCtx.finishByte(b);
        gLstm.backpropByte();
        gLstm.forwardByte(b);
    }
}

extern(C) ulong benchmark() {
    initLogisticTables();

    /* Sanity check: must run in 64-bit address space (Wasm 3.0 memory64) */
    static assert(size_t.sizeof == 8);

    ulong checksum = 14695981039346656037UL;
    size_t total_raw = 0;
    size_t total_comp = 0;

    for (int blk = 0; blk < NUM_BLOCKS; blk++) {
        size_t raw_len = generateCorpusBlock(blk, gRaw.ptr, BLOCK_SIZE);
        ulong seed = 0xC1A55001UL + cast(ulong)blk * 0x9E3779B9UL;

        /* 1. Compress with CMIX-style LSTM + 8 context models + Logistic Mixer + APM + ArithEncoder */
        size_t comp_len = compressBlock(gRaw.ptr, raw_len, gComp.ptr, gComp.length, seed);
        ulong enc_lstm_sig = gLstm.stateDigest();

        /* 2. Losslessly decompress using identical online neural + statistical model replay */
        decompressBlock(gComp.ptr, comp_len, gDec.ptr, raw_len, seed);
        ulong dec_lstm_sig = gLstm.stateDigest();

        /* 3. Verify bit-exact lossless roundtrip & synchronized LSTM hidden state */
        if (enc_lstm_sig != dec_lstm_sig) {
            return 0xBAD00001UL | cast(ulong)blk;
        }
        for (size_t i = 0; i < raw_len; i++) {
            if (gDec[i] != gRaw[i]) {
                return 0xBAD10000UL | (cast(ulong)blk << 12) | cast(ulong)i;
            }
        }

        /* Fold compressed bitstream, length, and LSTM state digest into checksum */
        checksum = fnv1a64U64(checksum, cast(ulong)comp_len);
        checksum = fnv1a64U64(checksum, enc_lstm_sig);
        for (size_t i = 0; i < comp_len; i++) {
            checksum = fnv1a64Step(checksum, gComp[i]);
        }

        total_raw += raw_len;
        total_comp += comp_len;
    }

    /* Verify real compression occurred (total compressed size well below raw input size) */
    if (total_comp >= total_raw) {
        return 0xBAD20000UL | cast(ulong)total_comp;
    }

    checksum = fnv1a64U64(checksum, cast(ulong)total_comp);
    checksum = fnv1a64U64(checksum, cast(ulong)size_t.sizeof);
    return checksum;
}
