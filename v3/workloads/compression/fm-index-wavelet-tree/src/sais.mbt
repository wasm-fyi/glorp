// O(n log n) Prefix-Doubling Suffix Array + BWT builder

pub fn build_suffix_array(text : Array[Int]) -> Array[Int] {
  let n = text.length()
  if n == 0 {
    return []
  }
  if n == 1 {
    return [0]
  }
  let sa = Array::make(n, 0)
  let mut rk = Array::make(n, 0)
  let mut tmp = Array::make(n, 0)
  let sa2 = Array::make(n, 0)

  let mut alpha = 256
  for i = 0; i < n; i = i + 1 {
    rk[i] = text[i]
    sa[i] = i
    if text[i] + 1 > alpha {
      alpha = text[i] + 1
    }
  }
  let cnt_size = if alpha > n { alpha } else { n }
  let cnt = Array::make(cnt_size, 0)

  // Initial radix pass on 1st character
  for i = 0; i < alpha; i = i + 1 {
    cnt[i] = 0
  }
  for i = 0; i < n; i = i + 1 {
    cnt[rk[i]] = cnt[rk[i]] + 1
  }
  for i = 1; i < alpha; i = i + 1 {
    cnt[i] = cnt[i] + cnt[i - 1]
  }
  for i = n - 1; i >= 0; i = i - 1 {
    let c = rk[i]
    cnt[c] = cnt[c] - 1
    sa[cnt[c]] = i
  }

  let mut k = 1
  let mut classes = alpha
  while k < n {
    let mut p = 0
    for i = n - k; i < n; i = i + 1 {
      sa2[p] = i
      p = p + 1
    }
    for i = 0; i < n; i = i + 1 {
      if sa[i] >= k {
        sa2[p] = sa[i] - k
        p = p + 1
      }
    }

    for i = 0; i < classes; i = i + 1 {
      cnt[i] = 0
    }
    for i = 0; i < n; i = i + 1 {
      let c = rk[sa2[i]]
      cnt[c] = cnt[c] + 1
    }
    for i = 1; i < classes; i = i + 1 {
      cnt[i] = cnt[i] + cnt[i - 1]
    }
    for i = n - 1; i >= 0; i = i - 1 {
      let idx = sa2[i]
      let c = rk[idx]
      cnt[c] = cnt[c] - 1
      sa[cnt[c]] = idx
    }

    tmp[sa[0]] = 0
    let mut num_cls = 1
    for i = 1; i < n; i = i + 1 {
      let cur = sa[i]
      let prev = sa[i - 1]
      let cur_second = if cur + k < n { rk[cur + k] } else { -1 }
      let prev_second = if prev + k < n { rk[prev + k] } else { -1 }
      if rk[cur] != rk[prev] || cur_second != prev_second {
        num_cls = num_cls + 1
      }
      tmp[cur] = num_cls - 1
    }
    let old_rk = rk
    rk = tmp
    tmp = old_rk
    classes = num_cls
    if classes == n {
      break
    }
    k = k * 2
  }
  sa
}

pub fn build_bwt(text : Array[Int], sa : Array[Int]) -> Array[Int] {
  let n = text.length()
  let bwt = Array::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    let pos = sa[i]
    bwt[i] = if pos == 0 { text[n - 1] } else { text[pos - 1] }
  }
  bwt
}
