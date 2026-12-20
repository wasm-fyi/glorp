// Ported from glorp’s V implementation. The reference model is in reference.py.
private var left = InlineArray<112, Int>(repeating: 0)
private var top = InlineArray<112, Int>(repeating: 0)
private var wide = InlineArray<112, Int>(repeating: 0)
private var high = InlineArray<112, Int>(repeating: 0)
private var score = InlineArray<112, Int>(repeating: 0)



private func overlapBlock(_ winner: Int, _ first: Int) -> SIMDMask<SIMD4<Int32>> {
    let x = SIMD4(Int32(left[first]), Int32(left[first+1]),
        Int32(left[first+2]), Int32(left[first+3]))
    let y = SIMD4(Int32(top[first]), Int32(top[first+1]),
        Int32(top[first+2]), Int32(top[first+3]))
    let width = SIMD4(Int32(wide[first]), Int32(wide[first+1]),
        Int32(wide[first+2]), Int32(wide[first+3]))
    let height = SIMD4(Int32(high[first]), Int32(high[first+1]),
        Int32(high[first+2]), Int32(high[first+3]))
    let selectedX = SIMD4<Int32>(repeating: Int32(left[winner]))
    let selectedY = SIMD4<Int32>(repeating: Int32(top[winner]))
    let selectedRight = selectedX &+ SIMD4(repeating: Int32(wide[winner]))
    let selectedBottom = selectedY &+ SIMD4(repeating: Int32(high[winner]))
    let right = x &+ width
    let bottom = y &+ height
    let lowerX = x.replacing(with: selectedX, where: x .< selectedX)
    let lowerY = y.replacing(with: selectedY, where: y .< selectedY)
    let upperX = right.replacing(with: selectedRight, where: right .> selectedRight)
    let upperY = bottom.replacing(with: selectedBottom, where: bottom .> selectedBottom)
    let positive = (upperX .> lowerX) .& (upperY .> lowerY)
    let shared = (upperX &- lowerX) &* (upperY &- lowerY)
    let union = SIMD4(repeating: Int32(wide[winner] * high[winner])) &+ width &* height &- shared
    return positive .& ((shared &* SIMD4(repeating: 5)) .> (union &* SIMD4(repeating: 2)))
}

@_cdecl("benchmark")
public func benchmark() -> Int {
    var digest = 17
    for frame in (0)..<(157) {
        for candidate in (0)..<(112) {
            let cluster = candidate % 13
            left[candidate] = (cluster * 71 + frame * 17) % 190 + candidate / 13 * 2
            top[candidate] = (cluster * 29 + frame * 41) % 128 + candidate / 13 * 3
            wide[candidate] = 17 + (candidate * 11 + frame * 7) % 33
            high[candidate] = 15 + (candidate * 13 + frame * 17) % 34
            score[candidate] = 1 + (candidate * 29 + frame * 31 + candidate / 11 * 19) % 1000
        }
        for _ in (0)..<(112) {
            var winner = -1
            var best = 0
            for candidate in (0)..<(112) {
                if score[candidate] > best {
                    best = score[candidate]
                    winner = candidate
                }
            }
            if winner < 0 {
                break
            }
            digest = (digest * 31 + 3 * winner + 7 * best) % 16777213
            score[winner] = 0
            for first in stride(from: 0, to: 112, by: 4) {
                let overlaps = overlapBlock(winner, first)
                for lane in 0..<4 where overlaps[lane] {
                    score[first + lane] = 0
                }
            }
        }
    }
    return digest
}
