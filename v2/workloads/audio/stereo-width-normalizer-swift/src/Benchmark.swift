// Mix a stereo recording in mid/side space, with a shared gain envelope.
// Width drops on overlapping transients to preserve headroom across both channels.
private let blockCount = 384
private let takeCount = 19
private var left = InlineArray<1536, Int32>(repeating: 0)
private var right = InlineArray<1536, Int32>(repeating: 0)

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    var digest: Int32 = 17
    for take in 0..<takeCount {
        for i in 0..<1536 {
            let pulse = (i + take * 19) % 47 < 5 ? 7800 : 0
            let center = ((i * 57 + take * 37 + (i / 19) * 61) % 893 - 446) * 17
            let stereo = ((i * 31 + take * 73) % 257 - 128) * 19
            left[i] = Int32(center + stereo + pulse)
            right[i] = Int32(center - stereo + pulse / 2)
        }

        var gain: Int32 = 1024
        for block in 0..<blockCount {
            let i = 4 * block
            let l = SIMD4(left[i], left[i + 1], left[i + 2], left[i + 3])
            let r = SIMD4(right[i], right[i + 1], right[i + 2], right[i + 3])
            let mid = l &+ r
            let side = l &- r
            var peak: Int32 = 1
            for lane in 0..<4 {
                peak = max(peak, abs(mid[lane]) + abs(side[lane]))
            }
            let target = min(1024, 22_400_000 / peak)
            gain = target < gain ? (3 * target + gain) / 4 : (31 * gain + target) / 32
            let width: Int32 = peak > 20_000 ? 672 : 1112
            let scaledMid = mid &* SIMD4(repeating: gain)
            let scaledSide = side &* SIMD4(repeating: width)
            let outputLeft = scaledMid &+ scaledSide
            let outputRight = scaledMid &- scaledSide
            for lane in 0..<4 {
                let luma = outputLeft[lane] / 2048 + 16_384
                let ruma = outputRight[lane] / 2048 + 16_384
                digest = (digest * 31 + 3 * luma + 7 * ruma + gain) % 16_777_213
            }
        }
    }
    return digest
}
