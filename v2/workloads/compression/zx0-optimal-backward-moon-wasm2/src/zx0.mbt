// ZX0 optimal backward-DP LZ77 compressor + decompressor using WasmGC chain nodes

pub struct Block {
  bits : Int
  index : Int
  start : Int
  offset : Int
  kind : Int // 0 = Literal, 1 = RepMatch, 2 = NewMatch
  chain : Block?
}

const INF_BITS : Int = 0x3FFFFFFF

fn reverse_chain_tail(node : Block?, acc : Block?) -> Block? {
  match node {
    None => acc
    Some(b) => {
      let next_acc : Block = {
        bits: b.bits,
        index: b.index,
        start: b.start,
        offset: b.offset,
        kind: b.kind,
        chain: acc,
      }
      reverse_chain_tail(b.chain, Some(next_acc))
    }
  }
}

fn emit_chain_tail(
  node : Block?,
  input : FixedArray[Byte],
  bw : BitWriter,
  prev_kind : Int,
) -> Int {
  match node {
    None => bw.total_bits
    Some(b) => {
      let len = b.index - b.start + 1
      if b.kind == 0 {
        // Literal block
        bw.write_bit(0)
        bw.write_gamma(len)
        let mut i = 0
        while i < len {
          bw.write_byte(input[b.start + i])
          i += 1
        }
        emit_chain_tail(b.chain, input, bw, 0)
      } else if b.kind == 1 {
        // Copy from last offset (only after Literal)
        bw.write_bit(0)
        bw.write_gamma(len)
        emit_chain_tail(b.chain, input, bw, 1)
      } else {
        // Copy from new offset
        bw.write_bit(1)
        let msb = ((b.offset - 1) >> 7) + 1
        let lsb = (b.offset - 1) & 127
        bw.write_gamma(msb)
        bw.write_7bits_msb_offset(lsb)
        bw.write_gamma(len - 1)
        let _ = prev_kind
        emit_chain_tail(b.chain, input, bw, 2)
      }
    }
  }
}

pub fn zx0_optimize_and_compress(
  input : FixedArray[Byte],
  elias : EliasTable,
) -> (Array[Byte], Int, Int) {
  let n = input.length()
  let max_off = if n - 1 < MAX_OFFSET { n - 1 } else { MAX_OFFSET }
  let slots = max_off + 1

  let last_literal : FixedArray[Block?] = FixedArray::make(slots, None)
  let last_match : FixedArray[Block?] = FixedArray::make(slots, None)
  let optimal : FixedArray[Block?] = FixedArray::make(n, None)
  let match_len : FixedArray[Int] = FixedArray::make(slots, 0)
  let best_len : FixedArray[Int] = FixedArray::make(slots, 0)

  // At index 0, only a literal of length 1 with initial offset 1 is possible
  let first_lit : Block = {
    bits: 1 + elias.cost(1) + 8,
    index: 0,
    start: 0,
    offset: 1,
    kind: 0,
    chain: None,
  }
  last_literal[1] = Some(first_lit)
  optimal[0] = Some(first_lit)

  let mut index = 1
  while index < n {
    let mut best_bits = INF_BITS
    let mut best_block : Block? = None

    // 1) Try starting or extending a literal run from optimal[index - 1]
    match optimal[index - 1] {
      None => ()
      Some(prev_opt) => {
        // Option A: start a fresh literal run after prev_opt (only if prev_opt is not Literal)
        if prev_opt.kind != 0 {
          let bits = prev_opt.bits + 1 + elias.cost(1) + 8
          let blk : Block = {
            bits,
            index,
            start: index,
            offset: prev_opt.offset,
            kind: 0,
            chain: Some(prev_opt),
          }
          last_literal[prev_opt.offset] = Some(blk)
          if bits < best_bits {
            best_bits = bits
            best_block = Some(blk)
          }
        } else {
          // Option B: extend existing literal run ending at index - 1
          let new_len = index - prev_opt.start + 1
          let base_bits = match prev_opt.chain {
            None => 0
            Some(c) => c.bits
          }
          let bits = base_bits + 1 + elias.cost(new_len) + 8 * new_len
          let blk : Block = {
            bits,
            index,
            start: prev_opt.start,
            offset: prev_opt.offset,
            kind: 0,
            chain: prev_opt.chain,
          }
          last_literal[prev_opt.offset] = Some(blk)
          if bits < best_bits {
            best_bits = bits
            best_block = Some(blk)
          }
        }
      }
    }

    // 2) Scan candidate offsets 1 .. min(index, max_off)
    let limit = if index < max_off { index } else { max_off }
    let mut best_len_cap = 1
    let mut offset = 1
    while offset <= limit {
      if input[index] == input[index - offset] {
        let len = match_len[offset] + 1
        match_len[offset] = len

        // 2a) Copy from last offset (len >= 1) after last_literal[offset]
        match last_literal[offset] {
          None => ()
          Some(ll) => {
            if ll.index == index - len {
              let bits = ll.bits + 1 + elias.cost(len)
              let blk : Block = {
                bits,
                index,
                start: index - len + 1,
                offset,
                kind: 1,
                chain: Some(ll),
              }
              last_match[offset] = Some(blk)
              if bits < best_bits {
                best_bits = bits
                best_block = Some(blk)
              }
            } else {
              // Extend literal before offset match? Look at optimal[index - len]
              let _ = ll
            }
          }
        }

        // 2b) Copy from new offset (len >= 2) after optimal[index - len]
        if len >= 2 {
          let prev_idx = index - len
          let prev_bits = if prev_idx < 0 { 0 } else {
            match optimal[prev_idx] {
              None => INF_BITS
              Some(p) => p.bits
            }
          }
          let prev_chain = if prev_idx < 0 { None } else { optimal[prev_idx] }
          let off_msb_cost = elias.cost(((offset - 1) >> 7) + 1)
          let mut cur_len = len
          // Check lengths from best_len_cap..len (at least len and 2)
          while cur_len >= 2 {
            let p_idx = index - cur_len
            let p_blk = if p_idx < 0 { None } else { optimal[p_idx] }
            let p_b = match p_blk {
              None => if p_idx < 0 { 0 } else { INF_BITS }
              Some(p) => p.bits
            }
            let bits = p_b + 1 + off_msb_cost + 7 + elias.cost(cur_len - 1)
            if bits < best_bits {
              best_bits = bits
              best_block = Some({
                bits,
                index,
                start: index - cur_len + 1,
                offset,
                kind: 2,
                chain: p_blk,
              })
            }
            if cur_len > best_len_cap {
              best_len_cap = cur_len
            }
            // Only test full len and cur_len - 1 once to keep DP fast & tight
            if cur_len == len && len > 2 {
              cur_len -= 1
            } else {
              break
            }
          }
          let _ = prev_bits
          let _ = prev_chain
        }
        best_len[offset] = len
      } else {
        match_len[offset] = 0
        best_len[offset] = 0
      }
      offset += 1
    }

    // Also update last_literal for any non-optimal offset if optimal[index - 1] was a match
    match best_block {
      None => ()
      Some(bb) => {
        if bb.kind == 0 {
          last_literal[bb.offset] = Some(bb)
        }
        optimal[index] = Some(bb)
      }
    }

    index += 1
  }

  let opt_tail = optimal[n - 1]
  let dp_bits = match opt_tail {
    None => 0
    Some(b) => b.bits
  }

  let forward = reverse_chain_tail(opt_tail, None)
  let bw = BitWriter::new()
  let _ = emit_chain_tail(forward, input, bw, 2)

  // Write EOF marker: mode bit 1 + gamma(256)
  bw.write_bit(1)
  bw.write_gamma(256)

  (bw.data, dp_bits, bw.total_bits)
}

pub fn zx0_decompress(compressed : Array[Byte], expected_len : Int) -> FixedArray[Byte] {
  let out : FixedArray[Byte] = FixedArray::make(expected_len, b'\x00')
  let br = BitReader::new(compressed)
  let mut out_pos = 0
  let mut last_offset = 1
  let mut after_literal = false

  while true {
    let mode = br.read_bit()
    if mode == 0 {
      if after_literal {
        // Copy from last offset
        let len = br.read_gamma()
        let mut i = 0
        while i < len {
          out[out_pos] = out[out_pos - last_offset]
          out_pos += 1
          i += 1
        }
        after_literal = false
      } else {
        // Literal run
        let len = br.read_gamma()
        let mut i = 0
        while i < len {
          out[out_pos] = br.read_byte()
          out_pos += 1
          i += 1
        }
        after_literal = true
      }
    } else {
      // New offset (or EOF)
      let msb = br.read_gamma()
      if msb == 256 {
        break
      }
      let lsb = br.read_7bits()
      last_offset = ((msb - 1) << 7) + lsb + 1
      let len = br.read_gamma() + 1
      let mut i = 0
      while i < len {
        out[out_pos] = out[out_pos - last_offset]
        out_pos += 1
        i += 1
      }
      after_literal = false
    }
  }
  out
}
