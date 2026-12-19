// RFC 7932 Brotli Full Metablock Decompressor
// Supports:
// - Arbitrary WBITS (10..24) stream header
// - Uncompressed, metadata, and compressed metablocks
// - Multi-context literal & distance context maps with RLE zeros and Inverse MTF
// - Simple & Complex canonical prefix-code trees
// - Block-type switches (NBLTYPESL, NBLTYPESI, NBLTYPESD)
// - 4-entry distance ring buffer + NDIRECT + NPOSTFIX distance decoding
// - Bulk-memory non-overlapping LZ77 copies & overlapping RLE copies
// - 122KB RFC 7932 Static Dictionary + all 121 word transforms

fn read_varlen_uint8(br : BitReader) -> Int {
  if br.read_bits(1) == 0 {
    return 0
  }
  let nbits = br.read_bits(3)
  if nbits == 0 {
    return 1
  }
  br.read_bits(nbits) + (1 << nbits)
}

fn read_wbits(br : BitReader) -> Int {
  if br.read_bits(1) == 0 {
    return 16
  }
  let n = br.read_bits(3)
  if n != 0 {
    return 17 + n
  }
  let m = br.read_bits(3)
  if m != 0 {
    return 8 + m
  }
  17
}

fn inverse_mtf(v : FixedArray[Int], len : Int) -> Unit {
  let mtf = FixedArray::make(256, 0)
  for i = 0; i < 256; i = i + 1 {
    mtf[i] = i
  }
  for i = 0; i < len; i = i + 1 {
    let idx = v[i]
    let val = mtf[idx]
    v[i] = val
    for j = idx; j > 0; j = j - 1 {
      mtf[j] = mtf[j - 1]
    }
    mtf[0] = val
  }
}

fn read_context_map(br : BitReader, cmap_size : Int, num_trees : Int) -> FixedArray[Int] {
  let cmap = FixedArray::make(cmap_size, 0)
  if num_trees <= 1 {
    return cmap
  }
  let use_rle = br.read_bits(1)
  let rle_max = if use_rle == 1 { br.read_bits(4) + 1 } else { 0 }
  let tree = read_prefix_code(br, num_trees + rle_max)

  let mut i = 0
  while i < cmap_size {
    let code = tree.decode(br)
    if code == 0 {
      cmap[i] = 0
      i = i + 1
    } else if code <= rle_max {
      let reps = (1 << code) + br.read_bits(code)
      for k = 0; k < reps && i < cmap_size; k = k + 1 {
        cmap[i] = 0
        i = i + 1
      }
    } else {
      cmap[i] = code - rle_max
      i = i + 1
    }
  }
  if br.read_bits(1) == 1 {
    inverse_mtf(cmap, cmap_size)
  }
  cmap
}

let k_blen_base : FixedArray[Int] = [
  1, 5, 9, 13, 17, 25, 33, 41, 49, 65, 81, 97, 113,
  145, 177, 209, 241, 305, 369, 497, 753, 1265, 2289, 4337, 8433, 16625,
]
let k_blen_extra : FixedArray[Int] = [
  2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5,
  5, 5, 5, 6, 6, 7, 8, 9, 10, 11, 12, 13, 24,
]

fn decode_block_length(br : BitReader, tree : PrefixDecoder) -> Int {
  let code = tree.decode(br)
  k_blen_base[code] + br.read_bits(k_blen_extra[code])
}

priv struct DecodeResult {
  ok : Bool
  output : FixedArray[Byte]
  out_len : Int
  dict_words_decoded : Int
  bulk_copies : Int
}

/// Decompresses an RFC 7932 Brotli stream into `out_cap`-sized output buffer.
fn brotli_decompress(
  compressed : FixedArray[Byte],
  comp_len : Int,
  out_cap : Int
) -> DecodeResult {
  let br = BitReader::new(compressed, comp_len)
  let out = FixedArray::make(out_cap, b'\x00')
  let mut out_pos = 0
  let mut dict_decoded = 0
  let mut bulk_copies = 0

  let wbits = read_wbits(br)
  let max_backward_limit = (1 << wbits) - 16
  let last_dist : FixedArray[Int] = [4, 11, 15, 16]

  let mut is_last = false
  while !is_last {
    is_last = br.read_bits(1) == 1
    if is_last {
      if br.read_bits(1) == 1 {
        // ISLASTEMPTY = 1 -> stream complete
        break
      }
    }

    let mnibbles_code = br.read_bits(2)
    if mnibbles_code == 3 {
      // Metadata block (RFC 7932 Section 9.2)
      let _reserved = br.read_bits(1)
      let mskipbytes = br.read_bits(2)
      let mut mskiplen = 0
      if mskipbytes > 0 {
        mskiplen = br.read_bits(mskipbytes * 8) + 1
      }
      br.align_to_byte()
      for k = 0; k < mskiplen; k = k + 1 {
        let _ = br.read_bits(8)
      }
      continue
    }

    let mnibbles = mnibbles_code + 4
    let mlen = br.read_bits(mnibbles * 4) + 1

    let is_uncompressed = if !is_last { br.read_bits(1) == 1 } else { false }
    if is_uncompressed {
      if out_pos + mlen > out_cap {
        return { ok: false, output: out, out_len: out_pos, dict_words_decoded: dict_decoded, bulk_copies }
      }
      br.read_raw_bytes(out, out_pos, mlen)
      out_pos = out_pos + mlen
      bulk_copies = bulk_copies + 1
      continue
    }

    // Block types & block lengths for L, I, D
    let nbltypes_l = read_varlen_uint8(br) + 1
    let mut btype_tree_l : PrefixDecoder? = None
    let mut blen_tree_l : PrefixDecoder? = None
    let mut blen_l = 1 << 24
    if nbltypes_l >= 2 {
      btype_tree_l = Some(read_prefix_code(br, nbltypes_l + 2))
      let lt = read_prefix_code(br, 26)
      blen_l = decode_block_length(br, lt)
      blen_tree_l = Some(lt)
    }

    let nbltypes_i = read_varlen_uint8(br) + 1
    let mut btype_tree_i : PrefixDecoder? = None
    let mut blen_tree_i : PrefixDecoder? = None
    let mut blen_i = 1 << 24
    if nbltypes_i >= 2 {
      btype_tree_i = Some(read_prefix_code(br, nbltypes_i + 2))
      let it = read_prefix_code(br, 26)
      blen_i = decode_block_length(br, it)
      blen_tree_i = Some(it)
    }

    let nbltypes_d = read_varlen_uint8(br) + 1
    let mut btype_tree_d : PrefixDecoder? = None
    let mut blen_tree_d : PrefixDecoder? = None
    let mut blen_d = 1 << 24
    if nbltypes_d >= 2 {
      btype_tree_d = Some(read_prefix_code(br, nbltypes_d + 2))
      let dt = read_prefix_code(br, 26)
      blen_d = decode_block_length(br, dt)
      blen_tree_d = Some(dt)
    }

    let npostfix = br.read_bits(2)
    let ndirect = br.read_bits(4) << npostfix
    let postfix_mask = (1 << npostfix) - 1

    let lit_modes = FixedArray::make(nbltypes_l, 0)
    for bt = 0; bt < nbltypes_l; bt = bt + 1 {
      lit_modes[bt] = br.read_bits(2)
    }

    let ntrees_l = read_varlen_uint8(br) + 1
    let ntrees_d = read_varlen_uint8(br) + 1

    let lit_cmap = read_context_map(br, nbltypes_l * 64, ntrees_l)
    let dist_cmap = read_context_map(br, nbltypes_d * 4, ntrees_d)

    let lit_trees : Array[PrefixDecoder] = []
    for t = 0; t < ntrees_l; t = t + 1 {
      lit_trees.push(read_prefix_code(br, 256))
    }

    let iac_trees : Array[PrefixDecoder] = []
    for t = 0; t < nbltypes_i; t = t + 1 {
      iac_trees.push(read_prefix_code(br, 704))
    }

    let dist_alpha_size = 16 + ndirect + (48 << npostfix)
    let dist_trees : Array[PrefixDecoder] = []
    for t = 0; t < ntrees_d; t = t + 1 {
      dist_trees.push(read_prefix_code(br, dist_alpha_size))
    }

    let mut cur_btype_l = 0
    let mut prev_btype_l = 1
    let mut cur_btype_i = 0
    let mut prev_btype_i = 1
    let mut cur_btype_d = 0
    let mut prev_btype_d = 1

    let meta_end = out_pos + mlen
    while out_pos < meta_end {
      // Handle I block switch if needed
      if blen_i == 0 {
        match (btype_tree_i, blen_tree_i) {
          (Some(btt), Some(blt)) => {
            let sym = btt.decode(br)
            let next_bt = if sym == 0 {
              prev_btype_i
            } else if sym == 1 {
              (cur_btype_i + 1) % nbltypes_i
            } else {
              sym - 2
            }
            prev_btype_i = cur_btype_i
            cur_btype_i = next_bt
            blen_i = decode_block_length(br, blt)
          }
          _ => ()
        }
      }
      blen_i = blen_i - 1

      let iac_sym = iac_trees[cur_btype_i].decode(br)
      if iac_sym < 0 || iac_sym >= 704 {
        return { ok: false, output: out, out_len: out_pos, dict_words_decoded: dict_decoded, bulk_copies }
      }
      let grp = iac_sym >> 6
      let ins_code = k_iac_ins_range[grp] + ((iac_sym >> 3) & 7)
      let cpy_code = k_iac_copy_range[grp] + (iac_sym & 7)
      let dist_zero = iac_sym < 128

      let ins_len = k_ins_base[ins_code] + br.read_bits(k_ins_extra[ins_code])
      let cpy_len = k_copy_base[cpy_code] + br.read_bits(k_copy_extra[cpy_code])

      // Decode literals with context modeling
      for li = 0; li < ins_len; li = li + 1 {
        if blen_l == 0 {
          match (btype_tree_l, blen_tree_l) {
            (Some(btt), Some(blt)) => {
              let sym = btt.decode(br)
              let next_bt = if sym == 0 {
                prev_btype_l
              } else if sym == 1 {
                (cur_btype_l + 1) % nbltypes_l
              } else {
                sym - 2
              }
              prev_btype_l = cur_btype_l
              cur_btype_l = next_bt
              blen_l = decode_block_length(br, blt)
            }
            _ => ()
          }
        }
        blen_l = blen_l - 1

        let p1 = if out_pos >= 1 { out[out_pos - 1].to_int() } else { 0 }
        let p2 = if out_pos >= 2 { out[out_pos - 2].to_int() } else { 0 }
        let ctx = literal_context_id(lit_modes[cur_btype_l], p1, p2)
        let tree_id = lit_cmap[cur_btype_l * 64 + ctx]
        let b = lit_trees[tree_id].decode(br)
        if b < 0 || out_pos >= out_cap {
          return { ok: false, output: out, out_len: out_pos, dict_words_decoded: dict_decoded, bulk_copies }
        }
        out[out_pos] = b.to_byte()
        out_pos = out_pos + 1
      }

      if out_pos >= meta_end {
        break
      }

      // Decode distance
      let mut dist = 0
      if dist_zero {
        dist = last_dist[0]
      } else {
        if blen_d == 0 {
          match (btype_tree_d, blen_tree_d) {
            (Some(btt), Some(blt)) => {
              let sym = btt.decode(br)
              let next_bt = if sym == 0 {
                prev_btype_d
              } else if sym == 1 {
                (cur_btype_d + 1) % nbltypes_d
              } else {
                sym - 2
              }
              prev_btype_d = cur_btype_d
              cur_btype_d = next_bt
              blen_d = decode_block_length(br, blt)
            }
            _ => ()
          }
        }
        blen_d = blen_d - 1

        let dctx = distance_context_id(cpy_len)
        let dtree = dist_cmap[cur_btype_d * 4 + dctx]
        let dcode = dist_trees[dtree].decode(br)
        if dcode < 0 {
          return { ok: false, output: out, out_len: out_pos, dict_words_decoded: dict_decoded, bulk_copies }
        }

        if dcode < 16 {
          dist = last_dist[k_dist_short_idx[dcode]] + k_dist_short_delta[dcode]
          if dcode != 0 && dist <= (if out_pos < max_backward_limit { out_pos } else { max_backward_limit }) {
            push_last_dist(last_dist, dist)
          }
        } else if dcode < 16 + ndirect {
          dist = dcode - 15
          if dist <= (if out_pos < max_backward_limit { out_pos } else { max_backward_limit }) {
            push_last_dist(last_dist, dist)
          }
        } else {
          let hcode = dcode - 16 - ndirect
          let ndistbits = 1 + (hcode >> (npostfix + 1))
          let lcode = hcode & postfix_mask
          let offset = ((2 + ((hcode >> npostfix) & 1)) << ndistbits) - 4
          let extra = br.read_bits(ndistbits)
          dist = ((offset + extra) << npostfix) + lcode + ndirect + 1
          let max_bw = if out_pos < max_backward_limit { out_pos } else { max_backward_limit }
          if dist <= max_bw {
            push_last_dist(last_dist, dist)
          }
        }
      }

      let max_bw = if out_pos < max_backward_limit { out_pos } else { max_backward_limit }
      if dist <= max_bw {
        if dist <= 0 || out_pos + cpy_len > out_cap {
          return { ok: false, output: out, out_len: out_pos, dict_words_decoded: dict_decoded, bulk_copies }
        }
        let src_off = out_pos - dist
        if dist >= cpy_len {
          // Non-overlapping backward copy -> Wasm bulk-memory memory.copy!
          FixedArray::unsafe_blit(out, out_pos, out, src_off, cpy_len)
          bulk_copies = bulk_copies + 1
        } else {
          // Overlapping RLE copy
          for k = 0; k < cpy_len; k = k + 1 {
            out[out_pos + k] = out[src_off + k]
          }
        }
        out_pos = out_pos + cpy_len
      } else {
        // RFC 7932 Static Dictionary word + transform!
        if cpy_len < 4 || cpy_len > 24 {
          return { ok: false, output: out, out_len: out_pos, dict_words_decoded: dict_decoded, bulk_copies }
        }
        let n_bits = dict_size_bits_by_length[cpy_len]
        let addr = dist - max_bw - 1
        let word_idx = addr & ((1 << n_bits) - 1)
        let transform_id = addr >> n_bits
        if transform_id < 0 || transform_id >= NUM_RFC7932_TRANSFORMS {
          return { ok: false, output: out, out_len: out_pos, dict_words_decoded: dict_decoded, bulk_copies }
        }
        if out_pos + cpy_len + 24 > out_cap {
          return { ok: false, output: out, out_len: out_pos, dict_words_decoded: dict_decoded, bulk_copies }
        }
        let written = apply_dict_transform(out, out_pos, cpy_len, word_idx, transform_id)
        out_pos = out_pos + written
        dict_decoded = dict_decoded + 1
      }
    }
  }

  {
    ok: true,
    output: out,
    out_len: out_pos,
    dict_words_decoded: dict_decoded,
    bulk_copies,
  }
}
