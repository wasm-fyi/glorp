function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Detects heavy-selling catalog items with a bounded Misra-Gries candidate set and an exact reconciliation pass.
const keys = new Int32Array(new ArrayBuffer(4 * 15), 0, 15)
const scores = new Int32Array(new ArrayBuffer(4 * 15), 0, 15)
const exact = new Int32Array(new ArrayBuffer(4 * 15), 0, 15)
const orders = new Int32Array(new ArrayBuffer(4 * 19200), 0, 19200)

function __workloadChecksum() {
  let digest = 17
  let market = 0
  while (market < 24) {
    let slot = 0
    while (slot < 15) {
      keys[slot] = 0
      scores[slot] = 0
      exact[slot] = 0
      slot = slot + 1
    }
    let order = 0
    while (order < 19200) {
      let sku = (order * 83 + quot(order, 91) * 31 + market * 37) % 8192
      let channel = (order * 31 + quot(order, 41) * 9 + market * 11) % 89
      if (channel < 35) {
        sku = (market * 11 + channel % 3 * 79) % 8192
      } else if (channel < 51) {
        sku = (market * 13 + channel % 5 * 7) % 8192
      }
      orders[order] = sku
      let vacancy = 15
      let match_slot = 15
      slot = 0
      while (slot < 15) {
        if (scores[slot] == 0 && vacancy == 15) {
          vacancy = slot
        }
        if (scores[slot] > 0 && keys[slot] == sku) {
          match_slot = slot
        }
        slot = slot + 1
      }
      if (match_slot < 15) {
        scores[match_slot] = scores[match_slot] + 1
      } else if (vacancy < 15) {
        scores[vacancy] = 1
        keys[vacancy] = sku
      } else {
        slot = 0
        while (slot < 15) {
          scores[slot] = scores[slot] - 1
          slot = slot + 1
        }
      }
      order = order + 1
    }
    order = 0
    while (order < 19200) {
      slot = 0
      while (slot < 15) {
        if (scores[slot] > 0 && keys[slot] == orders[order]) {
          exact[slot] = exact[slot] + 1
        }
        slot = slot + 1
      }
      order = order + 1
    }
    let cutoff = 0
    let emitted = 1
    while (emitted > 0) {
      let winner = 8192
      let count = 0
      slot = 0
      while (slot < 15) {
        if (exact[slot] > 1200 && keys[slot] >= cutoff && keys[slot] < winner) {
          winner = keys[slot]
          count = exact[slot]
        }
        slot = slot + 1
      }
      if (winner < 8192) {
        digest = mix(digest, winner)
        digest = mix(digest, count)
        cutoff = winner + 1
      } else {
        emitted = 0
      }
    }
    digest = mix(digest, market)
    market = market + 1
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
