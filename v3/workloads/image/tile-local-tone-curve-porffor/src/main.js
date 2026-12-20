// Applies contrast-limited local histogram equalization to tiled, unevenly lit scans.
const raster = new Int32Array(new ArrayBuffer(16384), 0, 4096)
const counts = new Int32Array(new ArrayBuffer(1024), 0, 256)
const curves = new Int32Array(new ArrayBuffer(16384), 0, 4096)

function fold(digest, value) {
  return (digest * 31 + value) % 16777213
}

export function compilerChecksum() {
  let digest = 17
  for (let frame = 0; frame < 28; frame++) {
    for (let row = 0; row < 64; row++) {
      for (let col = 0; col < 64; col++) {
        const noise = (19 * col * row + 71 * frame) % 29
        const shadow = (Math.trunc(col / 11) * Math.trunc(row / 9) * 17 + 23 * frame) % 89
        raster[64 * row + col] = (111 + 3 * col + 7 * row - shadow + noise) % 256
      }
    }
    for (let tile = 0; tile < 16; tile++) {
      for (let level = 0; level < 256; level++) counts[level] = 0
      const startRow = 16 * Math.trunc(tile / 4)
      const startCol = 16 * (tile % 4)
      for (let row = 0; row < 16; row++) {
        for (let col = 0; col < 16; col++) {
          const level = raster[64 * (startRow + row) + startCol + col]
          counts[level] = counts[level] + 1
        }
      }
      let overflow = 0
      const limit = 2 + (tile + frame) % 5
      for (let level = 0; level < 256; level++) {
        if (counts[level] > limit) {
          overflow = overflow + counts[level] - limit
          counts[level] = limit
        }
      }
      let cumulative = 0
      for (let level = 0; level < 256; level++) {
        cumulative = cumulative + counts[level]
        if (level < overflow) cumulative = cumulative + 1
        curves[256 * tile + level] = Math.trunc(cumulative * 255 / 256)
      }
    }
    for (let row = 0; row < 64; row++) {
      for (let col = 0; col < 64; col++) {
        const level = raster[64 * row + col]
        const x = Math.trunc(col / 16)
        const y = Math.trunc(row / 16)
        const nextX = x < 3 ? x + 1 : 3
        const nextY = y < 3 ? y + 1 : 3
        const dx = col % 16
        const dy = row % 16
        const top = (16 - dx) * curves[(4 * y + x) * 256 + level]
          + dx * curves[(4 * y + nextX) * 256 + level]
        const bottom = (16 - dx) * curves[(4 * nextY + x) * 256 + level]
          + dx * curves[(4 * nextY + nextX) * 256 + level]
        digest = fold(digest, Math.trunc(((16 - dy) * top + dy * bottom + 128) / 256))
      }
    }
  }
  return digest
}
