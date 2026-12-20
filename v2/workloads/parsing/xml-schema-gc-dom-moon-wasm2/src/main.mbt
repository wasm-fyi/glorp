///|
fn bench_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
/// Pure, idempotent Wasm 3.0 GC benchmark entry point.
/// Compiles two real XSD 1.0 schemas from XML into typed schema models and
/// runs 12 rounds of namespace-aware XML 1.0 DOM parsing + XSD content-model
/// & datatype validation across all 14 valid and adversarial test documents.
pub fn benchmark() -> UInt64 {
  let xsd_sources = get_xsd_schemas()
  let cases = get_xml_test_cases()
  let mut acc = 14695981039346656037UL

  for round = 0; round < 12; round = round + 1 {
    // Re-compile XSD schemas from XML DOM each round to exercise schema compilation under GC
    let schemas : Array[XsdSchema] = []
    for s = 0; s < xsd_sources.length(); s = s + 1 {
      try {
        let sc = compile_xsd(xsd_sources[s])
        schemas.push(sc)
        acc = bench_mix(acc, sc.simple_types.length().to_uint64())
        acc = bench_mix(acc, sc.complex_types.length().to_uint64())
        acc = bench_mix(acc, sc.global_elements.length().to_uint64())
      } catch {
        _ => return 0xDEAD0001UL | s.to_uint64()
      }
    }

    let mut valid_ok = 0
    let mut wf_errs = 0
    let mut xsd_errs = 0

    for i = 0; i < cases.length(); i = i + 1 {
      let tc = cases[i]
      // Prefix with deterministic XML prolog comment per round
      let xml_src = if tc.xml.length() >= 5 && tc.xml[0:5].to_owned() == "<?xml" {
        tc.xml
      } else {
        "<!-- round-" + round.to_string() + " -->" + tc.xml
      }
      let mut got_err = 0
      let mut err_detail = 0
      try {
        let doc = parse_xml(xml_src)
        let stats = validate_xml_against_xsd(doc, schemas[tc.schema_idx])
        valid_ok += 1
        acc = bench_mix(acc, stats.dom_hash)
        acc = bench_mix(acc, doc.node_count.to_uint64())
        acc = bench_mix(acc, stats.elements_validated.to_uint64())
        acc = bench_mix(acc, stats.attrs_validated.to_uint64())
        acc = bench_mix(acc, stats.ids_recorded.to_uint64())
        acc = bench_mix(acc, stats.text_nodes.to_uint64())
        acc = bench_mix(acc, stats.cdata_nodes.to_uint64())
        acc = bench_mix(acc, stats.comment_nodes.to_uint64())
        acc = bench_mix(acc, stats.pi_nodes.to_uint64())
      } catch {
        WellFormedError(_, line, col) => {
          got_err = 1
          err_detail = line * 1000 + col
          wf_errs += 1
        }
        SchemaError(_, _, code) => {
          got_err = 2
          err_detail = code
          xsd_errs += 1
        }
      }
      if got_err != tc.expect_err {
        return 0xDEAD1000UL | (i.to_uint64() << 8) | got_err.to_uint64()
      }
      acc = bench_mix(acc, got_err.to_uint64())
      acc = bench_mix(acc, err_detail.to_uint64())
    }

    if valid_ok != 4 || wf_errs != 5 || xsd_errs != 5 {
      return 0xDEADFFFFUL
    }
    acc = bench_mix(acc, valid_ok.to_uint64())
    acc = bench_mix(acc, wf_errs.to_uint64())
    acc = bench_mix(acc, xsd_errs.to_uint64())
  }

  acc
}
