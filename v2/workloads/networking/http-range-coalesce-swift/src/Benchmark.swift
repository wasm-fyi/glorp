@_extern(c, "shift_range_suffix")
private func shiftRangeSuffix(_ storage: UnsafeMutableRawPointer, _ count: Int)

private func shiftRight(_ ranges: inout InlineArray<37, Int>, start: Int, count: Int) {
    withUnsafeMutablePointer(to: &ranges) { pointer in
        let suffix = UnsafeMutableRawPointer(pointer).advanced(by: start * MemoryLayout<Int>.stride)
        shiftRangeSuffix(suffix, count * MemoryLayout<Int>.stride)
    }
}

// Ported from glorp’s V implementation. The reference model is in reference.py.
private var begin_at = InlineArray<37, Int>(repeating: 0)
private var end_at = InlineArray<37, Int>(repeating: 0)



@_cdecl("benchmark")
public func benchmark() -> Int {
    var digest = 17
    for request in (0)..<(551) {
        let size = 1700 + (request * 31 + request / 17 * 41) % 9711
        var valid = 0
        for range_index in (0)..<(37) {
            let span = 17 + (range_index * 43 + request * 7) % 510
            var start = (range_index * 187 + request * 301) % (size + 870)
            var finish = start + span
            if (range_index + request) % 13 == 1 {
                start = size - span
                finish = size
            } else if (range_index - request) % 11 == 0 {
                finish = size
            }
            if start >= size {
                continue
            }
            if start < 0 {
                start = 0
            }
            if finish > size {
                finish = size
            }
            // Find the upper bound so equal range starts retain arrival order.
            var slot = 0
            var upper = valid
            while slot < upper {
                let middle = (slot + upper) / 2
                if begin_at[middle] <= start {
                    slot = middle + 1
                } else {
                    upper = middle
                }
            }
            if slot != valid {
                shiftRight(&begin_at, start: slot, count: valid - slot)
                shiftRight(&end_at, start: slot, count: valid - slot)
            }
            begin_at[slot] = start
            end_at[slot] = finish
            valid += 1
        }
        var index = 0
        while index < valid {
            let from = begin_at[index]
            var to = end_at[index]
            index += 1
            while index < valid && begin_at[index] <= to {
                if end_at[index] > to {
                    to = end_at[index]
                }
                index += 1
            }
            digest = (digest * 31 + 3 * from + 7 * (to - from)) % 16777213
        }
        digest = (digest * 31 + size + valid) % 16777213
    }
    return digest
}
