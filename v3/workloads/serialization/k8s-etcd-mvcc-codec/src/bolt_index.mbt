///|
/// Multi-memory BoltDB key-index & lease page bank (`$bolt_pages` auxiliary memory 1).
extern "wasm" fn bolt_reset() -> Unit = "env" "bolt_reset"
extern "wasm" fn bolt_write_byte(off : Int, v : Int) -> Unit = "env" "bolt_write_byte"
extern "wasm" fn bolt_read_byte(off : Int) -> Int = "env" "bolt_read_byte"
extern "wasm" fn bolt_write_u32(off : Int, v : Int) -> Unit = "env" "bolt_write_u32"
extern "wasm" fn bolt_read_u32(off : Int) -> Int = "env" "bolt_read_u32"
extern "wasm" fn bolt_write_u64(off : Int, v : Int64) -> Unit = "env" "bolt_write_u64"
extern "wasm" fn bolt_copy_page(dst : Int, src : Int, len : Int) -> Unit = "env" "bolt_copy_page"
extern "wasm" fn bolt_hash_range(off : Int, len : Int) -> Int64 = "env" "bolt_hash_range"

///|
fn write_bytes_to_bolt(off : Int, data : Bytes) -> Unit {
  for i = 0; i < data.length(); i = i + 1 {
    bolt_write_byte(off + i, data[i].to_int())
  }
}

///|
fn read_bytes_from_bolt(off : Int, len : Int) -> Bytes {
  let buf = @buffer.Buffer(size_hint=len)
  for i = 0; i < len; i = i + 1 {
    buf.write_byte(bolt_read_byte(off + i).to_byte())
  }
  buf.to_bytes()
}

///|
/// BoltDB slotted leaf page layout inside `$bolt_pages` (page_size = 4096 bytes):
/// Header (16 bytes): pgid(8), flags(2=0x02 leaf), count(2), overflow(4)
/// Leaf elements [count * 12B]: pos(4), ksize(4), vsize(4)
/// Payload grows downward/upward from slot tail.
pub struct BoltPageWriter {
  page_base : Int
  page_id : Int64
  mut count : Int
  mut data_cursor : Int
}

///|
pub fn BoltPageWriter::new(page_idx : Int, page_id : Int64) -> BoltPageWriter {
  let base = page_idx * 4096
  bolt_write_u64(base + 0, page_id)
  bolt_write_u32(base + 8, 0x0002) // leaf flag
  bolt_write_u32(base + 12, 0)
  { page_base: base, page_id, count: 0, data_cursor: 4096 }
}

///|
pub fn BoltPageWriter::append_entry(
  self : BoltPageWriter,
  key_bytes : Array[Byte],
  val_bytes : Bytes,
) -> Bool {
  let elem_end = 16 + (self.count + 1) * 12
  let need = key_bytes.length() + val_bytes.length()
  if self.data_cursor - need < elem_end {
    return false
  }
  let payload_off = self.data_cursor - need
  self.data_cursor = payload_off

  let abs_k = self.page_base + payload_off
  for i = 0; i < key_bytes.length(); i = i + 1 {
    bolt_write_byte(abs_k + i, key_bytes[i].to_int())
  }
  write_bytes_to_bolt(abs_k + key_bytes.length(), val_bytes)

  let elem_off = self.page_base + 16 + self.count * 12
  bolt_write_u32(elem_off + 0, payload_off)
  bolt_write_u32(elem_off + 4, key_bytes.length())
  bolt_write_u32(elem_off + 8, val_bytes.length())

  self.count = self.count + 1
  bolt_write_u32(self.page_base + 8, (self.count << 16) | 0x0002)
  true
}

///|
pub fn verify_bolt_page(
  page_idx : Int,
  validator : (MvccKeyValue) -> UInt64,
) -> (Int, UInt64) {
  let base = page_idx * 4096
  let hdr_meta = bolt_read_u32(base + 8)
  let count = (hdr_meta >> 16) & 0xffff
  let mut acc = 14695981039346656037UL

  for i = 0; i < count; i = i + 1 {
    let elem_off = base + 16 + i * 12
    let payload_off = bolt_read_u32(elem_off + 0)
    let ksize = bolt_read_u32(elem_off + 4)
    let vsize = bolt_read_u32(elem_off + 8)

    let karr : Array[Byte] = Array::make(ksize, b'\x00')
    for j = 0; j < ksize; j = j + 1 {
      karr[j] = bolt_read_byte(base + payload_off + j).to_byte()
    }
    let rev = Revision::from_bolt_bytes(karr, 0)
    let vbytes = read_bytes_from_bolt(base + payload_off + ksize, vsize)
    match decode_mvcc_kv(vbytes) {
      Some(kv) => {
        if kv.mod_revision != rev.main {
          return (-1, 0UL)
        }
        acc = (acc ^ validator(kv)) * 1099511628211UL
      }
      None => return (-1, 0UL)
    }
  }
  (count, acc)
}
