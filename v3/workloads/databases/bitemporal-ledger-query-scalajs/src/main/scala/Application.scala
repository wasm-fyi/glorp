import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_VERSION_COUNT = 1056
  private val v_KEYS = 96
  private val v_head = new Array[Int](96)
  private val v_next = new Array[Int](1056)
  private val v_begin = new Array[Int](1056)
  private val v_end = new Array[Int](1056)
  private val v_stamp = new Array[Int](1056)
  private val v_balance = new Array[Int](1056)

  private def p_versionAt(v_key: Int, v_effectiveDate: Int, v_revision: Int): Int = {
    var v_latest = (-1)
    var v_version = v_head(v_key)
    locally {
      while ((v_version >= 0)) {
        if ((((v_stamp(v_version) <= v_revision) && (v_begin(v_version) <= v_effectiveDate)) && (v_effectiveDate < v_end(v_version)))) {
          if ((((v_latest < 0) || (v_stamp(v_version) > v_stamp(v_latest))) || ((v_stamp(v_version) == v_stamp(v_latest)) && (v_version > v_latest)))) {
            v_latest = v_version
          }
        }
        v_version = v_next(v_version)
      }
    }
    return v_latest
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_ledger = 0
      while ((v_ledger < 41)) {
        locally {
          var v_key = 0
          while ((v_key < v_KEYS)) {
            v_head(v_key) = (-1)
            v_key += 1
          }
        }
        locally {
          var v_i = 0
          while ((v_i < v_VERSION_COUNT)) {
            var v_key = (((v_i * 13) + (v_ledger * 31)) % v_KEYS)
            v_next(v_i) = v_head(v_key)
            v_head(v_key) = v_i
            v_begin(v_i) = (((((v_i / v_KEYS) * 31) + ((v_i % 29) * 11)) + (v_ledger * 13)) % 733)
            v_end(v_i) = ((v_begin(v_i) + 20) + (((v_i * 53) + (v_ledger * 19)) % 247))
            v_stamp(v_i) = (((((v_i / 17) * 7) + (v_ledger * 43)) + ((v_i % 31) * 13)) % 721)
            v_balance(v_i) = ((((v_i * 331) + (v_ledger * 131)) % 16303) - 7900)
            v_i += 1
          }
        }
        locally {
          var v_q = 0
          while ((v_q < 913)) {
            var v_effectiveDate = ((((v_q * 37) + (v_ledger * 19)) + ((v_q / 19) * 3)) % 913)
            var v_revision = (((v_q * 61) + (v_ledger * 131)) % 721)
            var v_portfolio = (((v_q * 23) + (v_ledger * 11)) % 12)
            var v_total = 0
            var v_rows = 0
            locally {
              var v_account = v_portfolio
              while ((v_account < v_KEYS)) {
                var v_version = p_versionAt(v_account, v_effectiveDate, v_revision)
                if ((v_version >= 0)) {
                  v_total += v_balance(v_version)
                  v_rows += 1
                }
                v_account += 12
              }
            }
            v_digest = ((((((v_digest * 31) + v_total) + 64000) + (131 * v_rows)) + v_effectiveDate) % 16777213)
            v_q += 1
          }
        }
        v_ledger += 1
      }
    }
    return v_digest
  }
}
