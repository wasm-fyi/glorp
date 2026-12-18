use crc32fast::Hasher;

pub const PAGE_SIZE: usize = 256;
pub const PAYLOAD_SIZE: usize = PAGE_SIZE - 4;
pub const MAX_DISK_PAGES: usize = 512;
pub const INVALID_PAGE_ID: u32 = u32::MAX;

#[inline(always)]
pub fn page_crc(page: &[u8; PAGE_SIZE]) -> u32 {
    let mut h = Hasher::new();
    h.update(&page[..PAYLOAD_SIZE]);
    h.finalize()
}

#[inline(always)]
pub fn stamp_page_crc(page: &mut [u8; PAGE_SIZE]) {
    let crc = page_crc(page);
    page[PAYLOAD_SIZE..PAGE_SIZE].copy_from_slice(&crc.to_le_bytes());
}

#[inline(always)]
pub fn verify_page_crc(page: &[u8; PAGE_SIZE]) -> bool {
    let expected = u32::from_le_bytes([
        page[PAYLOAD_SIZE],
        page[PAYLOAD_SIZE + 1],
        page[PAYLOAD_SIZE + 2],
        page[PAYLOAD_SIZE + 3],
    ]);
    page_crc(page) == expected
}

pub struct DiskManager {
    pages: [[u8; PAGE_SIZE]; MAX_DISK_PAGES],
    pub num_pages: u32,
    pub disk_reads: u64,
    pub disk_writes: u64,
}

impl DiskManager {
    pub const fn new() -> Self {
        Self {
            pages: [[0u8; PAGE_SIZE]; MAX_DISK_PAGES],
            num_pages: 0,
            disk_reads: 0,
            disk_writes: 0,
        }
    }

    pub fn init_deterministic(&mut self, initial_pages: u32) {
        self.num_pages = initial_pages;
        self.disk_reads = 0;
        self.disk_writes = 0;
        let mut pid = 0u32;
        while pid < initial_pages {
            let page = &mut self.pages[pid as usize];
            let mut i = 0usize;
            while i < PAYLOAD_SIZE {
                page[i] = ((pid.wrapping_mul(131) ^ (i as u32).wrapping_mul(17)) & 0xFF) as u8;
                i += 1;
            }
            stamp_page_crc(page);
            pid += 1;
        }
    }

    pub fn alloc_page(&mut self) -> Option<u32> {
        if (self.num_pages as usize) >= MAX_DISK_PAGES {
            return None;
        }
        let pid = self.num_pages;
        self.num_pages += 1;
        let page = &mut self.pages[pid as usize];
        for b in page[..PAYLOAD_SIZE].iter_mut() {
            *b = 0;
        }
        stamp_page_crc(page);
        Some(pid)
    }

    pub fn read_page(&mut self, page_id: u32, dst: &mut [u8; PAGE_SIZE]) -> bool {
        if (page_id as usize) >= (self.num_pages as usize) {
            return false;
        }
        self.disk_reads += 1;
        dst.copy_from_slice(&self.pages[page_id as usize]);
        verify_page_crc(dst)
    }

    pub fn write_page(&mut self, page_id: u32, src: &[u8; PAGE_SIZE]) -> bool {
        if (page_id as usize) >= (self.num_pages as usize) {
            return false;
        }
        self.disk_writes += 1;
        self.pages[page_id as usize].copy_from_slice(src);
        true
    }

    pub fn verify_all_pages(&self) -> Option<u64> {
        let mut acc = 14695981039346656037u64;
        let mut pid = 0usize;
        while pid < self.num_pages as usize {
            if !verify_page_crc(&self.pages[pid]) {
                return None;
            }
            let crc = page_crc(&self.pages[pid]);
            acc ^= crc as u64;
            acc = acc.wrapping_mul(1099511628211);
            pid += 1;
        }
        Some(acc)
    }
}
