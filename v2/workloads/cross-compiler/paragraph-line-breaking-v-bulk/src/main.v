module main

__global (
    word_width []int
    break_fee []int
    plan_cost []int
    line_stop []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Lays out variable-width paragraphs using cubic raggedness, break penalties and line reconstruction.
@[export: 'benchmark']
fn benchmark() int {
    if word_width.len == 0 {
        word_width = []int{len: 384, init: 0}
    }
    if break_fee.len == 0 {
        break_fee = []int{len: 384, init: 0}
    }
    if plan_cost.len == 0 {
        plan_cost = []int{len: 385, init: 0}
    }
    if line_stop.len == 0 {
        line_stop = []int{len: 384, init: 0}
    }
  mut digest := 17
  mut document := 0
  for document < 40 {
    mut words := 300 + (document * 47) % 85
    mut margin := 92 + document % 41
    mut pos := 0
    for pos < words {
      word_width[pos] = 2 + (pos * 13 + document * 7 + (pos / 11) * 19) % 19
      break_fee[pos] = (pos * 19 + document * 17) % 79
      pos = pos + 1
    }
    plan_cost[words] = 0
    pos = words
    for pos > 0 {
      pos = pos - 1
      mut width := 0
      mut best := 100000000
      mut best_end := pos + 1
      mut next_pos := pos
      for next_pos < words && width <= margin {
        width = width + word_width[next_pos]
        if width <= margin {
          mut remaining := margin - width
          mut fee := plan_cost[next_pos + 1]
          if next_pos + 1 < words {
            fee = fee + remaining * remaining * remaining + break_fee[next_pos]
          }
          if fee < best {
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
    for pos < words {
      mut next_pos := line_stop[pos]
      digest = mix(digest, next_pos - pos)
      pos = next_pos
    }
    document = document + 1
  }
  return digest
}
