use core::alloc::{GlobalAlloc, Layout};
use core::cell::UnsafeCell;
use core::ptr;
use core::slice;

pub const ARROW_ALIGNMENT: usize = 64;
const ARENA_BYTES: usize = 16 * 1024 * 1024;

#[repr(align(64))]
struct ArenaStorage {
    data: UnsafeCell<[u8; ARENA_BYTES]>,
    offset: UnsafeCell<usize>,
}

// Wasm32 core ABI is single-threaded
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
        let base = ARENA.data.get() as *mut u8;
        base.add(aligned)
    }

    unsafe fn dealloc(&self, _ptr: *mut u8, _layout: Layout) {
        // Reclaimed deterministically at start of every benchmark() via reset_arena()
    }

    unsafe fn realloc(&self, old_ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        let new_layout = match Layout::from_size_align(new_size, layout.align()) {
            Ok(l) => l,
            Err(_) => return ptr::null_mut(),
        };
        let new_ptr = self.alloc(new_layout);
        if !new_ptr.is_null() {
            let copy_len = layout.size().min(new_size);
            ptr::copy_nonoverlapping(old_ptr, new_ptr, copy_len);
        }
        new_ptr
    }
}

#[global_allocator]
static GLOBAL_ALLOC: ResettableBumpAlloc = ResettableBumpAlloc;

/// 64-byte aligned Arrow buffer vector with explicit bulk-memory operations.
pub struct AlignedBuffer {
    ptr: *mut u8,
    len: usize,
    cap: usize,
}

impl AlignedBuffer {
    pub fn with_capacity(cap: usize) -> Self {
        let aligned_cap = align_up(cap.max(ARROW_ALIGNMENT), ARROW_ALIGNMENT);
        let layout = Layout::from_size_align(aligned_cap, ARROW_ALIGNMENT).unwrap();
        let ptr = unsafe { alloc::alloc::alloc(layout) };
        if ptr.is_null() {
            panic!("AlignedBuffer allocation failed");
        }
        Self {
            ptr,
            len: 0,
            cap: aligned_cap,
        }
    }

    pub fn zeroed(len: usize) -> Self {
        let aligned_cap = align_up(len.max(1), ARROW_ALIGNMENT);
        let layout = Layout::from_size_align(aligned_cap, ARROW_ALIGNMENT).unwrap();
        let ptr = unsafe { alloc::alloc::alloc(layout) };
        if ptr.is_null() {
            panic!("AlignedBuffer allocation failed");
        }
        unsafe {
            // Exercises Wasm bulk-memory memory.fill
            ptr::write_bytes(ptr, 0, aligned_cap);
        }
        Self {
            ptr,
            len,
            cap: aligned_cap,
        }
    }

    pub fn from_slice(data: &[u8]) -> Self {
        let mut buf = Self::with_capacity(data.len());
        buf.extend_from_slice(data);
        buf
    }

    pub fn len(&self) -> usize {
        self.len
    }

    pub fn as_slice(&self) -> &[u8] {
        unsafe { slice::from_raw_parts(self.ptr, self.len) }
    }

    pub fn as_mut_slice(&mut self) -> &mut [u8] {
        unsafe { slice::from_raw_parts_mut(self.ptr, self.len) }
    }

    pub fn reserve(&mut self, additional: usize) {
        let needed = self.len.checked_add(additional).expect("buffer overflow");
        if needed <= self.cap {
            return;
        }
        let mut new_cap = self.cap * 2;
        while new_cap < needed {
            new_cap *= 2;
        }
        new_cap = align_up(new_cap, ARROW_ALIGNMENT);
        let new_layout = Layout::from_size_align(new_cap, ARROW_ALIGNMENT).unwrap();
        let new_ptr = unsafe { alloc::alloc::alloc(new_layout) };
        if new_ptr.is_null() {
            panic!("AlignedBuffer realloc failed");
        }
        unsafe {
            if self.len > 0 {
                // Exercises Wasm bulk-memory memory.copy
                ptr::copy_nonoverlapping(self.ptr, new_ptr, self.len);
            }
        }
        self.ptr = new_ptr;
        self.cap = new_cap;
    }

    pub fn extend_from_slice(&mut self, data: &[u8]) {
        if data.is_empty() {
            return;
        }
        self.reserve(data.len());
        unsafe {
            // Exercises Wasm bulk-memory memory.copy
            ptr::copy_nonoverlapping(data.as_ptr(), self.ptr.add(self.len), data.len());
        }
        self.len += data.len();
    }

    pub fn push_i16(&mut self, v: i16) {
        self.extend_from_slice(&v.to_le_bytes());
    }

    pub fn push_i32(&mut self, v: i32) {
        self.extend_from_slice(&v.to_le_bytes());
    }

    pub fn push_i64(&mut self, v: i64) {
        self.extend_from_slice(&v.to_le_bytes());
    }

    pub fn push_f64(&mut self, v: f64) {
        self.extend_from_slice(&v.to_le_bytes());
    }

    /// Pads buffer length up to a 64-byte Arrow IPC boundary with zeros.
    pub fn pad_to_64(&mut self) {
        let target = align_up(self.len, ARROW_ALIGNMENT);
        let pad = target - self.len;
        if pad > 0 {
            self.reserve(pad);
            unsafe {
                ptr::write_bytes(self.ptr.add(self.len), 0, pad);
            }
            self.len = target;
        }
    }

    /// Pads buffer length up to an 8-byte boundary with zeros.
    pub fn pad_to_8(&mut self) {
        let target = align_up(self.len, 8);
        let pad = target - self.len;
        if pad > 0 {
            self.reserve(pad);
            unsafe {
                ptr::write_bytes(self.ptr.add(self.len), 0, pad);
            }
            self.len = target;
        }
    }

    pub fn as_i16_slice(&self) -> &[i16] {
        debug_assert!(self.len % 2 == 0);
        unsafe { slice::from_raw_parts(self.ptr as *const i16, self.len / 2) }
    }

    pub fn as_i32_slice(&self) -> &[i32] {
        debug_assert!(self.len % 4 == 0);
        unsafe { slice::from_raw_parts(self.ptr as *const i32, self.len / 4) }
    }

    pub fn as_i64_slice(&self) -> &[i64] {
        debug_assert!(self.len % 8 == 0);
        unsafe { slice::from_raw_parts(self.ptr as *const i64, self.len / 8) }
    }

    pub fn as_f64_slice(&self) -> &[f64] {
        debug_assert!(self.len % 8 == 0);
        unsafe { slice::from_raw_parts(self.ptr as *const f64, self.len / 8) }
    }
}

impl Clone for AlignedBuffer {
    fn clone(&self) -> Self {
        Self::from_slice(self.as_slice())
    }
}
