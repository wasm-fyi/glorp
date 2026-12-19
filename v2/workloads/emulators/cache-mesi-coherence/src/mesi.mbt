// 4-Core SMP MESI Cache Coherence Protocol Simulator
// 4 cores x 64 sets x 4 ways x 64B lines (16 x 32-bit words/line)

const NUM_CORES : Int = 4
const NUM_SETS : Int = 64
const NUM_WAYS : Int = 4
const WORDS_PER_LINE : Int = 16 // 64 bytes
const RAM_WORDS : Int = 16384   // 64 KB backing memory (1024 lines)

const STATE_I : Int = 0
const STATE_S : Int = 1
const STATE_E : Int = 2
const STATE_M : Int = 3

priv struct CacheLine {
  mut state : Int
  mut tag : Int
  mut lru : Int
  data : FixedArray[UInt]
}

fn CacheLine::new() -> CacheLine {
  {
    state: STATE_I,
    tag: 0,
    lru: 0,
    data: FixedArray::make(WORDS_PER_LINE, 0U),
  }
}

priv struct LineMeta {
  mut last_writer_core : Int
  mut last_writer_word : Int
}

priv struct CoherenceStats {
  mut hits : UInt64
  mut misses : UInt64
  mut bus_rd : UInt64
  mut bus_rdx : UInt64
  mut bus_upgr : UInt64
  mut silent_e_to_m : UInt64
  mut invalidations : UInt64
  mut writebacks : UInt64
  mut cache_to_cache : UInt64
  mut false_sharing : UInt64
  mut coherence_errors : UInt64
}

priv struct SmpSystem {
  // Flattened [core * NUM_SETS * NUM_WAYS + set * NUM_WAYS + way]
  lines : FixedArray[CacheLine]
  dram : FixedArray[UInt]
  golden : FixedArray[UInt]
  line_meta : FixedArray[LineMeta]
  stats : CoherenceStats
}

fn SmpSystem::new() -> SmpSystem {
  let total_lines = NUM_CORES * NUM_SETS * NUM_WAYS
  let lines = FixedArray::makei(total_lines, fn(i) {
    let cl = CacheLine::new()
    cl.lru = i % NUM_WAYS
    cl
  })
  let total_ram_lines = RAM_WORDS / WORDS_PER_LINE
  let line_meta = FixedArray::makei(total_ram_lines, fn(_i) {
    { last_writer_core: -1, last_writer_word: -1 }
  })
  let dram = FixedArray::make(RAM_WORDS, 0U)
  let golden = FixedArray::make(RAM_WORDS, 0U)
  for i = 0; i < RAM_WORDS; i = i + 1 {
    let v = (i.reinterpret_as_uint() * 2654435761U) ^ 0xA5A55A5AU
    dram[i] = v
    golden[i] = v
  }
  {
    lines,
    dram,
    golden,
    line_meta,
    stats: {
      hits: 0UL,
      misses: 0UL,
      bus_rd: 0UL,
      bus_rdx: 0UL,
      bus_upgr: 0UL,
      silent_e_to_m: 0UL,
      invalidations: 0UL,
      writebacks: 0UL,
      cache_to_cache: 0UL,
      false_sharing: 0UL,
      coherence_errors: 0UL,
    },
  }
}

fn SmpSystem::line_idx(core : Int, set : Int, way : Int) -> Int {
  (core * NUM_SETS + set) * NUM_WAYS + way
}

fn SmpSystem::find_way(self : SmpSystem, core : Int, set : Int, tag : Int) -> Int {
  for way = 0; way < NUM_WAYS; way = way + 1 {
    let cl = self.lines[SmpSystem::line_idx(core, set, way)]
    if cl.state != STATE_I && cl.tag == tag {
      return way
    }
  }
  -1
}

fn SmpSystem::touch_lru(self : SmpSystem, core : Int, set : Int, mru_way : Int) -> Unit {
  let old_lru = self.lines[SmpSystem::line_idx(core, set, mru_way)].lru
  for way = 0; way < NUM_WAYS; way = way + 1 {
    let cl = self.lines[SmpSystem::line_idx(core, set, way)]
    if way == mru_way {
      cl.lru = 0
    } else if cl.lru < old_lru {
      cl.lru = cl.lru + 1
    }
  }
}

fn SmpSystem::pick_victim(self : SmpSystem, core : Int, set : Int) -> Int {
  // Prefer Invalid line first
  for way = 0; way < NUM_WAYS; way = way + 1 {
    if self.lines[SmpSystem::line_idx(core, set, way)].state == STATE_I {
      return way
    }
  }
  // Otherwise pick LRU (lru == NUM_WAYS - 1)
  let mut best_way = 0
  let mut best_lru = -1
  for way = 0; way < NUM_WAYS; way = way + 1 {
    let lru = self.lines[SmpSystem::line_idx(core, set, way)].lru
    if lru > best_lru {
      best_lru = lru
      best_way = way
    }
  }
  best_way
}

fn SmpSystem::writeback_line(self : SmpSystem, cl : CacheLine, set : Int) -> Unit {
  let line_num = (cl.tag << 6) | set
  let base_word = line_num * WORDS_PER_LINE
  for w = 0; w < WORDS_PER_LINE; w = w + 1 {
    self.dram[base_word + w] = cl.data[w]
  }
  self.stats.writebacks = self.stats.writebacks + 1UL
}

fn SmpSystem::evict_victim(self : SmpSystem, core : Int, set : Int) -> Int {
  let way = self.pick_victim(core, set)
  let victim = self.lines[SmpSystem::line_idx(core, set, way)]
  if victim.state == STATE_M {
    self.writeback_line(victim, set)
  }
  victim.state = STATE_I
  way
}

fn SmpSystem::load_from_dram(self : SmpSystem, dst : CacheLine, line_num : Int) -> Unit {
  let base_word = line_num * WORDS_PER_LINE
  for w = 0; w < WORDS_PER_LINE; w = w + 1 {
    dst.data[w] = self.dram[base_word + w]
  }
}

fn SmpSystem::copy_line(src : CacheLine, dst : CacheLine) -> Unit {
  for w = 0; w < WORDS_PER_LINE; w = w + 1 {
    dst.data[w] = src.data[w]
  }
}

fn SmpSystem::read_word(self : SmpSystem, core : Int, byte_addr : Int) -> UInt {
  let word_addr = (byte_addr >> 2) & (RAM_WORDS - 1)
  let line_num = word_addr >> 4
  let word_off = word_addr & 15
  let set = line_num & 63
  let tag = line_num >> 6

  let hit_way = self.find_way(core, set, tag)
  let val = if hit_way >= 0 {
    self.stats.hits = self.stats.hits + 1UL
    self.touch_lru(core, set, hit_way)
    self.lines[SmpSystem::line_idx(core, set, hit_way)].data[word_off]
  } else {
    self.stats.misses = self.stats.misses + 1UL
    self.stats.bus_rd = self.stats.bus_rd + 1UL
    let victim_way = self.evict_victim(core, set)
    let dst = self.lines[SmpSystem::line_idx(core, set, victim_way)]

    // Snoop other cores on BusRd
    let mut shared_seen = false
    let mut got_c2c = false
    for other = 0; other < NUM_CORES; other = other + 1 {
      if other == core {
        continue
      }
      let oway = self.find_way(other, set, tag)
      if oway >= 0 {
        let oline = self.lines[SmpSystem::line_idx(other, set, oway)]
        if oline.state == STATE_M {
          // Cache-to-cache intervention & memory flush; M -> S
          SmpSystem::copy_line(oline, dst)
          self.writeback_line(oline, set)
          oline.state = STATE_S
          got_c2c = true
          shared_seen = true
          self.stats.cache_to_cache = self.stats.cache_to_cache + 1UL
        } else if oline.state == STATE_E {
          oline.state = STATE_S
          shared_seen = true
        } else if oline.state == STATE_S {
          shared_seen = true
        }
      }
    }

    if !got_c2c {
      self.load_from_dram(dst, line_num)
    }
    dst.tag = tag
    dst.state = if shared_seen { STATE_S } else { STATE_E }
    self.touch_lru(core, set, victim_way)
    dst.data[word_off]
  }

  if val != self.golden[word_addr] {
    self.stats.coherence_errors = self.stats.coherence_errors + 1UL
  }
  val
}

fn SmpSystem::write_word(self : SmpSystem, core : Int, byte_addr : Int, val : UInt) -> Unit {
  let word_addr = (byte_addr >> 2) & (RAM_WORDS - 1)
  let line_num = word_addr >> 4
  let word_off = word_addr & 15
  let set = line_num & 63
  let tag = line_num >> 6

  let lm = self.line_meta[line_num]
  if lm.last_writer_core != -1 &&
    lm.last_writer_core != core &&
    lm.last_writer_word != word_off {
    self.stats.false_sharing = self.stats.false_sharing + 1UL
  }

  let hit_way = self.find_way(core, set, tag)
  if hit_way >= 0 {
    let cl = self.lines[SmpSystem::line_idx(core, set, hit_way)]
    if cl.state == STATE_M {
      self.stats.hits = self.stats.hits + 1UL
    } else if cl.state == STATE_E {
      // Silent E -> M upgrade (no bus traffic!)
      self.stats.hits = self.stats.hits + 1UL
      self.stats.silent_e_to_m = self.stats.silent_e_to_m + 1UL
      cl.state = STATE_M
    } else {
      // S -> M requires BusUpgr invalidating peers
      self.stats.hits = self.stats.hits + 1UL
      self.stats.bus_upgr = self.stats.bus_upgr + 1UL
      for other = 0; other < NUM_CORES; other = other + 1 {
        if other == core {
          continue
        }
        let oway = self.find_way(other, set, tag)
        if oway >= 0 {
          self.lines[SmpSystem::line_idx(other, set, oway)].state = STATE_I
          self.stats.invalidations = self.stats.invalidations + 1UL
        }
      }
      cl.state = STATE_M
    }
    cl.data[word_off] = val
    self.touch_lru(core, set, hit_way)
  } else {
    self.stats.misses = self.stats.misses + 1UL
    self.stats.bus_rdx = self.stats.bus_rdx + 1UL
    let victim_way = self.evict_victim(core, set)
    let dst = self.lines[SmpSystem::line_idx(core, set, victim_way)]

    let mut got_c2c = false
    for other = 0; other < NUM_CORES; other = other + 1 {
      if other == core {
        continue
      }
      let oway = self.find_way(other, set, tag)
      if oway >= 0 {
        let oline = self.lines[SmpSystem::line_idx(other, set, oway)]
        if oline.state == STATE_M {
          // Dirty RFO intervention: copy line directly and invalidate owner
          SmpSystem::copy_line(oline, dst)
          got_c2c = true
          self.stats.cache_to_cache = self.stats.cache_to_cache + 1UL
        }
        oline.state = STATE_I
        self.stats.invalidations = self.stats.invalidations + 1UL
      }
    }

    if !got_c2c {
      self.load_from_dram(dst, line_num)
    }
    dst.tag = tag
    dst.state = STATE_M
    dst.data[word_off] = val
    self.touch_lru(core, set, victim_way)
  }

  lm.last_writer_core = core
  lm.last_writer_word = word_off
  self.golden[word_addr] = val
}

fn SmpSystem::flush_all(self : SmpSystem) -> Unit {
  for core = 0; core < NUM_CORES; core = core + 1 {
    for set = 0; set < NUM_SETS; set = set + 1 {
      for way = 0; way < NUM_WAYS; way = way + 1 {
        let cl = self.lines[SmpSystem::line_idx(core, set, way)]
        if cl.state == STATE_M {
          self.writeback_line(cl, set)
          cl.state = STATE_S
        }
      }
    }
  }
}
