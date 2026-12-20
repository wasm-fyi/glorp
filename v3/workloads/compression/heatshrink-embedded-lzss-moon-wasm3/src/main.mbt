// Static codec state reused across calls for zero-allocation idempotent runs
let enc_inst : HeatshrinkEncoder = HeatshrinkEncoder::new(10, 4)
let dec_inst : HeatshrinkDecoder = HeatshrinkDecoder::new(256, 10, 4)

fn fnv1a_byte(h : UInt, b : Byte) -> UInt {
  (h ^ b.to_uint()) * 16777619U
}

fn fnv1a_u32(h : UInt, v : UInt) -> UInt {
  let mut x = h
  x = (x ^ (v & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 8) & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 16) & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 24) & 0xFFU)) * 16777619U
  x
}

fn fill_sensor_log(buf : FixedArray[Byte], n : Int) -> Unit {
  let prefix : FixedArray[Byte] = [
    b'T', b'E', b'L', b'E', b'M', b':', b'C', b'H', b'0', b'1', b'=',
  ]
  for i = 0; i < n; i = i + 1 {
    let mod128 = i & 127
    if mod128 < 11 {
      buf[i] = prefix[mod128]
    } else if mod128 < 48 {
      let d = (i / 128) + mod128
      buf[i] = (48 + (d % 10)).to_byte()
    } else if mod128 < 80 {
      buf[i] = (65 + ((mod128 - 48) & 7)).to_byte()
    } else {
      let x = (i * 1664525 + 1013904223) >> 18
      buf[i] = (32 + (x & 63)).to_byte()
    }
  }
}

fn compress_streaming(
  src : FixedArray[Byte],
  src_len : Int,
  dst : FixedArray[Byte],
  sink_chunk : Int,
  poll_chunk : Int
) -> Int {
  enc_inst.reset()
  let mut sunk = 0
  let mut out_len = 0

  while sunk < src_len {
    let rem = src_len - sunk
    let step = if rem < sink_chunk { rem } else { sink_chunk }
    let (sstat, n_sunk) = enc_inst.sink(src, sunk, step)
    match sstat {
      SinkOk => sunk = sunk + n_sunk
      SinkFull | SinkMisuse => panic()
    }
    while true {
      let cap = if dst.length() - out_len < poll_chunk {
        dst.length() - out_len
      } else {
        poll_chunk
      }
      let (pstat, n_polled) = enc_inst.poll(dst, out_len, cap)
      out_len = out_len + n_polled
      match pstat {
        PollMore => ()
        PollEmpty => break
        PollMisuse => return -2
      }
    }
  }

  while true {
    let (fstat, _) = enc_inst.finish()
    match fstat {
      FinishDone => break
      FinishMore => {
        let cap = if dst.length() - out_len < poll_chunk {
          dst.length() - out_len
        } else {
          poll_chunk
        }
        let (_, n_polled) = enc_inst.poll(dst, out_len, cap)
        out_len = out_len + n_polled
      }
    }
  }
  out_len
}

fn decompress_streaming(
  src : FixedArray[Byte],
  src_len : Int,
  dst : FixedArray[Byte],
  sink_chunk : Int,
  poll_chunk : Int
) -> Int {
  dec_inst.reset()
  let mut sunk = 0
  let mut out_len = 0

  while sunk < src_len {
    let rem = src_len - sunk
    let step = if rem < sink_chunk { rem } else { sink_chunk }
    let (dstat, n_sunk) = dec_inst.sink(src, sunk, step)
    match dstat {
      SinkOk | SinkFull => sunk = sunk + n_sunk
      SinkMisuse => panic()
    }
    while true {
      let avail = dst.length() - out_len
      let cap = if avail < poll_chunk { avail } else { poll_chunk }
      if cap <= 0 {
        break
      }
      let (pstat, n_polled) = dec_inst.poll(dst, out_len, cap)
      out_len = out_len + n_polled
      match pstat {
        PollMore => ()
        _ => break
      }
    }
  }

  while true {
    let (fstat, _) = dec_inst.finish()
    match fstat {
      FinishDone => break
      FinishMore => {
        let avail = dst.length() - out_len
        let cap = if avail < poll_chunk { avail } else { poll_chunk }
        if cap <= 0 {
          break
        }
        let (pstat, n_polled) = dec_inst.poll(dst, out_len, cap)
        out_len = out_len + n_polled
        match pstat {
          PollEmpty => if n_polled == 0 { break }
          _ => ()
        }
      }
    }
  }
  out_len
}

pub fn benchmark() -> UInt {
  let n = 16384
  let src : FixedArray[Byte] = FixedArray::make(n, b'\x00')
  let comp : FixedArray[Byte] = FixedArray::make(n + n / 4 + 64, b'\x00')
  let dec : FixedArray[Byte] = FixedArray::make(n, b'\x00')

  fill_sensor_log(src, n)

  let mut hash = 2166136261U
  // Test multiple bounded streaming chunk sizes (e.g. embedded UART/SPI FIFO sizes)
  let chunk_configs : FixedArray[Int] = [37, 128, 64, 19, 173, 53]

  for r = 0; r < 3; r = r + 1 {
    let s_chk = chunk_configs[r * 2]
    let p_chk = chunk_configs[r * 2 + 1]
    let comp_len = compress_streaming(src, n, comp, s_chk, p_chk)
    let dec_len = decompress_streaming(comp, comp_len, dec, p_chk, s_chk)

    let mut mismatch = if dec_len == n { 0 } else { 1 }
    if mismatch == 0 {
      for i = 0; i < n; i = i + 1 {
        if src[i] != dec[i] {
          mismatch = 1
          break
        }
      }
    }
    if mismatch != 0 || comp_len >= n {
      panic()
    }
    hash = fnv1a_u32(hash, comp_len.reinterpret_as_uint())
    hash = fnv1a_u32(hash, dec_len.reinterpret_as_uint())
    hash = fnv1a_u32(hash, mismatch.reinterpret_as_uint())
    for i = 0; i < comp_len; i = i + 1 {
      hash = fnv1a_byte(hash, comp[i])
    }
  }
  hash
}
