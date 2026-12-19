///|
/// Protobuf v3 encoder & decoder for etcd `mvccpb.KeyValue` and `leasepb.LeaseInternalValue`.
fn write_varint(buf : @buffer.Buffer, v : UInt64) -> Unit {
  let mut x = v
  while x >= 0x80UL {
    buf.write_byte(((x & 0x7fUL) | 0x80UL).to_byte())
    x = x >> 7
  }
  buf.write_byte((x & 0x7fUL).to_byte())
}

///|
fn write_tag(buf : @buffer.Buffer, field : Int, wire_type : Int) -> Unit {
  write_varint(buf, ((field << 3) | wire_type).to_uint64())
}

///|
pub fn encode_mvcc_kv(kv : MvccKeyValue) -> Bytes {
  let buf = @buffer.Buffer(size_hint=64)
  // field 1: bytes key = 1
  if kv.key.length() > 0 {
    write_tag(buf, 1, 2)
    write_varint(buf, kv.key.length().to_uint64())
    buf.write_bytesview(kv.key)
  }
  // field 2: int64 create_revision = 2
  if kv.create_revision != 0L {
    write_tag(buf, 2, 0)
    write_varint(buf, kv.create_revision.reinterpret_as_uint64())
  }
  // field 3: int64 mod_revision = 3
  if kv.mod_revision != 0L {
    write_tag(buf, 3, 0)
    write_varint(buf, kv.mod_revision.reinterpret_as_uint64())
  }
  // field 4: int64 version = 4
  if kv.version != 0L {
    write_tag(buf, 4, 0)
    write_varint(buf, kv.version.reinterpret_as_uint64())
  }
  // field 5: bytes value = 5
  if kv.value.length() > 0 {
    write_tag(buf, 5, 2)
    write_varint(buf, kv.value.length().to_uint64())
    buf.write_bytesview(kv.value)
  }
  // field 6: int64 lease = 6
  if kv.lease != 0L {
    write_tag(buf, 6, 0)
    write_varint(buf, kv.lease.reinterpret_as_uint64())
  }
  buf.to_bytes()
}

///|
fn read_varint(data : Bytes, pos_ref : Ref[Int]) -> UInt64? {
  let mut result = 0UL
  let mut shift = 0
  while pos_ref.val < data.length() && shift < 64 {
    let b = data[pos_ref.val].to_int().to_uint64()
    pos_ref.val = pos_ref.val + 1
    result = result | ((b & 0x7fUL) << shift)
    if (b & 0x80UL) == 0UL {
      return Some(result)
    }
    shift = shift + 7
  }
  None
}

///|
pub fn decode_mvcc_kv(data : Bytes) -> MvccKeyValue? {
  let pos_ref : Ref[Int] = { val: 0 }
  let mut key : Bytes = b""
  let mut create_rev = 0L
  let mut mod_rev = 0L
  let mut version = 0L
  let mut value : Bytes = b""
  let mut lease = 0L

  while pos_ref.val < data.length() {
    let tag = match read_varint(data, pos_ref) {
      Some(t) => t.to_int()
      None => return None
    }
    let field = tag >> 3
    let wt = tag & 7
    if wt == 0 {
      let v = match read_varint(data, pos_ref) {
        Some(x) => x.reinterpret_as_int64()
        None => return None
      }
      if field == 2 {
        create_rev = v
      } else if field == 3 {
        mod_rev = v
      } else if field == 4 {
        version = v
      } else if field == 6 {
        lease = v
      }
    } else if wt == 2 {
      let len = match read_varint(data, pos_ref) {
        Some(x) => x.to_int()
        None => return None
      }
      let start = pos_ref.val
      if start + len > data.length() {
        return None
      }
      let slice = data[start:start + len].to_owned()
      pos_ref.val = start + len
      if field == 1 {
        key = slice
      } else if field == 5 {
        value = slice
      }
    } else {
      return None
    }
  }
  Some({ key, create_revision: create_rev, mod_revision: mod_rev, version, value, lease })
}

///|
pub fn encode_lease_proto(l : LeaseRecord) -> Bytes {
  let buf = @buffer.Buffer(size_hint=32)
  write_tag(buf, 1, 0)
  write_varint(buf, l.id.reinterpret_as_uint64())
  write_tag(buf, 2, 0)
  write_varint(buf, l.ttl.reinterpret_as_uint64())
  write_tag(buf, 3, 0)
  write_varint(buf, l.granted_ttl.reinterpret_as_uint64())
  write_tag(buf, 4, 0)
  write_varint(buf, l.expiry_tick.reinterpret_as_uint64())
  buf.to_bytes()
}
