// Microsoft LZX sliding-window codec: pretree, main/length/aligned-offset trees,
// 3-LRU R0/R1/R2 offsets, bulk-memory window shifts, and Intel E8 call translation.

let lzx_min_match : Int = 2
let lzx_num_chars : Int = 256
let lzx_pretree_num_syms : Int = 20
let lzx_aligned_num_syms : Int = 8
let lzx_num_primary_lengths : Int = 7
let lzx_num_secondary_lengths : Int = 249
let lzx_window_bits : Int = 15 // 32KB circular window
let lzx_window_size : Int = 1 << lzx_window_bits
let lzx_window_mask : Int = lzx_window_size - 1
let lzx_num_pos_slots : Int = 30 // Per LZX spec for 32KB window
let lzx_main_num_syms : Int = lzx_num_chars + lzx_num_pos_slots * 8 // 496

// Official LZX position slot extra bits and base offsets (slots 0..29)
let lzx_extra_bits : FixedArray[Int] = [
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11,
  11, 12, 12, 13, 13,
]

let lzx_pos_base : FixedArray[Int] = [
  0, 1, 2, 3, 4, 6, 8, 12, 16, 24, 32, 48, 64, 96, 128, 192, 256, 384, 512, 768,
  1024, 1536, 2048, 3072, 4096, 6144, 8192, 12288, 16384, 24576,
]

// Intel E8 call translation: converts relative i32 offsets at 0xE8 opcodes to/from
// absolute offsets in [0 .. filesize), using signed 32-bit sign-extension semantics.
fn e8_forward_translate(buf : FixedArray[Byte], size : Int, filesize : Int) -> Unit {
  if filesize <= 0 || size <= 10 {
    return
  }
  let limit = size - 10
  let mut pos = 0
  while pos < limit {
    if buf[pos] == b'\xE8' {
      let rel = buf[pos + 1].to_int() |
        (buf[pos + 2].to_int() << 8) |
        (buf[pos + 3].to_int() << 16) |
        (buf[pos + 4].to_int() << 24)
      if rel >= -pos && rel < filesize {
        let abs_val = if rel < filesize - pos {
          rel + pos
        } else {
          rel - filesize
        }
        buf[pos + 1] = (abs_val & 0xFF).to_byte()
        buf[pos + 2] = ((abs_val >> 8) & 0xFF).to_byte()
        buf[pos + 3] = ((abs_val >> 16) & 0xFF).to_byte()
        buf[pos + 4] = ((abs_val >> 24) & 0xFF).to_byte()
      }
      pos = pos + 5
    } else {
      pos = pos + 1
    }
  }
}

fn e8_inverse_translate(buf : FixedArray[Byte], size : Int, filesize : Int) -> Unit {
  if filesize <= 0 || size <= 10 {
    return
  }
  let limit = size - 10
  let mut pos = 0
  while pos < limit {
    if buf[pos] == b'\xE8' {
      let abs_val = buf[pos + 1].to_int() |
        (buf[pos + 2].to_int() << 8) |
        (buf[pos + 3].to_int() << 16) |
        (buf[pos + 4].to_int() << 24)
      if abs_val >= -pos && abs_val < filesize {
        let rel = if abs_val >= 0 {
          abs_val - pos
        } else {
          abs_val + filesize
        }
        buf[pos + 1] = (rel & 0xFF).to_byte()
        buf[pos + 2] = ((rel >> 8) & 0xFF).to_byte()
        buf[pos + 3] = ((rel >> 16) & 0xFF).to_byte()
        buf[pos + 4] = ((rel >> 24) & 0xFF).to_byte()
      }
      pos = pos + 5
    } else {
      pos = pos + 1
    }
  }
}

fn read_pretree_lengths(
  br : LzxBitReader,
  pretree : LzxHuffTable,
  lengths : FixedArray[Int],
  start : Int,
  end : Int
) -> Unit {
  for i = 0; i < lzx_pretree_num_syms; i = i + 1 {
    pretree.lengths[i] = br.read_bits(4)
  }
  pretree.build()

  let mut i = start
  while i < end {
    let z = pretree.decode(br)
    if z == 17 {
      let zeros = 4 + br.read_bits(4)
      let lim = if i + zeros < end { i + zeros } else { end }
      while i < lim {
        lengths[i] = 0
        i = i + 1
      }
    } else if z == 18 {
      let zeros = 20 + br.read_bits(5)
      let lim = if i + zeros < end { i + zeros } else { end }
      while i < lim {
        lengths[i] = 0
        i = i + 1
      }
    } else if z == 19 {
      let run = 4 + br.read_bits(1)
      let z2 = pretree.decode(br)
      let new_len = (lengths[i] - z2 + 17) % 17
      let lim = if i + run < end { i + run } else { end }
      while i < lim {
        lengths[i] = new_len
        i = i + 1
      }
    } else {
      lengths[i] = (lengths[i] - z + 17) % 17
      i = i + 1
    }
  }
}

fn write_pretree_lengths(
  bw : LzxBitWriter,
  pretree : LzxHuffTable,
  prev_lengths : FixedArray[Int],
  target_lengths : FixedArray[Int],
  start : Int,
  end : Int
) -> Unit {
  // Emit 20 pretree 4-bit code lengths (uniform fixed code lengths 4..5 cover 0..19)
  for i = 0; i < lzx_pretree_num_syms; i = i + 1 {
    bw.write_bits(pretree.lengths[i], 4)
  }
  let mut i = start
  while i < end {
    // Check for zero runs
    if target_lengths[i] == 0 {
      let mut zrun = 0
      while i + zrun < end && target_lengths[i + zrun] == 0 && zrun < 51 {
        zrun = zrun + 1
      }
      if zrun >= 20 {
        pretree.encode(bw, 18)
        bw.write_bits(zrun - 20, 5)
        for k = 0; k < zrun; k = k + 1 {
          prev_lengths[i + k] = 0
        }
        i = i + zrun
        continue
      } else if zrun >= 4 {
        let emit_run = if zrun > 19 { 19 } else { zrun }
        pretree.encode(bw, 17)
        bw.write_bits(emit_run - 4, 4)
        for k = 0; k < emit_run; k = k + 1 {
          prev_lengths[i + k] = 0
        }
        i = i + emit_run
        continue
      }
    }
    let delta = (prev_lengths[i] - target_lengths[i] + 17) % 17
    pretree.encode(bw, delta)
    prev_lengths[i] = target_lengths[i]
    i = i + 1
  }
}

priv struct LzxDecoder {
  window : FixedArray[Byte]
  mut window_pos : Int
  mut r0 : Int
  mut r1 : Int
  mut r2 : Int
  pretree : LzxHuffTable
  main_tree : LzxHuffTable
  length_tree : LzxHuffTable
  aligned_tree : LzxHuffTable
}

fn LzxDecoder::new() -> LzxDecoder {
  {
    window: FixedArray::make(lzx_window_size, b'\x00'),
    window_pos: 0,
    r0: 1,
    r1: 1,
    r2: 1,
    pretree: LzxHuffTable::new(lzx_pretree_num_syms),
    main_tree: LzxHuffTable::new(lzx_main_num_syms),
    length_tree: LzxHuffTable::new(lzx_num_secondary_lengths),
    aligned_tree: LzxHuffTable::new(lzx_aligned_num_syms),
  }
}

fn LzxDecoder::reset(self : LzxDecoder) -> Unit {
  self.window.fill(b'\x00')
  self.window_pos = 0
  self.r0 = 1
  self.r1 = 1
  self.r2 = 1
  self.main_tree.lengths.fill(0)
  self.length_tree.lengths.fill(0)
  self.aligned_tree.lengths.fill(0)
}

fn LzxDecoder::decompress(
  self : LzxDecoder,
  src : FixedArray[Byte],
  src_len : Int,
  out : FixedArray[Byte],
  expected_out_len : Int
) -> Int {
  self.reset()
  let br = LzxBitReader::new(src, src_len)

  let intel_flag = br.read_bits(1)
  let intel_filesize = if intel_flag != 0 {
    let hi = br.read_bits(16)
    let lo = br.read_bits(16)
    (hi << 16) | lo
  } else {
    0
  }

  let mut out_pos = 0
  while out_pos < expected_out_len {
    let block_type = br.read_bits(3)
    let block_len = br.read_bits(24)

    if block_type == 3 {
      // Uncompressed block
      br.align_to_16()
      self.r0 = br.read_u32_le_aligned()
      self.r1 = br.read_u32_le_aligned()
      self.r2 = br.read_u32_le_aligned()
      for k = 0; k < block_len; k = k + 1 {
        let b = br.read_raw_byte_aligned()
        self.window[self.window_pos] = b
        self.window_pos = (self.window_pos + 1) & lzx_window_mask
        out[out_pos] = b
        out_pos = out_pos + 1
      }
      if (block_len & 1) != 0 {
        let _pad = br.read_raw_byte_aligned()
      }
      continue
    }

    if block_type == 2 {
      // Aligned-offset block: read 8x3-bit aligned offset tree
      for i = 0; i < lzx_aligned_num_syms; i = i + 1 {
        self.aligned_tree.lengths[i] = br.read_bits(3)
      }
      self.aligned_tree.build()
    }

    // Read main tree (first 256 literal lengths, then match headers) and length tree
    read_pretree_lengths(
      br,
      self.pretree,
      self.main_tree.lengths,
      0,
      lzx_num_chars,
    )
    read_pretree_lengths(
      br,
      self.pretree,
      self.main_tree.lengths,
      lzx_num_chars,
      lzx_main_num_syms,
    )
    self.main_tree.build()

    read_pretree_lengths(
      br,
      self.pretree,
      self.length_tree.lengths,
      0,
      lzx_num_secondary_lengths,
    )
    self.length_tree.build()

    let mut rem = block_len
    while rem > 0 {
      let main_sym = self.main_tree.decode(br)
      if main_sym < lzx_num_chars {
        let b = main_sym.to_byte()
        self.window[self.window_pos] = b
        self.window_pos = (self.window_pos + 1) & lzx_window_mask
        out[out_pos] = b
        out_pos = out_pos + 1
        rem = rem - 1
      } else {
        let match_sym = main_sym - lzx_num_chars
        let len_hdr = match_sym & 7
        let match_len = if len_hdr == lzx_num_primary_lengths {
          lzx_min_match + lzx_num_primary_lengths + self.length_tree.decode(br)
        } else {
          lzx_min_match + len_hdr
        }

        let pos_slot = match_sym >> 3
        let mut match_offset = 0
        if pos_slot == 0 {
          match_offset = self.r0
        } else if pos_slot == 1 {
          match_offset = self.r1
          self.r1 = self.r0
          self.r0 = match_offset
        } else if pos_slot == 2 {
          match_offset = self.r2
          self.r2 = self.r0
          self.r0 = match_offset
        } else {
          let extra = lzx_extra_bits[pos_slot]
          let verbatim = if block_type == 2 && extra >= 3 {
            let v = br.read_bits(extra - 3) << 3
            let aligned = self.aligned_tree.decode(br)
            v | aligned
          } else {
            br.read_bits(extra)
          }
          match_offset = lzx_pos_base[pos_slot] + verbatim - 2
          self.r2 = self.r1
          self.r1 = self.r0
          self.r0 = match_offset
        }

        // Copy match bytes using bulk-memory blit when non-overlapping & contiguous
        let src_start = (self.window_pos - match_offset) & lzx_window_mask
        if match_offset >= match_len &&
          src_start + match_len <= lzx_window_size &&
          self.window_pos + match_len <= lzx_window_size {
          self.window.blit_to(
            self.window,
            len=match_len,
            src_offset=src_start,
            dst_offset=self.window_pos,
          )
          self.window.blit_to(
            out,
            len=match_len,
            src_offset=self.window_pos,
            dst_offset=out_pos,
          )
          self.window_pos = (self.window_pos + match_len) & lzx_window_mask
          out_pos = out_pos + match_len
        } else {
          for k = 0; k < match_len; k = k + 1 {
            let b = self.window[(self.window_pos - match_offset) & lzx_window_mask]
            self.window[self.window_pos] = b
            self.window_pos = (self.window_pos + 1) & lzx_window_mask
            out[out_pos] = b
            out_pos = out_pos + 1
          }
        }
        rem = rem - match_len
      }
    }
  }

  if intel_flag != 0 {
    e8_inverse_translate(out, out_pos, intel_filesize)
  }
  out_pos
}

// Builds a balanced canonical pretree covering deltas 0..19
fn init_fixed_pretree(pretree : LzxHuffTable) -> Unit {
  // 20 symbols: 12 symbols @ 4 bits + 8 symbols @ 5 bits -> Kraft sum = 12/16 + 8/32 = 1.0!
  for i = 0; i < 12; i = i + 1 {
    pretree.lengths[i] = 4
  }
  for i = 12; i < 20; i = i + 1 {
    pretree.lengths[i] = 5
  }
  pretree.build()
}

fn find_pos_slot(formatted_off : Int) -> (Int, Int) {
  let mut slot = 0
  for s = 0; s < lzx_num_pos_slots; s = s + 1 {
    let base = lzx_pos_base[s]
    let span = 1 << lzx_extra_bits[s]
    if formatted_off >= base && formatted_off < base + span {
      slot = s
      break
    }
  }
  (slot, formatted_off - lzx_pos_base[slot])
}

// Builds compact canonical Huffman code lengths from observed frequencies
// (assigns short codes to active symbols while satisfying Kraft inequality <= 1)
fn assign_canonical_lengths_from_freq(
  freqs : FixedArray[Int],
  lengths : FixedArray[Int],
  n : Int
) -> Unit {
  let active : FixedArray[Int] = FixedArray::make(n, 0)
  let mut cnt = 0
  for i = 0; i < n; i = i + 1 {
    if freqs[i] > 0 {
      active[cnt] = i
      cnt = cnt + 1
    } else {
      lengths[i] = 0
    }
  }
  if cnt == 0 {
    return
  }
  if cnt == 1 {
    lengths[active[0]] = 1
    return
  }
  // Sort active symbols descending by frequency (insertion sort, n <= 496)
  for i = 1; i < cnt; i = i + 1 {
    let sym = active[i]
    let f = freqs[sym]
    let mut j = i - 1
    while j >= 0 && freqs[active[j]] < f {
      active[j + 1] = active[j]
      j = j - 1
    }
    active[j + 1] = sym
  }
  // Assign balanced lengths bounded by 15 bits via tier splitting
  let mut bits = 1
  while (1 << bits) < cnt {
    bits = bits + 1
  }
  if bits > 12 {
    bits = 12
  }
  // Top symbols get shorter codes if cnt <= (1 << bits)
  let spare = (1 << bits) - cnt
  let boost = if bits >= 2 {
    if spare > cnt { cnt } else { spare }
  } else {
    0
  }
  let mut idx = 0
  while idx < boost {
    lengths[active[idx]] = bits - 1
    idx = idx + 1
  }
  while idx < cnt {
    lengths[active[idx]] = bits
    idx = idx + 1
  }
}

// Encodes an input buffer into a multi-block LZX stream (Verbatim + Aligned-Offset + Uncompressed)
// with Intel E8 preprocessing so the decoder exercises every LZX block path.
fn lzx_encode_multiblock(
  src : FixedArray[Byte],
  len : Int,
  out : FixedArray[Byte],
  intel_filesize : Int
) -> Int {
  let work : FixedArray[Byte] = FixedArray::make(len, b'\x00')
  src.blit_to(work, len=len, src_offset=0, dst_offset=0)
  e8_forward_translate(work, len, intel_filesize)

  let bw = LzxBitWriter::new(out)
  bw.write_bits(1, 1) // intel E8 enabled
  bw.write_bits((intel_filesize >> 16) & 0xFFFF, 16)
  bw.write_bits(intel_filesize & 0xFFFF, 16)

  let pretree = LzxHuffTable::new(lzx_pretree_num_syms)
  init_fixed_pretree(pretree)

  let main_tree = LzxHuffTable::new(lzx_main_num_syms)
  let length_tree = LzxHuffTable::new(lzx_num_secondary_lengths)
  let aligned_tree = LzxHuffTable::new(lzx_aligned_num_syms)
  let prev_main_lens : FixedArray[Int] = FixedArray::make(lzx_main_num_syms, 0)
  let prev_len_lens : FixedArray[Int] = FixedArray::make(lzx_num_secondary_lengths, 0)

  let mut r0 = 1
  let mut r1 = 1
  let mut r2 = 1

  // Split into 3 blocks:
  // Block 0: Aligned-Offset block (type 2), Block 1: Verbatim block (type 1), Block 2: Uncompressed (type 3)
  let b0_end = (len * 5) / 12
  let b1_end = (len * 10) / 12
  let blk_starts : FixedArray[Int] = [0, b0_end, b1_end]
  let blk_ends : FixedArray[Int] = [b0_end, b1_end, len]
  let blk_types : FixedArray[Int] = [2, 1, 3]

  // Hash table for fast LZ77 match finding across blocks
  let htab : FixedArray[Int] = FixedArray::make(4096, -1)

  for b = 0; b < 3; b = b + 1 {
    let start = blk_starts[b]
    let end = blk_ends[b]
    let blen = end - start
    let btype = blk_types[b]

    bw.write_bits(btype, 3)
    bw.write_bits(blen, 24)

    if btype == 3 {
      bw.align_to_16()
      bw.write_u32_le_aligned(r0)
      bw.write_u32_le_aligned(r1)
      bw.write_u32_le_aligned(r2)
      for i = start; i < end; i = i + 1 {
        bw.write_raw_byte_aligned(work[i])
      }
      if (blen & 1) != 0 {
        bw.write_raw_byte_aligned(b'\x00')
      }
      continue
    }

    let r0_saved = r0
    let r1_saved = r1
    let r2_saved = r2

    // Pass 1: find tokens (lit or match) for this block and tally symbol frequencies
    let tok_kind : FixedArray[Int] = FixedArray::make(blen, 0) // 0=lit, 1=match
    let tok_val : FixedArray[Int] = FixedArray::make(blen, 0)
    let tok_off : FixedArray[Int] = FixedArray::make(blen, 0)
    let mut num_toks = 0

    let main_freq : FixedArray[Int] = FixedArray::make(lzx_main_num_syms, 0)
    let len_freq : FixedArray[Int] = FixedArray::make(lzx_num_secondary_lengths, 0)
    let aligned_freq : FixedArray[Int] = FixedArray::make(lzx_aligned_num_syms, 0)

    let mut pos = start
    while pos < end {
      let mut best_len = 0
      let mut best_off = 0
      if pos + 3 < end {
        let key = ((work[pos].to_int() * 257) ^ (work[pos + 1].to_int() * 17) ^ work[pos + 2].to_int()) & 4095
        let ref_pos = htab[key]
        htab[key] = pos
        if ref_pos >= 0 && pos - ref_pos < lzx_window_size - 4 {
          let max_m = if end - pos < 257 { end - pos } else { 257 }
          let mut ml = 0
          while ml < max_m && work[ref_pos + ml] == work[pos + ml] {
            ml = ml + 1
          }
          if ml >= 3 {
            best_len = ml
            best_off = pos - ref_pos
          }
        }
      }

      if best_len >= 3 {
        tok_kind[num_toks] = 1
        tok_val[num_toks] = best_len
        tok_off[num_toks] = best_off
        num_toks = num_toks + 1

        let mut pslot = 0
        let mut pextra = 0
        if best_off == r0 {
          pslot = 0
        } else if best_off == r1 {
          pslot = 1
          r1 = r0
          r0 = best_off
        } else if best_off == r2 {
          pslot = 2
          r2 = r0
          r0 = best_off
        } else {
          let (s, ex) = find_pos_slot(best_off + 2)
          pslot = s
          pextra = ex
          r2 = r1
          r1 = r0
          r0 = best_off
        }

        let lcode = best_len - lzx_min_match
        let lhdr = if lcode >= lzx_num_primary_lengths {
          len_freq[lcode - lzx_num_primary_lengths] = len_freq[lcode - lzx_num_primary_lengths] + 1
          lzx_num_primary_lengths
        } else {
          lcode
        }
        let m_sym = lzx_num_chars + (pslot << 3) + lhdr
        main_freq[m_sym] = main_freq[m_sym] + 1
        if btype == 2 && pslot >= 3 && lzx_extra_bits[pslot] >= 3 {
          aligned_freq[pextra & 7] = aligned_freq[pextra & 7] + 1
        }
        pos = pos + best_len
      } else {
        let bval = work[pos].to_int()
        tok_kind[num_toks] = 0
        tok_val[num_toks] = bval
        num_toks = num_toks + 1
        main_freq[bval] = main_freq[bval] + 1
        pos = pos + 1
      }
    }

    // Build block Huffman trees from frequencies
    if btype == 2 {
      // Ensure all 8 aligned-offset symbols have valid lengths <= 7
      for a = 0; a < lzx_aligned_num_syms; a = a + 1 {
        if aligned_freq[a] == 0 {
          aligned_freq[a] = 1
        }
      }
      assign_canonical_lengths_from_freq(aligned_freq, aligned_tree.lengths, lzx_aligned_num_syms)
      aligned_tree.build()
      for a = 0; a < lzx_aligned_num_syms; a = a + 1 {
        bw.write_bits(aligned_tree.lengths[a], 3)
      }
    }

    assign_canonical_lengths_from_freq(main_freq, main_tree.lengths, lzx_main_num_syms)
    main_tree.build()
    assign_canonical_lengths_from_freq(len_freq, length_tree.lengths, lzx_num_secondary_lengths)
    length_tree.build()

    // Emit pretree-encoded main tree (0..256, 256..main_num_syms) & length tree
    write_pretree_lengths(bw, pretree, prev_main_lens, main_tree.lengths, 0, lzx_num_chars)
    write_pretree_lengths(bw, pretree, prev_main_lens, main_tree.lengths, lzx_num_chars, lzx_main_num_syms)
    write_pretree_lengths(bw, pretree, prev_len_lens, length_tree.lengths, 0, lzx_num_secondary_lengths)

    // Pass 2: restore LRU state and emit Huffman-coded tokens
    r0 = r0_saved
    r1 = r1_saved
    r2 = r2_saved

    for t = 0; t < num_toks; t = t + 1 {
      if tok_kind[t] == 0 {
        main_tree.encode(bw, tok_val[t])
      } else {
        let mlen = tok_val[t]
        let moff = tok_off[t]
        let mut pslot = 0
        let mut pextra = 0
        if moff == r0 {
          pslot = 0
        } else if moff == r1 {
          pslot = 1
          r1 = r0
          r0 = moff
        } else if moff == r2 {
          pslot = 2
          r2 = r0
          r0 = moff
        } else {
          let (s, ex) = find_pos_slot(moff + 2)
          pslot = s
          pextra = ex
          r2 = r1
          r1 = r0
          r0 = moff
        }
        let lcode = mlen - lzx_min_match
        let lhdr = if lcode >= lzx_num_primary_lengths {
          lzx_num_primary_lengths
        } else {
          lcode
        }
        let m_sym = lzx_num_chars + (pslot << 3) + lhdr
        main_tree.encode(bw, m_sym)
        if lhdr == lzx_num_primary_lengths {
          length_tree.encode(bw, lcode - lzx_num_primary_lengths)
        }
        if pslot >= 3 {
          let eb = lzx_extra_bits[pslot]
          if btype == 2 && eb >= 3 {
            bw.write_bits(pextra >> 3, eb - 3)
            aligned_tree.encode(bw, pextra & 7)
          } else {
            bw.write_bits(pextra, eb)
          }
        }
      }
    }
  }
  bw.align_to_16()
  bw.byte_pos
}
