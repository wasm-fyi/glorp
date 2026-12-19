use core::alloc::{GlobalAlloc, Layout};
use core::cell::UnsafeCell;
use core::ptr::null_mut;

const HEAP_SIZE: usize = 8 * 1024 * 1024;

#[repr(align(16))]
struct ArenaStorage {
    buf: UnsafeCell<[u8; HEAP_SIZE]>,
    offset: UnsafeCell<usize>,
}

unsafe impl Sync for ArenaStorage {}

static ARENA: ArenaStorage = ArenaStorage {
    buf: UnsafeCell::new([0u8; HEAP_SIZE]),
    offset: UnsafeCell::new(0),
};

pub struct ResettableBumpAlloc;

#[global_allocator]
pub static GLOBAL_ALLOC: ResettableBumpAlloc = ResettableBumpAlloc;

#[inline]
pub fn reset_heap() {
    unsafe {
        *ARENA.offset.get() = 0;
    }
}

unsafe impl GlobalAlloc for ResettableBumpAlloc {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        let align = layout.align().max(8);
        let size = layout.size();
        let off_ptr = ARENA.offset.get();
        let cur = *off_ptr;
        let aligned = (cur + (align - 1)) & !(align - 1);
        let next = aligned.saturating_add(size);
        if next > HEAP_SIZE {
            return null_mut();
        }
        *off_ptr = next;
        (*ARENA.buf.get()).as_mut_ptr().add(aligned)
    }

    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        let base = (*ARENA.buf.get()).as_mut_ptr() as usize;
        let end = (ptr as usize).saturating_add(layout.size());
        let off_ptr = ARENA.offset.get();
        if end == base.saturating_add(*off_ptr) {
            *off_ptr = (ptr as usize).saturating_sub(base);
        }
    }

    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        let base = (*ARENA.buf.get()).as_mut_ptr() as usize;
        let off_ptr = ARENA.offset.get();
        let old_end = (ptr as usize).saturating_add(layout.size());
        if old_end == base.saturating_add(*off_ptr) {
            let new_end = (ptr as usize).saturating_sub(base).saturating_add(new_size);
            if new_end <= HEAP_SIZE {
                *off_ptr = new_end;
                return ptr;
            }
            return null_mut();
        }
        let new_ptr = self.alloc(Layout::from_size_align_unchecked(new_size, layout.align()));
        if !new_ptr.is_null() {
            let copy_len = layout.size().min(new_size);
            core::ptr::copy_nonoverlapping(ptr, new_ptr, copy_len);
        }
        new_ptr
    }
}
