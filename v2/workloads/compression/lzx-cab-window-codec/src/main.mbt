let lzx_dec : LzxDecoder = LzxDecoder::new()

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

// Synthesize a realistic x86-like PE/CAB executable payload containing repeating
// function prologues, E8 relative call instructions (both forward and backward),
// and structured data tables.
fn generate_cab_payload(buf : FixedArray[Byte], n : Int) -> Unit {
  let mut i = 0
  while i < n {
    let mod64 = i & 63
    if mod64 == 0 && i + 16 < n {
      // x86 function prologue: push ebp; mov ebp, esp; sub esp, 0x20
      buf[i] = b'\x55'
      buf[i + 1] = b'\x8B'
      buf[i + 2] = b'\xEC'
      buf[i + 3] = b'\x83'
      buf[i + 4] = b'\xEC'
      buf[i + 5] = b'\x20'
      // E8 relative CALL to repeating helper target at offset 0x0400
      buf[i + 6] = b'\xE8'
      let target = 0x0400 + ((i & 0x300) >> 2)
      let rel = target - (i + 6)
      buf[i + 7] = (rel & 0xFF).to_byte()
      buf[i + 8] = ((rel >> 8) & 0xFF).to_byte()
      buf[i + 9] = ((rel >> 16) & 0xFF).to_byte()
      buf[i + 10] = ((rel >> 24) & 0xFF).to_byte()
      i = i + 11
    } else if (i & 255) < 128 {
      buf[i] = (((i >> 2) * 13) ^ (i & 31)).to_byte()
      i = i + 1
    } else {
      let x = (i * 1103515245 + 12345) >> 16
      buf[i] = (x & 0x3F).to_byte()
      i = i + 1
    }
  }
}

pub fn benchmark() -> UInt {
  let n = 16384
  let src : FixedArray[Byte] = FixedArray::make(n, b'\x00')
  let comp : FixedArray[Byte] = FixedArray::make(n + 4096, b'\x00')
  let dec : FixedArray[Byte] = FixedArray::make(n, b'\x00')

  generate_cab_payload(src, n)

  let mut hash = 2166136261U
  for round = 0; round < 2; round = round + 1 {
    let intel_fs = if round == 0 { 65536 } else { 32768 }
    let comp_len = lzx_encode_multiblock(src, n, comp, intel_fs)
    let dec_len = lzx_dec.decompress(comp, comp_len, dec, n)
    if dec_len != n {
      panic()
    }
    for i = 0; i < n; i = i + 1 {
      if src[i] != dec[i] {
        panic()
      }
    }
    hash = fnv1a_u32(hash, comp_len.reinterpret_as_uint())
    for i = 0; i < comp_len; i = i + 1 {
      hash = fnv1a_byte(hash, comp[i])
    }
  }
  hash
}
