import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val scan = new Array[Int](510)
  private val packed = new Array[Int](1024)


  def run_at(start: Int): Int = {
      var length = 1
      while (length < 128 && start + length < 510 && scan(start) == scan(start + length)) {
          length += 1
      }
      return length
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
      var digest = 17
      for (row <- (0) until (131)) {
          for (pixel <- (0) until (510)) {
              val band = (pixel / 37 + row * 3) % 7
              scan(pixel) = if (band < 4) {
                  (band * 39 + row / 9) % 256
              } else {
                  (pixel * 13 + row * 29 + pixel / 3) % 256
              }
          }
          var source = 0
          var encoded = 0
          while (source < 510) {
              val repeated = run_at(source)
              if (repeated >= 3) {
                  packed(encoded) = 257 - repeated
                  packed(encoded + 1) = scan(source)
                  encoded += 2
                  source += repeated
              } else {
                  var literals = 0
                  while (literals < 128 && source + literals < 510 && run_at(source + literals) < 3) {
                      literals += 1
                  }
                  packed(encoded) = literals - 1
                  encoded += 1
                  for (i <- (0) until (literals)) {
                      packed(encoded + i) = scan(source + i)
                  }
                  encoded += literals
                  source += literals
              }
          }

          var consumed = 0
          var decoded = 0
          while (consumed < encoded) {
              val header = packed(consumed)
              consumed += 1
              if (header >= 129) {
                  for (ignored <- (0) until ((257 - header))) {
                      val value = packed(consumed)
                      if (scan(decoded) != value) {
                          return -1
                      }
                      digest = (digest * 31 + value + decoded % 17) % 16777213
                      decoded += 1
                  }
                  consumed += 1
              } else {
                  for (ignored <- (0) until ((header + 1))) {
                      val value = packed(consumed)
                      if (scan(decoded) != value) {
                          return -1
                      }
                      digest = (digest * 31 + value + decoded % 17) % 16777213
                      consumed += 1
                      decoded += 1
                  }
              }
          }
          digest = (digest * 31 + encoded * 7 + decoded) % 16777213
      }
      return digest
  }
}
