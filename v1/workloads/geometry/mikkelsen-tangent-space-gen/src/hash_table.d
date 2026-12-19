module hash_table;

@nogc nothrow:

struct CornerKey {
    uint px, py, pz;
    uint nx, ny, nz;
    uint u, v;
    int signFlag;
}

struct CornerEntry {
    ulong keyHash;
    CornerKey key;
    int groupId;
    bool occupied;
}

enum uint HASH_CAP = 8192; // Power of 2, > max corners

struct CornerHashTable {
    @nogc nothrow:
    CornerEntry[HASH_CAP] entries;
    int numGroups;

    void reset() {
        for (uint i = 0; i < HASH_CAP; i++) {
            entries[i].occupied = false;
            entries[i].groupId = -1;
        }
        numGroups = 0;
    }

    static uint floatBits(float f) {
        if (f == 0.0f) return 0u; // Canonicalize -0.0f -> +0.0f
        union U { float f; uint u; }
        U u = void;
        u.f = f;
        return u.u;
    }

    static ulong hashKey(const ref CornerKey k) {
        ulong h = 14695981039346656037UL;
        uint[9] vals = [
            k.px, k.py, k.pz,
            k.nx, k.ny, k.nz,
            k.u, k.v,
            cast(uint)k.signFlag
        ];
        for (int i = 0; i < 9; i++) {
            uint v = vals[i];
            h ^= (v & 0xFFu);        h *= 1099511628211UL;
            h ^= ((v >> 8) & 0xFFu); h *= 1099511628211UL;
            h ^= ((v >> 16) & 0xFFu);h *= 1099511628211UL;
            h ^= ((v >> 24) & 0xFFu);h *= 1099511628211UL;
        }
        return h;
    }

    static bool keysEqual(const ref CornerKey a, const ref CornerKey b) {
        return a.px == b.px && a.py == b.py && a.pz == b.pz &&
               a.nx == b.nx && a.ny == b.ny && a.nz == b.nz &&
               a.u == b.u && a.v == b.v && a.signFlag == b.signFlag;
    }

    int getOrInsertGroup(const ref CornerKey k) {
        ulong h = hashKey(k);
        uint mask = HASH_CAP - 1;
        uint idx = cast(uint)h & mask;
        for (uint probe = 0; probe < HASH_CAP; probe++) {
            if (!entries[idx].occupied) {
                entries[idx].occupied = true;
                entries[idx].keyHash = h;
                entries[idx].key = k;
                int gid = numGroups++;
                entries[idx].groupId = gid;
                return gid;
            }
            if (entries[idx].keyHash == h && keysEqual(entries[idx].key, k)) {
                return entries[idx].groupId;
            }
            idx = (idx + 1) & mask;
        }
        return -1;
    }
}

struct EdgeKey {
    uint aPx, aPy, aPz;
    uint bPx, bPy, bPz;
}

struct EdgeEntry {
    ulong keyHash;
    EdgeKey key;
    int firstCorner;
    int secondCorner;
    bool occupied;
}

enum uint EDGE_CAP = 16384;

struct EdgeHashTable {
    @nogc nothrow:
    EdgeEntry[EDGE_CAP] entries;

    void reset() {
        for (uint i = 0; i < EDGE_CAP; i++) {
            entries[i].occupied = false;
            entries[i].firstCorner = -1;
            entries[i].secondCorner = -1;
        }
    }

    static EdgeKey makeOrderedEdge(
        uint ax, uint ay, uint az,
        uint bx, uint by, uint bz
    ) {
        EdgeKey ek = void;
        bool swap = false;
        if (ax != bx) swap = ax > bx;
        else if (ay != by) swap = ay > by;
        else swap = az > bz;
        if (swap) {
            ek.aPx = bx; ek.aPy = by; ek.aPz = bz;
            ek.bPx = ax; ek.bPy = ay; ek.bPz = az;
        } else {
            ek.aPx = ax; ek.aPy = ay; ek.aPz = az;
            ek.bPx = bx; ek.bPy = by; ek.bPz = bz;
        }
        return ek;
    }

    static ulong hashEdge(const ref EdgeKey k) {
        ulong h = 14695981039346656037UL;
        uint[6] vals = [k.aPx, k.aPy, k.aPz, k.bPx, k.bPy, k.bPz];
        for (int i = 0; i < 6; i++) {
            h ^= vals[i];
            h *= 1099511628211UL;
        }
        return h;
    }

    static bool edgesEqual(const ref EdgeKey a, const ref EdgeKey b) {
        return a.aPx == b.aPx && a.aPy == b.aPy && a.aPz == b.aPz &&
               a.bPx == b.bPx && a.bPy == b.bPy && a.bPz == b.bPz;
    }

    void recordEdge(const ref EdgeKey k, int cornerIdx) {
        ulong h = hashEdge(k);
        uint mask = EDGE_CAP - 1;
        uint idx = cast(uint)h & mask;
        for (uint probe = 0; probe < EDGE_CAP; probe++) {
            if (!entries[idx].occupied) {
                entries[idx].occupied = true;
                entries[idx].keyHash = h;
                entries[idx].key = k;
                entries[idx].firstCorner = cornerIdx;
                entries[idx].secondCorner = -1;
                return;
            }
            if (entries[idx].keyHash == h && edgesEqual(entries[idx].key, k)) {
                if (entries[idx].secondCorner < 0) {
                    entries[idx].secondCorner = cornerIdx;
                }
                return;
            }
            idx = (idx + 1) & mask;
        }
    }

    int countSharedEdges() const {
        int sharedCount = 0;
        for (uint i = 0; i < EDGE_CAP; i++) {
            if (entries[i].occupied && entries[i].secondCorner >= 0) {
                sharedCount++;
            }
        }
        return sharedCount;
    }
}
