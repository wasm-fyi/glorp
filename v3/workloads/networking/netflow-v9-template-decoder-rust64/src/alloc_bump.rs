use core::alloc::{GlobalAlloc, Layout};
use core::cell::UnsafeCell;
use core::ptr::null_mut;

const HEAP_SIZE: usize = 16 * 1024 * 1024;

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
        let base = (*ARENA.buf.get()).as_mut_ptr();
        base.add(aligned)
    }

    unsafe fn dealloc(&self, _ptr: *mut u8, _layout: Layout) {}
}
