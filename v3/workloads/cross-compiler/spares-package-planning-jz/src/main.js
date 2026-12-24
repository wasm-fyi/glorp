function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Finds minimum shipping cost across spare-part package types with stock limits and demand bands.
const optimal = new Int32Array(new ArrayBuffer(4 * 769), 0, 769)
const pending_cost = new Int32Array(new ArrayBuffer(4 * 769), 0, 769)
const picks = new Int32Array(new ArrayBuffer(4 * 3845), 0, 3845)

function __workloadChecksum() {
  let digest = 17
  let center = 0
  while (center < 28) {
    let demand = 0
    while (demand <= 768) {
      optimal[demand] = 999999
      demand = demand + 1
    }
    optimal[0] = 0
    let pack_kind = 0
    while (pack_kind < 5) {
      let units = 11 + (pack_kind * 23 + center * 7) % 43
      let postage = units * (4 + pack_kind) + (center * 31 + pack_kind * 19) % 53
      let stock = 6 + (center * 17 + pack_kind * 23) % 12
      demand = 0
      while (demand <= 768) {
        let count = 0
        let balance = demand
        let best = 999999
        let best_count = 0
        while (balance >= 0 && count <= stock) {
          let proposed = optimal[balance] + count * postage
          if (proposed < best) {
            best = proposed
            best_count = count
          }
          balance = balance - units
          count = count + 1
        }
        pending_cost[demand] = best
        picks[pack_kind * 769 + demand] = best_count
        demand = demand + 1
      }
      demand = 0
      while (demand <= 768) {
        optimal[demand] = pending_cost[demand]
        demand = demand + 1
      }
      pack_kind = pack_kind + 1
    }
    let index = 0
    while (index < 80) {
      demand = 60 + (index * 17 + center * 13) % 654
      let candidate = demand
      let chosen = demand
      let min_cost = 999999
      while (candidate <= demand + 24) {
        let fee = optimal[candidate] + 13 * (candidate - demand)
        if (fee < min_cost) {
          min_cost = fee
          chosen = candidate
        }
        candidate = candidate + 1
      }
      digest = mix(digest, min_cost)
      digest = mix(digest, chosen)
      if (min_cost < 999999) {
        pack_kind = 5
        while (pack_kind > 0) {
          pack_kind = pack_kind - 1
          let count = picks[pack_kind * 769 + chosen]
          digest = mix(digest, count)
          let units = 11 + (pack_kind * 23 + center * 7) % 43
          chosen = chosen - count * units
        }
      }
      index = index + 1
    }
    center = center + 1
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
