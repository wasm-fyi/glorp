module dict;

@nogc nothrow:

enum uint MAX_ROWS = 2048;
enum uint MAX_UNIQUE = 512;
enum uint HASH_SLOTS = 1024;
enum uint BLOB_CAP = 32768;
enum uint EMPTY_ID = 0xFFFFFFFF;

struct StringDict
{
    uint numEntries;
    uint blobLen;
    uint[MAX_UNIQUE + 1] offsets;
    ubyte[BLOB_CAP] blob;
}

struct DictBuilder
{
    uint numRaw;
    uint rawBlobLen;
    uint[MAX_UNIQUE + 1] rawOffsets;
    ubyte[BLOB_CAP] rawBlob;
    uint[HASH_SLOTS] hashSlots;
    uint[MAX_UNIQUE] sortedIds;
    uint[MAX_UNIQUE] rawToSorted;
    uint[MAX_ROWS] rowRawIds;
}

int compareBytes(const(ubyte)* a, uint alen, const(ubyte)* b, uint blen)
{
    uint n = alen < blen ? alen : blen;
    for (uint i = 0; i < n; i++)
    {
        if (a[i] != b[i])
        {
            return a[i] < b[i] ? -1 : 1;
        }
    }
    if (alen == blen) return 0;
    return alen < blen ? -1 : 1;
}

uint fnv1aBytes(const(ubyte)* s, uint len)
{
    uint h = 2166136261u;
    for (uint i = 0; i < len; i++)
    {
        h ^= s[i];
        h *= 16777619u;
    }
    return h;
}

void initBuilder(DictBuilder* b)
{
    b.numRaw = 0;
    b.rawBlobLen = 0;
    b.rawOffsets[0] = 0;
    for (uint i = 0; i < HASH_SLOTS; i++)
    {
        b.hashSlots[i] = EMPTY_ID;
    }
}

uint internRaw(DictBuilder* b, const(ubyte)* s, uint len)
{
    uint h = fnv1aBytes(s, len);
    uint mask = HASH_SLOTS - 1;
    uint slot = h & mask;
    while (b.hashSlots[slot] != EMPTY_ID)
    {
        uint id = b.hashSlots[slot];
        uint off = b.rawOffsets[id];
        uint slen = b.rawOffsets[id + 1] - off;
        if (slen == len && compareBytes(&b.rawBlob[off], slen, s, len) == 0)
        {
            return id;
        }
        slot = (slot + 1) & mask;
    }

    uint newId = b.numRaw++;
    uint off = b.rawBlobLen;
    for (uint i = 0; i < len; i++)
    {
        b.rawBlob[off + i] = s[i];
    }
    b.rawBlobLen = off + len;
    b.rawOffsets[newId + 1] = b.rawBlobLen;
    b.hashSlots[slot] = newId;
    return newId;
}

int compareRawEntries(const(DictBuilder)* b, uint idA, uint idB)
{
    uint offA = b.rawOffsets[idA];
    uint lenA = b.rawOffsets[idA + 1] - offA;
    uint offB = b.rawOffsets[idB];
    uint lenB = b.rawOffsets[idB + 1] - offB;
    return compareBytes(&b.rawBlob[offA], lenA, &b.rawBlob[offB], lenB);
}

void sortRawIds(DictBuilder* b, int lo, int hi)
{
    if (lo >= hi) return;
    if (hi - lo <= 16)
    {
        for (int i = lo + 1; i <= hi; i++)
        {
            uint key = b.sortedIds[i];
            int j = i - 1;
            while (j >= lo && compareRawEntries(b, b.sortedIds[j], key) > 0)
            {
                b.sortedIds[j + 1] = b.sortedIds[j];
                j--;
            }
            b.sortedIds[j + 1] = key;
        }
        return;
    }

    int mid = lo + ((hi - lo) >> 1);
    uint pivot = b.sortedIds[mid];
    int i = lo;
    int j = hi;
    while (i <= j)
    {
        while (compareRawEntries(b, b.sortedIds[i], pivot) < 0) i++;
        while (compareRawEntries(b, b.sortedIds[j], pivot) > 0) j--;
        if (i <= j)
        {
            uint tmp = b.sortedIds[i];
            b.sortedIds[i] = b.sortedIds[j];
            b.sortedIds[j] = tmp;
            i++;
            j--;
        }
    }
    if (lo < j) sortRawIds(b, lo, j);
    if (i < hi) sortRawIds(b, i, hi);
}

void finalizeSortedDict(DictBuilder* b, uint numRows, StringDict* dict, uint* outCodes)
{
    uint k = b.numRaw;
    for (uint i = 0; i < k; i++)
    {
        b.sortedIds[i] = i;
    }
    if (k > 1)
    {
        sortRawIds(b, 0, cast(int) k - 1);
    }

    dict.numEntries = k;
    dict.offsets[0] = 0;
    uint pos = 0;
    for (uint code = 0; code < k; code++)
    {
        uint rawId = b.sortedIds[code];
        b.rawToSorted[rawId] = code;
        uint rOff = b.rawOffsets[rawId];
        uint rLen = b.rawOffsets[rawId + 1] - rOff;
        for (uint j = 0; j < rLen; j++)
        {
            dict.blob[pos + j] = b.rawBlob[rOff + j];
        }
        pos += rLen;
        dict.offsets[code + 1] = pos;
    }
    dict.blobLen = pos;

    for (uint r = 0; r < numRows; r++)
    {
        outCodes[r] = b.rawToSorted[b.rowRawIds[r]];
    }
}

uint lowerBound(const(StringDict)* dict, const(ubyte)* key, uint len)
{
    uint lo = 0;
    uint hi = dict.numEntries;
    while (lo < hi)
    {
        uint mid = lo + ((hi - lo) >> 1);
        uint off = dict.offsets[mid];
        uint slen = dict.offsets[mid + 1] - off;
        if (compareBytes(&dict.blob[off], slen, key, len) < 0)
        {
            lo = mid + 1;
        }
        else
        {
            hi = mid;
        }
    }
    return lo;
}

uint upperBound(const(StringDict)* dict, const(ubyte)* key, uint len)
{
    uint lo = 0;
    uint hi = dict.numEntries;
    while (lo < hi)
    {
        uint mid = lo + ((hi - lo) >> 1);
        uint off = dict.offsets[mid];
        uint slen = dict.offsets[mid + 1] - off;
        if (compareBytes(&dict.blob[off], slen, key, len) <= 0)
        {
            lo = mid + 1;
        }
        else
        {
            hi = mid;
        }
    }
    return lo;
}

bool startsWith(const(ubyte)* s, uint slen, const(ubyte)* pfx, uint plen)
{
    if (slen < plen) return false;
    for (uint i = 0; i < plen; i++)
    {
        if (s[i] != pfx[i]) return false;
    }
    return true;
}

void prefixBounds(const(StringDict)* dict, const(ubyte)* pfx, uint plen, uint* outLo, uint* outHi)
{
    uint lo = lowerBound(dict, pfx, plen);
    uint hi = lo;
    uint curHi = dict.numEntries;
    uint l = lo;
    uint r = curHi;
    while (l < r)
    {
        uint mid = l + ((r - l) >> 1);
        uint off = dict.offsets[mid];
        uint slen = dict.offsets[mid + 1] - off;
        if (startsWith(&dict.blob[off], slen, pfx, plen))
        {
            l = mid + 1;
        }
        else
        {
            r = mid;
        }
    }
    hi = l;
    *outLo = lo;
    *outHi = hi;
}
