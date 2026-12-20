import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val sides = new Array[Int](176)


  def sheet_page(index: Int, pages: Int): Int = {
      return if (index < pages) { index + 1 } else { 0 }
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
      var digest = 17
      for (order <- (0) until (131)) {
          val page_count = 5 + (order * 47 + order / 7 * 31) % 158
          var written = 0
          var start = 0
          while (start < page_count) {
              val left = page_count - start
              val max_signature = if (order % 5 < 2) { 24 } else { 32 }
              val pages = if (left < max_signature) { left } else { max_signature }
              val padded = ((pages + 3) / 4) * 4
              for (sheet <- (0) until (padded / 4)) {
                  val lo = sheet * 2
                  val hi = padded - 1 - lo
                  val a = sheet_page(hi, pages)
                  val b = sheet_page(lo, pages)
                  val c = sheet_page(lo + 1, pages)
                  val d = sheet_page(hi - 1, pages)
                  sides(written) = if (a == 0) { 0 } else { a + start }
                  sides(written + 1) = if (b == 0) { 0 } else { b + start }
                  if (order % 3 == 1) {
                      sides(written + 2) = if (d == 0) { 0 } else { d + start }
                      sides(written + 3) = if (c == 0) { 0 } else { c + start }
                  } else {
                      sides(written + 2) = if (c == 0) { 0 } else { c + start }
                      sides(written + 3) = if (d == 0) { 0 } else { d + start }
                  }
                  written += 4
              }
              start += pages
          }
          for (side <- (0) until (written)) {
              digest = (digest * 31 + sides(side) * 5 + side % 4) % 16777213
          }
      }
      return digest
  }
}
