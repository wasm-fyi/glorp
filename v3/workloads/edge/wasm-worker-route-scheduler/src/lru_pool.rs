use std::collections::BinaryHeap;
use std::cmp::Reverse;

#[derive(Clone, Copy)]
pub struct IsolateEntry {
    pub tenant_id: i32,
    pub mem_kb: u32,
    pub last_tick: u64,
    pub hits: u32,
    pub active: bool,
}

/// Per-PoP isolate pool enforcing strict memory budget and min-heap LRU eviction.
pub struct PopIsolatePool {
    pub cap_kb: u32,
    pub used_kb: u32,
    pub entries: Vec<IsolateEntry>,
    pub resident_ids: Vec<i32>, // flat array scanned by Wasm 3.0 tail-call WAT probe
    lru_heap: BinaryHeap<Reverse<(u64, usize)>>,
    pub warm_hits: u64,
    pub cold_boots: u64,
    pub evictions: u64,
}

impl PopIsolatePool {
    pub fn new(cap_kb: u32) -> Self {
        Self {
            cap_kb,
            used_kb: 0,
            entries: Vec::with_capacity(64),
            resident_ids: Vec::with_capacity(64),
            lru_heap: BinaryHeap::with_capacity(64),
            warm_hits: 0,
            cold_boots: 0,
            evictions: 0,
        }
    }

    #[inline]
    pub fn free_kb(&self) -> u32 {
        self.cap_kb.saturating_sub(self.used_kb)
    }

    pub fn touch_slot(&mut self, slot_idx: usize, tick: u64) {
        let e = &mut self.entries[slot_idx];
        e.last_tick = tick;
        e.hits = e.hits.wrapping_add(1);
        self.lru_heap.push(Reverse((tick, slot_idx)));
        self.warm_hits += 1;
    }

    /// Evict least-recently-used resident isolates until `need_kb` is available.
    pub fn admit_isolate(&mut self, tenant_id: i32, mem_kb: u32, tick: u64) -> bool {
        if mem_kb > self.cap_kb {
            return false;
        }
        while self.used_kb + mem_kb > self.cap_kb {
            let mut evicted = false;
            while let Some(Reverse((heap_tick, idx))) = self.lru_heap.pop() {
                if self.entries[idx].active && self.entries[idx].last_tick == heap_tick {
                    self.entries[idx].active = false;
                    self.resident_ids[idx] = -1;
                    self.used_kb -= self.entries[idx].mem_kb;
                    self.evictions += 1;
                    evicted = true;
                    break;
                }
            }
            if !evicted {
                return false;
            }
        }

        // Reuse inactive slot if available
        for idx in 0..self.entries.len() {
            if !self.entries[idx].active {
                self.entries[idx] = IsolateEntry {
                    tenant_id,
                    mem_kb,
                    last_tick: tick,
                    hits: 1,
                    active: true,
                };
                self.resident_ids[idx] = tenant_id;
                self.used_kb += mem_kb;
                self.lru_heap.push(Reverse((tick, idx)));
                self.cold_boots += 1;
                return true;
            }
        }

        let idx = self.entries.len();
        self.entries.push(IsolateEntry {
            tenant_id,
            mem_kb,
            last_tick: tick,
            hits: 1,
            active: true,
        });
        self.resident_ids.push(tenant_id);
        self.used_kb += mem_kb;
        self.lru_heap.push(Reverse((tick, idx)));
        self.cold_boots += 1;
        true
    }

    /// Expire idle isolates older than `ttl_ticks`.
    pub fn sweep_idle(&mut self, now_tick: u64, ttl_ticks: u64) {
        while let Some(&Reverse((heap_tick, idx))) = self.lru_heap.peek() {
            if !self.entries[idx].active || self.entries[idx].last_tick != heap_tick {
                self.lru_heap.pop();
                continue;
            }
            if now_tick.saturating_sub(heap_tick) > ttl_ticks {
                self.lru_heap.pop();
                self.entries[idx].active = false;
                self.resident_ids[idx] = -1;
                self.used_kb -= self.entries[idx].mem_kb;
                self.evictions += 1;
            } else {
                break;
            }
        }
    }
}
