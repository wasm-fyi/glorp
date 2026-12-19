// RFC 7932 Brotli Multi-Metablock Compressor
// Features:
// - 122KB RFC 7932 Static Dictionary + 121 word transforms
// - LZ77 4-byte hash-chain matcher with 4-entry distance ring buffer
// - 3-context UTF8 literal prefix-code trees (64 contexts -> 3 trees with MTF context map)
// - Multi-metablock splitting (compressed + uncompressed fallback)

const MAX_BACKWARD_LIMIT : Int = 65520 // (1 << 16) - 16 for WBITS=16
const LZ_HASH_SIZE : Int = 16384

priv struct BrotliCommand {
  lit_start : Int
  ins_len : Int
  copy_len : Int // LZ77 copy len OR static dict word_len
  dist : Int // raw distance (> max_backward for static dict, or 0 for trailing literals-only)
  is_dict : Bool
  has_copy : Bool
}

fn write_varlen_uint8(bw : BitWriter, n : Int) -> Unit {
  if n == 0 {
    bw.write_bits(1, 0)
  } else {
    bw.write_bits(1, 1)
    if n == 1 {
      bw.write_bits(3, 0)
    } else {
      let mut nbits = 0
      let mut v = n
      while v > 1 {
        nbits = nbits + 1
        v = v >> 1
      }
      bw.write_bits(3, nbits)
      bw.write_bits(nbits, n - (1 << nbits))
    }
  }
}

/// Forward Move-To-Front transform on context map values (0..n_trees-1)
fn forward_mtf(cmap : FixedArray[Int], len : Int) -> FixedArray[Int] {
  let mtf = FixedArray::make(256, 0)
  for i = 0; i < 256; i = i + 1 {
    mtf[i] = i
  }
  let out = FixedArray::make(len, 0)
  for i = 0; i < len; i = i + 1 {
    let v = cmap[i]
    let mut idx = 0
    while mtf[idx] != v {
      idx = idx + 1
    }
    out[i] = idx
    for j = idx; j > 0; j = j - 1 {
      mtf[j] = mtf[j - 1]
    }
    mtf[0] = v
  }
  out
}

/// Searches for the best LZ77 backward match at `pos` inside the sliding window.
fn find_lz77_match(
  src : FixedArray[Byte],
  pos : Int,
  block_end : Int,
  head : FixedArray[Int],
  prev : FixedArray[Int],
  win_mask : Int
) -> (Int, Int) {
  let rem = block_end - pos
  if rem < 4 {
    return (0, 0)
  }
  let h = hash4_arr(src, pos)
  let mut cur = head[h]
  let mut best_len = 0
  let mut best_dist = 0
  let max_len = if rem < 258 { rem } else { 258 }
  let min_pos = if pos > MAX_BACKWARD_LIMIT { pos - MAX_BACKWARD_LIMIT } else { 0 }

  let mut probes = 0
  while cur >= min_pos && cur < pos && probes < 24 {
    probes = probes + 1
    if src[cur] == src[pos] && src[cur + 1] == src[pos + 1] &&
       src[cur + 2] == src[pos + 2] && src[cur + 3] == src[pos + 3] {
      let mut m = 4
      while m < max_len && src[cur + m] == src[pos + m] {
        m = m + 1
      }
      if m > best_len {
        best_len = m
        best_dist = pos - cur
        if m >= 64 {
          break
        }
      }
    }
    let next_cur = prev[cur & win_mask]
    if next_cur >= cur {
      break
    }
    cur = next_cur
  }
  (best_len, best_dist)
}

fn try_short_distance_code(dist : Int, last_dist : FixedArray[Int]) -> Int {
  if dist == last_dist[0] { return 0 }
  if dist == last_dist[1] { return 1 }
  if dist == last_dist[2] { return 2 }
  if dist == last_dist[3] { return 3 }
  let d0 = dist - last_dist[0]
  if d0 == -1 { return 4 }
  if d0 == 1 { return 5 }
  if d0 == -2 { return 6 }
  if d0 == 2 { return 7 }
  if d0 == -3 { return 8 }
  if d0 == 3 { return 9 }
  let d1 = dist - last_dist[1]
  if d1 == -1 { return 10 }
  if d1 == 1 { return 11 }
  if d1 == -2 { return 12 }
  if d1 == 2 { return 13 }
  if d1 == -3 { return 14 }
  if d1 == 3 { return 15 }
  -1
}

fn push_last_dist(last_dist : FixedArray[Int], dist : Int) -> Unit {
  last_dist[3] = last_dist[2]
  last_dist[2] = last_dist[1]
  last_dist[1] = last_dist[0]
  last_dist[0] = dist
}

priv struct EncodeStats {
  compressed : FixedArray[Byte]
  compressed_len : Int
  lz77_matches : Int
  dict_matches : Int
}

/// Compresses `src[0..src_len)` into a valid RFC 7932 Brotli multi-metablock stream.
fn brotli_compress(
  src : FixedArray[Byte],
  src_len : Int,
  dict_index : DictIndex,
  metablock_size : Int,
  force_uncompressed_last : Bool
) -> EncodeStats {
  let bw = BitWriter::new(src_len + 1024)

  // RFC 7932 Section 9.1 Stream Header: WBITS = 16 -> single bit 0
  bw.write_bits(1, 0)

  if src_len == 0 {
    // ISLAST=1, ISLASTEMPTY=1
    bw.write_bits(1, 1)
    bw.write_bits(1, 1)
    let (buf, blen) = bw.finish()
    return { compressed: buf, compressed_len: blen, lz77_matches: 0, dict_matches: 0 }
  }

  let lit_cmap = build_three_context_lit_map()
  let last_dist : FixedArray[Int] = [4, 11, 15, 16]

  // Sliding LZ77 hash chain state across metablocks
  let win_size = 65536
  let win_mask = win_size - 1
  let head = FixedArray::make(LZ_HASH_SIZE, -1)
  let prev = FixedArray::make(win_size, -1)

  let mut total_lz = 0
  let mut total_dict = 0

  let mut block_start = 0
  while block_start < src_len {
    let mut block_len = src_len - block_start
    if block_len > metablock_size {
      block_len = metablock_size
    }
    let block_end = block_start + block_len
    let is_last = block_end >= src_len

    // Option: emit an uncompressed metablock (only valid when ISLAST == 0, then emit empty ISLAST)
    if force_uncompressed_last && is_last && block_len <= 65536 {
      // ISLAST = 0, MNIBBLES = 0 (4 nibbles = 16 bits), MLEN - 1, ISUNCOMPRESSED = 1
      bw.write_bits(1, 0)
      bw.write_bits(2, 0)
      bw.write_bits(16, block_len - 1)
      bw.write_bits(1, 1)
      bw.write_raw_bytes(src, block_start, block_len)
      // Emit final empty metablock: ISLAST = 1, ISLASTEMPTY = 1
      bw.write_bits(1, 1)
      bw.write_bits(1, 1)
      break
    }

    // 1. Parse metablock into LZ77 + Static Dictionary commands
    let cmds : Array[BrotliCommand] = []
    let mut pos = block_start
    let mut lit_start = block_start

    while pos < block_end {
      let (lz_len, lz_dist) = find_lz77_match(src, pos, block_end, head, prev, win_mask)
      let dm = dict_index.find_match(src, pos, block_end)

      // Prefer static dictionary match if strictly longer than LZ77 or >= 5 bytes when LZ77 < 6
      let use_dict = dm.found && dm.match_len >= 4 &&
        (dm.match_len > lz_len || (dm.match_len >= 5 && lz_len < 6))
      let use_lz = !use_dict && lz_len >= 4

      if use_dict {
        let max_bw = if pos < MAX_BACKWARD_LIMIT { pos } else { MAX_BACKWARD_LIMIT }
        let n_bits = dict_size_bits_by_length[dm.word_len]
        let addr = (dm.transform_id << n_bits) | dm.word_idx
        let raw_dist = max_bw + 1 + addr

        cmds.push({
          lit_start,
          ins_len: pos - lit_start,
          copy_len: dm.word_len,
          dist: raw_dist,
          is_dict: true,
          has_copy: true,
        })
        total_dict = total_dict + 1

        // Index positions covered by dictionary match into LZ77 hash chains
        let limit = if pos + dm.match_len <= block_end - 3 { pos + dm.match_len } else { block_end - 3 }
        for k = pos; k < limit; k = k + 1 {
          let hh = hash4_arr(src, k)
          prev[k & win_mask] = head[hh]
          head[hh] = k
        }
        pos = pos + dm.match_len
        lit_start = pos
      } else if use_lz {
        cmds.push({
          lit_start,
          ins_len: pos - lit_start,
          copy_len: lz_len,
          dist: lz_dist,
          is_dict: false,
          has_copy: true,
        })
        total_lz = total_lz + 1

        let limit = if pos + lz_len <= block_end - 3 { pos + lz_len } else { block_end - 3 }
        for k = pos; k < limit; k = k + 1 {
          let hh = hash4_arr(src, k)
          prev[k & win_mask] = head[hh]
          head[hh] = k
        }
        pos = pos + lz_len
        lit_start = pos
      } else {
        if pos + 3 < block_end {
          let hh = hash4_arr(src, pos)
          prev[pos & win_mask] = head[hh]
          head[hh] = pos
        }
        pos = pos + 1
      }
    }

    // Trailing literals command (RFC 7932 permits copy_len >= 2 dummy when terminating after literals)
    if lit_start < block_end {
      cmds.push({
        lit_start,
        ins_len: block_end - lit_start,
        copy_len: 2,
        dist: 0,
        is_dict: false,
        has_copy: false,
      })
    }

    // 2. Collect histograms for 3 literal context trees, 704-symbol IaC tree, and 64-symbol Distance tree
    let lit_freqs : FixedArray[FixedArray[Int]] = [
      FixedArray::make(256, 0),
      FixedArray::make(256, 0),
      FixedArray::make(256, 0),
    ]
    let iac_freqs = FixedArray::make(704, 0)
    let dist_freqs = FixedArray::make(64, 0)

    // Precompute command token details while tracking ring-buffer distance state
    let ncmds = cmds.length()
    let cmd_iac = FixedArray::make(ncmds, 0)
    let cmd_ins_extra = FixedArray::make(ncmds, 0)
    let cmd_ins_ebits = FixedArray::make(ncmds, 0)
    let cmd_cpy_extra = FixedArray::make(ncmds, 0)
    let cmd_cpy_ebits = FixedArray::make(ncmds, 0)
    let cmd_dist_sym = FixedArray::make(ncmds, -1) // -1 when implicit dist_zero or no copy
    let cmd_dist_extra = FixedArray::make(ncmds, 0)
    let cmd_dist_ebits = FixedArray::make(ncmds, 0)

    let sim_dist : FixedArray[Int] = [last_dist[0], last_dist[1], last_dist[2], last_dist[3]]

    for ci = 0; ci < ncmds; ci = ci + 1 {
      let c = cmds[ci]
      // Tally literal contexts using UTF8 context mode and preceding 2 bytes in stream
      for li = 0; li < c.ins_len; li = li + 1 {
        let p = c.lit_start + li
        let p1 = if p >= 1 { src[p - 1].to_int() } else { 0 }
        let p2 = if p >= 2 { src[p - 2].to_int() } else { 0 }
        let ctx = literal_context_id(CONTEXT_UTF8, p1, p2)
        let tree_id = lit_cmap[ctx]
        let b = src[p].to_int()
        lit_freqs[tree_id][b] = lit_freqs[tree_id][b] + 1
      }

      let (ins_code, ins_ex, ins_eb) = encode_insert_code(c.ins_len)
      let (cpy_code, cpy_ex, cpy_eb) = encode_copy_code(c.copy_len)
      cmd_ins_extra[ci] = ins_ex
      cmd_ins_ebits[ci] = ins_eb
      cmd_cpy_extra[ci] = cpy_ex
      cmd_cpy_ebits[ci] = cpy_eb

      let mut use_dist_zero = false
      if c.has_copy {
        if !c.is_dict {
          let sc = try_short_distance_code(c.dist, sim_dist)
          if sc == 0 && (ins_code >> 3) == 0 && (cpy_code >> 3) <= 1 {
            // Implicit distance code 0 inside IaC symbol 0..127!
            use_dist_zero = true
            cmd_dist_sym[ci] = -1
          } else if sc >= 0 {
            cmd_dist_sym[ci] = sc
            cmd_dist_extra[ci] = 0
            cmd_dist_ebits[ci] = 0
            dist_freqs[sc] = dist_freqs[sc] + 1
            if sc != 0 {
              push_last_dist(sim_dist, c.dist)
            }
          } else {
            let (dsym, dex, deb) = encode_distance_raw(c.dist)
            cmd_dist_sym[ci] = dsym
            cmd_dist_extra[ci] = dex
            cmd_dist_ebits[ci] = deb
            dist_freqs[dsym] = dist_freqs[dsym] + 1
            push_last_dist(sim_dist, c.dist)
          }
        } else {
          // Static dictionary distance (> max_backward): never uses ring buffer
          let (dsym, dex, deb) = encode_distance_raw(c.dist)
          cmd_dist_sym[ci] = dsym
          cmd_dist_extra[ci] = dex
          cmd_dist_ebits[ci] = deb
          dist_freqs[dsym] = dist_freqs[dsym] + 1
        }
      }

      let iac_sym = combine_iac_symbol(ins_code, cpy_code, use_dist_zero)
      cmd_iac[ci] = iac_sym
      iac_freqs[iac_sym] = iac_freqs[iac_sym] + 1
    }

    // Commit simulated distance ring buffer state
    for r = 0; r < 4; r = r + 1 {
      last_dist[r] = sim_dist[r]
    }

    // 3. Write RFC 7932 Compressed Metablock Header
    bw.write_bits(1, if is_last { 1 } else { 0 })
    if is_last {
      bw.write_bits(1, 0) // ISLASTEMPTY = 0
    }
    // MNIBBLES = 0 (4 nibbles = 16 bits, supports block_len up to 65536)
    bw.write_bits(2, 0)
    bw.write_bits(16, block_len - 1)
    if !is_last {
      bw.write_bits(1, 0) // ISUNCOMPRESSED = 0
    }

    // NBLTYPESL = 1, NBLTYPESI = 1, NBLTYPESD = 1
    write_varlen_uint8(bw, 0)
    write_varlen_uint8(bw, 0)
    write_varlen_uint8(bw, 0)

    // NPOSTFIX = 0 (2 bits), NDIRECT = 0 (4 bits)
    bw.write_bits(2, 0)
    bw.write_bits(4, 0)

    // Literal context mode for block type 0: CONTEXT_UTF8 (2)
    bw.write_bits(2, CONTEXT_UTF8)

    // NTREESL = 3 (varint 2), NTREESD = 1 (varint 0)
    write_varlen_uint8(bw, 2)
    write_varlen_uint8(bw, 0)

    // Write Literal Context Map (64 entries -> 3 trees, MTF-encoded, USE_RLE = 0)
    let mtf_cmap = forward_mtf(lit_cmap, 64)
    let cm_freqs = FixedArray::make(3, 0)
    for i = 0; i < 64; i = i + 1 {
      cm_freqs[mtf_cmap[i]] = cm_freqs[mtf_cmap[i]] + 1
    }
    bw.write_bits(1, 0) // USE_RLE = 0
    let cm_enc = write_prefix_code(bw, cm_freqs, 3)
    for i = 0; i < 64; i = i + 1 {
      cm_enc.write_symbol(bw, mtf_cmap[i])
    }
    bw.write_bits(1, 1) // IMTF = 1 (decoder applies inverse MTF)

    // Write 3 Literal Prefix Trees, 1 IaC Prefix Tree, 1 Distance Prefix Tree
    let lit_encs : FixedArray[PrefixEncoder] = [
      write_prefix_code(bw, lit_freqs[0], 256),
      write_prefix_code(bw, lit_freqs[1], 256),
      write_prefix_code(bw, lit_freqs[2], 256),
    ]
    let iac_enc = write_prefix_code(bw, iac_freqs, 704)
    let dist_enc = write_prefix_code(bw, dist_freqs, 64)

    // 4. Emit compressed command stream
    for ci = 0; ci < ncmds; ci = ci + 1 {
      let c = cmds[ci]
      iac_enc.write_symbol(bw, cmd_iac[ci])
      if cmd_ins_ebits[ci] > 0 {
        bw.write_bits(cmd_ins_ebits[ci], cmd_ins_extra[ci])
      }
      if cmd_cpy_ebits[ci] > 0 {
        bw.write_bits(cmd_cpy_ebits[ci], cmd_cpy_extra[ci])
      }
      // Emit literals using 3-context prefix-code trees
      for li = 0; li < c.ins_len; li = li + 1 {
        let p = c.lit_start + li
        let p1 = if p >= 1 { src[p - 1].to_int() } else { 0 }
        let p2 = if p >= 2 { src[p - 2].to_int() } else { 0 }
        let ctx = literal_context_id(CONTEXT_UTF8, p1, p2)
        let tree_id = lit_cmap[ctx]
        lit_encs[tree_id].write_symbol(bw, src[p].to_int())
      }
      // Emit distance symbol + extra bits if explicit
      let dsym = cmd_dist_sym[ci]
      if dsym >= 0 {
        dist_enc.write_symbol(bw, dsym)
        if cmd_dist_ebits[ci] > 0 {
          bw.write_bits(cmd_dist_ebits[ci], cmd_dist_extra[ci])
        }
      }
    }

    block_start = block_end
  }

  let (buf, blen) = bw.finish()
  {
    compressed: buf,
    compressed_len: blen,
    lz77_matches: total_lz,
    dict_matches: total_dict,
  }
}
