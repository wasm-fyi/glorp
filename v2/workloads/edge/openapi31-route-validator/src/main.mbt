fn media_type_matches(content_type : String, allowed : Array[String]) -> Bool {
  let semi = index_of_char(content_type, 59) // ';'
  let base = if semi >= 0 {
    str_trim_ascii(ascii_lower(str_slice(content_type, 0, semi)))
  } else {
    str_trim_ascii(ascii_lower(content_type))
  }
  for i = 0; i < allowed.length(); i = i + 1 {
    if base == allowed[i] {
      return true
    }
  }
  false
}

fn validate_request(spec : GatewaySpec, req : HttpRequest) -> ValidationOutcome {
  // 1. Route Trie lookup
  let (op, path_params) = match spec.router.match_request(req.method_, req.raw_path) {
    NotFound =>
      return {
        status: 404,
        op_id: "",
        error_code: 404,
        coerced_count: 0,
        schema_nodes: 0,
        digest: fnv1a_str(14695981039346656037UL, req.raw_path),
      }
    MethodNotAllowed(mask) =>
      return {
        status: 405,
        op_id: "",
        error_code: mask,
        coerced_count: 0,
        schema_nodes: 0,
        digest: fnv1a_u64(14695981039346656037UL, mask.to_uint64()),
      }
    Matched(op, pp) => (op, pp)
  }

  let qpairs = parse_query_pairs(req.raw_query)
  let cookies = parse_cookie_map(req.headers)

  // 2. Security Requirements & OAuth2 Scopes
  let sec_status = evaluate_security(op, spec.schemes, qpairs, req.headers, cookies)
  if sec_status != 200 {
    return {
      status: sec_status,
      op_id: op.op_id,
      error_code: sec_status,
      coerced_count: 0,
      schema_nodes: 0,
      digest: fnv1a_u64(fnv1a_str(14695981039346656037UL, op.op_id), sec_status.to_uint64()),
    }
  }

  // 3. Parameter Extraction, Coercion & Schema Validation
  let pr = extract_and_validate_params(
    op,
    path_params,
    qpairs,
    req.headers,
    cookies,
    spec.registry,
  )
  if !pr.ok {
    return {
      status: pr.status,
      op_id: op.op_id,
      error_code: pr.err_code,
      coerced_count: pr.coerced.length(),
      schema_nodes: pr.nodes_visited,
      digest: fnv1a_u64(fnv1a_str(14695981039346656037UL, op.op_id), pr.err_code.to_uint64()),
    }
  }

  let mut total_nodes = pr.nodes_visited
  let mut h = fnv1a_str(14695981039346656037UL, op.op_id)
  let pkeys : Array[String] = []
  pr.coerced.each(fn(k, _v) { pkeys.push(k) })
  pkeys.sort()
  for i = 0; i < pkeys.length(); i = i + 1 {
    let k = pkeys[i]
    h = fnv1a_str(h, k)
    match pr.coerced.get(k) {
      Some(v) => h = hash_json(h, v)
      None => ()
    }
  }

  // 4. Request Body Media Type + @json.parse + OpenAPI 3.1 Schema Validation
  match op.body_schema {
    Some(body_sch) => {
      if req.body.length() == 0 {
        if op.body_required {
          return {
            status: 400,
            op_id: op.op_id,
            error_code: 301,
            coerced_count: pr.coerced.length(),
            schema_nodes: total_nodes,
            digest: fnv1a_u64(h, 301UL),
          }
        }
      } else {
        match find_header_ci(req.headers, "content-type") {
          None =>
            return {
              status: 415,
              op_id: op.op_id,
              error_code: 302,
              coerced_count: pr.coerced.length(),
              schema_nodes: total_nodes,
              digest: fnv1a_u64(h, 302UL),
            }
          Some(ct) =>
            if !media_type_matches(ct, op.body_media_types) {
              return {
                status: 415,
                op_id: op.op_id,
                error_code: 303,
                coerced_count: pr.coerced.length(),
                schema_nodes: total_nodes,
                digest: fnv1a_u64(h, 303UL),
              }
            }
        }

        let parsed_body : Json? = try {
          Some(@json.parse(req.body))
        } catch {
          _ => None
        }
        match parsed_body {
          None =>
            return {
              status: 400,
              op_id: op.op_id,
              error_code: 304,
              coerced_count: pr.coerced.length(),
              schema_nodes: total_nodes,
              digest: fnv1a_u64(h, 304UL),
            }
          Some(jbody) => {
            let bctx = SchemaCtx::new(spec.registry)
            let ok = validate_schema(bctx, body_sch, jbody, 0)
            total_nodes = total_nodes + bctx.nodes_visited
            if !ok {
              return {
                status: 422,
                op_id: op.op_id,
                error_code: bctx.first_err,
                coerced_count: pr.coerced.length(),
                schema_nodes: total_nodes,
                digest: fnv1a_u64(h, bctx.first_err.to_uint64()),
              }
            }
            h = hash_json(h, jbody)
          }
        }
      }
    }
    None => ()
  }

  {
    status: 200,
    op_id: op.op_id,
    error_code: 0,
    coerced_count: pr.coerced.length(),
    schema_nodes: total_nodes,
    digest: h,
  }
}

pub fn benchmark() -> UInt64 {
  let spec = build_openapi31_spec()
  let traffic = generate_traffic()

  let mut h = 14695981039346656037UL
  let mut mismatches = 0
  let mut total_coerced = 0
  let mut total_nodes = 0
  let mut c200 = 0
  let mut c400 = 0
  let mut c401 = 0
  let mut c403 = 0
  let mut c404 = 0
  let mut c405 = 0
  let mut c415 = 0
  let mut c422 = 0

  for i = 0; i < traffic.length(); i = i + 1 {
    let req = traffic[i]
    let out = validate_request(spec, req)
    if out.status != req.expected_status {
      mismatches = mismatches + 1
    }
    match out.status {
      200 => c200 = c200 + 1
      400 => c400 = c400 + 1
      401 => c401 = c401 + 1
      403 => c403 = c403 + 1
      404 => c404 = c404 + 1
      405 => c405 = c405 + 1
      415 => c415 = c415 + 1
      422 => c422 = c422 + 1
      _ => ()
    }
    total_coerced = total_coerced + out.coerced_count
    total_nodes = total_nodes + out.schema_nodes
    h = fnv1a_u64(h, out.status.to_uint64())
    h = fnv1a_u64(h, out.error_code.to_uint64())
    h = fnv1a_u64(h, out.digest)
  }

  if mismatches != 0 {
    return 0xBAD0000000000000UL | mismatches.to_uint64()
  }

  h = fnv1a_u64(h, c200.to_uint64())
  h = fnv1a_u64(h, c400.to_uint64())
  h = fnv1a_u64(h, c401.to_uint64())
  h = fnv1a_u64(h, c403.to_uint64())
  h = fnv1a_u64(h, c404.to_uint64())
  h = fnv1a_u64(h, c405.to_uint64())
  h = fnv1a_u64(h, c415.to_uint64())
  h = fnv1a_u64(h, c422.to_uint64())
  h = fnv1a_u64(h, total_coerced.to_uint64())
  h = fnv1a_u64(h, total_nodes.to_uint64())
  h = fnv1a_u64(h, spec.router.total_routes.to_uint64())
  h
}
