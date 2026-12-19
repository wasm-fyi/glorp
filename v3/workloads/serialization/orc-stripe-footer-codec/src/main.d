module main;

import orc_types;
import stripe;
import reader;

extern (C) @nogc nothrow ulong benchmark() {
    // Reset freestanding wasm64 heap for strict double-invocation idempotence
    glorp_heap_reset();

    ByteBuf orcFile;
    OrcWriteSummary summary;
    writeOrcFile(orcFile, summary);

    // Hash the entire serialized binary ORC file with vendored xxHash64
    ulong fileXxh64 = XXH64(orcFile.ptr, orcFile.len, 0x517cc1b727220a95UL);

    // Independently parse PostScript, Footer, memory64 Stripe directory,
    // RowIndex, BloomFilters, LZ4 chunks, RLEv2 streams, and verify all 6,144 rows!
    OrcReadReport rep = readAndVerifyOrcFile(orcFile.ptr, orcFile.len, summary);
    if (!rep.ok) {
        return 0xDEAD_BEEF_BAD0_0000UL | cast(ulong) rep.errCode;
    }

    // Confirm all 4 RLEv2 sub-encodings were genuinely exercised
    if (summary.rleCounts.shortRepeat == 0 ||
        summary.rleCounts.direct == 0 ||
        summary.rleCounts.patchedBase == 0 ||
        summary.rleCounts.delta == 0)
    {
        return 0xDEAD_BEEF_BAD0_0004UL;
    }

    ulong checksum = 0xcbf29ce484222325UL;
    checksum = fnvMix(checksum, summary.fileSize);
    checksum = fnvMix(checksum, fileXxh64);
    checksum = fnvMix(checksum, summary.rleCounts.shortRepeat);
    checksum = fnvMix(checksum, summary.rleCounts.direct);
    checksum = fnvMix(checksum, summary.rleCounts.patchedBase);
    checksum = fnvMix(checksum, summary.rleCounts.delta);
    checksum = fnvMix(checksum, rep.stripesDecoded);
    checksum = fnvMix(checksum, rep.totalRowsDecoded);
    checksum = fnvMix(checksum, rep.fullScanHash);
    checksum = fnvMix(checksum, rep.prunedRowGroups);
    checksum = fnvMix(checksum, rep.scannedRowGroups);
    checksum = fnvMix(checksum, rep.queryMatchedRows);
    checksum = fnvMix(checksum, rep.querySumCents);
    checksum = fnvMix(checksum, size_t.sizeof); // 8 under Wasm 3.0 memory64
    return checksum;
}
