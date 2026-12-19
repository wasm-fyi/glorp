use core::alloc::{GlobalAlloc, Layout};
use core::cell::UnsafeCell;
use core::ptr;

const ARENA_BYTES: usize = 2 * 1024 * 1024;

#[repr(align(16))]
struct ArenaStorage {
    data: UnsafeCell<[u8; ARENA_BYTES]>,
    offset: UnsafeCell<usize>,
}

unsafe impl Sync for ArenaStorage {}

static ARENA: ArenaStorage = ArenaStorage {
    data: UnsafeCell::new([0u8; ARENA_BYTES]),
    offset: UnsafeCell::new(0),
};

pub struct ResettableBumpAlloc;

#[inline]
pub fn align_up(x: usize, align: usize) -> usize {
    (x + (align - 1)) & !(align - 1)
}

pub fn reset_arena() {
    unsafe {
        *ARENA.offset.get() = 0;
    }
}

unsafe impl GlobalAlloc for ResettableBumpAlloc {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        let align = layout.align().max(16);
        let size = layout.size().max(1);
        let cur = *ARENA.offset.get();
        let aligned = align_up(cur, align);
        let next = match aligned.checked_add(size) {
            Some(n) if n <= ARENA_BYTES => n,
            _ => return ptr::null_mut(),
        };
        *ARENA.offset.get() = next;
        (ARENA.data.get() as *mut u8).add(aligned)
    }

    unsafe fn dealloc(&self, _ptr: *mut u8, _layout: Layout) {}

    unsafe fn realloc(&self, old_ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        let new_layout = match Layout::from_size_align(new_size, layout.align()) {
            Ok(l) => l,
            Err(_) => return ptr::null_mut(),
        };
        let new_ptr = self.alloc(new_layout);
        if !new_ptr.is_null() && !old_ptr.is_null() {
            let copy_len = layout.size().min(new_size);
            ptr::copy_nonoverlapping(old_ptr, new_ptr, copy_len);
        }
        new_ptr
    }
}

#[global_allocator]
static GLOBAL_ALLOC: ResettableBumpAlloc = ResettableBumpAlloc;
