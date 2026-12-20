// Area-reduce RGBA art into thumbnails. Premultiplication prevents transparent
// border colors from bleeding into the visible image during filtering.
private let width = 60
private let height = 48
private var image = InlineArray<2880, SIMD4<Int32>>(repeating: .zero)

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    var digest: Int32 = 17
    for asset in 0..<31 {
        for y in 0..<height {
            for x in 0..<width {
                let diagonal = x * 2 - y + asset % 13
                let contour = 2 * (x - 23) * (x - 23) + (y - 19) * (y - 19)
                let alpha = diagonal < 0 || contour > 1260 ? 0 : (x * 61 + y * 17 + asset * 13) % 255 + 1
                image[y * width + x] = SIMD4(
                    Int32((x * 17 + y * 3 + asset * 5) % 256),
                    Int32((x * 7 + y * 29 + asset * 31) % 256),
                    Int32((x * 11 + y * 53 + asset * 19) % 256),
                    Int32(alpha))
            }
        }
        for y in stride(from: 0, to: height, by: 3) {
            for x in stride(from: 0, to: width, by: 3) {
                var premultiplied = SIMD4<Int32>.zero
                for dy in 0..<3 {
                    for dx in 0..<3 {
                        let pixel = image[(y + dy) * width + x + dx]
                        let weight = SIMD4(pixel.w, pixel.w, pixel.w, 1)
                        premultiplied = premultiplied &+ pixel &* weight
                    }
                }
                let sum = premultiplied.w
                var packed: Int32 = 0
                if sum > 0 {
                    let bias = sum / 2
                    let r = (premultiplied.x + bias) / sum
                    let g = (premultiplied.y + bias) / sum
                    let b = (premultiplied.z + bias) / sum
                    packed = 31 * r + 17 * g + 7 * b + (sum + 4) / 9
                }
                digest = (digest * 31 + packed + Int32(x + y * width)) % 16_777_213
            }
        }
    }
    return digest
}
