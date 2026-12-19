// RFC 1951 LZ77 Hash-Chain Matcher & Token Representation

pub struct DeflateToken {
  litlen : Int     // 0..255 literal byte, 257..285 match length code
  len_ebits : Int
  len_eval : Int
  dist_sym : Int   // 0..29 (only when litlen >= 257)
  dist_ebits : Int
  dist_eval : Int
}

pub let len_base : Array[Int] = [
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
  35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258,
]

pub let len_extra : Array[Int] = [
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
  3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
]

pub let dist_base : Array[Int] = [
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
  257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
]

pub let dist_extra : Array[Int] = [
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
  7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13,
]

fn encode_length(length : Int) -> (Int, Int, Int) {
  for i = 28; i >= 0; i = i - 1 {
    if length >= len_base[i] {
      return (257 + i, len_extra[i], length - len_base[i])
    }
  }
  (257, 0, 0)
}

fn encode_dist(dist : Int) -> (Int, Int, Int) {
  for i = 29; i >= 0; i = i - 1 {
    if dist >= dist_base[i] {
      return (i, dist_extra[i], dist - dist_base[i])
    }
  }
  (0, 0, 0)
}

pub fn lz77_tokenize(data : Array[Int]) -> Array[DeflateToken] {
  let n = data.length()
  let tokens : Array[DeflateToken] = Array(capacity=n / 2 + 16)
  let hash_bits = 12
  let hash_size = 1 << hash_bits
  let hash_mask = hash_size - 1
  let head = Array::make(hash_size, -1)
  let prev = Array::make(n, -1)
  let max_chain = 24
  let max_dist = 32768

  let mut i = 0
  while i < n {
    let mut best_len = 0
    let mut best_dist = 0
    if i + 2 < n {
      let h = ((data[i] << 8) ^ (data[i + 1] << 4) ^ data[i + 2]) & hash_mask
      let mut cur = head[h]
      prev[i] = cur
      head[h] = i
      let mut steps = 0
      while cur >= 0 && steps < max_chain {
        let dist = i - cur
        if dist > max_dist {
          break
        }
        if best_len == 0 || (i + best_len < n && data[cur + best_len] == data[i + best_len]) {
          let mut m = 0
          let limit = if n - i < 258 { n - i } else { 258 }
          while m < limit && data[cur + m] == data[i + m] {
            m = m + 1
          }
          if m >= 3 && m > best_len {
            best_len = m
            best_dist = dist
            if m == 258 {
              break
            }
          }
        }
        cur = prev[cur]
        steps = steps + 1
      }
    }

    if best_len >= 3 {
      let (ll, leb, lev) = encode_length(best_len)
      let (ds, deb, dev) = encode_dist(best_dist)
      tokens.push({
        litlen: ll,
        len_ebits: leb,
        len_eval: lev,
        dist_sym: ds,
        dist_ebits: deb,
        dist_eval: dev,
      })
      // Insert skipped positions into hash chain
      let end = i + best_len
      i = i + 1
      while i < end {
        if i + 2 < n {
          let h2 = ((data[i] << 8) ^ (data[i + 1] << 4) ^ data[i + 2]) & hash_mask
          prev[i] = head[h2]
          head[h2] = i
        }
        i = i + 1
      }
    } else {
      tokens.push({
        litlen: data[i],
        len_ebits: 0,
        len_eval: 0,
        dist_sym: 0,
        dist_ebits: 0,
        dist_eval: 0,
      })
      i = i + 1
    }
  }
  tokens
}
