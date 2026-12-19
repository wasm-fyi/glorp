use core::alloc::{GlobalAlloc, Layout};
use core::cell::UnsafeCell;
use core::ptr;

const ARENA_SIZE: usize = 16 * 1024 * 1024;

#[repr(align(16))]
struct ArenaStorage {
    buf: UnsafeCell<[u8; ARENA_SIZE]>,
    offset: UnsafeCell<usize>,
}

unsafe impl Sync for ArenaStorage {}

static ARENA: ArenaStorage = ArenaStorage {
    buf: UnsafeCell::new([0u8; ARENA_SIZE]),
    offset: UnsafeCell::new(0),
};

pub struct BumpAllocator;

#[global_allocator]
static ALLOCATOR: BumpAllocator = BumpAllocator;

#[inline]
pub fn reset_arena() {
    unsafe {
        *ARENA.offset.get() = 0;
    }
}

unsafe impl GlobalAlloc for BumpAllocator {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        let align = layout.align().max(16);
        let size = layout.size();
        let off_ptr = ARENA.offset.get();
        let cur = *off_ptr;
        let aligned = (cur + align - 1) & !(align - 1);
        let next = aligned.saturating_add(size);
        if next > ARENA_SIZE {
            return ptr::null_mut();
        }
        *off_ptr = next;
        (ARENA.buf.get() as *mut u8).add(aligned)
    }

    unsafe fn dealloc(&self, _ptr: *mut u8, _layout: Layout) {}

    unsafe fn realloc(&self, old_ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        let new_layout = Layout::from_size_align_unchecked(new_size, layout.align());
        let new_ptr = self.alloc(new_layout);
        if !new_ptr.is_null() {
            let copy_len = layout.size().min(new_size);
            ptr::copy_nonoverlapping(old_ptr, new_ptr, copy_len);
        }
        new_ptr
    }
}
