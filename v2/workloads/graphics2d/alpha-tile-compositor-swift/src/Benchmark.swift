// Ported from glorp’s V implementation. The reference model is in reference.py.
private var tile = InlineArray<1536, Int>(repeating: 0)



@_cdecl("benchmark")
public func benchmark() -> Int {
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
                var x = max(0, left)
                let right = min(48, left + width)
                // Four adjacent pixels share the layer but have separate alpha and luma.
                while x + 4 <= right {
                    let distance = (x - left) * 11 + (y - top) * 29
                    let pixel = y * 48 + x
                    let alpha = SIMD4<Int32>(
                        Int32(48 + (distance + layer * 19) % 172),
                        Int32(48 + (distance + 11 + layer * 19) % 172),
                        Int32(48 + (distance + 22 + layer * 19) % 172),
                        Int32(48 + (distance + 33 + layer * 19) % 172))
                    let firstLuma = layer * 41 + distance * 3
                    let luma = SIMD4<Int32>(
                        Int32(61 + firstLuma % 195), Int32(61 + (firstLuma + 33) % 195),
                        Int32(61 + (firstLuma + 66) % 195), Int32(61 + (firstLuma + 99) % 195))
                    let background = SIMD4<Int32>(
                        Int32(tile[pixel]), Int32(tile[pixel + 1]),
                        Int32(tile[pixel + 2]), Int32(tile[pixel + 3]))
                    let weighted = alpha &* luma &+ (SIMD4(repeating: 255) &- alpha) &* background
                    for lane in 0..<4 {
                        tile[pixel + lane] = (Int(weighted[lane]) + 127) / 255
                    }
                    x += 4
                }
                while x < right {
                    let distance = (x - left) * 11 + (y - top) * 29
                    let alpha = 48 + (distance + layer * 19) % 172
                    let luma = 61 + (layer * 41 + distance * 3) % 195
                    let pixel = y * 48 + x
                    tile[pixel] = (alpha * luma + (255 - alpha) * tile[pixel] + 127) / 255
                    x += 1
                }
            }
        }
        for sample in (0)..<(1536) {
            digest = (digest * 31 + tile[sample] + sample % 67) % 16777213
        }
    }
    return digest
}
