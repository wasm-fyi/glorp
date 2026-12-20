import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_stored = new Array[Int](1536)
  private val v_capacity = new Array[Int](1536)
  private val v_overflow = new Array[Int](1536)
  private val v_exported = new Array[Int](1536)
  private val v_receipts = new Array[Int](1536)

  @WasmExport("benchmark")
  def benchmark(): Int = {
    locally {
      var v_basin = 0
      while ((v_basin < 1536)) {
        v_stored(v_basin) = (14 + ((v_basin * 11) % 95))
        v_capacity(v_basin) = (130 + ((v_basin * 17) % 113))
        v_overflow(v_basin) = 0
        v_exported(v_basin) = 0
        v_basin += 1
      }
    }
    var v_checksum = 17
    locally {
      var v_tick = 0
      while ((v_tick < 72)) {
        locally {
          var v_basin = 0
          while ((v_basin < 1536)) {
            v_receipts(v_basin) = 0
            v_basin += 1
          }
        }
        locally {
          var v_basin = 0
          while ((v_basin < 1536)) {
            var v_rain = ((((13 * v_tick) + (19 * v_basin)) + (7 * (v_basin / 17))) % 41)
            var v_water = ((v_stored(v_basin) + v_rain) - ((v_basin + v_tick) % 5))
            if ((v_water < 0)) {
              v_water = 0
            }
            var v_spill = (v_water - v_capacity(v_basin))
            if ((v_spill < 0)) {
              v_spill = 0
            }
            v_overflow(v_basin) += v_spill
            var v_release = v_spill
            if ((v_water > (v_capacity(v_basin) / 2))) {
              v_release += ((8 + (v_basin % 19)) + (v_basin % 9))
            }
            v_stored(v_basin) = (v_water - v_release)
            if (((v_basin % 23) == 0)) {
              v_exported(v_basin) += v_release
            } else {
              v_receipts((((29 * v_basin) + 17) % 1536)) += v_release
            }
            v_basin += 1
          }
        }
        var v_digest = (17 + v_tick)
        locally {
          var v_basin = 0
          while ((v_basin < 1536)) {
            v_stored(v_basin) += v_receipts(v_basin)
            v_digest = (((((31 * v_digest) + (5 * v_stored(v_basin))) + (7 * v_exported(v_basin))) + (3 * v_overflow(v_basin))) % 16777213)
            v_basin += 1
          }
        }
        v_checksum = (((31 * v_checksum) + v_digest) % 16777213)
        v_tick += 1
      }
    }
    return v_checksum
  }
}
