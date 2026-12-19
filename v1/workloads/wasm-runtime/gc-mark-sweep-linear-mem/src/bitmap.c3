module bitmap;

const uint BITMAP_WORDS = 256; // 256 * 64 = 16384 bits (covers 256 KiB @ 16B/granule)

struct GranuleBitmap {
    ulong[BITMAP_WORDS] words;
}

fn void GranuleBitmap.clear_all(&self) {
    for (uint i = 0; i < BITMAP_WORDS; i++) {
        self.words[i] = 0;
    }
}

fn void GranuleBitmap.set_bit(&self, uint idx) {
    uint w = idx >> 6;
    uint b = idx & 63;
    if (w < BITMAP_WORDS) {
        self.words[w] |= (1ul << b);
    }
}

fn void GranuleBitmap.clear_bit(&self, uint idx) {
    uint w = idx >> 6;
    uint b = idx & 63;
    if (w < BITMAP_WORDS) {
        self.words[w] &= ~(1ul << b);
    }
}

fn bool GranuleBitmap.test_bit(&self, uint idx) {
    uint w = idx >> 6;
    uint b = idx & 63;
    if (w >= BITMAP_WORDS) return false;
    return (self.words[w] & (1ul << b)) != 0;
}
