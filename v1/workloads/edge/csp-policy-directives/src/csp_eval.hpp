#pragma once

#include "csp_types.hpp"

struct UrlParts {
    StrView scheme;
    StrView host;
    StrView path;
    uint16_t port = 0;
};

struct ResourceRequest {
    DirectiveKind directive = DirectiveKind::ScriptSrcElem;
    UrlParts doc_origin;
    UrlParts target;
    StrView nonce;
    StrView sha256_hash;
    bool is_inline = false;
    bool is_parser_inserted = true;
    bool is_eval = false;
};

struct EvalResult {
    bool allowed = true;
    uint32_t enforce_violations = 0;
    uint32_t report_violations = 0;
    uint8_t effective_dir_mask = 0;
    bool upgraded_scheme = false;
};

const DirectiveEntry* resolve_effective_directive(const CspPolicy& policy, DirectiveKind requested, DirectiveKind& out_effective);
bool evaluate_policy(const CspPolicy& policy, const ResourceRequest& req, DirectiveKind& out_effective);
EvalResult evaluate_policy_set(const CspPolicySet& set, const ResourceRequest& req);
