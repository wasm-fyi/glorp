private var v_scores = InlineArray<49152, Int>(repeating: 0)
private var v_ceilings = InlineArray<1536, Int>(repeating: 0)
private var v_words = InlineArray<6, Int>(repeating: 0)
private var v_topScore = InlineArray<8, Int>(repeating: 0)
private var v_topDocument = InlineArray<8, Int>(repeating: 0)

private func p_benchmark() -> Int {
    var v_digest = 17
    do {
        var v_edition = 0
        while (v_edition < 32) {
            defer { v_edition += 1 }
            do {
                var v_cell = 0
                while (v_cell < 1536) {
                    defer { v_cell += 1 }
                    v_ceilings[v_cell] = 0
                }
            }
            do {
                var v_document = 0
                while (v_document < 1536) {
                    defer { v_document += 1 }
                    var v_length = (1 + ((((v_document * 5) + (v_edition * 11)) + (v_document / 41)) % 19))
                    do {
                        var v_term = 0
                        while (v_term < 32) {
                            defer { v_term += 1 }
                            var v_frequency = (((((v_document * (17 + (v_term * 4))) + (v_term * 43)) + (v_edition * 37)) + ((v_document / 17) * 11)) % 31)
                            var v_stored = ((v_frequency < 15) ? 0 : (v_frequency - 14))
                            var v_rarity = (1 + (((v_term * 13) + (v_edition * 3)) % 17))
                            var v_score = (((16 * v_stored) * v_rarity) / ((v_stored + 3) + v_length))
                            var v_block = (((v_document / 32) * 32) + v_term)
                            v_scores[((v_document * 32) + v_term)] = v_score
                            if (v_score > v_ceilings[v_block]) {
                                v_ceilings[v_block] = v_score
                            }
                        }
                    }
                }
            }
            do {
                var v_query = 0
                while (v_query < 82) {
                    defer { v_query += 1 }
                    do {
                        var v_term = 0
                        while (v_term < 6) {
                            defer { v_term += 1 }
                            v_words[v_term] = (((((v_term * 7) + (v_query * 13)) + (v_edition * 17)) + ((v_query / 11) * 19)) % 32)
                        }
                    }
                    do {
                        var v_rank = 0
                        while (v_rank < 8) {
                            defer { v_rank += 1 }
                            v_topScore[v_rank] = (-1)
                            v_topDocument[v_rank] = (-1)
                        }
                    }
                    do {
                        var v_block = 0
                        while (v_block < 48) {
                            defer { v_block += 1 }
                            var v_bound = 0
                            do {
                                var v_term = 0
                                while (v_term < 6) {
                                    defer { v_term += 1 }
                                    v_bound += v_ceilings[((v_block * 32) + v_words[v_term])]
                                }
                            }
                            if (v_bound > v_topScore[7]) {
                                do {
                                    var v_within = 0
                                    while (v_within < 32) {
                                        defer { v_within += 1 }
                                        var v_document = ((v_block * 32) + v_within)
                                        var v_score = 0
                                        do {
                                            var v_term = 0
                                            while (v_term < 6) {
                                                defer { v_term += 1 }
                                                v_score += v_scores[((v_document * 32) + v_words[v_term])]
                                            }
                                        }
                                        if (v_score > v_topScore[7]) {
                                            var v_slot = 7
                                            while ((v_slot > 0) && (v_topScore[(v_slot - 1)] < v_score)) {
                                                v_topScore[v_slot] = v_topScore[(v_slot - 1)]
                                                v_topDocument[v_slot] = v_topDocument[(v_slot - 1)]
                                                v_slot -= 1
                                            }
                                            v_topScore[v_slot] = v_score
                                            v_topDocument[v_slot] = v_document
                                        }
                                    }
                                }
                            }
                        }
                    }
                    do {
                        var v_rank = 0
                        while (v_rank < 8) {
                            defer { v_rank += 1 }
                            v_digest = ((((31 * v_digest) + (13 * v_topDocument[v_rank])) + (17 * v_topScore[v_rank])) % 16777213)
                        }
                    }
                }
            }
        }
    }
    return v_digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: p_benchmark())
}
