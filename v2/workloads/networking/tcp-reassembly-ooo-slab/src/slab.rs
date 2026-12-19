use std::vec::Vec;

pub const SLAB_CAP: usize = 8192;

#[derive(Clone, Copy, Debug)]
pub struct SlabHandle {
    pub id: usize,
    pub len: usize,
}

pub struct SlabPool {
    slabs: Vec<[u8; SLAB_CAP]>,
    free_ids: Vec<usize>,
    pub alloc_count: u64,
    pub copy_bytes: u64,
}

impl SlabPool {
    pub fn new(initial_slabs: usize) -> Self {
        let mut slabs = Vec::with_capacity(initial_slabs);
        let mut free_ids = Vec::with_capacity(initial_slabs);
        for i in 0..initial_slabs {
            slabs.push([0u8; SLAB_CAP]);
            free_ids.push(initial_slabs - 1 - i);
        }
        Self {
            slabs,
            free_ids,
            alloc_count: 0,
            copy_bytes: 0,
        }
    }

    pub fn alloc_from_slice(&mut self, data: &[u8]) -> Option<SlabHandle> {
        if data.len() > SLAB_CAP {
            return None;
        }
        let id = match self.free_ids.pop() {
            Some(i) => i,
            None => {
                let i = self.slabs.len();
                self.slabs.push([0u8; SLAB_CAP]);
                i
            }
        };
        self.slabs[id][..data.len()].copy_from_slice(data);
        self.alloc_count += 1;
        self.copy_bytes += data.len() as u64;
        Some(SlabHandle { id, len: data.len() })
    }

    pub fn alloc_empty(&mut self) -> usize {
        self.alloc_count += 1;
        match self.free_ids.pop() {
            Some(i) => i,
            None => {
                let i = self.slabs.len();
                self.slabs.push([0u8; SLAB_CAP]);
                i
            }
        }
    }

    pub fn free(&mut self, id: usize) {
        self.free_ids.push(id);
    }

    #[inline]
    pub fn slice(&self, handle: SlabHandle) -> &[u8] {
        &self.slabs[handle.id][..handle.len]
    }

    /// Append `src` into slab `id` at `dst_off` using bulk memory.copy.
    pub fn write_at(&mut self, id: usize, dst_off: usize, src: &[u8]) -> bool {
        if dst_off + src.len() > SLAB_CAP {
            return false;
        }
        self.slabs[id][dst_off..dst_off + src.len()].copy_from_slice(src);
        self.copy_bytes += src.len() as u64;
        true
    }

    /// Bulk-copy from one slab to another using memory.copy.
    pub fn copy_between(
        &mut self,
        dst_id: usize,
        dst_off: usize,
        src_id: usize,
        src_off: usize,
        len: usize,
    ) -> bool {
        if dst_off + len > SLAB_CAP || src_off + len > SLAB_CAP || dst_id == src_id {
            return false;
        }
        let (src_slab, dst_slab) = if src_id < dst_id {
            let (left, right) = self.slabs.split_at_mut(dst_id);
            (&left[src_id], &mut right[0])
        } else {
            let (left, right) = self.slabs.split_at_mut(src_id);
            (&right[0], &mut left[dst_id])
        };
        dst_slab[dst_off..dst_off + len].copy_from_slice(&src_slab[src_off..src_off + len]);
        self.copy_bytes += len as u64;
        true
    }

    pub fn active_slabs(&self) -> usize {
        self.slabs.len() - self.free_ids.len()
    }
}
