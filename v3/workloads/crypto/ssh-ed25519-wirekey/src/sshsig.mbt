///|
/// WasmGC length-prefixed OpenSSH wire reader & SSHSIG armored blob parser.
pub suberror WireError {
  UnexpectedEof
  InvalidArmor
  InvalidMagic
  UnsupportedVersion(UInt)
  UnsupportedKeyType(String)
  UnsupportedHashAlg(String)
  InvalidFieldLength
}

///|
pub struct WireReader {
  data : Array[Byte]
  mut pos : Int
}

///|
pub struct SshEd25519Key {
  algo : String
  pubkey : Array[Byte]
}

///|
pub struct SshEd25519Sig {
  algo : String
  sig_bytes : Array[Byte]
}

///|
pub struct SshSigBlob {
  version : UInt
  pubkey : SshEd25519Key
  namespace_str : String
  reserved : Array[Byte]
  hash_alg : String
  signature : SshEd25519Sig
}

///|
pub fn WireReader::new(data : Array[Byte]) -> WireReader {
  { data, pos: 0 }
}

///|
fn WireReader::remaining(self : WireReader) -> Int {
  self.data.length() - self.pos
}

///|
fn WireReader::read_bytes(self : WireReader, n : Int) -> Array[Byte] raise WireError {
  if n < 0 || self.pos + n > self.data.length() {
    raise UnexpectedEof
  }
  let out : Array[Byte] = Array::make(n, b'\x00')
  for i = 0; i < n; i = i + 1 {
    out[i] = self.data[self.pos + i]
  }
  self.pos += n
  out
}

///|
fn WireReader::read_u32(self : WireReader) -> UInt raise WireError {
  if self.pos + 4 > self.data.length() {
    raise UnexpectedEof
  }
  let b0 = self.data[self.pos].to_uint()
  let b1 = self.data[self.pos + 1].to_uint()
  let b2 = self.data[self.pos + 2].to_uint()
  let b3 = self.data[self.pos + 3].to_uint()
  self.pos += 4
  (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
}

///|
fn WireReader::read_string_bytes(self : WireReader) -> Array[Byte] raise WireError {
  let len = self.read_u32().reinterpret_as_int()
  if len < 0 || len > self.remaining() {
    raise InvalidFieldLength
  }
  self.read_bytes(len)
}

///|
fn bytes_to_ascii(b : Array[Byte]) -> String {
  let sb = StringBuilder()
  for i = 0; i < b.length(); i = i + 1 {
    sb.write_char(b[i].to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
fn ascii_to_bytes(s : String) -> Array[Byte] {
  let out : Array[Byte] = []
  for ch in s {
    out.push((ch.to_int() & 0xff).to_byte())
  }
  out
}

///|
fn write_u32_be(buf : @buffer.Buffer, v : UInt) -> Unit {
  buf.write_byte(((v >> 24) & 0xffU).to_byte())
  buf.write_byte(((v >> 16) & 0xffU).to_byte())
  buf.write_byte(((v >> 8) & 0xffU).to_byte())
  buf.write_byte((v & 0xffU).to_byte())
}

///|
fn write_wire_bytes(buf : @buffer.Buffer, data : Array[Byte]) -> Unit {
  write_u32_be(buf, data.length().reinterpret_as_uint())
  for i = 0; i < data.length(); i = i + 1 {
    buf.write_byte(data[i])
  }
}

///|
fn write_wire_str(buf : @buffer.Buffer, s : String) -> Unit {
  write_wire_bytes(buf, ascii_to_bytes(s))
}

///|
let b64_alphabet : String = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

///|
pub fn base64_encode(data : Array[Byte]) -> String {
  let sb = StringBuilder()
  let mut i = 0
  let mut col = 0
  while i < data.length() {
    let b0 = data[i].to_int()
    let has1 = i + 1 < data.length()
    let has2 = i + 2 < data.length()
    let b1 = if has1 { data[i + 1].to_int() } else { 0 }
    let b2 = if has2 { data[i + 2].to_int() } else { 0 }
    let triple = (b0 << 16) | (b1 << 8) | b2
    let c0 = b64_alphabet[(triple >> 18) & 63].to_int()
    let c1 = b64_alphabet[(triple >> 12) & 63].to_int()
    let c2 = if has1 { b64_alphabet[(triple >> 6) & 63].to_int() } else { '='.to_int() }
    let c3 = if has2 { b64_alphabet[triple & 63].to_int() } else { '='.to_int() }
    let chars = [c0, c1, c2, c3]
    for k = 0; k < 4; k = k + 1 {
      sb.write_char(chars[k].unsafe_to_char())
      col += 1
      if col == 70 && !(i + 3 >= data.length() && k == 3) {
        sb.write_char('\n')
        col = 0
      }
    }
    i += 3
  }
  sb.to_string()
}

///|
fn b64_val(c : Int) -> Int {
  if c >= 'A'.to_int() && c <= 'Z'.to_int() {
    c - 'A'.to_int()
  } else if c >= 'a'.to_int() && c <= 'z'.to_int() {
    c - 'a'.to_int() + 26
  } else if c >= '0'.to_int() && c <= '9'.to_int() {
    c - '0'.to_int() + 52
  } else if c == '+'.to_int() {
    62
  } else if c == '/'.to_int() {
    63
  } else {
    -1
  }
}

///|
pub fn base64_decode(s : String) -> Array[Byte] raise WireError {
  let clean : Array[Int] = []
  for ch in s {
    let code = ch.to_int()
    if code == '\n'.to_int() || code == '\r'.to_int() || code == ' '.to_int() || code == '\t'.to_int() {
      continue
    }
    clean.push(code)
  }
  if clean.length() == 0 || clean.length() % 4 != 0 {
    raise InvalidArmor
  }
  let out : Array[Byte] = []
  let mut i = 0
  while i < clean.length() {
    let c0 = clean[i]
    let c1 = clean[i + 1]
    let c2 = clean[i + 2]
    let c3 = clean[i + 3]
    let v0 = b64_val(c0)
    let v1 = b64_val(c1)
    if v0 < 0 || v1 < 0 {
      raise InvalidArmor
    }
    let pad2 = c2 == '='.to_int()
    let pad3 = c3 == '='.to_int()
    let v2 = if pad2 { 0 } else { b64_val(c2) }
    let v3 = if pad3 { 0 } else { b64_val(c3) }
    if (!pad2 && v2 < 0) || (!pad3 && v3 < 0) {
      raise InvalidArmor
    }
    let triple = (v0 << 18) | (v1 << 12) | (v2 << 6) | v3
    out.push(((triple >> 16) & 0xff).to_byte())
    if !pad2 {
      out.push(((triple >> 8) & 0xff).to_byte())
    }
    if !pad3 {
      out.push((triple & 0xff).to_byte())
    }
    i += 4
  }
  out
}

///|
fn build_sshsig_signed_data(
  namespace_str : String,
  reserved : Array[Byte],
  hash_alg : String,
  message : Array[Byte],
) -> Array[Byte] raise WireError {
  let digest = if hash_alg == "sha512" {
    sha512(message)
  } else if hash_alg == "sha256" {
    sha256(message)
  } else {
    raise UnsupportedHashAlg(hash_alg)
  }
  let buf = @buffer.Buffer()
  let magic = ascii_to_bytes("SSHSIG")
  for i = 0; i < magic.length(); i = i + 1 {
    buf.write_byte(magic[i])
  }
  write_wire_str(buf, namespace_str)
  write_wire_bytes(buf, reserved)
  write_wire_str(buf, hash_alg)
  write_wire_bytes(buf, digest)
  buf.to_bytes().to_array()
}

///|
pub fn encode_sshsig_armored(
  seed : Array[Byte],
  namespace_str : String,
  hash_alg : String,
  message : Array[Byte],
) -> String raise WireError {
  let pk = ed25519_pubkey(seed)
  let signed_data = build_sshsig_signed_data(namespace_str, [], hash_alg, message)
  let raw_sig = ed25519_sign(seed, signed_data)

  let pk_blob_buf = @buffer.Buffer()
  write_wire_str(pk_blob_buf, "ssh-ed25519")
  write_wire_bytes(pk_blob_buf, pk)
  let pk_blob = pk_blob_buf.to_bytes().to_array()

  let sig_blob_buf = @buffer.Buffer()
  write_wire_str(sig_blob_buf, "ssh-ed25519")
  write_wire_bytes(sig_blob_buf, raw_sig)
  let sig_blob = sig_blob_buf.to_bytes().to_array()

  let outer = @buffer.Buffer()
  let magic = ascii_to_bytes("SSHSIG")
  for i = 0; i < magic.length(); i = i + 1 {
    outer.write_byte(magic[i])
  }
  write_u32_be(outer, 1U)
  write_wire_bytes(outer, pk_blob)
  write_wire_str(outer, namespace_str)
  write_wire_bytes(outer, [])
  write_wire_str(outer, hash_alg)
  write_wire_bytes(outer, sig_blob)

  let b64 = base64_encode(outer.to_bytes().to_array())
  "-----BEGIN SSH SIGNATURE-----\n" + b64 + "\n-----END SSH SIGNATURE-----\n"
}

///|
fn extract_armor_body(armored : String) -> String raise WireError {
  let begin_marker = "-----BEGIN SSH SIGNATURE-----"
  let end_marker = "-----END SSH SIGNATURE-----"
  let start_idx = match armored.find(begin_marker) {
    Some(i) => i + begin_marker.length()
    None => raise InvalidArmor
  }
  let end_idx = match armored.find(end_marker) {
    Some(i) => i
    None => raise InvalidArmor
  }
  if end_idx <= start_idx {
    raise InvalidArmor
  }
  armored[start_idx:end_idx].to_owned()
}

///|
pub fn parse_sshsig_armored(armored : String) -> SshSigBlob raise WireError {
  let body_b64 = extract_armor_body(armored)
  let raw = base64_decode(body_b64)
  let rd = WireReader::new(raw)

  let magic = rd.read_bytes(6)
  if bytes_to_ascii(magic) != "SSHSIG" {
    raise InvalidMagic
  }
  let version = rd.read_u32()
  if version != 1U {
    raise UnsupportedVersion(version)
  }

  let pk_wire = WireReader::new(rd.read_string_bytes())
  let pk_algo = bytes_to_ascii(pk_wire.read_string_bytes())
  if pk_algo != "ssh-ed25519" {
    raise UnsupportedKeyType(pk_algo)
  }
  let pk_bytes = pk_wire.read_string_bytes()
  if pk_bytes.length() != 32 || pk_wire.remaining() != 0 {
    raise InvalidFieldLength
  }

  let namespace_str = bytes_to_ascii(rd.read_string_bytes())
  if namespace_str.length() == 0 {
    raise InvalidFieldLength
  }
  let reserved = rd.read_string_bytes()
  let hash_alg = bytes_to_ascii(rd.read_string_bytes())

  let sig_wire = WireReader::new(rd.read_string_bytes())
  let sig_algo = bytes_to_ascii(sig_wire.read_string_bytes())
  if sig_algo != "ssh-ed25519" {
    raise UnsupportedKeyType(sig_algo)
  }
  let sig_bytes = sig_wire.read_string_bytes()
  if sig_bytes.length() != 64 || sig_wire.remaining() != 0 {
    raise InvalidFieldLength
  }
  if rd.remaining() != 0 {
    raise InvalidFieldLength
  }

  {
    version,
    pubkey: { algo: pk_algo, pubkey: pk_bytes },
    namespace_str,
    reserved,
    hash_alg,
    signature: { algo: sig_algo, sig_bytes },
  }
}

///|
pub fn verify_sshsig_armored(
  armored : String,
  expected_ns : String,
  message : Array[Byte],
) -> (Bool, SshSigBlob?) {
  let blob = try {
    parse_sshsig_armored(armored)
  } catch {
    _ => return (false, None)
  }
  if blob.namespace_str != expected_ns {
    return (false, Some(blob))
  }
  let signed_data = try {
    build_sshsig_signed_data(blob.namespace_str, blob.reserved, blob.hash_alg, message)
  } catch {
    _ => return (false, Some(blob))
  }
  let ok = ed25519_verify(blob.pubkey.pubkey, blob.signature.sig_bytes, signed_data)
  (ok, Some(blob))
}
