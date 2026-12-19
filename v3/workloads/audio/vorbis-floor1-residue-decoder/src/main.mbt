///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn make_floor_book(n_syms : Int, seed : UInt) -> Codebook {
  let lengths : Array[Int] = []
  let mut s = seed
  for i = 0; i < n_syms; i = i + 1 {
    s = s * 1664525U + 1013904223U
    let len = if i < 2 { 2 } else if i < 6 { 3 } else if i < 14 { 4 } else { 5 }
    lengths.push(len)
  }
  let dummy_vq = FixedArray::make(1, 0.0)
  build_codebook(lengths, 1, dummy_vq)
}

///|
fn make_vq_book(n_syms : Int, dim : Int, step : Double, seed : UInt) -> Codebook {
  let lengths : Array[Int] = []
  for i = 0; i < n_syms; i = i + 1 {
    let len = if i < 4 { 3 } else if i < 12 { 4 } else { 5 }
    lengths.push(len)
  }
  let lut = FixedArray::make(n_syms * dim, 0.0)
  let mut s = seed
  for sym = 0; sym < n_syms; sym = sym + 1 {
    for d = 0; d < dim; d = d + 1 {
      s = s * 1664525U + 1013904223U
      let q = ((s >> 24) & 15U).reinterpret_as_int() - 7
      lut[sym * dim + d] = q.to_double() * step
    }
  }
  build_codebook(lengths, dim, lut)
}

///|
fn encode_synthetic_vorbis_frame(
  frame_idx : Int,
  cfg : Floor1Config,
  books : Array[Codebook],
  class_book : Codebook,
  res_books : Array[Int],
  n_spec : Int,
  part_size : Int,
) -> Bytes {
  let bw = BitWriter::new()
  // Floor-1 packet encoding
  bw.write_bits(1, 1) // nonzero = 1
  let y0 = 96 - (frame_idx * 3) % 24
  let y1 = 44 + (frame_idx * 5) % 28
  bw.write_bits(y0, cfg.range_bits)
  bw.write_bits(y1, cfg.range_bits)
  // Partition classes (2 partitions, class_dims = [3, 4])
  for p = 0; p < cfg.partitions.length(); p = p + 1 {
    let cls = cfg.partitions[p]
    let cdim = cfg.class_dims[cls]
    let cval = (frame_idx + p) & 1
    bw.write_huff(books[cfg.class_masterbook[cls]], cval)
    for j = 0; j < cdim; j = j + 1 {
      let sym = (frame_idx * 3 + p * 5 + j * 2) % 12
      bw.write_huff(books[(cval & 1) + 2], sym)
    }
  }
  // Residue-0 packet encoding (3 passes)
  let n_parts = n_spec / part_size
  let classes = FixedArray::make(n_parts, 0)
  for pass = 0; pass < 3; pass = pass + 1 {
    let mut part = 0
    while part < n_parts {
      if pass == 0 {
        let cw_sym = (frame_idx + part) % 16
        bw.write_huff(class_book, cw_sym)
        let mut temp = cw_sym
        let mut j = class_book.dim - 1
        while j >= 0 {
          if part + j < n_parts {
            classes[part + j] = temp % 4
          }
          temp = temp / 4
          j = j - 1
        }
      }
      let mut cw = 0
      while cw < class_book.dim && part < n_parts {
        let vq_cls = classes[part]
        let book_idx = res_books[vq_cls * 3 + pass]
        if book_idx >= 0 {
          let cb = books[book_idx]
          let mut k = 0
          while k < part_size {
            let sym = (frame_idx * 7 + part * 3 + k + pass * 5) % cb.lengths.length()
            bw.write_huff(cb, sym)
            k = k + cb.dim
          }
        }
        part = part + 1
        cw = cw + 1
      }
    }
  }
  bw.finish()
}

///|
pub fn benchmark() -> UInt64 {
  // Build GC Huffman codebooks (masterbooks, floor subclass books, VQ residue books)
  let b0 = make_floor_book(4, 0x1111U)
  let b1 = make_floor_book(4, 0x2222U)
  let b2 = make_floor_book(16, 0x3333U)
  let b3 = make_floor_book(16, 0x4444U)
  let class_book = make_vq_book(16, 2, 1.0, 0x5555U)
  let vq0 = make_vq_book(16, 4, 0.35, 0x6666U)
  let vq1 = make_vq_book(16, 4, 0.18, 0x7777U)
  let vq2 = make_vq_book(16, 2, 0.09, 0x8888U)
  let books = [b0, b1, b2, b3, vq0, vq1, vq2]
  let res_books : Array[Int] = [
    4, 5, 6,
    4, 6, -1,
    5, 6, 4,
    6, -1, 5,
  ]

  // Standard Floor-1 X-coordinate anchor grid for N/2 = 64 MDCT bins
  let floor_cfg = make_floor1_config(
    [0, 64, 16, 32, 48, 8, 24, 40, 56],
    [0, 1],
  )

  // Typed function references for post-IMDCT windowing modes
  let window_ops : Array[(FixedArray[Double], Int, Int) -> Unit] = [
    fn(buf, n, mode) { apply_vorbis_window(buf, n, mode) },
    fn(buf, n, mode) { apply_vorbis_window(buf, n, mode ^ 1) },
  ]

  let n_time = 128
  let n_spec = 64
  let part_size = 8
  let floor_curve = FixedArray::make(n_spec, 0.0)
  let res_spec = FixedArray::make(n_spec, 0.0)
  let time_buf = FixedArray::make(n_time, 0.0)
  let overlap = FixedArray::make(n_spec, 0.0)

  let mut h = 14695981039346656037UL
  for frame = 0; frame < 16; frame = frame + 1 {
    let pkt = encode_synthetic_vorbis_frame(
      frame, floor_cfg, books, class_book, res_books, n_spec, part_size,
    )
    let br = BitReader::new(pkt)
    let ok = decode_floor1(br, floor_cfg, books, floor_curve)
    if ok {
      decode_residue0(br, books, class_book, res_books, part_size, n_spec, res_spec)
      for k = 0; k < n_spec; k = k + 1 {
        res_spec[k] = res_spec[k] * floor_curve[k]
      }
      imdct_vorbis(res_spec, n_time, time_buf)
      (window_ops[frame & 1])(time_buf, n_time, frame & 1)

      // Overlap-add synthesis + checksum accumulation
      for i = 0; i < n_spec; i = i + 1 {
        let pcm = overlap[i] + time_buf[i]
        overlap[i] = time_buf[n_spec + i]
        let q = (pcm * 1000000.0).to_int64().reinterpret_as_uint64()
        h = fnv_mix(h, q)
      }
      for k = 0; k < n_spec; k = k + 1 {
        let fq = (floor_curve[k] * 1000000.0).to_int64().reinterpret_as_uint64()
        h = fnv_mix(h, fq)
      }
    }
  }
  h
}
