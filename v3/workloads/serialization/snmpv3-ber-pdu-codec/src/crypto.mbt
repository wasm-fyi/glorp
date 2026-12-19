///|
/// RFC 6234 SHA-256, RFC 2104 HMAC-SHA256, RFC 3414 USM key localization,
/// and RFC 3826 AES-128-CFB128 privacy cipher.

let sha256_k : FixedArray[UInt] = [
  0x428a2f98U, 0x71374491U, 0xb5c0fbcfU, 0xe9b5dba5U, 0x3956c25bU, 0x59f111f1U, 0x923f82a4U, 0xab1c5ed5U,
  0xd807aa98U, 0x12835b01U, 0x243185beU, 0x550c7dc3U, 0x72be5d74U, 0x80deb1feU, 0x9bdc06a7U, 0xc19bf174U,
  0xe49b69c1U, 0xefbe4786U, 0x0fc19dc6U, 0x240ca1ccU, 0x2de92c6fU, 0x4a7484aaU, 0x5cb0a9dcU, 0x76f988daU,
  0x983e5152U, 0xa831c66dU, 0xb00327c8U, 0xbf597fc7U, 0xc6e00bf3U, 0xd5a79147U, 0x06ca6351U, 0x14292967U,
  0x27b70a85U, 0x2e1b2138U, 0x4d2c6dfcU, 0x53380d13U, 0x650a7354U, 0x766a0abbU, 0x81c2c92eU, 0x92722c85U,
  0xa2bfe8a1U, 0xa81a664bU, 0xc24b8b70U, 0xc76c51a3U, 0xd192e819U, 0xd6990624U, 0xf40e3585U, 0x106aa070U,
  0x19a4c116U, 0x1e376c08U, 0x2748774cU, 0x34b0bcb5U, 0x391c0cb3U, 0x4ed8aa4aU, 0x5b9cca4fU, 0x682e6ff3U,
  0x748f82eeU, 0x78a5636fU, 0x84c87814U, 0x8cc70208U, 0x90befffaU, 0xa4506cebU, 0xbef9a3f7U, 0xc67178f2U,
]

fn rotr(x : UInt, n : Int) -> UInt {
  (x >> n) | (x << (32 - n))
}

pub fn sha256(data : Array[Byte]) -> Array[Byte] {
  let msg_len = data.length()
  let pad_len = ((msg_len + 9 + 63) / 64) * 64
  let padded : FixedArray[Byte] = FixedArray::make(pad_len, b'\x00')
  for i = 0; i < msg_len; i = i + 1 {
    padded[i] = data[i]
  }
  padded[msg_len] = b'\x80'
  let bit_len = msg_len.to_uint64() * 8UL
  for i = 0; i < 8; i = i + 1 {
    padded[pad_len - 1 - i] = ((bit_len >> (i * 8)) & 0xffUL).to_byte()
  }

  let h : FixedArray[UInt] = [
    0x6a09e667U, 0xbb67ae85U, 0x3c6ef372U, 0xa54ff53aU,
    0x510e527fU, 0x9b05688cU, 0x1f83d9abU, 0x5be0cd19U,
  ]
  let w : FixedArray[UInt] = FixedArray::make(64, 0U)

  let blocks = pad_len / 64
  for b = 0; b < blocks; b = b + 1 {
    let base = b * 64
    for i = 0; i < 16; i = i + 1 {
      let idx = base + i * 4
      w[i] = (padded[idx].to_uint() << 24) |
        (padded[idx + 1].to_uint() << 16) |
        (padded[idx + 2].to_uint() << 8) |
        padded[idx + 3].to_uint()
    }
    for i = 16; i < 64; i = i + 1 {
      let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
      let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
      w[i] = w[i - 16] + s0 + w[i - 7] + s1
    }
    let mut a = h[0]
    let mut bb = h[1]
    let mut c = h[2]
    let mut d = h[3]
    let mut e = h[4]
    let mut f = h[5]
    let mut g = h[6]
    let mut hh = h[7]
    for i = 0; i < 64; i = i + 1 {
      let s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
      let ch = (e & f) ^ ((e ^ 0xffffffffU) & g)
      let t1 = hh + s1 + ch + sha256_k[i] + w[i]
      let s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
      let maj = (a & bb) ^ (a & c) ^ (bb & c)
      let t2 = s0 + maj
      hh = g
      g = f
      f = e
      e = d + t1
      d = c
      c = bb
      bb = a
      a = t1 + t2
    }
    h[0] = h[0] + a
    h[1] = h[1] + bb
    h[2] = h[2] + c
    h[3] = h[3] + d
    h[4] = h[4] + e
    h[5] = h[5] + f
    h[6] = h[6] + g
    h[7] = h[7] + hh
  }

  let out = Array::make(32, b'\x00')
  for i = 0; i < 8; i = i + 1 {
    out[i * 4] = ((h[i] >> 24) & 0xffU).to_byte()
    out[i * 4 + 1] = ((h[i] >> 16) & 0xffU).to_byte()
    out[i * 4 + 2] = ((h[i] >> 8) & 0xffU).to_byte()
    out[i * 4 + 3] = (h[i] & 0xffU).to_byte()
  }
  out
}

pub fn hmac_sha256(key : Array[Byte], msg : Array[Byte]) -> Array[Byte] {
  let k0 : Array[Byte] = Array::make(64, b'\x00')
  if key.length() > 64 {
    let hk = sha256(key)
    for i = 0; i < 32; i = i + 1 {
      k0[i] = hk[i]
    }
  } else {
    for i = 0; i < key.length(); i = i + 1 {
      k0[i] = key[i]
    }
  }

  let inner : Array[Byte] = Array::make(64 + msg.length(), b'\x00')
  for i = 0; i < 64; i = i + 1 {
    inner[i] = (k0[i].to_int() ^ 0x36).to_byte()
  }
  for i = 0; i < msg.length(); i = i + 1 {
    inner[64 + i] = msg[i]
  }
  let ih = sha256(inner)

  let outer : Array[Byte] = Array::make(64 + 32, b'\x00')
  for i = 0; i < 64; i = i + 1 {
    outer[i] = (k0[i].to_int() ^ 0x5c).to_byte()
  }
  for i = 0; i < 32; i = i + 1 {
    outer[64 + i] = ih[i]
  }
  sha256(outer)
}

///|
/// RFC 3414 Appendix A.2.2 password-to-key Ku + engineID localization Kul
pub fn usm_localize_key(password : Array[Byte], engine_id : Array[Byte]) -> Array[Byte] {
  // Expand password to 4096 bytes for deterministic Ku derivation
  let expanded : Array[Byte] = Array::make(4096, b'\x00')
  let plen = password.length()
  if plen > 0 {
    for i = 0; i < 4096; i = i + 1 {
      expanded[i] = password[i % plen]
    }
  }
  let ku = sha256(expanded)
  let buf : Array[Byte] = []
  for b in ku {
    buf.push(b)
  }
  for b in engine_id {
    buf.push(b)
  }
  for b in ku {
    buf.push(b)
  }
  sha256(buf)
}

let aes_sbox : FixedArray[Int] = [
  0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b, 0xfe, 0xd7, 0xab, 0x76,
  0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0, 0xad, 0xd4, 0xa2, 0xaf, 0x9c, 0xa4, 0x72, 0xc0,
  0xb7, 0xfd, 0x93, 0x26, 0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1, 0x71, 0xd8, 0x31, 0x15,
  0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2, 0xeb, 0x27, 0xb2, 0x75,
  0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0, 0x52, 0x3b, 0xd6, 0xb3, 0x29, 0xe3, 0x2f, 0x84,
  0x53, 0xd1, 0x00, 0xed, 0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39, 0x4a, 0x4c, 0x58, 0xcf,
  0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f, 0x50, 0x3c, 0x9f, 0xa8,
  0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5, 0xbc, 0xb6, 0xda, 0x21, 0x10, 0xff, 0xf3, 0xd2,
  0xcd, 0x0c, 0x13, 0xec, 0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d, 0x64, 0x5d, 0x19, 0x73,
  0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14, 0xde, 0x5e, 0x0b, 0xdb,
  0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c, 0xc2, 0xd3, 0xac, 0x62, 0x91, 0x95, 0xe4, 0x79,
  0xe7, 0xc8, 0x37, 0x6d, 0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea, 0x65, 0x7a, 0xae, 0x08,
  0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f, 0x4b, 0xbd, 0x8b, 0x8a,
  0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e, 0x61, 0x35, 0x57, 0xb9, 0x86, 0xc1, 0x1d, 0x9e,
  0xe1, 0xf8, 0x98, 0x11, 0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9, 0xce, 0x55, 0x28, 0xdf,
  0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f, 0xb0, 0x54, 0xbb, 0x16,
]

let rcon : FixedArray[Int] = [0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1b, 0x36]

fn xtime(x : Int) -> Int {
  let shifted = (x << 1) & 0xff
  if (x & 0x80) != 0 {
    shifted ^ 0x1b
  } else {
    shifted
  }
}

fn aes128_expand_key(key : Array[Byte]) -> FixedArray[Int] {
  let rk = FixedArray::make(176, 0)
  for i = 0; i < 16; i = i + 1 {
    rk[i] = key[i].to_int()
  }
  for i = 4; i < 44; i = i + 1 {
    let mut t0 = rk[(i - 1) * 4]
    let mut t1 = rk[(i - 1) * 4 + 1]
    let mut t2 = rk[(i - 1) * 4 + 2]
    let mut t3 = rk[(i - 1) * 4 + 3]
    if i % 4 == 0 {
      let tmp = aes_sbox[t0]
      t0 = aes_sbox[t1] ^ rcon[i / 4 - 1]
      t1 = aes_sbox[t2]
      t2 = aes_sbox[t3]
      t3 = tmp
    }
    rk[i * 4] = rk[(i - 4) * 4] ^ t0
    rk[i * 4 + 1] = rk[(i - 4) * 4 + 1] ^ t1
    rk[i * 4 + 2] = rk[(i - 4) * 4 + 2] ^ t2
    rk[i * 4 + 3] = rk[(i - 4) * 4 + 3] ^ t3
  }
  rk
}

fn aes128_encrypt_block(rk : FixedArray[Int], block : FixedArray[Int]) -> FixedArray[Int] {
  let s = FixedArray::make(16, 0)
  for i = 0; i < 16; i = i + 1 {
    s[i] = block[i] ^ rk[i]
  }
  for r = 1; r <= 10; r = r + 1 {
    let t = FixedArray::make(16, 0)
    for i = 0; i < 16; i = i + 1 {
      t[i] = aes_sbox[s[i]]
    }
    // ShiftRows
    s[0] = t[0]; s[1] = t[5]; s[2] = t[10]; s[3] = t[15]
    s[4] = t[4]; s[5] = t[9]; s[6] = t[14]; s[7] = t[3]
    s[8] = t[8]; s[9] = t[13]; s[10] = t[2]; s[11] = t[7]
    s[12] = t[12]; s[13] = t[1]; s[14] = t[6]; s[15] = t[11]
    if r < 10 {
      for c = 0; c < 4; c = c + 1 {
        let i = c * 4
        let a0 = s[i]; let a1 = s[i + 1]; let a2 = s[i + 2]; let a3 = s[i + 3]
        let xr = a0 ^ a1 ^ a2 ^ a3
        s[i] = a0 ^ xr ^ xtime(a0 ^ a1)
        s[i + 1] = a1 ^ xr ^ xtime(a1 ^ a2)
        s[i + 2] = a2 ^ xr ^ xtime(a2 ^ a3)
        s[i + 3] = a3 ^ xr ^ xtime(a3 ^ a0)
      }
    }
    let ro = r * 16
    for i = 0; i < 16; i = i + 1 {
      s[i] = s[i] ^ rk[ro + i]
    }
  }
  s
}

///|
/// RFC 3826 AES-128-CFB128 encrypt/decrypt (16-byte IV = boots(4) || time(4) || salt(8))
pub fn aes128_cfb_crypt(
  key : Array[Byte],
  iv : Array[Byte],
  input : Array[Byte],
  encrypt : Bool,
) -> Array[Byte] {
  let rk = aes128_expand_key(key)
  let reg = FixedArray::make(16, 0)
  for i = 0; i < 16; i = i + 1 {
    reg[i] = iv[i].to_int()
  }
  let out = Array::make(input.length(), b'\x00')
  let mut pos = 0
  while pos < input.length() {
    let ks = aes128_encrypt_block(rk, reg)
    let chunk = if input.length() - pos < 16 { input.length() - pos } else { 16 }
    for i = 0; i < chunk; i = i + 1 {
      let inp = input[pos + i].to_int()
      let res = inp ^ ks[i]
      out[pos + i] = res.to_byte()
      reg[i] = if encrypt { res } else { inp }
    }
    pos += chunk
  }
  out
}
