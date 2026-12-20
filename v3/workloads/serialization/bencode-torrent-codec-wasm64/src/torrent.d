module torrent;
import types;
import parser;
import encoder;

extern(C) @nogc nothrow:

private uint rotl32(uint x, uint n) {
    return (x << n) | (x >> (32 - n));
}

void sha1Compute(const(ubyte)* data, uint len, ubyte* out20) {
    uint[5] h = [0x67452301u, 0xEFCDAB89u, 0x98BADCFEu, 0x10325476u, 0xC3D2E1F0u];
    ulong bitLen = cast(ulong)len * 8UL;
    uint paddedLen = ((len + 9u + 63u) / 64u) * 64u;
    uint numBlocks = paddedLen / 64u;

    for (uint blk = 0; blk < numBlocks; blk++) {
        ubyte[64] block;
        for (uint i = 0; i < 64; i++) {
            uint idx = blk * 64u + i;
            if (idx < len) block[i] = data[idx];
            else if (idx == len) block[i] = 0x80;
            else block[i] = 0;
        }
        if (blk == numBlocks - 1) {
            for (uint i = 0; i < 8; i++) {
                block[56 + i] = cast(ubyte)((bitLen >> ((7 - i) * 8)) & 0xFF);
            }
        }

        uint[80] w;
        for (uint i = 0; i < 16; i++) {
            w[i] = (cast(uint)block[i * 4] << 24) |
                   (cast(uint)block[i * 4 + 1] << 16) |
                   (cast(uint)block[i * 4 + 2] << 8) |
                   cast(uint)block[i * 4 + 3];
        }
        for (uint i = 16; i < 80; i++) {
            w[i] = rotl32(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
        }

        uint a = h[0], b = h[1], c = h[2], d = h[3], e = h[4];
        for (uint i = 0; i < 80; i++) {
            uint f = 0, k = 0;
            if (i < 20) {
                f = (b & c) | ((~b) & d);
                k = 0x5A827999u;
            } else if (i < 40) {
                f = b ^ c ^ d;
                k = 0x6ED9EBA1u;
            } else if (i < 60) {
                f = (b & c) | (b & d) | (c & d);
                k = 0x8F1BBCDCu;
            } else {
                f = b ^ c ^ d;
                k = 0xCA62C1D6u;
            }
            uint temp = rotl32(a, 5) + f + e + k + w[i];
            e = d;
            d = c;
            c = rotl32(b, 30);
            b = a;
            a = temp;
        }
        h[0] += a;
        h[1] += b;
        h[2] += c;
        h[3] += d;
        h[4] += e;
    }

    for (uint i = 0; i < 5; i++) {
        out20[i * 4]     = cast(ubyte)((h[i] >> 24) & 0xFF);
        out20[i * 4 + 1] = cast(ubyte)((h[i] >> 16) & 0xFF);
        out20[i * 4 + 2] = cast(ubyte)((h[i] >> 8) & 0xFF);
        out20[i * 4 + 3] = cast(ubyte)(h[i] & 0xFF);
    }
}

struct TorrentSummary {
    ubyte[20] infoHash;
    long pieceLength;
    uint pieceCount;
    long totalBytes;
    uint fileCount;
}

bool extractTorrentSummary(int rootId, const(ubyte)* rawBytes, TorrentSummary* outSum) {
    if (rootId < 0 || g_vals[rootId].kind != BKind.Dict) return false;
    int annId = dictLookup(rootId, "announce");
    if (annId < 0 || g_vals[annId].kind != BKind.Bytes) return false;

    int infoId = dictLookup(rootId, "info");
    if (infoId < 0 || g_vals[infoId].kind != BKind.Dict) return false;

    int plenId = dictLookup(infoId, "piece length");
    int piecesId = dictLookup(infoId, "pieces");
    int nameId = dictLookup(infoId, "name");
    if (plenId < 0 || g_vals[plenId].kind != BKind.Int || g_vals[plenId].intVal <= 0) return false;
    if (piecesId < 0 || g_vals[piecesId].kind != BKind.Bytes || (g_vals[piecesId].len % 20) != 0 || g_vals[piecesId].len == 0) return false;
    if (nameId < 0 || g_vals[nameId].kind != BKind.Bytes) return false;

    outSum.pieceLength = g_vals[plenId].intVal;
    outSum.pieceCount = g_vals[piecesId].len / 20u;

    int lengthId = dictLookup(infoId, "length");
    int filesId = dictLookup(infoId, "files");
    if (lengthId >= 0 && filesId < 0) {
        if (g_vals[lengthId].kind != BKind.Int || g_vals[lengthId].intVal < 0) return false;
        outSum.totalBytes = g_vals[lengthId].intVal;
        outSum.fileCount = 1;
    } else if (filesId >= 0 && lengthId < 0) {
        if (g_vals[filesId].kind != BKind.List || g_vals[filesId].len == 0) return false;
        long total = 0;
        uint nf = g_vals[filesId].len;
        for (uint i = 0; i < nf; i++) {
            int fdict = g_listElems[g_vals[filesId].off + i];
            if (fdict < 0 || g_vals[fdict].kind != BKind.Dict) return false;
            int flen = dictLookup(fdict, "length");
            int fpath = dictLookup(fdict, "path");
            if (flen < 0 || g_vals[flen].kind != BKind.Int || g_vals[flen].intVal < 0) return false;
            if (fpath < 0 || g_vals[fpath].kind != BKind.List || g_vals[fpath].len == 0) return false;
            total += g_vals[flen].intVal;
        }
        outSum.totalBytes = total;
        outSum.fileCount = nf;
    } else {
        return false;
    }

    uint infoStart = g_vals[infoId].rawStart;
    uint infoEnd = g_vals[infoId].rawEnd;
    if (infoEnd <= infoStart) return false;
    sha1Compute(&rawBytes[infoStart], infoEnd - infoStart, &outSum.infoHash[0]);
    return true;
}
