///| WasmGC RDB v11 Keyspace Dictionary & Binary Snapshot Serializer / Verifier
pub enum RdbValue {
  Str(Bytes)
  HashListpack(Array[(Bytes, Bytes)])
  ZSetListpack(Array[(Bytes, Double)])
  ZSet2(Array[(Bytes, Double)])
  IntSet(Array[Int64])
}

pub struct RdbEntry {
  key : Bytes
  expire_ms : UInt64?
  val : RdbValue
}

pub struct RdbDatabase {
  db_index : Int
  entries : Array[RdbEntry]
}

const RDB_TYPE_STRING : Byte = b'\x00'
const RDB_TYPE_ZSET_2 : Byte = b'\x05'
const RDB_TYPE_INTSET : Byte = b'\x0B'
const RDB_TYPE_HASH_LISTPACK : Byte = b'\x10'
const RDB_TYPE_ZSET_LISTPACK : Byte = b'\x11'

const RDB_OPCODE_AUX : Byte = b'\xFA'
const RDB_OPCODE_RESIZEDB : Byte = b'\xFB'
const RDB_OPCODE_EXPIRETIME_MS : Byte = b'\xFC'
const RDB_OPCODE_SELECTDB : Byte = b'\xFE'
const RDB_OPCODE_EOF : Byte = b'\xFF'

fn write_rdb_len(buf : @buffer.Buffer, len : Int) -> Unit {
  if len < 64 {
    buf.write_byte(len.to_byte())
  } else if len < 16384 {
    buf.write_byte((0x40 | (len >> 8)).to_byte())
    buf.write_byte((len & 0xFF).to_byte())
  } else {
    buf.write_byte(b'\x80')
    buf.write_int_be(len)
  }
}

fn write_rdb_string(buf : @buffer.Buffer, s : Bytes) -> Unit {
  // Check integer encoding for compact numeric strings
  match parse_ascii_int(s) {
    Some(v) if v >= -128L && v <= 127L => {
      buf.write_byte(b'\xC0')
      buf.write_byte((v.to_int() & 0xFF).to_byte())
      return
    }
    Some(v) if v >= -32768L && v <= 32767L => {
      buf.write_byte(b'\xC1')
      buf.write_uint16_le((v.to_int() & 0xFFFF).to_uint16())
      return
    }
    Some(v) if v >= -2147483648L && v <= 2147483647L => {
      buf.write_byte(b'\xC2')
      buf.write_int_le(v.to_int())
      return
    }
    _ => ()
  }
  // Try LZF compression for compressible strings >= 20 bytes
  if s.length() >= 20 {
    match lzf_compress(s) {
      Some(comp) => {
        buf.write_byte(b'\xC3')
        write_rdb_len(buf, comp.length())
        write_rdb_len(buf, s.length())
        buf.write_bytes(comp)
        return
      }
      None => ()
    }
  }
  write_rdb_len(buf, s.length())
  buf.write_bytes(s)
}

fn double_to_ascii_bytes(d : Double) -> Bytes {
  let bits = d.reinterpret_as_int64()
  // Encode exact IEEE-754 integer-scaled decimal like "123.5" or integer string
  let scaled = (d * 100.0).to_int64()
  if (scaled % 100L) == 0L {
    return int64_to_ascii_bytes(scaled / 100L)
  }
  ignore(bits)
  let whole = scaled / 100L
  let frac = if scaled < 0L { -(scaled % 100L) } else { scaled % 100L }
  let buf = @buffer.new(size_hint=24)
  buf.write_bytes(int64_to_ascii_bytes(whole))
  buf.write_byte(b'.')
  buf.write_byte((48 + (frac / 10L).to_int()).to_byte())
  buf.write_byte((48 + (frac % 10L).to_int()).to_byte())
  buf.to_bytes()
}

fn encode_intset(nums : Array[Int64]) -> Bytes {
  let buf = @buffer.new(size_hint=8 + nums.length() * 8)
  buf.write_int_le(8) // encoding = INTSET_ENC_INT64
  buf.write_int_le(nums.length())
  for n in nums {
    buf.write_int64_le(n)
  }
  buf.to_bytes()
}

pub fn serialize_rdb_v11(dbs : Array[RdbDatabase]) -> Bytes {
  let buf = @buffer.new(size_hint=8192)
  buf.write_bytes(b"REDIS0011")

  // AUX metadata
  buf.write_byte(RDB_OPCODE_AUX)
  write_rdb_string(buf, b"redis-ver")
  write_rdb_string(buf, b"7.2.4")
  buf.write_byte(RDB_OPCODE_AUX)
  write_rdb_string(buf, b"redis-bits")
  write_rdb_string(buf, b"64")

  for db in dbs {
    buf.write_byte(RDB_OPCODE_SELECTDB)
    write_rdb_len(buf, db.db_index)
    let mut exp_cnt = 0
    for e in db.entries {
      match e.expire_ms {
        Some(_) => exp_cnt = exp_cnt + 1
        None => ()
      }
    }
    buf.write_byte(RDB_OPCODE_RESIZEDB)
    write_rdb_len(buf, db.entries.length())
    write_rdb_len(buf, exp_cnt)

    for e in db.entries {
      match e.expire_ms {
        Some(ms) => {
          buf.write_byte(RDB_OPCODE_EXPIRETIME_MS)
          buf.write_uint64_le(ms)
        }
        None => ()
      }
      match e.val {
        Str(v) => {
          buf.write_byte(RDB_TYPE_STRING)
          write_rdb_string(buf, e.key)
          write_rdb_string(buf, v)
        }
        HashListpack(pairs) => {
          buf.write_byte(RDB_TYPE_HASH_LISTPACK)
          write_rdb_string(buf, e.key)
          let flat : Array[Bytes] = []
          for p in pairs {
            flat.push(p.0)
            flat.push(p.1)
          }
          write_rdb_string(buf, encode_listpack(flat))
        }
        ZSetListpack(items) => {
          buf.write_byte(RDB_TYPE_ZSET_LISTPACK)
          write_rdb_string(buf, e.key)
          let flat : Array[Bytes] = []
          for it in items {
            flat.push(it.0)
            flat.push(double_to_ascii_bytes(it.1))
          }
          write_rdb_string(buf, encode_listpack(flat))
        }
        ZSet2(items) => {
          buf.write_byte(RDB_TYPE_ZSET_2)
          write_rdb_string(buf, e.key)
          write_rdb_len(buf, items.length())
          for it in items {
            write_rdb_string(buf, it.0)
            buf.write_uint64_le(it.1.reinterpret_as_uint64())
          }
        }
        IntSet(nums) => {
          buf.write_byte(RDB_TYPE_INTSET)
          write_rdb_string(buf, e.key)
          write_rdb_string(buf, encode_intset(nums))
        }
      }
    }
  }

  buf.write_byte(RDB_OPCODE_EOF)
  let body = buf.to_bytes()
  let crc = redis_crc64(body, body.length())
  let final_buf = @buffer.new(size_hint=body.length() + 8)
  final_buf.write_bytes(body)
  final_buf.write_uint64_le(crc)
  final_buf.to_bytes()
}

priv struct RdbReader {
  data : Bytes
  mut pos : Int
}

fn RdbReader::read_u8(self : RdbReader) -> Byte? {
  if self.pos >= self.data.length() {
    return None
  }
  let b = self.data[self.pos]
  self.pos = self.pos + 1
  Some(b)
}

fn RdbReader::read_u32_be(self : RdbReader) -> Int? {
  if self.pos + 4 > self.data.length() {
    return None
  }
  let p = self.pos
  self.pos = p + 4
  let v = (self.data[p].to_int() << 24) |
    (self.data[p + 1].to_int() << 16) |
    (self.data[p + 2].to_int() << 8) |
    self.data[p + 3].to_int()
  Some(v)
}

fn RdbReader::read_u64_le(self : RdbReader) -> UInt64? {
  if self.pos + 8 > self.data.length() {
    return None
  }
  let p = self.pos
  self.pos = p + 8
  let mut v = 0UL
  for i = 0; i < 8; i = i + 1 {
    v = v | (self.data[p + i].to_uint64() << (i * 8))
  }
  Some(v)
}

fn RdbReader::read_len(self : RdbReader) -> (Bool, Int)? {
  match self.read_u8() {
    None => None
    Some(b0) => {
      let tag = b0.to_int() >> 6
      if tag == 0 {
        Some((false, b0.to_int() & 0x3F))
      } else if tag == 1 {
        match self.read_u8() {
          None => None
          Some(b1) => Some((false, ((b0.to_int() & 0x3F) << 8) | b1.to_int()))
        }
      } else if tag == 2 {
        match self.read_u32_be() {
          None => None
          Some(v) => Some((false, v))
        }
      } else {
        Some((true, b0.to_int() & 0x3F))
      }
    }
  }
}

fn RdbReader::read_string(self : RdbReader) -> Bytes? {
  match self.read_len() {
    None => None
    Some((false, slen)) => {
      if self.pos + slen > self.data.length() {
        return None
      }
      let out = self.data[self.pos:self.pos + slen].to_bytes()
      self.pos = self.pos + slen
      Some(out)
    }
    Some((true, enc)) => {
      if enc == 0 {
        match self.read_u8() {
          None => None
          Some(b) => {
            let v = if b.to_int() >= 128 { b.to_int() - 256 } else { b.to_int() }
            Some(int64_to_ascii_bytes(v.to_int64()))
          }
        }
      } else if enc == 1 {
        if self.pos + 2 > self.data.length() {
          return None
        }
        let u = self.data[self.pos].to_int() | (self.data[self.pos + 1].to_int() << 8)
        self.pos = self.pos + 2
        let v = if u >= 32768 { u - 65536 } else { u }
        Some(int64_to_ascii_bytes(v.to_int64()))
      } else if enc == 2 {
        if self.pos + 4 > self.data.length() {
          return None
        }
        let u = self.data[self.pos].to_int() |
          (self.data[self.pos + 1].to_int() << 8) |
          (self.data[self.pos + 2].to_int() << 16) |
          (self.data[self.pos + 3].to_int() << 24)
        self.pos = self.pos + 4
        Some(int64_to_ascii_bytes(u.to_int64()))
      } else if enc == 3 {
        match (self.read_len(), self.read_len()) {
          (Some((false, clen)), Some((false, ulen))) => {
            if self.pos + clen > self.data.length() {
              return None
            }
            let comp = self.data[self.pos:self.pos + clen].to_bytes()
            self.pos = self.pos + clen
            lzf_decompress(comp, ulen)
          }
          _ => None
        }
      } else {
        None
      }
    }
  }
}

pub fn decode_and_verify_rdb_v11(raw : Bytes) -> UInt64? {
  let total_len = raw.length()
  if total_len < 18 {
    return None
  }
  if raw[0:9].to_bytes() != b"REDIS0011" {
    return None
  }
  let payload_len = total_len - 8
  let wire_crc = {
    let mut c = 0UL
    for i = 0; i < 8; i = i + 1 {
      c = c | (raw[payload_len + i].to_uint64() << (i * 8))
    }
    c
  }
  let calc_crc = redis_crc64(raw, payload_len)
  if wire_crc != calc_crc {
    return None
  }

  let r : RdbReader = { data: raw, pos: 9 }
  let mut acc = 14695981039346656037UL
  acc = (acc ^ wire_crc) * 1099511628211UL
  let mut pending_exp : UInt64? = None
  let mut cur_db = 0

  while r.pos < payload_len {
    match r.read_u8() {
      None => return None
      Some(op) => {
        if op == RDB_OPCODE_EOF {
          break
        } else if op == RDB_OPCODE_AUX {
          match (r.read_string(), r.read_string()) {
            (Some(k), Some(v)) => {
              acc = (acc ^ k.length().to_uint64() ^ v.length().to_uint64()) * 1099511628211UL
            }
            _ => return None
          }
        } else if op == RDB_OPCODE_SELECTDB {
          match r.read_len() {
            Some((false, db)) => {
              cur_db = db
              acc = (acc ^ db.to_uint64()) * 1099511628211UL
            }
            _ => return None
          }
        } else if op == RDB_OPCODE_RESIZEDB {
          match (r.read_len(), r.read_len()) {
            (Some((false, sz)), Some((false, esz))) => {
              acc = (acc ^ ((sz.to_uint64() << 16) | esz.to_uint64())) * 1099511628211UL
            }
            _ => return None
          }
        } else if op == RDB_OPCODE_EXPIRETIME_MS {
          match r.read_u64_le() {
            Some(ms) => pending_exp = Some(ms)
            None => return None
          }
        } else {
          let key = match r.read_string() {
            Some(k) => k
            None => return None
          }
          for i = 0; i < key.length(); i = i + 1 {
            acc = (acc ^ key[i].to_uint64()) * 1099511628211UL
          }
          match pending_exp {
            Some(ms) => acc = (acc ^ ms) * 1099511628211UL
            None => ()
          }
          pending_exp = None
          acc = (acc ^ cur_db.to_uint64() ^ op.to_uint64()) * 1099511628211UL

          if op == RDB_TYPE_STRING {
            match r.read_string() {
              Some(v) => {
                for i = 0; i < v.length(); i = i + 1 {
                  acc = (acc ^ v[i].to_uint64()) * 1099511628211UL
                }
              }
              None => return None
            }
          } else if op == RDB_TYPE_HASH_LISTPACK || op == RDB_TYPE_ZSET_LISTPACK {
            match r.read_string() {
              Some(lp_raw) => match decode_listpack(lp_raw) {
                Some(elems) => {
                  for el in elems {
                    for i = 0; i < el.length(); i = i + 1 {
                      acc = (acc ^ el[i].to_uint64()) * 1099511628211UL
                    }
                  }
                }
                None => return None
              }
              None => return None
            }
          } else if op == RDB_TYPE_ZSET_2 {
            match r.read_len() {
              Some((false, cnt)) => {
                for _i = 0; _i < cnt; _i = _i + 1 {
                  match (r.read_string(), r.read_u64_le()) {
                    (Some(m), Some(score_bits)) => {
                      for j = 0; j < m.length(); j = j + 1 {
                        acc = (acc ^ m[j].to_uint64()) * 1099511628211UL
                      }
                      acc = (acc ^ score_bits) * 1099511628211UL
                    }
                    _ => return None
                  }
                }
              }
              _ => return None
            }
          } else if op == RDB_TYPE_INTSET {
            match r.read_string() {
              Some(is_raw) => {
                if is_raw.length() < 8 {
                  return None
                }
                let cnt = is_raw[4].to_int() |
                  (is_raw[5].to_int() << 8) |
                  (is_raw[6].to_int() << 16) |
                  (is_raw[7].to_int() << 24)
                if is_raw.length() != 8 + cnt * 8 {
                  return None
                }
                for j = 8; j < is_raw.length(); j = j + 1 {
                  acc = (acc ^ is_raw[j].to_uint64()) * 1099511628211UL
                }
              }
              None => return None
            }
          } else {
            return None
          }
        }
      }
    }
  }
  Some(acc)
}
