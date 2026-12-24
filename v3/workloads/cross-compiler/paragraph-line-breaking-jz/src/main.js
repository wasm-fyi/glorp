function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Lays out variable-width paragraphs using cubic raggedness, break penalties and line reconstruction.
const word_width = new Int32Array(new ArrayBuffer(4 * 384), 0, 384)
const break_fee = new Int32Array(new ArrayBuffer(4 * 384), 0, 384)
const plan_cost = new Int32Array(new ArrayBuffer(4 * 385), 0, 385)
const line_stop = new Int32Array(new ArrayBuffer(4 * 384), 0, 384)

function __workloadChecksum() {
  let digest = 17
  let document = 0
  while (document < 40) {
    let words = 300 + (document * 47) % 85
    let margin = 92 + document % 41
    let pos = 0
    while (pos < words) {
      word_width[pos] = 2 + (pos * 13 + document * 7 + quot(pos, 11) * 19) % 19
      break_fee[pos] = (pos * 19 + document * 17) % 79
      pos = pos + 1
    }
    plan_cost[words] = 0
    pos = words
    while (pos > 0) {
      pos = pos - 1
      let width = 0
      let best = 100000000
      let best_end = pos + 1
      let next_pos = pos
      while (next_pos < words && width <= margin) {
        width = width + word_width[next_pos]
        if (width <= margin) {
          let remaining = margin - width
          let fee = plan_cost[next_pos + 1]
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
    while (pos < words) {
      let next_pos = line_stop[pos]
      digest = mix(digest, next_pos - pos)
      pos = next_pos
    }
    document = document + 1
  }
  return digest
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
