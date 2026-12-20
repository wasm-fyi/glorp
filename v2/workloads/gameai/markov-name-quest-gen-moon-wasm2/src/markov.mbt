///|
pub(all) struct Rng {
  mut state : UInt64
}

///|
pub fn Rng::new(seed : UInt64) -> Rng {
  { state: seed }
}

///|
pub fn Rng::next_u64(self : Rng) -> UInt64 {
  self.state += 0x9e3779b97f4a7c15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

///|
pub fn Rng::next_bound(self : Rng, bound : Int) -> Int {
  if bound <= 1 {
    0
  } else {
    (self.next_u64() % bound.to_uint64()).to_int()
  }
}

///|
pub(all) struct TransitionBucket {
  chars : Array[Int]
  counts : Array[Int]
  mut total : Int
}

///|
fn TransitionBucket::new() -> TransitionBucket {
  { chars: [], counts: [], total: 0 }
}

///|
fn TransitionBucket::add(self : TransitionBucket, ch : Int) -> Unit {
  self.total += 1
  for i = 0; i < self.chars.length(); i = i + 1 {
    if self.chars[i] == ch {
      self.counts[i] += 1
      return
    }
  }
  self.chars.push(ch)
  self.counts.push(1)
}

///|
fn TransitionBucket::sample(self : TransitionBucket, rng : Rng) -> Int {
  let target = rng.next_bound(self.total)
  let mut acc = 0
  for i = 0; i < self.chars.length(); i = i + 1 {
    acc += self.counts[i]
    if target < acc {
      return self.chars[i]
    }
  }
  self.chars[self.chars.length() - 1]
}

///|
pub(all) struct MarkovChain3 {
  trigrams : @hashmap.HashMap[Int, TransitionBucket]
  bigrams : @hashmap.HashMap[Int, TransitionBucket]
  unigrams : @hashmap.HashMap[Int, TransitionBucket]
}

///|
fn pack3(a : Int, b : Int, c : Int) -> Int {
  ((a & 0xff) << 16) | ((b & 0xff) << 8) | (c & 0xff)
}

///|
fn pack2(a : Int, b : Int) -> Int {
  ((a & 0xff) << 8) | (b & 0xff)
}

///|
pub fn MarkovChain3::train(corpus : Array[String]) -> MarkovChain3 {
  let trigrams : @hashmap.HashMap[Int, TransitionBucket] = @hashmap.HashMap(
    [],
    capacity=512,
  )
  let bigrams : @hashmap.HashMap[Int, TransitionBucket] = @hashmap.HashMap(
    [],
    capacity=256,
  )
  let unigrams : @hashmap.HashMap[Int, TransitionBucket] = @hashmap.HashMap(
    [],
    capacity=64,
  )

  let rec = fn(
    tbl : @hashmap.HashMap[Int, TransitionBucket],
    key : Int,
    ch : Int,
  ) {
    match tbl.get(key) {
      Some(b) => b.add(ch)
      None => {
        let b = TransitionBucket::new()
        b.add(ch)
        tbl[key] = b
      }
    }
  }

  let start_sym = 94 // '^'
  let end_sym = 36 // '$'

  for idx = 0; idx < corpus.length(); idx = idx + 1 {
    let w = corpus[idx]
    let seq : Array[Int] = [start_sym, start_sym, start_sym]
    for j = 0; j < w.length(); j = j + 1 {
      let mut c = w[j].to_int()
      if c >= 65 && c <= 90 {
        c += 32
      }
      seq.push(c)
    }
    seq.push(end_sym)

    for j = 3; j < seq.length(); j = j + 1 {
      let c0 = seq[j - 3]
      let c1 = seq[j - 2]
      let c2 = seq[j - 1]
      let nxt = seq[j]
      rec(trigrams, pack3(c0, c1, c2), nxt)
      rec(bigrams, pack2(c1, c2), nxt)
      rec(unigrams, c2, nxt)
    }
  }

  { trigrams, bigrams, unigrams }
}

///|
fn is_vowel(c : Int) -> Bool {
  c == 97 || c == 101 || c == 105 || c == 111 || c == 117 || c == 121
}

///|
fn passes_phonotactics(chars : Array[Int]) -> Bool {
  let n = chars.length()
  if n < 4 || n > 11 {
    return false
  }
  let mut vowels = 0
  let mut consec_cons = 0
  let mut consec_vow = 0
  for i = 0; i < n; i = i + 1 {
    let c = chars[i]
    if is_vowel(c) {
      vowels += 1
      consec_vow += 1
      consec_cons = 0
      if consec_vow > 2 {
        return false
      }
    } else {
      consec_cons += 1
      consec_vow = 0
      if consec_cons > 3 {
        return false
      }
    }
    if i >= 2 && chars[i] == chars[i - 1] && chars[i - 1] == chars[i - 2] {
      return false
    }
  }
  vowels >= 2
}

///|
pub fn MarkovChain3::generate(self : MarkovChain3, rng : Rng) -> String {
  let start_sym = 94
  let end_sym = 36
  for _attempt = 0; _attempt < 24; _attempt = _attempt + 1 {
    let out : Array[Int] = []
    let mut c0 = start_sym
    let mut c1 = start_sym
    let mut c2 = start_sym
    for _step = 0; _step < 14; _step = _step + 1 {
      let nxt = match self.trigrams.get(pack3(c0, c1, c2)) {
        Some(b) => b.sample(rng)
        None =>
          match self.bigrams.get(pack2(c1, c2)) {
            Some(b2) => b2.sample(rng)
            None =>
              match self.unigrams.get(c2) {
                Some(b3) => b3.sample(rng)
                None => end_sym
              }
          }
      }
      if nxt == end_sym {
        break
      }
      out.push(nxt)
      c0 = c1
      c1 = c2
      c2 = nxt
    }
    if passes_phonotactics(out) {
      let buf = @buffer.Buffer(capacity=out.length())
      for i = 0; i < out.length(); i = i + 1 {
        let ch = if i == 0 && out[i] >= 97 && out[i] <= 122 {
          out[i] - 32
        } else {
          out[i]
        }
        buf.write_byte(ch.to_byte())
      }
      return buf.to_bytes().to_unchecked_string()
    }
  }
  "Aelindor"
}
