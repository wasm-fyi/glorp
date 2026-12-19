use core::alloc::{GlobalAlloc, Layout};
use core::cell::UnsafeCell;
use core::ptr;

const ARENA_BYTES: usize = 2 * 1024 * 1024;

#[repr(align(16))]
struct Arena {
    buf: UnsafeCell<[u8; ARENA_BYTES]>,
    offset: UnsafeCell<usize>,
}

unsafe impl Sync for Arena {}

static ARENA: Arena = Arena {
    buf: UnsafeCell::new([0u8; ARENA_BYTES]),
    offset: UnsafeCell::new(0),
};

pub struct BumpAlloc;

pub fn reset_arena() {
    unsafe {
        *ARENA.offset.get() = 0;
    }
}

unsafe impl GlobalAlloc for BumpAlloc {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        let align = layout.align().max(16);
        let size = layout.size().max(1);
        let cur = *ARENA.offset.get();
        let aligned = (cur + align - 1) & !(align - 1);
        let next = match aligned.checked_add(size) {
            Some(n) if n <= ARENA_BYTES => n,
            _ => return ptr::null_mut(),
        };
        *ARENA.offset.get() = next;
        (ARENA.buf.get() as *mut u8).add(aligned)
    }

    unsafe fn dealloc(&self, _ptr: *mut u8, _layout: Layout) {}

    unsafe fn realloc(&self, old_ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        let new_layout = match Layout::from_size_align(new_size, layout.align()) {
            Ok(l) => l,
            Err(_) => return ptr::null_mut(),
        };
        let new_ptr = self.alloc(new_layout);
        if !new_ptr.is_null() {
            ptr::copy_nonoverlapping(old_ptr, new_ptr, layout.size().min(new_size));
        }
        new_ptr
    }
}

#[global_allocator]
static ALLOC: BumpAlloc = BumpAlloc;
