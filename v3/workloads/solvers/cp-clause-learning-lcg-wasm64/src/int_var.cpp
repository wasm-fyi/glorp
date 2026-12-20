#include "int_var.hpp"

namespace lcg {

Lit IntVarData::ge_lit(int32_t v) const {
    if (v <= min_val) return LIT_TRUE;
    if (v > max_val) return LIT_FALSE;
    return Lit(ge_vars[static_cast<uint32_t>(v - min_val - 1)], false);
}

Lit IntVarData::le_lit(int32_t v) const {
    if (v >= max_val) return LIT_TRUE;
    if (v < min_val) return LIT_FALSE;
    return Lit(ge_vars[static_cast<uint32_t>(v - min_val)], true);
}

Lit IntVarData::eq_lit(int32_t v) const {
    if (v < min_val || v > max_val) return LIT_FALSE;
    if (min_val == max_val) return LIT_TRUE;
    if (v == min_val) return le_lit(min_val);
    if (v == max_val) return ge_lit(max_val);
    if (!direct_encoded) return LIT_UNDEF;
    return Lit(eq_vars[static_cast<uint32_t>(v - min_val)], false);
}

} // namespace lcg
