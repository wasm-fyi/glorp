import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_scores = new Array[Int](49152)
  private val v_ceilings = new Array[Int](1536)
  private val v_words = new Array[Int](6)
  private val v_topScore = new Array[Int](8)
  private val v_topDocument = new Array[Int](8)

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_edition = 0
      while ((v_edition < 32)) {
        locally {
          var v_cell = 0
          while ((v_cell < 1536)) {
            v_ceilings(v_cell) = 0
            v_cell += 1
          }
        }
        locally {
          var v_document = 0
          while ((v_document < 1536)) {
            var v_length = (1 + ((((v_document * 5) + (v_edition * 11)) + (v_document / 41)) % 19))
            locally {
              var v_term = 0
              while ((v_term < 32)) {
                var v_frequency = (((((v_document * (17 + (v_term * 4))) + (v_term * 43)) + (v_edition * 37)) + ((v_document / 17) * 11)) % 31)
                var v_stored = (if ((v_frequency < 15)) 0 else (v_frequency - 14))
                var v_rarity = (1 + (((v_term * 13) + (v_edition * 3)) % 17))
                var v_score = (((16 * v_stored) * v_rarity) / ((v_stored + 3) + v_length))
                var v_block = (((v_document / 32) * 32) + v_term)
                v_scores(((v_document * 32) + v_term)) = v_score
                if ((v_score > v_ceilings(v_block))) {
                  v_ceilings(v_block) = v_score
                }
                v_term += 1
              }
            }
            v_document += 1
          }
        }
        locally {
          var v_query = 0
          while ((v_query < 82)) {
            locally {
              var v_term = 0
              while ((v_term < 6)) {
                v_words(v_term) = (((((v_term * 7) + (v_query * 13)) + (v_edition * 17)) + ((v_query / 11) * 19)) % 32)
                v_term += 1
              }
            }
            locally {
              var v_rank = 0
              while ((v_rank < 8)) {
                v_topScore(v_rank) = (-1)
                v_topDocument(v_rank) = (-1)
                v_rank += 1
              }
            }
            locally {
              var v_block = 0
              while ((v_block < 48)) {
                var v_bound = 0
                locally {
                  var v_term = 0
                  while ((v_term < 6)) {
                    v_bound += v_ceilings(((v_block * 32) + v_words(v_term)))
                    v_term += 1
                  }
                }
                if ((v_bound > v_topScore(7))) {
                  locally {
                    var v_within = 0
                    while ((v_within < 32)) {
                      var v_document = ((v_block * 32) + v_within)
                      var v_score = 0
                      locally {
                        var v_term = 0
                        while ((v_term < 6)) {
                          v_score += v_scores(((v_document * 32) + v_words(v_term)))
                          v_term += 1
                        }
                      }
                      if ((v_score > v_topScore(7))) {
                        var v_slot = 7
                        locally {
                          while (((v_slot > 0) && (v_topScore((v_slot - 1)) < v_score))) {
                            v_topScore(v_slot) = v_topScore((v_slot - 1))
                            v_topDocument(v_slot) = v_topDocument((v_slot - 1))
                            v_slot -= 1
                          }
                        }
                        v_topScore(v_slot) = v_score
                        v_topDocument(v_slot) = v_document
                      }
                      v_within += 1
                    }
                  }
                }
                v_block += 1
              }
            }
            locally {
              var v_rank = 0
              while ((v_rank < 8)) {
                v_digest = ((((31 * v_digest) + (13 * v_topDocument(v_rank))) + (17 * v_topScore(v_rank))) % 16777213)
                v_rank += 1
              }
            }
            v_query += 1
          }
        }
        v_edition += 1
      }
    }
    return v_digest
  }
}
