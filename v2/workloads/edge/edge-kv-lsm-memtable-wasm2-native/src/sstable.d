module sstable;

import arena;
import bloom;
import skiplist;

@nogc nothrow:

enum uint MAX_SST_BLOCKS = 128;
enum uint DATA_BLOCK_TARGET = 1536; // ~1.5 KB data blocks
enum uint MAX_SSTABLES = 32;

struct BlockIndexEntry {
    ulong blockOff;
    uint blockSize;
    uint entryCount;
    ulong lastKeyOff;
    uint lastKeyLen;
    uint checksum;
}

struct SSTable {
    @nogc nothrow:
    bool active;
    uint id;
    ubyte level; // 0 or 1
    uint entryCount;
    uint tombstoneCount;
    ulong minSeq;
    ulong maxSeq;
    ulong minKeyOff;
    uint minKeyLen;
    ulong maxKeyOff;
    uint maxKeyLen;
    uint blockCount;
    BlockIndexEntry[MAX_SST_BLOCKS] index;
    BloomFilter bloom;

    void reset() {
        active = false;
        id = 0;
        level = 0;
        entryCount = 0;
        tombstoneCount = 0;
        minSeq = ulong.max;
        maxSeq = 0;
        minKeyOff = 0;
        minKeyLen = 0;
        maxKeyOff = 0;
        maxKeyLen = 0;
        blockCount = 0;
        bloom.clear();
    }
}

private void writeU32(ubyte* dst, uint v) {
    dst[0] = cast(ubyte)(v & 0xFF);
    dst[1] = cast(ubyte)((v >> 8) & 0xFF);
    dst[2] = cast(ubyte)((v >> 16) & 0xFF);
    dst[3] = cast(ubyte)((v >> 24) & 0xFF);
}

private uint readU32(const(ubyte)* src) {
    return cast(uint)src[0] |
           (cast(uint)src[1] << 8) |
           (cast(uint)src[2] << 16) |
           (cast(uint)src[3] << 24);
}

private void writeU64(ubyte* dst, ulong v) {
    writeU32(dst, cast(uint)(v & 0xFFFF_FFFFUL));
    writeU32(dst + 4, cast(uint)(v >> 32));
}

private ulong readU64(const(ubyte)* src) {
    return cast(ulong)readU32(src) | (cast(ulong)readU32(src + 4) << 32);
}

struct SSTBuilder {
    @nogc nothrow:
    ByteArena64* sstArena;
    SSTable* table;
    ulong curBlockStart;
    uint curBlockBytes;
    uint curBlockEntries;
    ulong lastKeyOff;
    uint lastKeyLen;

    void begin(SSTable* tbl, ByteArena64* arenaPtr, uint id, ubyte level) {
        table = tbl;
        sstArena = arenaPtr;
        table.reset();
        table.active = true;
        table.id = id;
        table.level = level;
        curBlockStart = sstArena.used;
        curBlockBytes = 0;
        curBlockEntries = 0;
        lastKeyOff = 0;
        lastKeyLen = 0;
    }

    private void flushBlock() {
        if (curBlockEntries == 0 || table.blockCount >= MAX_SST_BLOCKS) return;
        uint bIdx = table.blockCount++;
        const(ubyte)[] blkSlice = sstArena.slice(curBlockStart, curBlockBytes);
        table.index[bIdx] = BlockIndexEntry(
            curBlockStart,
            curBlockBytes,
            curBlockEntries,
            lastKeyOff,
            lastKeyLen,
            crc32Simple(blkSlice)
        );
        curBlockStart = sstArena.used;
        curBlockBytes = 0;
        curBlockEntries = 0;
    }

    // Record format inside block:
    // [u32 klen][u32 vlen][u64 seqno][u8 tombstone][key bytes][val bytes]
    bool addEntry(const(ubyte)[] key, const(ubyte)[] val, ulong seqno, bool tombstone) {
        uint recLen = 17 + cast(uint)key.length + (tombstone ? 0 : cast(uint)val.length);
        if (curBlockEntries > 0 && (curBlockBytes + recLen > DATA_BLOCK_TARGET)) {
            flushBlock();
        }
        ulong off = sstArena.allocZero(recLen);
        if (off == ulong.max) return false;
        ubyte* p = sstArena.ptr + off;
        writeU32(p, cast(uint)key.length);
        writeU32(p + 4, tombstone ? 0 : cast(uint)val.length);
        writeU64(p + 8, seqno);
        p[16] = tombstone ? 1 : 0;
        for (size_t i = 0; i < key.length; i++) p[17 + i] = key[i];
        if (!tombstone) {
            for (size_t i = 0; i < val.length; i++) p[17 + key.length + i] = val[i];
        }

        ulong kOff = off + 17;
        if (table.entryCount == 0) {
            table.minKeyOff = kOff;
            table.minKeyLen = cast(uint)key.length;
        }
        table.maxKeyOff = kOff;
        table.maxKeyLen = cast(uint)key.length;
        lastKeyOff = kOff;
        lastKeyLen = cast(uint)key.length;

        if (seqno < table.minSeq) table.minSeq = seqno;
        if (seqno > table.maxSeq) table.maxSeq = seqno;
        table.entryCount++;
        if (tombstone) table.tombstoneCount++;
        table.bloom.add(key);

        curBlockBytes += recLen;
        curBlockEntries++;
        return true;
    }

    void finish() {
        flushBlock();
    }
}

LookupResult lookupSSTable(const(SSTable)* tbl, const(ByteArena64)* sstArena, const(ubyte)[] key) {
    if (!tbl.active || tbl.entryCount == 0) {
        return LookupResult(LookupStatus.NotFound, null, 0);
    }
    if (compareBytes(key, sstArena.slice(tbl.minKeyOff, tbl.minKeyLen)) < 0 ||
        compareBytes(key, sstArena.slice(tbl.maxKeyOff, tbl.maxKeyLen)) > 0) {
        return LookupResult(LookupStatus.NotFound, null, 0);
    }
    if (!tbl.bloom.mayContain(key)) {
        return LookupResult(LookupStatus.NotFound, null, 0);
    }

    // Binary search sparse block index by block's lastKey
    uint lo = 0;
    uint hi = tbl.blockCount;
    while (lo < hi) {
        uint mid = lo + (hi - lo) / 2;
        const(ubyte)[] lastK = sstArena.slice(tbl.index[mid].lastKeyOff, tbl.index[mid].lastKeyLen);
        if (compareBytes(lastK, key) < 0) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    if (lo >= tbl.blockCount) {
        return LookupResult(LookupStatus.NotFound, null, 0);
    }

    const(BlockIndexEntry)* blk = &tbl.index[lo];
    const(ubyte)[] blkData = sstArena.slice(blk.blockOff, blk.blockSize);
    if (crc32Simple(blkData) != blk.checksum) {
        return LookupResult(LookupStatus.NotFound, null, 0);
    }

    size_t pos = 0;
    for (uint i = 0; i < blk.entryCount; i++) {
        uint klen = readU32(blkData.ptr + pos);
        uint vlen = readU32(blkData.ptr + pos + 4);
        ulong seqno = readU64(blkData.ptr + pos + 8);
        ubyte tomb = blkData[pos + 16];
        const(ubyte)[] ek = blkData[pos + 17 .. pos + 17 + klen];
        int cmp = compareBytes(ek, key);
        if (cmp == 0) {
            if (tomb != 0) {
                return LookupResult(LookupStatus.Deleted, null, seqno);
            }
            return LookupResult(LookupStatus.FoundValue, blkData[pos + 17 + klen .. pos + 17 + klen + vlen], seqno);
        }
        if (cmp > 0) break;
        pos += 17 + klen + vlen;
    }
    return LookupResult(LookupStatus.NotFound, null, 0);
}

struct SSTCursor {
    @nogc nothrow:
    const(SSTable)* tbl;
    const(ByteArena64)* sstArena;
    uint blockIdx;
    uint entryInBlock;
    size_t bytePos;
    bool valid;

    const(ubyte)[] key;
    const(ubyte)[] val;
    ulong seqno;
    bool tombstone;

    void init(const(SSTable)* t, const(ByteArena64)* a) {
        tbl = t;
        sstArena = a;
        blockIdx = 0;
        entryInBlock = 0;
        bytePos = 0;
        valid = false;
        if (t !is null && t.active && t.blockCount > 0) {
            loadCurrent();
        }
    }

    private void loadCurrent() {
        while (blockIdx < tbl.blockCount) {
            const(BlockIndexEntry)* blk = &tbl.index[blockIdx];
            if (entryInBlock < blk.entryCount) {
                const(ubyte)* p = sstArena.ptr + blk.blockOff + bytePos;
                uint klen = readU32(p);
                uint vlen = readU32(p + 4);
                seqno = readU64(p + 8);
                tombstone = p[16] != 0;
                key = p[17 .. 17 + klen];
                val = p[17 + klen .. 17 + klen + vlen];
                valid = true;
                return;
            }
            blockIdx++;
            entryInBlock = 0;
            bytePos = 0;
        }
        valid = false;
    }

    void advance() {
        if (!valid) return;
        bytePos += 17 + key.length + (tombstone ? 0 : val.length);
        entryInBlock++;
        loadCurrent();
    }
}
