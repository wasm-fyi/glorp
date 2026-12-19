pub const PAGE_SIZE: usize = 4096;
pub const PAGE_HDR_SIZE: usize = 16;
pub const NUM_PAGES: usize = 48;

#[inline(always)]
pub fn bulk_copy(dst: &mut [u8], src: &[u8]) {
    debug_assert_eq!(dst.len(), src.len());
    #[cfg(target_arch = "wasm32")]
    unsafe {
        core::ptr::copy_nonoverlapping(src.as_ptr(), dst.as_mut_ptr(), src.len());
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        dst.copy_from_slice(src);
    }
}

#[derive(Clone)]
pub struct BufferPage {
    pub data: Vec<u8>,
}

impl BufferPage {
    pub fn new(page_id: u32) -> Self {
        let mut data = vec![0u8; PAGE_SIZE];
        // Initialize deterministic page header & baseline records
        data[8..12].copy_from_slice(&page_id.to_le_bytes());
        for off in (PAGE_HDR_SIZE..PAGE_SIZE).step_by(32) {
            let v = ((page_id as usize * 131 + off) & 0xFF) as u8;
            data[off] = v;
            data[off + 1] = v.wrapping_mul(3);
        }
        Self { data }
    }

    #[inline(always)]
    pub fn page_lsn(&self) -> u64 {
        u64::from_le_bytes([
            self.data[0],
            self.data[1],
            self.data[2],
            self.data[3],
            self.data[4],
            self.data[5],
            self.data[6],
            self.data[7],
        ])
    }

    #[inline(always)]
    pub fn set_page_lsn(&mut self, lsn: u64) {
        self.data[0..8].copy_from_slice(&lsn.to_le_bytes());
    }

    #[inline(always)]
    pub fn apply_range(&mut self, offset: usize, bytes: &[u8]) {
        let end = offset + bytes.len();
        bulk_copy(&mut self.data[offset..end], bytes);
    }

    #[inline(always)]
    pub fn copy_full_from(&mut self, src: &[u8]) {
        bulk_copy(&mut self.data[..PAGE_SIZE], &src[..PAGE_SIZE]);
    }
}

pub struct BufferPool {
    pub pages: Vec<BufferPage>,
}

impl BufferPool {
    pub fn new(num_pages: usize) -> Self {
        let mut pages = Vec::with_capacity(num_pages);
        for pid in 0..num_pages {
            pages.push(BufferPage::new(pid as u32));
        }
        Self { pages }
    }

    pub fn clone_pool(&self) -> Self {
        let mut pages = Vec::with_capacity(self.pages.len());
        for p in &self.pages {
            let mut copy = BufferPage {
                data: vec![0u8; PAGE_SIZE],
            };
            copy.copy_full_from(&p.data);
            pages.push(copy);
        }
        Self { pages }
    }
}
