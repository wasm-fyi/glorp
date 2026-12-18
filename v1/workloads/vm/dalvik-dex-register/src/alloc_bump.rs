use core::alloc::{GlobalAlloc, Layout};
use core::cell::UnsafeCell;

const ARENA_SIZE: usize = 4 * 1024 * 1024;

#[repr(align(16))]
struct Arena {
    buf: UnsafeCell<[u8; ARENA_SIZE]>,
    offset: UnsafeCell<usize>,
}

unsafe impl Sync for Arena {}

static HEAP: Arena = Arena {
    buf: UnsafeCell::new([0; ARENA_SIZE]),
    offset: UnsafeCell::new(0),
};

pub struct BumpAlloc;

#[global_allocator]
static GLOBAL: BumpAlloc = BumpAlloc;

pub fn reset_heap() {
    unsafe {
        *HEAP.offset.get() = 0;
    }
}

unsafe impl GlobalAlloc for BumpAlloc {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        let align = layout.align().max(8);
        let size = layout.size();
        let off_ptr = HEAP.offset.get();
        let aligned = (*off_ptr + align - 1) & !(align - 1);
        let next = aligned.saturating_add(size);
        if next > ARENA_SIZE {
            return core::ptr::null_mut();
        }
        *off_ptr = next;
        (HEAP.buf.get() as *mut u8).add(aligned)
    }

    unsafe fn dealloc(&self, _ptr: *mut u8, _layout: Layout) {}

    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        let new_layout = match Layout::from_size_align(new_size, layout.align()) {
            Ok(l) => l,
            Err(_) => return core::ptr::null_mut(),
        };
        let new_ptr = self.alloc(new_layout);
        if !new_ptr.is_null() && !ptr.is_null() {
            let copy_len = layout.size().min(new_size);
            core::ptr::copy_nonoverlapping(ptr, new_ptr, copy_len);
        }
        new_ptr
    }
}
