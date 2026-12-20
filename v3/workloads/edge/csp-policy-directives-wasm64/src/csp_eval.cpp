#include "csp_eval.hpp"

static uint16_t default_port_for_scheme(StrView scheme) {
    if (scheme.eq_ci("http") || scheme.eq_ci("ws")) return 80;
    if (scheme.eq_ci("https") || scheme.eq_ci("wss")) return 443;
    return 0;
}

static bool scheme_matches_csp(StrView src_scheme, StrView target_scheme) {
    if (src_scheme.eq_ci(target_scheme)) return true;
    // W3C CSP3 §6.6.1.3: http: matches https:; ws: matches wss:
    if (src_scheme.eq_ci("http") && target_scheme.eq_ci("https")) return true;
    if (src_scheme.eq_ci("ws") && target_scheme.eq_ci("wss")) return true;
    if (src_scheme.eq_ci("http") && (target_scheme.eq_ci("wss") || target_scheme.eq_ci("ws"))) return false;
    return false;
}

static bool host_matches_csp(const SourceExpr& expr, StrView target_host) {
    if (expr.wildcard_sub) {
        if (target_host.len <= expr.host.len + 1) return false;
        size_t diff = target_host.len - expr.host.len;
        if (target_host.ptr[diff - 1] != '.') return false;
        StrView suffix = target_host.slice(diff, target_host.len);
        return suffix.eq_ci(expr.host);
    }
    return expr.host.eq_ci(target_host);
}

static bool path_matches_csp(StrView expr_path, StrView target_path) {
    if (expr_path.empty()) return true;
    if (target_path.empty()) return expr_path.eq("/");
    if (expr_path.ptr[expr_path.len - 1] == '/') {
        if (target_path.len < expr_path.len) return false;
        return target_path.slice(0, expr_path.len).eq(expr_path);
    }
    return target_path.eq(expr_path);
}

static bool origin_matches_self(const UrlParts& doc, const UrlParts& target) {
    if (!doc.host.eq_ci(target.host)) return false;
    if (!scheme_matches_csp(doc.scheme, target.scheme)) return false;
    uint16_t dp = doc.port ? doc.port : default_port_for_scheme(doc.scheme);
    uint16_t tp = target.port ? target.port : default_port_for_scheme(target.scheme);
    return dp == tp;
}

static bool is_script_directive(DirectiveKind k) {
    return k == DirectiveKind::ScriptSrc ||
           k == DirectiveKind::ScriptSrcElem ||
           k == DirectiveKind::ScriptSrcAttr;
}

static bool is_fetch_directive(DirectiveKind k) {
    switch (k) {
        case DirectiveKind::DefaultSrc:
        case DirectiveKind::ScriptSrc:
        case DirectiveKind::ScriptSrcElem:
        case DirectiveKind::ScriptSrcAttr:
        case DirectiveKind::StyleSrc:
        case DirectiveKind::StyleSrcElem:
        case DirectiveKind::ConnectSrc:
        case DirectiveKind::ImgSrc:
        case DirectiveKind::FontSrc:
        case DirectiveKind::FrameSrc:
        case DirectiveKind::ChildSrc:
        case DirectiveKind::WorkerSrc:
        case DirectiveKind::ObjectSrc:
            return true;
        default:
            return false;
    }
}

const DirectiveEntry* resolve_effective_directive(
    const CspPolicy& policy,
    DirectiveKind requested,
    DirectiveKind& out_effective
) {
    auto check = [&](DirectiveKind k) -> const DirectiveEntry* {
        const DirectiveEntry& d = policy.directives[static_cast<size_t>(k)];
        if (d.present) {
            out_effective = k;
            return &d;
        }
        return nullptr;
    };

    if (const DirectiveEntry* d = check(requested)) return d;

    if (requested == DirectiveKind::ScriptSrcElem || requested == DirectiveKind::ScriptSrcAttr) {
        if (const DirectiveEntry* d = check(DirectiveKind::ScriptSrc)) return d;
    } else if (requested == DirectiveKind::StyleSrcElem) {
        if (const DirectiveEntry* d = check(DirectiveKind::StyleSrc)) return d;
    } else if (requested == DirectiveKind::WorkerSrc) {
        if (const DirectiveEntry* d = check(DirectiveKind::ChildSrc)) return d;
        if (const DirectiveEntry* d = check(DirectiveKind::ScriptSrc)) return d;
    }

    if (is_fetch_directive(requested)) {
        if (const DirectiveEntry* d = check(DirectiveKind::DefaultSrc)) return d;
    }

    out_effective = requested;
    return nullptr;
}

static bool match_source_list(const DirectiveEntry& entry, const ResourceRequest& req, DirectiveKind eff_dir) {
    // Nonce and Hash checks (case-sensitive)
    if (!req.nonce.empty()) {
        for (size_t i = 0; i < entry.sources.count; i++) {
            const SourceExpr& s = entry.sources[i];
            if (s.kind == SourceKind::Nonce && s.token.eq(req.nonce)) {
                return true;
            }
        }
    }

    if (!req.sha256_hash.empty()) {
        for (size_t i = 0; i < entry.sources.count; i++) {
            const SourceExpr& s = entry.sources[i];
            if (s.kind == SourceKind::HashSha256 && s.token.eq(req.sha256_hash)) {
                return true;
            }
        }
    }

    if (req.is_eval) {
        return entry.has_unsafe_eval;
    }

    // CSP3 'strict-dynamic' for script directives:
    // ignores host/scheme/'self'/'unsafe-inline'; trusts non-parser-inserted dynamically loaded scripts.
    bool strict_dyn = entry.has_strict_dynamic && is_script_directive(eff_dir);

    if (req.is_inline) {
        if (strict_dyn) {
            return false; // Must have matched nonce/hash above
        }
        return entry.has_unsafe_inline;
    }

    if (strict_dyn) {
        return !req.is_parser_inserted;
    }

    // Network/URL source matching
    if (entry.has_wildcard) {
        // Per CSP3 §6.6.1.1, '*' matches network schemes (not data:, blob:, filesystem:)
        if (req.target.scheme.eq_ci("http") || req.target.scheme.eq_ci("https") ||
            req.target.scheme.eq_ci("ws") || req.target.scheme.eq_ci("wss")) {
            return true;
        }
    }

    if (entry.has_self && origin_matches_self(req.doc_origin, req.target)) {
        return true;
    }

    for (size_t i = 0; i < entry.sources.count; i++) {
        const SourceExpr& expr = entry.sources[i];
        if (expr.kind == SourceKind::SchemeOnly) {
            if (scheme_matches_csp(expr.scheme, req.target.scheme)) return true;
        } else if (expr.kind == SourceKind::HostExpr) {
            StrView expected_scheme = expr.has_scheme ? expr.scheme : req.doc_origin.scheme;
            if (!scheme_matches_csp(expected_scheme, req.target.scheme)) continue;
            if (!host_matches_csp(expr, req.target.host)) continue;

            if (expr.has_port) {
                if (!expr.port_any) {
                    uint16_t tp = req.target.port ? req.target.port : default_port_for_scheme(req.target.scheme);
                    if (tp != expr.port) continue;
                }
            } else {
                uint16_t ep = default_port_for_scheme(expected_scheme);
                uint16_t tp = req.target.port ? req.target.port : default_port_for_scheme(req.target.scheme);
                if (ep != tp) continue;
            }

            if (!path_matches_csp(expr.path, req.target.path)) continue;
            return true;
        }
    }

    return false;
}

bool evaluate_policy(const CspPolicy& policy, const ResourceRequest& req, DirectiveKind& out_effective) {
    const DirectiveEntry* entry = resolve_effective_directive(policy, req.directive, out_effective);
    if (!entry) {
        return true; // No governing directive -> allowed
    }
    if (entry->sources.count == 0) {
        // E.g. 'none' or empty source list
        return false;
    }
    return match_source_list(*entry, req, out_effective);
}

EvalResult evaluate_policy_set(const CspPolicySet& set, const ResourceRequest& req) {
    EvalResult res;
    ResourceRequest eff_req = req;

    for (size_t i = 0; i < set.policies.count; i++) {
        if (set.policies[i].upgrade_insecure_requests && eff_req.target.scheme.eq_ci("http")) {
            eff_req.target.scheme = StrView("https");
            if (eff_req.target.port == 80) eff_req.target.port = 443;
            res.upgraded_scheme = true;
        }
    }

    for (size_t i = 0; i < set.policies.count; i++) {
        const CspPolicy& pol = set.policies[i];
        DirectiveKind eff_dir = eff_req.directive;
        bool ok = evaluate_policy(pol, eff_req, eff_dir);
        res.effective_dir_mask |= static_cast<uint8_t>(1u << (static_cast<uint8_t>(eff_dir) & 7u));
        if (!ok) {
            if (pol.report_only) {
                res.report_violations++;
            } else {
                res.enforce_violations++;
                res.allowed = false;
            }
        }
    }
    return res;
}
