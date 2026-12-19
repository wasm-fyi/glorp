///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn serialize_symbols_tail(
  symbols : Array[Symbol],
  idx : Int,
  buf : @buffer.Buffer,
) -> Unit {
  if idx >= symbols.length() {
    return
  }
  let code : Byte = match symbols[idx].kind {
    SymKind::Apex => b'A'
    SymKind::Internode => b'F'
    SymKind::Leaf => b'L'
    SymKind::Flower => b'K'
    SymKind::Auxin => b'S'
    SymKind::Push => b'['
    SymKind::Pop => b']'
    SymKind::YawPlus => b'+'
    SymKind::YawMinus => b'-'
    SymKind::PitchUp => b'&'
    SymKind::PitchDown => b'^'
    SymKind::RollRight => b'\\'
    SymKind::RollLeft => b'/'
  }
  buf.write_byte(code)
  serialize_symbols_tail(symbols, idx + 1, buf)
}

///|
fn fold_metrics(h0 : UInt64, m : BotanicalMetrics, buf : @buffer.Buffer) -> UInt64 {
  let mut h = h0
  h = fnv_mix(h, m.segments.to_uint64())
  h = fnv_mix(h, m.leaves.to_uint64())
  h = fnv_mix(h, m.flowers.to_uint64())
  h = fnv_mix(h, m.max_depth.to_uint64())
  h = fnv_mix(h, m.orient_hash)
  h = quant_mix(h, m.total_wood_vol)
  h = quant_mix(h, m.total_leaf_area)
  h = quant_mix(h, m.bbox_min.x)
  h = quant_mix(h, m.bbox_max.y)
  h = quant_mix(h, m.centroid.z)
  let bytes = buf.to_bytes()
  for i = 0; i < bytes.length(); i = i + 1 {
    h = fnv_mix(h, bytes[i].to_uint64())
  }
  h
}

///|
pub fn benchmark() -> UInt64 {
  let rng = Rng::new(0xB07A_1C51_5733_CAFEUL)
  let mut digest = 14695981039346656037UL

  let wind_calm = vec3(0.18, 0.35, 0.06).normalize()
  let wind_gale = vec3(0.75, 0.25, -0.30).normalize()
  let wind_photo = vec3(0.05, 0.96, 0.12).normalize()

  // 1. Conifer specimen under gentle breeze (6 generations)
  let syms1 = expand_lsystem(Species::Conifer, 6, rng)
  let m1 = interpret_turtle(syms1, wind_calm, 0.14)
  let buf1 = @buffer.new(size_hint=syms1.length())
  serialize_symbols_tail(syms1, 0, buf1)
  digest = fold_metrics(digest, m1, buf1)

  // 2. Wind-swept Oak specimen under gale force (6 generations)
  let syms2 = expand_lsystem(Species::WindOak, 6, rng)
  let m2 = interpret_turtle(syms2, wind_gale, 0.28)
  let buf2 = @buffer.new(size_hint=syms2.length())
  serialize_symbols_tail(syms2, 0, buf2)
  digest = fold_metrics(digest, m2, buf2)

  // 3. Flowering Fern with context-sensitive auxin flowering (6 generations)
  let syms3 = expand_lsystem(Species::FloweringFern, 6, rng)
  let m3 = interpret_turtle(syms3, wind_photo, 0.19)
  let buf3 = @buffer.new(size_hint=syms3.length())
  serialize_symbols_tail(syms3, 0, buf3)
  digest = fold_metrics(digest, m3, buf3)

  // 4. Grove ensemble across 6 deterministic microclimate seeds
  for k = 0; k < 6; k = k + 1 {
    let sp = match k % 3 {
      0 => Species::Conifer
      1 => Species::WindOak
      _ => Species::FloweringFern
    }
    let syms = expand_lsystem(sp, 5, rng)
    let w = vec3(0.2 + k.to_double() * 0.1, 0.6, -0.15).normalize()
    let m = interpret_turtle(syms, w, 0.12 + k.to_double() * 0.03)
    let buf = @buffer.new(size_hint=syms.length())
    serialize_symbols_tail(syms, 0, buf)
    digest = fold_metrics(digest, m, buf)
  }

  digest
}
