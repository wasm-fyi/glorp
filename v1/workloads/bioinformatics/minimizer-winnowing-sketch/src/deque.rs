#[derive(Clone, Copy, Default)]
pub struct DequeEntry {
    pub hash: u64,
    pub pos: u32,
    pub strand: u8,
}

pub const DEQUE_CAP: usize = 64; // must be power of 2 and > max w
const DEQUE_MASK: usize = DEQUE_CAP - 1;

pub struct MonotonicDeque {
    buf: [DequeEntry; DEQUE_CAP],
    head: usize,
    len: usize,
}

impl MonotonicDeque {
    pub const fn new() -> Self {
        Self {
            buf: [DequeEntry {
                hash: 0,
                pos: 0,
                strand: 0,
            }; DEQUE_CAP],
            head: 0,
            len: 0,
        }
    }

    pub fn reset(&mut self) {
        self.head = 0;
        self.len = 0;
    }

    #[inline]
    pub fn is_empty(&self) -> bool {
        self.len == 0
    }

    #[inline]
    pub fn front(&self) -> DequeEntry {
        self.buf[self.head]
    }

    #[inline]
    pub fn evict_expired(&mut self, min_pos: u32) {
        while self.len > 0 && self.buf[self.head].pos < min_pos {
            self.head = (self.head + 1) & DEQUE_MASK;
            self.len -= 1;
        }
    }

    /// Maintains non-decreasing hashes from front to back; ties favor rightmost (new) entry.
    #[inline]
    pub fn push_rightmost_min(&mut self, entry: DequeEntry) {
        while self.len > 0 {
            let back_idx = (self.head + self.len - 1) & DEQUE_MASK;
            if self.buf[back_idx].hash >= entry.hash {
                self.len -= 1;
            } else {
                break;
            }
        }
        let tail_idx = (self.head + self.len) & DEQUE_MASK;
        self.buf[tail_idx] = entry;
        if self.len < DEQUE_CAP {
            self.len += 1;
        }
    }
}
