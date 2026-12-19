module quadtree;

@nogc nothrow:

enum uint TILE_SIZE = 32;
enum uint TILE_PIXELS = TILE_SIZE * TILE_SIZE;
enum uint TILE_BYTES = TILE_PIXELS * 4;
enum uint MAX_ZOOM = 12;
enum uint MAX_TILES = 1024;
enum uint HASH_BUCKETS = 2048;

struct TileKey {
    ubyte z;
    uint tx;
    uint ty;
}

struct TileSlot {
    TileKey key;
    bool occupied;
    uint next_in_level;
    ubyte[TILE_BYTES] rgba;
}

struct TilePyramid {
@nogc nothrow:
    TileSlot[MAX_TILES] slots;
    int[HASH_BUCKETS] buckets;
    uint[MAX_ZOOM + 1] level_head;
    uint[MAX_ZOOM + 1] level_count;
    uint num_tiles;

    void reset() {
        num_tiles = 0;
        for (uint i = 0; i < HASH_BUCKETS; i++) buckets[i] = -1;
        for (uint z = 0; z <= MAX_ZOOM; z++) {
            level_head[z] = uint.max;
            level_count[z] = 0;
        }
    }

    static uint hashKey(ubyte z, uint tx, uint ty) {
        uint h = 2166136261u;
        h = (h ^ cast(uint)z) * 16777619u;
        h = (h ^ tx) * 16777619u;
        h = (h ^ ty) * 16777619u;
        return h & (HASH_BUCKETS - 1);
    }

    int findSlot(ubyte z, uint tx, uint ty) const {
        uint idx = hashKey(z, tx, ty);
        for (uint probe = 0; probe < HASH_BUCKETS; probe++) {
            int s = buckets[(idx + probe) & (HASH_BUCKETS - 1)];
            if (s < 0) return -1;
            if (slots[s].key.z == z && slots[s].key.tx == tx && slots[s].key.ty == ty) {
                return s;
            }
        }
        return -1;
    }

    int getOrAllocTile(ubyte z, uint tx, uint ty) {
        int existing = findSlot(z, tx, ty);
        if (existing >= 0) return existing;
        if (num_tiles >= MAX_TILES) return -1;

        uint slot_id = num_tiles++;
        TileSlot* sl = &slots[slot_id];
        sl.key.z = z;
        sl.key.tx = tx;
        sl.key.ty = ty;
        sl.occupied = true;
        sl.next_in_level = level_head[z];
        level_head[z] = slot_id;
        level_count[z]++;

        for (uint i = 0; i < TILE_BYTES; i++) sl.rgba[i] = 0;

        uint idx = hashKey(z, tx, ty);
        for (uint probe = 0; probe < HASH_BUCKETS; probe++) {
            uint b = (idx + probe) & (HASH_BUCKETS - 1);
            if (buckets[b] < 0) {
                buckets[b] = cast(int)slot_id;
                break;
            }
        }
        return cast(int)slot_id;
    }

    /* Ensure all quadtree ancestor tiles exist up to Z0 */
    void ensureAncestors(ubyte z, uint tx, uint ty) {
        ubyte cz = z;
        uint cx = tx;
        uint cy = ty;
        while (cz > 0) {
            cz--;
            cx >>= 1;
            cy >>= 1;
            getOrAllocTile(cz, cx, cy);
        }
    }
}
