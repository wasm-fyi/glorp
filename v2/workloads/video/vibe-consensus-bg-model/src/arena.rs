use core::alloc::{GlobalAlloc, Layout};
use core::cell::UnsafeCell;

const ARENA_SIZE: usize = 6 * 1024 * 1024;

#[repr(align(16))]
struct ArenaBuf(UnsafeCell<[u8; ARENA_SIZE]>);

unsafe impl Sync for ArenaBuf {}

static ARENA: ArenaBuf = ArenaBuf(UnsafeCell::new([0u8; ARENA_SIZE]));
static mut ARENA_OFFSET: usize = 0;

pub struct BumpAlloc;

unsafe impl GlobalAlloc for BumpAlloc {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        let align = layout.align().max(16);
        let mask = align - 1;
        let off = (ARENA_OFFSET + mask) & !mask;
        let next = off.saturating_add(layout.size());
        if next > ARENA_SIZE {
            return core::ptr::null_mut();
        }
        ARENA_OFFSET = next;
        let base = (*ARENA.0.get()).as_mut_ptr();
        base.add(off)
    }

    unsafe fn dealloc(&self, _ptr: *mut u8, _layout: Layout) {}
}

#[global_allocator]
static ALLOCATOR: BumpAlloc = BumpAlloc;

pub fn reset_arena() {
    unsafe {
        ARENA_OFFSET = 0;
    }
}
