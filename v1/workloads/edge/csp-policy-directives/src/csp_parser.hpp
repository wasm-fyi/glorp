#pragma once

#include "csp_types.hpp"

DirectiveKind parse_directive_name(StrView name);
bool parse_source_expression(StrView tok, SourceExpr& out);
void parse_csp_header(const char* header_str, bool report_only, CspPolicySet& out_set);
