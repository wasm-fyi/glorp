#include "csp_parser.hpp"

static uint16_t parse_port_digits(StrView s) {
    if (s.empty()) return 0;
    uint32_t acc = 0;
    for (size_t i = 0; i < s.len; i++) {
        char c = s.ptr[i];
        if (c < '0' || c > '9') return 0;
        acc = acc * 10u + static_cast<uint32_t>(c - '0');
        if (acc > 65535u) return 0;
    }
    return static_cast<uint16_t>(acc);
}

static bool is_valid_scheme_str(StrView s) {
    if (s.empty()) return false;
    char c0 = s.ptr[0];
    if (!((c0 >= 'a' && c0 <= 'z') || (c0 >= 'A' && c0 <= 'Z'))) return false;
    for (size_t i = 1; i < s.len; i++) {
        char c = s.ptr[i];
        bool ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                  (c >= '0' && c <= '9') || c == '+' || c == '-' || c == '.';
        if (!ok) return false;
    }
    return true;
}

DirectiveKind parse_directive_name(StrView name) {
    if (name.eq_ci("default-src")) return DirectiveKind::DefaultSrc;
    if (name.eq_ci("script-src")) return DirectiveKind::ScriptSrc;
    if (name.eq_ci("script-src-elem")) return DirectiveKind::ScriptSrcElem;
    if (name.eq_ci("script-src-attr")) return DirectiveKind::ScriptSrcAttr;
    if (name.eq_ci("style-src")) return DirectiveKind::StyleSrc;
    if (name.eq_ci("style-src-elem")) return DirectiveKind::StyleSrcElem;
    if (name.eq_ci("connect-src")) return DirectiveKind::ConnectSrc;
    if (name.eq_ci("img-src")) return DirectiveKind::ImgSrc;
    if (name.eq_ci("font-src")) return DirectiveKind::FontSrc;
    if (name.eq_ci("frame-src")) return DirectiveKind::FrameSrc;
    if (name.eq_ci("child-src")) return DirectiveKind::ChildSrc;
    if (name.eq_ci("worker-src")) return DirectiveKind::WorkerSrc;
    if (name.eq_ci("object-src")) return DirectiveKind::ObjectSrc;
    if (name.eq_ci("frame-ancestors")) return DirectiveKind::FrameAncestors;
    if (name.eq_ci("base-uri")) return DirectiveKind::BaseUri;
    if (name.eq_ci("form-action")) return DirectiveKind::FormAction;
    if (name.eq_ci("upgrade-insecure-requests")) return DirectiveKind::UpgradeInsecureRequests;
    return DirectiveKind::Unknown;
}

bool parse_source_expression(StrView tok, SourceExpr& out) {
    out = SourceExpr{};
    if (tok.empty()) return false;

    if (tok.eq("*")) {
        out.kind = SourceKind::Wildcard;
        return true;
    }
    if (tok.eq_ci("'none'")) {
        out.kind = SourceKind::None;
        return true;
    }
    if (tok.eq_ci("'self'")) {
        out.kind = SourceKind::SelfOrigin;
        return true;
    }
    if (tok.eq_ci("'unsafe-inline'")) {
        out.kind = SourceKind::UnsafeInline;
        return true;
    }
    if (tok.eq_ci("'unsafe-eval'")) {
        out.kind = SourceKind::UnsafeEval;
        return true;
    }
    if (tok.eq_ci("'strict-dynamic'")) {
        out.kind = SourceKind::StrictDynamic;
        return true;
    }

    if (tok.len >= 9 && tok.ptr[0] == '\'' && tok.ptr[tok.len - 1] == '\'') {
        StrView inner = tok.slice(1, tok.len - 1);
        if (inner.starts_with_ci("nonce-")) {
            StrView val = inner.slice(6, inner.len);
            if (val.empty()) return false;
            out.kind = SourceKind::Nonce;
            out.token = val;
            return true;
        }
        if (inner.starts_with_ci("sha256-")) {
            StrView val = inner.slice(7, inner.len);
            if (val.empty()) return false;
            out.kind = SourceKind::HashSha256;
            out.token = val;
            return true;
        }
        if (inner.starts_with_ci("sha384-")) {
            StrView val = inner.slice(7, inner.len);
            if (val.empty()) return false;
            out.kind = SourceKind::HashSha384;
            out.token = val;
            return true;
        }
        if (inner.starts_with_ci("sha512-")) {
            StrView val = inner.slice(7, inner.len);
            if (val.empty()) return false;
            out.kind = SourceKind::HashSha512;
            out.token = val;
            return true;
        }
        return false;
    }

    // Scheme-source: "https:", "data:", "blob:", "wss:"
    if (tok.ptr[tok.len - 1] == ':') {
        StrView sch = tok.slice(0, tok.len - 1);
        if (is_valid_scheme_str(sch)) {
            out.kind = SourceKind::SchemeOnly;
            out.scheme = sch;
            out.has_scheme = true;
            return true;
        }
        return false;
    }

    // Host-source: [scheme://][*.]host[:port|*][/path]
    StrView rest = tok;
    int sch_sep = -1;
    for (size_t i = 0; i + 2 < rest.len; i++) {
        if (rest.ptr[i] == ':' && rest.ptr[i + 1] == '/' && rest.ptr[i + 2] == '/') {
            sch_sep = static_cast<int>(i);
            break;
        }
    }
    if (sch_sep >= 0) {
        StrView sch = rest.slice(0, static_cast<size_t>(sch_sep));
        if (!is_valid_scheme_str(sch)) return false;
        out.has_scheme = true;
        out.scheme = sch;
        rest = rest.slice(static_cast<size_t>(sch_sep + 3), rest.len);
    }

    if (rest.empty()) return false;

    int slash = rest.find_char('/');
    StrView authority = (slash >= 0) ? rest.slice(0, static_cast<size_t>(slash)) : rest;
    if (slash >= 0) {
        out.path = rest.slice(static_cast<size_t>(slash), rest.len);
    }

    if (authority.empty()) return false;

    int colon = authority.find_char(':');
    StrView host_part = (colon >= 0) ? authority.slice(0, static_cast<size_t>(colon)) : authority;
    if (colon >= 0) {
        StrView p = authority.slice(static_cast<size_t>(colon + 1), authority.len);
        if (p.eq("*")) {
            out.has_port = true;
            out.port_any = true;
        } else {
            uint16_t pn = parse_port_digits(p);
            if (pn == 0) return false;
            out.has_port = true;
            out.port = pn;
        }
    }

    if (host_part.starts_with_ci("*.")) {
        out.wildcard_sub = true;
        host_part = host_part.slice(2, host_part.len);
    }
    if (host_part.empty()) return false;

    out.kind = SourceKind::HostExpr;
    out.host = host_part;
    return true;
}

static void parse_single_policy(StrView pol_str, bool report_only, CspPolicy& policy) {
    policy.report_only = report_only;
    size_t pos = 0;
    while (pos < pol_str.len) {
        int semi = pol_str.find_char(';', pos);
        size_t end = (semi >= 0) ? static_cast<size_t>(semi) : pol_str.len;
        StrView dir_slice = pol_str.slice(pos, end).trim();
        pos = end + 1;

        if (dir_slice.empty()) continue;

        // First whitespace-delimited token is the directive name
        size_t name_end = 0;
        while (name_end < dir_slice.len && !is_ascii_ws(dir_slice.ptr[name_end])) {
            name_end++;
        }
        StrView dir_name = dir_slice.slice(0, name_end);
        DirectiveKind kind = parse_directive_name(dir_name);
        if (kind == DirectiveKind::Unknown) continue;

        DirectiveEntry& entry = policy.directives[static_cast<size_t>(kind)];
        // W3C CSP3 §2.2.1: First directive wins within a single policy
        if (entry.present) continue;
        entry.present = true;

        if (kind == DirectiveKind::UpgradeInsecureRequests) {
            policy.upgrade_insecure_requests = true;
            continue;
        }

        StrView val_str = dir_slice.slice(name_end, dir_slice.len).trim();
        size_t vp = 0;
        while (vp < val_str.len) {
            while (vp < val_str.len && is_ascii_ws(val_str.ptr[vp])) vp++;
            if (vp >= val_str.len) break;
            size_t te = vp;
            while (te < val_str.len && !is_ascii_ws(val_str.ptr[te])) te++;
            StrView tok = val_str.slice(vp, te);
            vp = te;

            SourceExpr expr;
            if (!parse_source_expression(tok, expr)) continue;
            switch (expr.kind) {
                case SourceKind::None:
                    entry.has_none = true;
                    break;
                case SourceKind::Wildcard:
                    entry.has_wildcard = true;
                    entry.sources.push_back(expr);
                    break;
                case SourceKind::SelfOrigin:
                    entry.has_self = true;
                    entry.sources.push_back(expr);
                    break;
                case SourceKind::UnsafeInline:
                    entry.has_unsafe_inline = true;
                    entry.sources.push_back(expr);
                    break;
                case SourceKind::UnsafeEval:
                    entry.has_unsafe_eval = true;
                    entry.sources.push_back(expr);
                    break;
                case SourceKind::StrictDynamic:
                    entry.has_strict_dynamic = true;
                    entry.sources.push_back(expr);
                    break;
                default:
                    entry.sources.push_back(expr);
                    break;
            }
        }
    }
}

void parse_csp_header(const char* header_str, bool report_only, CspPolicySet& out_set) {
    StrView full(header_str);
    size_t pos = 0;
    while (pos < full.len) {
        int comma = full.find_char(',', pos);
        size_t end = (comma >= 0) ? static_cast<size_t>(comma) : full.len;
        StrView pol_slice = full.slice(pos, end).trim();
        pos = end + 1;
        if (pol_slice.empty()) continue;

        CspPolicy pol;
        parse_single_policy(pol_slice, report_only, pol);
        out_set.policies.push_back(pol);
    }
}
