function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Builds an item co-occurrence index for basket data and selects top related items for each stocked product.
const cooccurrence = new Int32Array(new ArrayBuffer(4 * 16384), 0, 16384)
const basket = new Int32Array(new ArrayBuffer(4 * 12), 0, 12)
const priority = new Int32Array(new ArrayBuffer(4 * 128), 0, 128)

function __workloadChecksum() {
  let digest = 17
  let period = 0
  while (period < 22) {
    let pos = 0
    while (pos < 16384) {
      cooccurrence[pos] = 0
      pos = pos + 1
    }
    let transaction = 0
    while (transaction < 640) {
      let count = 4 + (transaction * 19 + period * 31) % 9
      let item = 0
      while (item < count) {
        let family = (transaction * 71 + quot(transaction, 17) * 13 + period * 41) % 16
        basket[item] = family * 8 + (transaction * (7 + item) + quot(item, 3) * 13 + period * 19) % 8
        if (item % 4 == 0) {
          basket[item] = (transaction * 97 + item * 71 + period * 19) % 128
        }
        item = item + 1
      }
      item = 0
      while (item < count) {
        let first = basket[item]
        let next = item + 1
        while (next < count) {
          let second = basket[next]
          if (first != second) {
            pos = first * 128 + second
            cooccurrence[pos] = cooccurrence[pos] + 1
            pos = second * 128 + first
            cooccurrence[pos] = cooccurrence[pos] + 1
          }
          next = next + 1
        }
        item = item + 1
      }
      transaction = transaction + 1
    }
    let sku = 0
    while (sku < 128) {
      let other = 0
      while (other < 128) {
        priority[other] = cooccurrence[sku * 128 + other]
        other = other + 1
      }
      let index = 0
      while (index < 6) {
        let selected = 0
        other = 1
        while (other < 128) {
          if (priority[other] > priority[selected]) {
            selected = other
          }
          other = other + 1
        }
        digest = mix(digest, selected)
        digest = mix(digest, priority[selected])
        priority[selected] = -1
        index = index + 1
      }
      sku = sku + 1
    }
    period = period + 1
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
