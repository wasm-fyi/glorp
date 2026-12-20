#pragma once

#include "arena.hpp"

namespace js2020 {

enum class FormatKind : uint8_t {
    None = 0,
    DateTime,
    Date,
    Time,
    Duration,
    Email,
    Hostname,
    Ipv4,
    Ipv6,
    Uuid,
    Uri,
    UriReference,
    JsonPointer,
    Regex,
    Unknown
};

FormatKind parse_format_kind(StrView name);
bool validate_format(FormatKind kind, StrView value);
uint32_t utf8_codepoint_len(StrView s);

} // namespace js2020
