package main

word_width: [384]i32
break_fee: [384]i32
plan_cost: [385]i32
line_stop: [384]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Lays out variable-width paragraphs using cubic raggedness, break penalties and line reconstruction.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  document: i32 = 0
  for (document < 40) {
    words: i32 = 300 + (document * 47) % 85
    margin: i32 = 92 + document % 41
    pos: i32 = 0
    for (pos < words) {
      word_width[pos] = 2 + (pos * 13 + document * 7 + (pos / 11) * 19) % 19
      break_fee[pos] = (pos * 19 + document * 17) % 79
      pos = pos + 1
    }
    plan_cost[words] = 0
    pos = words
    for (pos > 0) {
      pos = pos - 1
      width: i32 = 0
      best: i32 = 100000000
      best_end: i32 = pos + 1
      next_pos: i32 = pos
      for (next_pos < words && width <= margin) {
        width = width + word_width[next_pos]
        if (width <= margin) {
          remaining: i32 = margin - width
          fee: i32 = plan_cost[next_pos + 1]
          if (next_pos + 1 < words) {
            fee = fee + remaining * remaining * remaining + break_fee[next_pos]
          }
          if (fee < best) {
            best = fee
            best_end = next_pos + 1
          }
        }
        width = width + 2
        next_pos = next_pos + 1
      }
      plan_cost[pos] = best
      line_stop[pos] = best_end
    }
    digest = mix(digest, plan_cost[0])
    pos = 0
    for (pos < words) {
      next_pos: i32 = line_stop[pos]
      digest = mix(digest, next_pos - pos)
      pos = next_pos
    }
    document = document + 1
  }
  return digest
}
