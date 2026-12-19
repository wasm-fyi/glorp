///| WasmGC cyclic Python object graph & multi-memory PickleBuffer representation
extern "wasm" fn oob_reset_ffi() -> Unit = "oob" "oob_reset"
extern "wasm" fn oob_alloc_ffi(len : Int) -> Int = "oob" "oob_alloc"
extern "wasm" fn oob_write_byte_ffi(off : Int, val : Int) -> Unit = "oob" "oob_write_byte"
extern "wasm" fn oob_read_byte_ffi(off : Int) -> Int = "oob" "oob_read_byte"
extern "wasm" fn oob_digest_span_ffi(off : Int, len : Int) -> UInt64 = "oob" "oob_digest_span"

pub fn oob_reset() -> Unit {
  oob_reset_ffi()
}

pub fn oob_store_buffer(data : Bytes) -> Int {
  let off = oob_alloc_ffi(data.length())
  if off < 0 {
    return -1
  }
  for i = 0; i < data.length(); i = i + 1 {
    oob_write_byte_ffi(off + i, data[i].to_int())
  }
  off
}

pub fn oob_digest(off : Int, len : Int) -> UInt64 {
  oob_digest_span_ffi(off, len)
}

pub fn oob_verify_byte(off : Int, idx : Int) -> Int {
  oob_read_byte_ffi(off + idx)
}

pub struct PyBufferRef {
  oob_off : Int
  oob_len : Int
  is_ro : Bool
  tag : Int
}

pub enum PyKind {
  KNone
  KBool(Bool)
  KInt(Int64)
  KFloat(Double)
  KStr(Bytes)
  KBytes(Bytes)
  KTuple(Array[PyObj])
  KList(Array[PyObj])
  KDict(Array[(PyObj, PyObj)])
  KBuffer(PyBufferRef)
}

///| Mutable heap-allocated WasmGC node with stable identity ID for cycle detection
pub struct PyObj {
  id : Int
  mut kind : PyKind
}

pub fn mk_obj(id : Int, kind : PyKind) -> PyObj {
  { id, kind }
}
