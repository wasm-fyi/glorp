// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Build-side chaining and grouped fact/dimension aggregation with duplicate keys.
const heads = new Int32Array(new ArrayBuffer(4 * 1024), 0, 1024)
const links = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const sku = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const price = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const totals = new Int32Array(new ArrayBuffer(4 * 96), 0, 96)
const counts = new Int32Array(new ArrayBuffer(4 * 96), 0, 96)

function __workloadChecksum() {
  let digest = 17
  let week = 0
  while (week < 18) {
    let i = 0
    while (i < 1024) {
      heads[i] = -1
      i = i + 1
    }
    i = 0
    while (i < 96) {
      totals[i] = 0
      counts[i] = 0
      i = i + 1
    }
    i = 0
    while (i < 3072) {
      let key = (i * 853 + (Math.trunc(i/9)) * 149 + week * 67) % 2707
      let slot = (key * 677) % 1024
      sku[i] = key
      price[i] = (i * 557 + week * 17) % 1909 + 1
      links[i] = heads[slot]
      heads[slot] = i
      i = i + 1
    }
    i = 0
    while (i < 8192) {
      let key = (i * 619 + (Math.trunc(i/21)) * 411 + week * 107) % 3019
      let quantity = ((i * 17) % 23) + 1
      let record = heads[(key * 677) % 1024]
      let region = (Math.trunc(i/63)) % 12
      while (record >= 0) {
        if (sku[record] == key) {
          let group = region * 8 + (record * 11 + week) % 8
          totals[group] = totals[group] + price[record] * quantity
          counts[group] = counts[group] + 1
        }
        record = links[record]
      }
      i = i + 1
    }
    i = 0
    while (i < 96) {
      digest = mix(digest, totals[i])
      digest = mix(digest, counts[i])
      i = i + 1
    }
    week = week + 1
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
