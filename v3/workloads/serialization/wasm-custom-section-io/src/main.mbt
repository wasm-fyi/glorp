///|
fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn hash_bytes(h0 : UInt64, bs : Array[Byte]) -> UInt64 {
  let mut h = h0
  for b in bs {
    h = mix64(h, b.to_uint64())
  }
  h
}

fn build_sample_module(seed : Int) -> WasmModule {
  let rec_groups : Array[RecGroup] = [
    {
      types: [
        {
          is_final: false,
          supers: [],
          comp: StructType([(I32, false), (I64, true)]),
        },
        {
          is_final: true,
          supers: [0],
          comp: StructType([(I32, false), (I64, true), (F64, false)]),
        },
        {
          is_final: true,
          supers: [],
          comp: ArrayType(RefIdx(0, true), true),
        },
      ],
    },
    {
      types: [
        {
          is_final: true,
          supers: [],
          comp: FuncType([I32, I32], [I32]),
        },
        {
          is_final: true,
          supers: [],
          comp: FuncType([RefIdx(1, false)], [I64]),
        },
      ],
    },
  ]

  let func_types = [3U, 4U, 3U]
  let exports : Array[ExportItem] = [
    { name: "dispatch", kind: b'\x00', index: 0U },
    { name: "eval_node", kind: b'\x00', index: 1U },
  ]
  let codes : Array[CodeBody] = [
    {
      locals: [(2U, I32)],
      expr: [b'\x20', b'\x00', b'\x20', b'\x01', b'\x6a', b'\x0b'],
    },
    {
      locals: [(1U, I64)],
      expr: [b'\x20', b'\x00', b'\xfb', b'\x02', b'\x01', b'\x01', b'\x0b'],
    },
    {
      locals: [],
      expr: [b'\x41', (seed & 0x3f).to_byte(), b'\x0b'],
    },
  ]
  let name_sec : NameSection = {
    module_name: Some("glorp_wasm3_mod"),
    func_names: [(0U, "dispatch"), (1U, "eval_node"), (2U, "const_seed")],
    type_names: [(0U, "NodeBase"), (1U, "NodeLeaf"), (2U, "NodeArr")],
  }
  let branch_hints : Array[FuncBranchHints] = [
    { func_idx: 0U, hints: [(2U, b'\x01'), (14U, b'\x00')] },
    { func_idx: 1U, hints: [(4U, b'\x01')] },
  ]
  let other_customs : Array[RawCustomSection] = [
    { name: "producers", payload: [b'\x01', b'\x05', b'g', b'l', b'o', b'r', b'p'] },
  ]

  {
    rec_groups,
    func_types,
    exports,
    codes,
    name_sec,
    branch_hints,
    other_customs,
  }
}

pub fn benchmark() -> UInt64 {
  let mut acc = 0xcbf29ce484222325UL

  for round = 0; round < 5; round = round + 1 {
    let mod0 = build_sample_module(round * 11 + 3)
    let bin0 = encode_wasm_module(mod0)
    acc = hash_bytes(mix64(acc, bin0.length().to_uint64()), bin0)

    try {
      let (guard1, parsed1) = decode_wasm_module(bin0)
      acc = mix64(acc, guard1.to_uint64())

      // Transform AST: append extra branch hint and type name, then re-encode & re-verify
      parsed1.branch_hints.push({ func_idx: 2U, hints: [(1U, b'\x01')] })
      parsed1.name_sec.func_names.push((3U, "aux_helper"))
      let bin1 = encode_wasm_module(parsed1)
      let (guard2, parsed2) = decode_wasm_module(bin1)

      acc = mix64(acc, guard2.to_uint64())
      acc = mix64(acc, parsed2.rec_groups.length().to_uint64())
      acc = mix64(acc, parsed2.codes.length().to_uint64())
      acc = mix64(acc, parsed2.branch_hints.length().to_uint64())
      acc = hash_bytes(acc, bin1)
    } catch {
      _ => return 0xdead0001UL
    }
  }

  // Adversarial malformed modules triggering Wasm 3.0 exceptions & traps
  let bad_cases : Array[Array[Byte]] = [
    // 1. Bad magic (\0bad)
    [b'\x00', b'\x62', b'\x61', b'\x64', b'\x01', b'\x00', b'\x00', b'\x00'],
    // 2. Unsupported version (2)
    [b'\x00', b'\x61', b'\x73', b'\x6d', b'\x02', b'\x00', b'\x00', b'\x00'],
    // 3. Bounds trap: section 10 (code) declares 99 bytes when only 2 remain
    [b'\x00', b'\x61', b'\x73', b'\x6d', b'\x01', b'\x00', b'\x00', b'\x00', b'\x0a', b'\x63', b'\x00', b'\x00'],
    // 4. LEB128 5-byte overflow
    [b'\x00', b'\x61', b'\x73', b'\x6d', b'\x01', b'\x00', b'\x00', b'\x00', b'\x01', b'\x80', b'\x80', b'\x80', b'\x80', b'\x80'],
  ]

  for i = 0; i < bad_cases.length(); i = i + 1 {
    let code_tag = try {
      let _ = decode_wasm_module(bad_cases[i])
      0
    } catch {
      InvalidMagic(_) => 11
      UnsupportedVersion(_) => 22
      BoundsTrap(_, _) => 33
      Leb128Overflow => 44
      _ => 55
    }
    if code_tag == 0 {
      return 0xdead0002UL
    }
    acc = mix64(acc, code_tag.to_uint64() + i.to_uint64())
  }

  acc
}
