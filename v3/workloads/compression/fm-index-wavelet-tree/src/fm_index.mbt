// Ferragina-Manzini FM-Index supporting backward-search count, sampled-SA locate, and inverse-LF extract

pub struct FMIndex {
  n : Int
  c_table : Array[Int] // C[c] = number of text symbols strictly < c
  sa_step : Int
  sa_samples : Array[Int] // sampled SA entries at BWT positions where SA[i] % sa_step == 0, else -1
  isa_samples : Array[Int] // BWT index for text positions k * sa_step
  wt : WTNode
}

pub fn FMIndex::build(tbl : RRRTable, text : Array[Int], sa_step : Int) -> FMIndex {
  let n = text.length()
  let sa = build_suffix_array(text)
  let bwt = build_bwt(text, sa)

  let mut max_sym = 0
  let counts = Array::make(256, 0)
  for i = 0; i < n; i = i + 1 {
    let c = text[i]
    counts[c] = counts[c] + 1
    if c > max_sym {
      max_sym = c
    }
  }

  let c_table = Array::make(256, 0)
  let mut acc = 0
  for c = 0; c < 256; c = c + 1 {
    c_table[c] = acc
    acc = acc + counts[c]
  }

  let sa_samples = Array::make(n, -1)
  let num_isa = (n + sa_step - 1) / sa_step
  let isa_samples = Array::make(num_isa, 0)
  for i = 0; i < n; i = i + 1 {
    let pos = sa[i]
    if pos % sa_step == 0 {
      sa_samples[i] = pos
      isa_samples[pos / sa_step] = i
    }
  }

  let wt = wt_build(tbl, bwt, 0, max_sym)
  { n, c_table, sa_step, sa_samples, isa_samples, wt }
}

/// Backward-search returning [sp, ep) interval in SA
pub fn FMIndex::search_range(self : FMIndex, pat : Array[Int]) -> (Int, Int) {
  let mut sp = 0
  let mut ep = self.n
  for i = pat.length() - 1; i >= 0; i = i - 1 {
    let c = pat[i]
    if c < 0 || c >= 256 {
      return (0, 0)
    }
    let base = self.c_table[c]
    sp = base + wt_rank(self.wt, c, sp)
    ep = base + wt_rank(self.wt, c, ep)
    if sp >= ep {
      return (0, 0)
    }
  }
  (sp, ep)
}

pub fn FMIndex::count(self : FMIndex, pat : Array[Int]) -> Int {
  let (sp, ep) = self.search_range(pat)
  ep - sp
}

fn lf_step(self : FMIndex, idx : Int) -> Int {
  let c = wt_access(self.wt, idx)
  self.c_table[c] + wt_rank(self.wt, c, idx)
}

/// Locate all exact occurrences of `pat` via LF-walking to sampled SA positions
pub fn FMIndex::locate(self : FMIndex, pat : Array[Int]) -> Array[Int] {
  let (sp, ep) = self.search_range(pat)
  let out : Array[Int] = Array(capacity=ep - sp)
  for row = sp; row < ep; row = row + 1 {
    let mut cur = row
    let mut steps = 0
    while self.sa_samples[cur] < 0 {
      cur = lf_step(self, cur)
      steps = steps + 1
    }
    out.push((self.sa_samples[cur] + steps) % self.n)
  }
  out.sort()
  out
}

/// Extract text[start .. start + len) purely from FM-Index using sampled ISA + LF-walk
pub fn FMIndex::extract(self : FMIndex, start : Int, len : Int) -> Array[Int] {
  if len <= 0 || start < 0 || start + len > self.n {
    return []
  }
  let end_pos = start + len
  let next_sample = ((end_pos + self.sa_step - 1) / self.sa_step) * self.sa_step
  let anchor = if next_sample >= self.n { 0 } else { next_sample }
  let mut cur = self.isa_samples[anchor / self.sa_step]
  let mut cur_text_pos = if anchor == 0 { self.n } else { anchor }

  // Walk backward from cur_text_pos to end_pos
  while cur_text_pos > end_pos {
    let c = wt_access(self.wt, cur)
    cur = self.c_table[c] + wt_rank(self.wt, c, cur)
    cur_text_pos = cur_text_pos - 1
  }

  let out = Array::make(len, 0)
  for k = len - 1; k >= 0; k = k - 1 {
    let c = wt_access(self.wt, cur)
    out[k] = c
    cur = self.c_table[c] + wt_rank(self.wt, c, cur)
  }
  out
}
