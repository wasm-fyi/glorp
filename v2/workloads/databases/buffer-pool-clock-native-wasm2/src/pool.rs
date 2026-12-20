use crate::disk::{
    stamp_page_crc, verify_page_crc, DiskManager, INVALID_PAGE_ID, PAGE_SIZE, PAYLOAD_SIZE,
};
use xxhash_rust::xxh64::xxh64;

pub const POOL_FRAMES: usize = 64;
pub const PAGE_TABLE_CAP: usize = 256;
const PAGE_TABLE_MASK: usize = PAGE_TABLE_CAP - 1;

#[derive(Clone, Copy, PartialEq, Eq)]
enum SlotState {
    Empty,
    Occupied,
    Tombstone,
}

#[derive(Clone, Copy)]
struct PtEntry {
    page_id: u32,
    frame_id: u16,
    state: SlotState,
}

impl PtEntry {
    const fn empty() -> Self {
        Self {
            page_id: INVALID_PAGE_ID,
            frame_id: 0,
            state: SlotState::Empty,
        }
    }
}

/// Open-addressing hash map mapping `page_id -> frame_id`.
struct PageTable {
    entries: [PtEntry; PAGE_TABLE_CAP],
}

impl PageTable {
    const fn new() -> Self {
        Self {
            entries: [PtEntry::empty(); PAGE_TABLE_CAP],
        }
    }

    fn clear(&mut self) {
        for e in self.entries.iter_mut() {
            e.state = SlotState::Empty;
            e.page_id = INVALID_PAGE_ID;
            e.frame_id = 0;
        }
    }

    #[inline(always)]
    fn hash_pid(page_id: u32) -> usize {
        (xxh64(&page_id.to_le_bytes(), 0x517C_C1B7) as usize) & PAGE_TABLE_MASK
    }

    fn get(&self, page_id: u32) -> Option<usize> {
        let mut idx = Self::hash_pid(page_id);
        let mut probes = 0usize;
        while probes < PAGE_TABLE_CAP {
            let e = &self.entries[idx];
            match e.state {
                SlotState::Empty => return None,
                SlotState::Occupied if e.page_id == page_id => return Some(e.frame_id as usize),
                _ => {
                    idx = (idx + 1) & PAGE_TABLE_MASK;
                    probes += 1;
                }
            }
        }
        None
    }

    fn insert(&mut self, page_id: u32, frame_id: usize) -> bool {
        let mut idx = Self::hash_pid(page_id);
        let mut first_tombstone: Option<usize> = None;
        let mut probes = 0usize;
        while probes < PAGE_TABLE_CAP {
            let e = &mut self.entries[idx];
            match e.state {
                SlotState::Empty => {
                    let target = first_tombstone.unwrap_or(idx);
                    self.entries[target] = PtEntry {
                        page_id,
                        frame_id: frame_id as u16,
                        state: SlotState::Occupied,
                    };
                    return true;
                }
                SlotState::Tombstone => {
                    if first_tombstone.is_none() {
                        first_tombstone = Some(idx);
                    }
                }
                SlotState::Occupied if e.page_id == page_id => {
                    e.frame_id = frame_id as u16;
                    return true;
                }
                _ => {}
            }
            idx = (idx + 1) & PAGE_TABLE_MASK;
            probes += 1;
        }
        if let Some(t) = first_tombstone {
            self.entries[t] = PtEntry {
                page_id,
                frame_id: frame_id as u16,
                state: SlotState::Occupied,
            };
            return true;
        }
        false
    }

    fn remove(&mut self, page_id: u32) {
        let mut idx = Self::hash_pid(page_id);
        let mut probes = 0usize;
        while probes < PAGE_TABLE_CAP {
            let e = &mut self.entries[idx];
            match e.state {
                SlotState::Empty => return,
                SlotState::Occupied if e.page_id == page_id => {
                    e.state = SlotState::Tombstone;
                    e.page_id = INVALID_PAGE_ID;
                    return;
                }
                _ => {
                    idx = (idx + 1) & PAGE_TABLE_MASK;
                    probes += 1;
                }
            }
        }
    }
}

#[derive(Clone, Copy)]
pub struct Frame {
    pub data: [u8; PAGE_SIZE],
    pub page_id: u32,
    pub pin_count: u16,
    pub ref_bit: bool,
    pub dirty: bool,
    pub occupied: bool,
}

impl Frame {
    pub const fn empty() -> Self {
        Self {
            data: [0u8; PAGE_SIZE],
            page_id: INVALID_PAGE_ID,
            pin_count: 0,
            ref_bit: false,
            dirty: false,
            occupied: false,
        }
    }
}

pub struct BufferPool {
    pub frames: [Frame; POOL_FRAMES],
    page_table: PageTable,
    clock_hand: usize,
    pub hits: u64,
    pub misses: u64,
    pub evictions: u64,
    pub second_chances: u64,
    pub flushes: u64,
}

impl BufferPool {
    pub const fn new() -> Self {
        Self {
            frames: [Frame::empty(); POOL_FRAMES],
            page_table: PageTable::new(),
            clock_hand: 0,
            hits: 0,
            misses: 0,
            evictions: 0,
            second_chances: 0,
            flushes: 0,
        }
    }

    pub fn reset(&mut self) {
        for f in self.frames.iter_mut() {
            f.page_id = INVALID_PAGE_ID;
            f.pin_count = 0;
            f.ref_bit = false;
            f.dirty = false;
            f.occupied = false;
        }
        self.page_table.clear();
        self.clock_hand = 0;
        self.hits = 0;
        self.misses = 0;
        self.evictions = 0;
        self.second_chances = 0;
        self.flushes = 0;
    }

    fn acquire_victim_frame(&mut self, disk: &mut DiskManager) -> Option<usize> {
        // First scan for an unoccupied frame starting at clock_hand
        let mut checked = 0usize;
        while checked < POOL_FRAMES {
            let idx = (self.clock_hand + checked) % POOL_FRAMES;
            if !self.frames[idx].occupied {
                self.clock_hand = (idx + 1) % POOL_FRAMES;
                return Some(idx);
            }
            checked += 1;
        }

        // Second-chance clock sweep: up to 2 * POOL_FRAMES steps
        let mut steps = 0usize;
        while steps < POOL_FRAMES * 2 {
            let idx = self.clock_hand;
            self.clock_hand = (self.clock_hand + 1) % POOL_FRAMES;

            if self.frames[idx].pin_count == 0 {
                if self.frames[idx].ref_bit {
                    self.frames[idx].ref_bit = false;
                    self.second_chances += 1;
                } else {
                    // Evict this frame
                    let old_pid = self.frames[idx].page_id;
                    if self.frames[idx].dirty {
                        stamp_page_crc(&mut self.frames[idx].data);
                        if !disk.write_page(old_pid, &self.frames[idx].data) {
                            return None;
                        }
                        self.flushes += 1;
                    }
                    self.page_table.remove(old_pid);
                    self.frames[idx].occupied = false;
                    self.frames[idx].dirty = false;
                    self.frames[idx].page_id = INVALID_PAGE_ID;
                    self.evictions += 1;
                    return Some(idx);
                }
            }
            steps += 1;
        }
        None
    }

    pub fn fetch_page(&mut self, disk: &mut DiskManager, page_id: u32) -> Option<usize> {
        if let Some(fid) = self.page_table.get(page_id) {
            let f = &mut self.frames[fid];
            if !verify_page_crc(&f.data) {
                return None;
            }
            f.pin_count += 1;
            f.ref_bit = true;
            self.hits += 1;
            return Some(fid);
        }

        self.misses += 1;
        let fid = self.acquire_victim_frame(disk)?;
        if !disk.read_page(page_id, &mut self.frames[fid].data) {
            return None;
        }
        self.frames[fid].page_id = page_id;
        self.frames[fid].pin_count = 1;
        self.frames[fid].ref_bit = true;
        self.frames[fid].dirty = false;
        self.frames[fid].occupied = true;
        if !self.page_table.insert(page_id, fid) {
            return None;
        }
        Some(fid)
    }

    pub fn new_page(&mut self, disk: &mut DiskManager) -> Option<(u32, usize)> {
        let pid = disk.alloc_page()?;
        let fid = self.acquire_victim_frame(disk)?;
        if !disk.read_page(pid, &mut self.frames[fid].data) {
            return None;
        }
        self.frames[fid].page_id = pid;
        self.frames[fid].pin_count = 1;
        self.frames[fid].ref_bit = true;
        self.frames[fid].dirty = false;
        self.frames[fid].occupied = true;
        if !self.page_table.insert(pid, fid) {
            return None;
        }
        Some((pid, fid))
    }

    pub fn write_frame_byte(&mut self, fid: usize, offset: usize, val: u8) {
        let f = &mut self.frames[fid];
        if offset < PAYLOAD_SIZE {
            f.data[offset] ^= val;
            stamp_page_crc(&mut f.data);
            f.dirty = true;
        }
    }

    pub fn unpin_page(&mut self, page_id: u32, is_dirty: bool) -> bool {
        if let Some(fid) = self.page_table.get(page_id) {
            let f = &mut self.frames[fid];
            if f.pin_count == 0 {
                return false;
            }
            f.pin_count -= 1;
            if is_dirty {
                f.dirty = true;
            }
            return true;
        }
        false
    }

    pub fn flush_all(&mut self, disk: &mut DiskManager) -> bool {
        let mut i = 0usize;
        while i < POOL_FRAMES {
            if self.frames[i].occupied && self.frames[i].dirty {
                stamp_page_crc(&mut self.frames[i].data);
                if !disk.write_page(self.frames[i].page_id, &self.frames[i].data) {
                    return false;
                }
                self.frames[i].dirty = false;
                self.flushes += 1;
            }
            i += 1;
        }
        true
    }
}
