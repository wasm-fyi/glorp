// Build nullable dictionary columns and scan them through word-at-a-time predicate masks.
const validity = new Int32Array(new ArrayBuffer(4096), 0, 1024)
const highPriority = new Int32Array(new ArrayBuffer(4096), 0, 1024)
const retained = new Int32Array(new ArrayBuffer(4096), 0, 1024)
const families = new Int32Array(new ArrayBuffer(65536), 0, 16384)
const amounts = new Int32Array(new ArrayBuffer(65536), 0, 16384)
const totals = new Int32Array(new ArrayBuffer(128), 0, 32)

function fold(sum, value) {
  return (sum * 31 + value) % 16777213
}

export function compilerChecksum() {
  let checksum = 17
  for (let page = 0; page < 36; page++) {
    for (let word = 0; word < 1024; word++) {
      let present = 0
      let urgent = 0
      let keep = 0
      for (let bit = 0; bit < 16; bit++) {
        const row = word * 16 + bit
        const family = (row * 97 + Math.trunc(row / 29) * 13 + page * 71) % 32
        const value = (row * 137 + Math.trunc(row / 11) * 83 + page * 41) % 1543
        const tagged = (row * 41 + Math.trunc(row / 31) * 13 + page * 19) % 97
        families[row] = family
        amounts[row] = value
        if (tagged >= 11) present |= 1 << bit
        if ((value % 47) + tagged > 72) urgent |= 1 << bit
        if (family % 7 !== 2 && tagged < 90) keep |= 1 << bit
      }
      validity[word] = present
      highPriority[word] = urgent
      retained[word] = keep
    }

    for (let family = 0; family < 32; family++) totals[family] = 0
    let accepted = 0
    for (let word = 0; word < 1024; word++) {
      let hits = validity[word] & highPriority[word] & retained[word]
      while (hits !== 0) {
        const low = hits & -hits
        const bit = 31 - Math.clz32(low)
        const row = word * 16 + bit
        const family = families[row]
        totals[family] += amounts[row]
        hits = hits & (hits - 1)
        accepted++
      }
    }
    checksum = fold(checksum, accepted)
    for (let family = 0; family < 32; family++) checksum = fold(checksum, totals[family])
  }
  return checksum
}
