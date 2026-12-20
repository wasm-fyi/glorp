#![no_std]

mod disk;
mod pool;

use core::cell::UnsafeCell;
use core::panic::PanicInfo;
use disk::{DiskManager, PAYLOAD_SIZE};
use pool::BufferPool;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

struct StateCell<T>(UnsafeCell<T>);
unsafe impl<T> Sync for StateCell<T> {}

struct DbEngine {
    disk: DiskManager,
    pool: BufferPool,
}

static ENGINE: StateCell<DbEngine> = StateCell(UnsafeCell::new(DbEngine {
    disk: DiskManager::new(),
    pool: BufferPool::new(),
}));

#[inline(always)]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let eng = unsafe { &mut *ENGINE.0.get() };
    eng.disk.init_deterministic(384);
    eng.pool.reset();

    // Pin 4 catalog/root pages for the duration of the workload so clock-sweep must skip them
    let pinned_pages = [0u32, 1u32, 2u32, 3u32];
    for &pid in pinned_pages.iter() {
        if eng.pool.fetch_page(&mut eng.disk, pid).is_none() {
            return 0xDEAD_C10C_0000_0001;
        }
    }

    let mut rng: u64 = 0xC10C_2026_DA7A_BA5E;
    let mut read_acc: u64 = 0;

    // Run 8,000 mixed OLTP + sequential scan + page-allocation accesses
    let mut step = 0usize;
    while step < 8000 {
        let z = splitmix64(&mut rng);
        if (step % 400) == 199 {
            // Allocate a fresh disk page and dirty it
            if eng.disk.num_pages < 512 {
                if let Some((npid, fid)) = eng.pool.new_page(&mut eng.disk) {
                    eng.pool.write_frame_byte(fid, (step & 127) % PAYLOAD_SIZE, (z & 0xFF) as u8);
                    if !eng.pool.unpin_page(npid, true) {
                        return 0xDEAD_C10C_0000_0002;
                    }
                }
            }
        } else if (step % 500) < 64 {
            // Sequential table scan burst across cold pages
            let pid = ((step % 500) as u32 + 120) % eng.disk.num_pages;
            let fid = match eng.pool.fetch_page(&mut eng.disk, pid) {
                Some(f) => f,
                None => return 0xDEAD_C10C_0000_0003,
            };
            read_acc = read_acc.wrapping_add(eng.pool.frames[fid].data[step % PAYLOAD_SIZE] as u64);
            if !eng.pool.unpin_page(pid, false) {
                return 0xDEAD_C10C_0000_0004;
            }
        } else {
            // Skewed OLTP working set: 75% hot pages [4..44], 25% warm/cold pages [44..num_pages]
            let pid = if (z & 3) != 0 {
                4 + ((z >> 8) as u32 % 40)
            } else {
                44 + ((z >> 16) as u32 % (eng.disk.num_pages - 44))
            };
            let fid = match eng.pool.fetch_page(&mut eng.disk, pid) {
                Some(f) => f,
                None => return 0xDEAD_C10C_0000_0005,
            };
            let off = (z as usize >> 24) % PAYLOAD_SIZE;
            read_acc = read_acc.wrapping_add(eng.pool.frames[fid].data[off] as u64);
            let is_write = ((z >> 4) & 3) == 0;
            if is_write {
                eng.pool.write_frame_byte(fid, off, ((z >> 32) & 0xFF) as u8);
            }
            if !eng.pool.unpin_page(pid, is_write) {
                return 0xDEAD_C10C_0000_0006;
            }
        }
        step += 1;
    }

    for &pid in pinned_pages.iter() {
        if !eng.pool.unpin_page(pid, false) {
            return 0xDEAD_C10C_0000_0007;
        }
    }

    if !eng.pool.flush_all(&mut eng.disk) {
        return 0xDEAD_C10C_0000_0008;
    }

    let disk_digest = match eng.disk.verify_all_pages() {
        Some(d) => d,
        None => return 0xDEAD_C10C_0000_0009,
    };

    if eng.pool.evictions == 0 || eng.pool.second_chances == 0 || eng.pool.hits == 0 {
        return 0xDEAD_C10C_0000_000A;
    }

    let mut h = disk_digest;
    for v in [
        read_acc,
        eng.pool.hits,
        eng.pool.misses,
        eng.pool.evictions,
        eng.pool.second_chances,
        eng.pool.flushes,
        eng.disk.disk_reads,
        eng.disk.disk_writes,
    ] {
        h ^= v;
        h = h.wrapping_mul(1099511628211);
    }
    h
}
