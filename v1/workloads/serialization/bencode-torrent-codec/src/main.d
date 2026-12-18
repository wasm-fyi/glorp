module main;
import types;
import parser;
import encoder;
import torrent;

extern(C) @nogc nothrow:

__gshared ubyte[65536] g_wireA;
__gshared ubyte[65536] g_wireB;

private uint cstrLen(const(char)* s) {
    uint n = 0;
    while (s[n] != '\0') n++;
    return n;
}

private ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private bool verifyGoldenVectors(ulong* checksum) {
    arenaReset();

    // 1. Canonical sorting test: build dict with unsorted keys ("z", "a", "mm", "m") -> encode -> decode(strict)
    BDictEntry[4] entries;
    entries[0] = makeEntry("z", mkInt(-42));
    entries[1] = makeEntry("a", mkBytesCStr("hello"));
    entries[2] = makeEntry("mm", mkInt(0));
    entries[3] = makeEntry("m", mkInt(99));
    int d = mkDict(&entries[0], 4);
    uint lenA = 0;
    if (!encodeBencode(d, &g_wireA[0], g_wireA.length, &lenA)) return false;

    const(char)* expected = "d1:a5:hello1:mi99e2:mmi0e1:zi-42ee";
    uint expLen = cstrLen(expected);
    if (lenA != expLen || !bytesEq(&g_wireA[0], cast(const(ubyte)*)expected, expLen)) return false;

    int decId = -1;
    if (!parseBencode(&g_wireA[0], lenA, true, &decId)) return false;

    // 2. Reject non-canonical / malformed Bencode inputs
    const(char)*[9] badInputs = [
        "i-0e",            // negative zero forbidden
        "i03e",            // leading zero in int forbidden
        "i-03e",           // leading zero in negative int forbidden
        "ie",              // empty integer
        "02:ab",           // leading zero in string length
        "5:abc",           // truncated string
        "d1:bi1e1:ai2ee",  // unsorted dictionary keys
        "d1:ai1e1:ai2ee",  // duplicate dictionary keys
        "l1:ai1e",         // unterminated list
    ];
    for (uint i = 0; i < 9; i++) {
        int tmp = -1;
        if (parseBencode(cast(const(ubyte)*)badInputs[i], cstrLen(badInputs[i]), true, &tmp)) {
            return false;
        }
    }

    // 3. Verify SHA-1 ("abc" -> a9993e364706816aba3e25717850c26c9cd0d89d)
    ubyte[20] digest;
    const(char)* abc = "abc";
    sha1Compute(cast(const(ubyte)*)abc, 3, &digest[0]);
    if (digest[0] != 0xA9 || digest[1] != 0x99 || digest[2] != 0x3E || digest[19] != 0x9D) return false;

    *checksum = fnv1aBytes(*checksum, &g_wireA[0], lenA);
    *checksum = fnv1aBytes(*checksum, &digest[0], 20);
    return true;
}

private int buildSyntheticTorrent(ulong* rng, uint idx, bool multiFile) {
    // Deliberately insert dictionary keys out-of-order so encoder must sort them lexicographically
    ubyte[320] piecesBuf;
    uint npieces = 4 + cast(uint)(splitmix64(rng) % 12);
    uint plen = npieces * 20u;
    for (uint i = 0; i < plen; i++) {
        piecesBuf[i] = cast(ubyte)(splitmix64(rng) & 0xFF);
    }

    int infoId = -1;
    if (!multiFile) {
        BDictEntry[4] infoEnt;
        infoEnt[0] = makeEntry("pieces", mkBytes(&piecesBuf[0], plen));
        infoEnt[1] = makeEntry("name", mkBytesCStr("ubuntu-26.04-wasm.iso"));
        infoEnt[2] = makeEntry("length", mkInt(cast(long)(npieces) * 262144L - 1337L));
        infoEnt[3] = makeEntry("piece length", mkInt(262144));
        infoId = mkDict(&infoEnt[0], 4);
    } else {
        int[4] fileDicts;
        for (uint fi = 0; fi < 4; fi++) {
            int[2] segs;
            segs[0] = mkBytesCStr(fi < 2 ? "assets" : "src");
            ubyte[16] fname;
            fname[0] = 'f'; fname[1] = cast(ubyte)('0' + fi); fname[2] = '.'; fname[3] = 'b'; fname[4] = 'i'; fname[5] = 'n';
            segs[1] = mkBytes(&fname[0], 6);
            int pathList = mkList(&segs[0], 2);

            BDictEntry[2] fEnt;
            fEnt[0] = makeEntry("path", pathList);
            fEnt[1] = makeEntry("length", mkInt(1024L * cast(long)(fi + 1) + cast(long)(splitmix64(rng) % 512)));
            fileDicts[fi] = mkDict(&fEnt[0], 2);
        }
        int filesList = mkList(&fileDicts[0], 4);

        BDictEntry[4] infoEnt;
        infoEnt[0] = makeEntry("pieces", mkBytes(&piecesBuf[0], plen));
        infoEnt[1] = makeEntry("files", filesList);
        infoEnt[2] = makeEntry("piece length", mkInt(131072));
        infoEnt[3] = makeEntry("name", mkBytesCStr("glorp-dataset-v1"));
        infoId = mkDict(&infoEnt[0], 4);
    }

    int[2] tier1 = [mkBytesCStr("https://tracker1.example.org/announce"), mkBytesCStr("udp://tracker2.example.org:6969")];
    int[1] tier2 = [mkBytesCStr("https://backup.example.net/announce")];
    int[2] annTiers = [mkList(&tier1[0], 2), mkList(&tier2[0], 1)];
    int annList = mkList(&annTiers[0], 2);

    BDictEntry[5] rootEnt;
    rootEnt[0] = makeEntry("info", infoId);
    rootEnt[1] = makeEntry("created by", mkBytesCStr("glorp-bencode/1.0"));
    rootEnt[2] = makeEntry("creation date", mkInt(1797635940L + cast(long)idx));
    rootEnt[3] = makeEntry("announce-list", annList);
    rootEnt[4] = makeEntry("announce", mkBytesCStr("https://tracker1.example.org/announce"));
    return mkDict(&rootEnt[0], 5);
}

export ulong benchmark() {
    ulong checksum = 14695981039346656037UL;
    if (!verifyGoldenVectors(&checksum)) {
        return 0xDEAD0001UL;
    }

    ulong rng = 0xBEEF_1337_CAFE_BABEUL;
    for (uint round = 0; round < 32; round++) {
        arenaReset();
        int orig = buildSyntheticTorrent(&rng, round, (round & 1) == 1);
        if (orig < 0) return 0xDEAD0002UL;

        // Canonical encode (sorts all nested dictionary keys)
        uint lenA = 0;
        if (!encodeBencode(orig, &g_wireA[0], g_wireA.length, &lenA)) return 0xDEAD0003UL;
        checksum = fnv1aBytes(checksum, &g_wireA[0], lenA);

        // Strict decode must succeed on canonical encoded bytes
        int dec = -1;
        if (!parseBencode(&g_wireA[0], lenA, true, &dec)) return 0xDEAD0004UL;

        // Re-encode must be byte-for-byte identical
        uint lenB = 0;
        if (!encodeBencode(dec, &g_wireB[0], g_wireB.length, &lenB)) return 0xDEAD0005UL;
        if (lenA != lenB || !bytesEq(&g_wireA[0], &g_wireB[0], lenA)) return 0xDEAD0006UL;

        // Extract BEP 3 torrent summary & compute SHA-1 info_hash
        TorrentSummary sum;
        if (!extractTorrentSummary(dec, &g_wireA[0], &sum)) return 0xDEAD0007UL;
        checksum = fnv1aBytes(checksum, &sum.infoHash[0], 20);
        checksum = fnv1aU64(checksum, cast(ulong)sum.totalBytes);
        checksum = fnv1aU64(checksum, cast(ulong)sum.fileCount);
        checksum = fnv1aU64(checksum, bvalHash(dec, 0));
    }

    return checksum;
}
