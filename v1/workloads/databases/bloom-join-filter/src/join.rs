use xxhash_rust::xxh64::xxh64;

pub const HT_CAP: usize = 8192;
pub const HT_MASK: usize = HT_CAP - 1;

#[derive(Clone, Copy)]
pub struct HtSlot {
    pub key: u64,
    pub payload: u64,
    pub occupied: bool,
}

impl HtSlot {
    pub const fn empty() -> Self {
        Self {
            key: 0,
            payload: 0,
            occupied: false,
        }
    }
}

/// Open-addressing hash-join build table (supports duplicate keys by accumulating payloads).
pub struct HashJoinTable {
    slots: [HtSlot; HT_CAP],
}

impl HashJoinTable {
    pub const fn new() -> Self {
        Self {
            slots: [HtSlot::empty(); HT_CAP],
        }
    }

    pub fn clear(&mut self) {
        for s in self.slots.iter_mut() {
            s.occupied = false;
            s.key = 0;
            s.payload = 0;
        }
    }

    #[inline]
    pub fn insert(&mut self, key: u64, payload: u64) {
        let mut idx = (xxh64(&key.to_le_bytes(), 0x9E37_79B9) as usize) & HT_MASK;
        loop {
            let slot = &mut self.slots[idx];
            if !slot.occupied {
                slot.occupied = true;
                slot.key = key;
                slot.payload = payload;
                return;
            }
            if slot.key == key {
                slot.payload = slot.payload.wrapping_add(payload);
                return;
            }
            idx = (idx + 1) & HT_MASK;
        }
    }

    #[inline]
    pub fn probe(&self, key: u64) -> Option<u64> {
        let mut idx = (xxh64(&key.to_le_bytes(), 0x9E37_79B9) as usize) & HT_MASK;
        loop {
            let slot = &self.slots[idx];
            if !slot.occupied {
                return None;
            }
            if slot.key == key {
                return Some(slot.payload);
            }
            idx = (idx + 1) & HT_MASK;
        }
    }
}
