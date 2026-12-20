@_extern(c, "glorp_heap_reset")
private func resetFFTAllocator()

@_extern(c, "make_plan")
private func makePlan(_ inverse: Int32) -> UnsafeMutableRawPointer?

@_extern(c, "apply_plan")
private func applyPlan(_ plan: UnsafeMutableRawPointer, _ input: UnsafeRawPointer, _ output: UnsafeMutableRawPointer)

private typealias ComplexBuffer = InlineArray<1024, Float>
private var signal = InlineArray<512, Float>(repeating: 0)
private var source = ComplexBuffer(repeating: 0)
private var recorded = ComplexBuffer(repeating: 0)
private var spectrumA = ComplexBuffer(repeating: 0)
private var spectrumB = ComplexBuffer(repeating: 0)
private var correlation = ComplexBuffer(repeating: 0)

private func transform(_ plan: UnsafeMutableRawPointer, _ input: inout ComplexBuffer, _ output: inout ComplexBuffer) {
    withUnsafePointer(to: &input) { source in
        withUnsafeMutablePointer(to: &output) { destination in
            applyPlan(plan, UnsafeRawPointer(source), UnsafeMutableRawPointer(destination))
        }
    }
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    resetFFTAllocator()
    guard let forward = makePlan(0), let inverse = makePlan(1) else { return -1 }
    var digest = 17
    for frame in 0..<96 {
        var seed = UInt32(374761393 + 3701 * frame)
        let direct = 9 + 67 * frame % 191
        let echo = direct + 9 + (frame * 13) % 71
        for i in 0..<512 {
            seed = seed &* 1664525 &+ 1013904223
            signal[i] = Float(Int(seed >> 25) - 64)
        }
        for i in 0..<512 {
            source[2*i] = signal[i]
            source[2*i+1] = 0
            recorded[2*i] = 5 * signal[(i-direct+512) % 512] + signal[(i-echo+512) % 512]
            recorded[2*i+1] = 0
        }
        transform(forward, &source, &spectrumA)
        transform(forward, &recorded, &spectrumB)
        // The cross-spectrum multiplies the recording by the conjugate of
        // the source. Inverting the result exposes the strongest lag.
        for i in stride(from: 0, to: 1024, by: 8) {
            let ar = SIMD4(spectrumA[i], spectrumA[i+2], spectrumA[i+4], spectrumA[i+6])
            let ai = SIMD4(spectrumA[i+1], spectrumA[i+3], spectrumA[i+5], spectrumA[i+7])
            let br = SIMD4(spectrumB[i], spectrumB[i+2], spectrumB[i+4], spectrumB[i+6])
            let bi = SIMD4(spectrumB[i+1], spectrumB[i+3], spectrumB[i+5], spectrumB[i+7])
            let real = ar * br + ai * bi
            let imag = ar * bi - ai * br
            for bin in 0..<4 {
                source[i+2*bin] = real[bin]
                source[i+2*bin+1] = imag[bin]
            }
        }
        transform(inverse, &source, &correlation)
        var delay = 0
        for lag in 1..<256 where correlation[2*lag] > correlation[2*delay] {
            delay = lag
        }
        digest = (digest * 31 + delay) % 16777213
    }
    return Int32(digest)
}
