// OpenAPI 3.1 Security Requirement & OAuth2 Scope Evaluator
// Returns: 200 (authorized), 401 (missing/invalid credentials), 403 (insufficient scopes)

pub fn evaluate_security(
  op : OperationSpec,
  schemes : Map[String, SecurityScheme],
  qpairs : Array[(String, String)],
  headers : Array[HeaderPair],
  cookies : Map[String, String],
) -> Int {
  if op.security.length() == 0 {
    return 200
  }

  let mut saw_authenticated_but_forbidden = false

  // OR across SecurityRequirements
  for r = 0; r < op.security.length(); r = r + 1 {
    let req = op.security[r]
    let mut all_terms_ok = true
    let mut req_authn_ok = true
    let mut req_scope_failed = false

    // AND across SecurityTerms within one SecurityRequirement
    for t = 0; t < req.terms.length(); t = t + 1 {
      let term = req.terms[t]
      match schemes.get(term.scheme_name) {
        None => {
          all_terms_ok = false
          req_authn_ok = false
        }
        Some(scheme) =>
          match scheme.kind {
            OAuth2Bearer =>
              match find_header_ci(headers, "authorization") {
                Some(auth) =>
                  if starts_with_str(auth, "Bearer ") && auth.length() > 14 {
                    let tok = str_slice(auth, 7, auth.length())
                    // Token format: "glorp.<sub_id>.<scope1,scope2,...>"
                    let parts = split_char(tok, 46)
                    if parts.length() == 3 && parts[0] == "glorp" && parts[1].length() >= 3 {
                      let granted = split_char(parts[2], 44)
                      for s = 0; s < term.required_scopes.length(); s = s + 1 {
                        let need = term.required_scopes[s]
                        let mut has = false
                        for g = 0; g < granted.length(); g = g + 1 {
                          if granted[g] == need || granted[g] == "admin:all" {
                            has = true
                            break
                          }
                        }
                        if !has {
                          all_terms_ok = false
                          req_scope_failed = true
                        }
                      }
                    } else {
                      all_terms_ok = false
                      req_authn_ok = false
                    }
                  } else {
                    all_terms_ok = false
                    req_authn_ok = false
                  }
                None => {
                  all_terms_ok = false
                  req_authn_ok = false
                }
              }
            ApiKeyHeader(hdr_name) =>
              match find_header_ci(headers, ascii_lower(hdr_name)) {
                Some(key) =>
                  if !starts_with_str(key, "gk_live_") || key.length() < 16 {
                    all_terms_ok = false
                    req_authn_ok = false
                  }
                None => {
                  all_terms_ok = false
                  req_authn_ok = false
                }
              }
            ApiKeyQuery(qname) => {
              let mut found_key = ""
              for q = 0; q < qpairs.length(); q = q + 1 {
                if qpairs[q].0 == qname {
                  found_key = qpairs[q].1
                  break
                }
              }
              if !starts_with_str(found_key, "gk_live_") || found_key.length() < 16 {
                all_terms_ok = false
                req_authn_ok = false
              }
            }
            ApiKeyCookie(cname) =>
              match cookies.get(cname) {
                Some(ck) =>
                  if !starts_with_str(ck, "sess_") || ck.length() < 12 {
                    all_terms_ok = false
                    req_authn_ok = false
                  }
                None => {
                  all_terms_ok = false
                  req_authn_ok = false
                }
              }
            MutualTls =>
              match find_header_ci(headers, "x-ssl-client-dn") {
                Some(dn) =>
                  if !starts_with_str(dn, "CN=") || dn.length() < 8 {
                    all_terms_ok = false
                    req_authn_ok = false
                  }
                None => {
                  all_terms_ok = false
                  req_authn_ok = false
                }
              }
          }
      }
    }

    if all_terms_ok {
      return 200
    }
    if req_authn_ok && req_scope_failed {
      saw_authenticated_but_forbidden = true
    }
  }

  if saw_authenticated_but_forbidden {
    403
  } else {
    401
  }
}
