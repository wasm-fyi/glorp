// Ported from glorp’s V implementation. The reference model is in reference.py.
private var tile = InlineArray<1536, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for view in (0)..<(37) {
        for pixel in (0)..<(1536) {
            tile[pixel] = 19 + (pixel % 48 * 3 + pixel / 48 * 11 + view) % 43
        }
        for layer in (0)..<(6) {
            let left = (view * 13 + layer * 5) % 44 - 7
            let top = (view * 5 + layer * 11) % 36 - 9
            let width = 10 + (view + layer * 9) % 21
            let height = 8 + (view * 7 + layer * 3) % 18
            for y in (0)..<(32) {
                if y < top || y >= top + height {
                    continue
                }
                for x in (0)..<(48) {
                    if x < left || x >= left + width {
                        continue
                    }
                    let distance = (x - left) * 11 + (y - top) * 29
                    let alpha = 48 + (distance + layer * 19) % 172
                    let luma = 61 + (layer * 41 + distance * 3) % 195
                    let pixel = y * 48 + x
                    tile[pixel] = (alpha * luma + (255 - alpha) * tile[pixel] + 127) / 255
                }
            }
        }
        for sample in (0)..<(1536) {
            digest = (digest * 31 + tile[sample] + sample % 67) % 16777213
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
