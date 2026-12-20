import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_features = new Array[Int](2304)
  private val v_prediction = new Array[Int](384)
  private val v_residual = new Array[Int](384)
  private val v_targets = new Array[Int](384)
  private val v_bins = new Array[Int](32)
  private val v_counts = new Array[Int](32)

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_partition = 0
      while ((v_partition < 23)) {
        locally {
          var v_row = 0
          while ((v_row < 384)) {
            v_prediction(v_row) = 0
            locally {
              var v_feature = 0
              while ((v_feature < 6)) {
                v_features(((v_row * 6) + v_feature)) = (((((v_row * (17 + (v_feature * 12))) + ((v_row / (29 + (v_feature * 3))) * 13)) + (v_partition * 31)) + (v_feature * 7)) % 32)
                v_feature += 1
              }
            }
            var v_temperature = v_features(((v_row * 6) + 2))
            var v_inventory = v_features(((v_row * 6) + 4))
            var v_season = v_features(((v_row * 6) + 5))
            v_targets(v_row) = (((((2 * v_temperature) + (3 * v_inventory)) + v_season) + (((v_row * 51) + (v_partition * 13)) % 23)) - 11)
            v_row += 1
          }
        }
        locally {
          var v_round = 0
          while ((v_round < 28)) {
            var v_allResidual = 0
            locally {
              var v_row = 0
              while ((v_row < 384)) {
                v_residual(v_row) = (v_targets(v_row) - v_prediction(v_row))
                v_allResidual += v_residual(v_row)
                v_row += 1
              }
            }
            var v_bestGain = (-1)
            var v_bestColumn = 0
            var v_bestBoundary = 0
            var v_lowUpdate = 0
            var v_highUpdate = 0
            locally {
              var v_feature = 0
              while ((v_feature < 6)) {
                locally {
                  var v_bucket = 0
                  while ((v_bucket < 32)) {
                    v_bins(v_bucket) = 0
                    v_counts(v_bucket) = 0
                    v_bucket += 1
                  }
                }
                locally {
                  var v_row = 0
                  while ((v_row < 384)) {
                    var v_bucket = v_features(((v_row * 6) + v_feature))
                    v_bins(v_bucket) += v_residual(v_row)
                    v_counts(v_bucket) += 1
                    v_row += 1
                  }
                }
                var v_lowResidual = 0
                var v_lowCount = 0
                locally {
                  var v_threshold = 0
                  while ((v_threshold < 31)) {
                    v_lowResidual += v_bins(v_threshold)
                    v_lowCount += v_counts(v_threshold)
                    var v_highCount = (384 - v_lowCount)
                    if (((v_lowCount >= 12) && (v_highCount >= 12))) {
                      var v_highResidual = (v_allResidual - v_lowResidual)
                      var v_score = (((v_lowResidual * v_lowResidual) / (v_lowCount + 7)) + ((v_highResidual * v_highResidual) / (v_highCount + 7)))
                      if ((v_score > v_bestGain)) {
                        v_bestGain = v_score
                        v_bestColumn = v_feature
                        v_bestBoundary = v_threshold
                        v_lowUpdate = (v_lowResidual / ((2 * v_lowCount) + 7))
                        v_highUpdate = (v_highResidual / ((2 * v_highCount) + 7))
                      }
                    }
                    v_threshold += 1
                  }
                }
                v_feature += 1
              }
            }
            locally {
              var v_row = 0
              while ((v_row < 384)) {
                v_prediction(v_row) += (if ((v_features(((v_row * 6) + v_bestColumn)) <= v_bestBoundary)) v_lowUpdate else v_highUpdate)
                v_row += 1
              }
            }
            v_digest = (((((v_digest * 31) + (v_bestGain % 2119)) + (v_bestColumn * 71)) + v_bestBoundary) % 16777213)
            v_round += 1
          }
        }
        locally {
          var v_row = 0
          while ((v_row < 384)) {
            v_digest = ((((v_digest * 31) + 101) + v_prediction(v_row)) % 16777213)
            v_row += 1
          }
        }
        v_partition += 1
      }
    }
    return v_digest
  }
}
