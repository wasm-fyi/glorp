// 36-bit AprilTag h11 dictionary & rotation-invariant Hamming decoder

pub struct TagCode {
  id : Int
  rot_codes : Array[UInt64] // 4 90-degree rotations
}

pub fn rot90_36(code : UInt64) -> UInt64 {
  let mut out = 0UL
  for r = 0; r < 6; r = r + 1 {
    for c = 0; c < 6; c = c + 1 {
      let bit = (code >> (r * 6 + c)) & 1UL
      let nr = c
      let nc = 5 - r
      out = out | (bit << (nr * 6 + nc))
    }
  }
  out
}

pub fn popcount36(x : UInt64) -> Int {
  let mut v = x & 0xFFFFFFFFFUL
  let mut cnt = 0
  while v != 0UL {
    v = v & (v - 1UL)
    cnt = cnt + 1
  }
  cnt
}

pub fn build_tag36h11_dict() -> Array[TagCode] {
  let raw : Array[UInt64] = [
    0x2f56887b4UL, 0xb89cee464UL, 0xb15999696UL, 0xa1571f3dcUL,
    0x3fd6114cdUL, 0xc46784cffUL, 0xe0ae9ea05UL, 0xb4524606aUL,
    0x79e6c78e2UL, 0xa243f0f98UL, 0xbd9ac3233UL, 0x843b78127UL,
    0x9b54241b3UL, 0x9e1ad5eecUL, 0xe3e0bbd7cUL, 0x1f4e43e2cUL,
  ]
  let dict : Array[TagCode] = []
  for i = 0; i < raw.length(); i = i + 1 {
    let r0 = raw[i]
    let r1 = rot90_36(r0)
    let r2 = rot90_36(r1)
    let r3 = rot90_36(r2)
    dict.push({ id: i, rot_codes: [r0, r1, r2, r3] })
  }
  dict
}

// Returns (tag_id, rotation, hamming_distance); tag_id = -1 if unmatched
pub fn decode_tag_payload(dict : Array[TagCode], bits : UInt64, max_err : Int) -> (Int, Int, Int) {
  let mut best_id = -1
  let mut best_rot = 0
  let mut best_dist = max_err + 1
  let masked = bits & 0xFFFFFFFFFUL
  for i = 0; i < dict.length(); i = i + 1 {
    let entry = dict[i]
    for rot = 0; rot < 4; rot = rot + 1 {
      let d = popcount36(masked ^ entry.rot_codes[rot])
      if d < best_dist {
        best_dist = d
        best_id = entry.id
        best_rot = rot
      }
    }
  }
  if best_dist <= max_err {
    (best_id, best_rot, best_dist)
  } else {
    (-1, 0, best_dist)
  }
}
