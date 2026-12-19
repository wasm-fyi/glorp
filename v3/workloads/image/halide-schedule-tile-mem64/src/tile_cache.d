module tile_cache;

import pipeline_types;

@nogc nothrow:

struct CachedTile {
    int tx = 0;
    int ty = 0;
    uint last_used = 0;
    bool valid = false;
    float[SHARP_TILE_W * SHARP_TILE_W] r = 0.0f;
    float[SHARP_TILE_W * SHARP_TILE_W] g = 0.0f;
    float[SHARP_TILE_W * SHARP_TILE_W] b = 0.0f;
}

struct TileRingBuffer {
    @nogc nothrow:
    CachedTile[RING_SLOTS] slots;
    uint clock = 0;
    uint hits = 0;
    uint misses = 0;

    void reset() {
        clock = 0;
        hits = 0;
        misses = 0;
        for (int i = 0; i < RING_SLOTS; i++) {
            slots[i].tx = -1;
            slots[i].ty = -1;
            slots[i].last_used = 0;
            slots[i].valid = false;
        }
    }

    int findSlot(int tx, int ty) {
        for (int i = 0; i < RING_SLOTS; i++) {
            if (slots[i].valid && slots[i].tx == tx && slots[i].ty == ty) {
                clock++;
                slots[i].last_used = clock;
                hits++;
                return i;
            }
        }
        return -1;
    }

    int allocSlot(int tx, int ty) {
        misses++;
        clock++;
        int best = 0;
        uint oldest = slots[0].last_used;
        for (int i = 0; i < RING_SLOTS; i++) {
            if (!slots[i].valid) {
                best = i;
                break;
            }
            if (slots[i].last_used < oldest) {
                oldest = slots[i].last_used;
                best = i;
            }
        }
        slots[best].tx = tx;
        slots[best].ty = ty;
        slots[best].last_used = clock;
        slots[best].valid = true;
        return best;
    }
}
