private func disparityBlock(_ first: Int) -> SIMD4<Int32> {
    SIMD4(Int32(disparity[first]), Int32(disparity[first+1]),
        Int32(disparity[first+2]), Int32(disparity[first+3]))
}

private func project(_ distance: Int) -> Int {
    distance == 0 ? 0 : (92160 + distance / 2) / distance
}

// Ported from glorp’s V implementation. The reference model is in reference.py.
private var disparity = InlineArray<1536, Int>(repeating: 0)
private var depth = InlineArray<1536, Int>(repeating: 0)



@_cdecl("benchmark")
public func benchmark() -> Int {
    var digest = 17
    for capture in (0)..<(49) {
        for i in (0)..<(1536) {
            let x = i % 64
            let y = i / 64
            let missing = (x * 13 + y * 17 + capture * 5) % 19 < 2
            disparity[i] = if missing { 0 } else { 16 + (x * 9 + y * 29 + capture * 31) % 71 }
        }
        for row in 0..<24 {
            let start = row * 64
            let leftEdge = disparity[start]
            let rightEdge = disparity[start+63]
            depth[start] = project(leftEdge)
            depth[start+63] = project(rightEdge)
            var x = 1
            while x + 4 <= 63 {
                let i = start + x
                let readings = disparityBlock(i)
                let neighborsLeft = disparityBlock(i-1)
                let neighborsRight = disparityBlock(i+1)
                let gaps = neighborsLeft &- neighborsRight
                let available = (readings .== SIMD4<Int32>.zero)
                    .& (neighborsLeft .> SIMD4<Int32>.zero)
                    .& (neighborsRight .> SIMD4<Int32>.zero)
                    .& (gaps .< SIMD4(repeating: 24))
                    .& (gaps .> SIMD4(repeating: -24))
                let interpolated = (neighborsLeft &+ neighborsRight &+ SIMD4(repeating: 1)) &>> 1
                let filled = readings.replacing(with: interpolated, where: available)
                for lane in 0..<4 {
                    depth[i+lane] = project(Int(filled[lane]))
                }
                x += 4
            }
            while x < 63 {
                let i = start + x
                var distance = disparity[i]
                let a = disparity[i-1]
                let b = disparity[i+1]
                if distance == 0 && a > 0 && b > 0 && abs(a-b) < 24 {
                    distance = (a + b + 1) / 2
                }
                depth[i] = project(distance)
                x += 1
            }
        }
        for i in (0)..<(1536) {
            if depth[i] != 0 {
                let lateral = (i % 64 - 32) * depth[i] / 384
                let dig = depth[i] + lateral + 1
                digest = (digest * 31 + dig) % 16777213
            }
        }
    }
    return digest
}
