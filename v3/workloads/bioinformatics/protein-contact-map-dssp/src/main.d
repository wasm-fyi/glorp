module main;

import vec3;
import backbone;
import dssp;

extern (C) @nogc nothrow {
    void glorp_heap_reset();
    ulong XXH64(const void* input, size_t length, ulong seed);
}

extern (C) @nogc nothrow ulong benchmark() {
    glorp_heap_reset();

    ulong digest = 14695981039346656037UL;
    const ulong[2] seeds = [0xD55F01D2026001UL, 0xD55F01D2026002UL];

    for (int f = 0; f < 2; f++) {
        ProteinChain chain = buildProteinFold(f, seeds[f]);
        DsspSummary sum = analyzeProteinDssp(chain);

        long[13] words = [
            cast(long)sum.nRes,
            cast(long)sum.nHelixH,
            cast(long)sum.nStrandE,
            cast(long)sum.nBridgeB,
            cast(long)sum.nTurnT,
            cast(long)sum.nBendS,
            cast(long)sum.nCoilC,
            cast(long)sum.nHBonds,
            cast(long)sum.nContacts,
            cast(long)sum.nParallelBridges,
            cast(long)sum.nAntiparallelBridges,
            sum.hbondEnergyMilli,
            cast(long)sum.contactMapHash
        ];
        digest = XXH64(words.ptr, words.sizeof, digest);

        for (int i = 0; i < chain.length; i++) {
            // Exercise sign-ext (byte -> int) and nontrapping-fptoint (double -> int)
            int s8 = cast(int)chain.res[i].ssDssp8;
            int s3 = cast(int)chain.res[i].ssDssp3;
            int phiQ = cast(int)(chain.res[i].phi * 1000.0);
            int psiQ = cast(int)(chain.res[i].psi * 1000.0);
            int eQ = cast(int)(chain.res[i].minDonorE * 1000.0);
            int[5] rpack = [s8, s3, phiQ, psiQ, eQ];
            digest = XXH64(rpack.ptr, rpack.sizeof, digest);
        }
    }

    return digest;
}
