use core::alloc::{GlobalAlloc, Layout};
use core::cell::UnsafeCell;

const ARENA_BYTES: usize = 1024 * 1024;

#[repr(align(16))]
struct ArenaBuf([u8; ARENA_BYTES]);

pub struct BumpArena {
    buf: UnsafeCell<ArenaBuf>,
    offset: UnsafeCell<usize>,
}

unsafe impl Sync for BumpArena {}

#[global_allocator]
static ALLOCATOR: BumpArena = BumpArena {
    buf: UnsafeCell::new(ArenaBuf([0; ARENA_BYTES])),
    offset: UnsafeCell::new(0),
};

pub fn reset_heap() {
    unsafe {
        *ALLOCATOR.offset.get() = 0;
    }
}

unsafe impl GlobalAlloc for BumpArena {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        let align = layout.align().max(16);
        let off_ptr = self.offset.get();
        let aligned = (*off_ptr + align - 1) & !(align - 1);
        let next = aligned + layout.size();
        if next > ARENA_BYTES {
            return core::ptr::null_mut();
        }
        *off_ptr = next;
        let base = (*self.buf.get()).0.as_mut_ptr();
        base.add(aligned)
    }

    unsafe fn dealloc(&self, _ptr: *mut u8, _layout: Layout) {}
}
