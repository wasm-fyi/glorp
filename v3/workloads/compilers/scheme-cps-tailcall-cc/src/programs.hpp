#pragma once

#include <stdint.h>

namespace scm {

struct SchemeCase {
    const char *name;
    const char *source;
};

extern const SchemeCase SCHEME_SUITE[];
extern const uint32_t SCHEME_SUITE_LEN;

} // namespace scm
