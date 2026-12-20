import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_quantity = new Array[Int](128)
  private val v_expiry = new Array[Int](128)
  private val v_item = new Array[Int](128)

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_shipment = 0
      while ((v_shipment < 43)) {
        var v_issued = 0
        var v_spoiled = 0
        locally {
          var v_day = 0
          while ((v_day < 76)) {
            if (((v_day < 65) && ((v_day % 4) != 3))) {
              var v_loads = (if ((((v_day + v_shipment) % 7) < 2)) 2 else 1)
              locally {
                var v_lane = 0
                while ((v_lane < v_loads)) {
                  v_quantity(v_issued) = (5 + ((((v_day * 7) + (v_lane * 13)) + (v_shipment * 3)) % 29))
                  v_expiry(v_issued) = ((v_day + 2) + ((((v_day * 11) + (v_lane * 7)) + (v_shipment * 17)) % 12))
                  v_item(v_issued) = ((((v_day * 3) + (v_lane * 7)) + v_shipment) % 5)
                  v_issued += 1
                  v_lane += 1
                }
              }
            }
            locally {
              var v_lot = 0
              while ((v_lot < v_issued)) {
                if (((v_expiry(v_lot) < v_day) && (v_quantity(v_lot) > 0))) {
                  v_spoiled += v_quantity(v_lot)
                  v_quantity(v_lot) = 0
                }
                v_lot += 1
              }
            }
            var v_product = ((((v_day * 3) + (v_day / 9)) + (v_shipment * 7)) % 5)
            var v_asked = (((v_day * 31) + (v_shipment * 11)) % 23)
            var v_requested = v_asked
            locally {
              var running5 = true
              while (running5 && (v_requested > 0)) {
                var v_candidate = (-1)
                locally {
                  var v_lot = 0
                  while ((v_lot < v_issued)) {
                    if (((v_item(v_lot) == v_product) && (v_quantity(v_lot) > 0))) {
                      if (((v_candidate < 0) || (v_expiry(v_lot) < v_expiry(v_candidate)))) {
                        v_candidate = v_lot
                      }
                    }
                    v_lot += 1
                  }
                }
                if ((v_candidate < 0)) {
                  running5 = false
                }
                if (running5) {
                  var v_used = (if ((v_quantity(v_candidate) > v_requested)) v_requested else v_quantity(v_candidate))
                  v_quantity(v_candidate) -= v_used
                  v_requested -= v_used
                  v_digest = (((((v_digest * 31) + (7 * v_candidate)) + (v_used * 3)) + (11 * v_product)) % 16777213)
                }
              }
            }
            v_digest = (((((v_digest * 31) + (v_requested * 27)) + v_spoiled) + v_day) % 16777213)
            v_day += 1
          }
        }
        v_shipment += 1
      }
    }
    return v_digest
  }
}
