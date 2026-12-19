///| Redis Jones CRC-64 (poly 0xad93d23594c935a9 reflected)
let crc64_poly : UInt64 = 0xad93d23594c935a9UL

fn build_crc64_table() -> FixedArray[UInt64] {
  let tbl : FixedArray[UInt64] = FixedArray::make(256, 0UL)
  for i = 0; i < 256; i = i + 1 {
    let mut crc = i.to_uint64()
    for _j = 0; _j < 8; _j = _j + 1 {
      if (crc & 1UL) != 0UL {
        crc = (crc >> 1) ^ crc64_poly
      } else {
        crc = crc >> 1
      }
    }
    tbl[i] = crc
  }
  tbl
}

let crc64_table : FixedArray[UInt64] = build_crc64_table()

pub fn redis_crc64(data : Bytes, len : Int) -> UInt64 {
  let mut crc = 0UL
  for i = 0; i < len; i = i + 1 {
    let b = data[i].to_int()
    let idx = ((crc ^ b.to_uint64()) & 0xFFUL).to_int()
    crc = crc64_table[idx] ^ (crc >> 8)
  }
  crc
}
