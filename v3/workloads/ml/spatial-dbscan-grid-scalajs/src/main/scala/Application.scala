import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_x = new Array[Int](384)
  private val v_y = new Array[Int](384)
  private val v_head = new Array[Int](64)
  private val v_next = new Array[Int](384)
  private val v_support = new Array[Int](384)
  private val v_group = new Array[Int](384)
  private val v_queue = new Array[Int](384)

  private def p_near(v_a: Int, v_b: Int): Int = {
    var v_dx = (v_x(v_a) - v_x(v_b))
    var v_dy = (v_y(v_a) - v_y(v_b))
    return (if ((((v_dx * v_dx) + (v_dy * v_dy)) <= 49)) 1 else 0)
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_survey = 0
      while ((v_survey < 42)) {
        locally {
          var v_cell = 0
          while ((v_cell < 64)) {
            v_head(v_cell) = (-1)
            v_cell += 1
          }
        }
        locally {
          var v_i = 0
          while ((v_i < 384)) {
            var v_cluster = (v_i % 5)
            var v_cx = (12 + ((((13 * v_cluster) + (17 * v_survey)) + (v_cluster * v_survey)) % 37))
            var v_cy = (12 + ((((19 * v_cluster) + (23 * v_survey)) + (v_survey / 7)) % 37))
            if (((v_i % 9) == 0)) {
              v_x(v_i) = ((((37 * v_i) + (19 * v_survey)) + (v_i / 13)) % 64)
              v_y(v_i) = (((61 * v_i) + (13 * v_survey)) % 64)
            } else {
              v_x(v_i) = ((v_cx + ((((v_i * 17) + (v_survey * 29)) + (v_i / 19)) % 17)) - 8)
              v_y(v_i) = ((v_cy + ((((v_i * 23) + (v_survey * 61)) + (v_i / 7)) % 17)) - 8)
            }
            var v_bucket = ((8 * (v_y(v_i) / 8)) + (v_x(v_i) / 8))
            v_next(v_i) = v_head(v_bucket)
            v_head(v_bucket) = v_i
            v_group(v_i) = 0
            v_i += 1
          }
        }
        locally {
          var v_i = 0
          while ((v_i < 384)) {
            var v_count = 0
            var v_row = (v_y(v_i) / 8)
            var v_column = (v_x(v_i) / 8)
            locally {
              var v_by = (v_row - 1)
              while ((v_by <= (v_row + 1))) {
                locally {
                  var v_bx = (v_column - 1)
                  while ((v_bx <= (v_column + 1))) {
                    if (((((v_by >= 0) && (v_by < 8)) && (v_bx >= 0)) && (v_bx < 8))) {
                      var v_point = v_head(((8 * v_by) + v_bx))
                      locally {
                        while ((v_point >= 0)) {
                          v_count += p_near(v_i, v_point)
                          v_point = v_next(v_point)
                        }
                      }
                    }
                    v_bx += 1
                  }
                }
                v_by += 1
              }
            }
            v_support(v_i) = v_count
            v_i += 1
          }
        }
        var v_clusterCount = 0
        locally {
          var v_i = 0
          while ((v_i < 384)) {
            if ((v_group(v_i) == 0)) {
              if ((v_support(v_i) < 5)) {
                v_group(v_i) = (-1)
              } else {
                v_clusterCount += 1
                v_group(v_i) = v_clusterCount
                var v_start = 0
                var v_end = 1
                v_queue(0) = v_i
                locally {
                  while ((v_start < v_end)) {
                    var v_center = v_queue(v_start)
                    v_start += 1
                    var v_row = (v_y(v_center) / 8)
                    var v_column = (v_x(v_center) / 8)
                    locally {
                      var v_by = (v_row - 1)
                      while ((v_by <= (v_row + 1))) {
                        locally {
                          var v_bx = (v_column - 1)
                          while ((v_bx <= (v_column + 1))) {
                            if (((((v_by >= 0) && (v_by < 8)) && (v_bx >= 0)) && (v_bx < 8))) {
                              var v_point = v_head(((8 * v_by) + v_bx))
                              locally {
                                while ((v_point >= 0)) {
                                  if (((v_group(v_point) <= 0) && (p_near(v_center, v_point) == 1))) {
                                    var v_old = v_group(v_point)
                                    v_group(v_point) = v_clusterCount
                                    if (((v_old == 0) && (v_support(v_point) >= 5))) {
                                      v_queue(v_end) = v_point
                                      v_end += 1
                                    }
                                  }
                                  v_point = v_next(v_point)
                                }
                              }
                            }
                            v_bx += 1
                          }
                        }
                        v_by += 1
                      }
                    }
                  }
                }
              }
            }
            v_i += 1
          }
        }
        locally {
          var v_i = 0
          while ((v_i < 384)) {
            v_digest = ((((31 * v_digest) + (17 * (v_group(v_i) + 1))) + v_support(v_i)) % 16777213)
            v_i += 1
          }
        }
        v_digest = (((31 * v_digest) + v_clusterCount) % 16777213)
        v_survey += 1
      }
    }
    return v_digest
  }
}
