#include "tape_validator.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

enum ContainerKind : uint8_t {
    CK_OBJECT = 0,
    CK_ARRAY  = 1
};

enum ExpectKind : uint8_t {
    EXP_VALUE = 0,
    EXP_KEY_OR_END = 1,
    EXP_COLON = 2,
    EXP_COMMA_OR_END = 3
};

static uint64_t hash_json_string(const uint8_t *buf, size_t len, uint32_t start_pos, uint32_t *out_end) {
    /* buf[start_pos] == '"' */
    uint32_t p = start_pos + 1;
    uint64_t h = glorp_fnv1a64_init();
    while (p < len) {
        uint8_t c = buf[p++];
        if (c == '"') {
            *out_end = p;
            return h;
        }
        if (c == '\\' && p < len) {
            uint8_t esc = buf[p++];
            uint8_t decoded = esc;
            switch (esc) {
                case 'n': decoded = '\n'; break;
                case 'r': decoded = '\r'; break;
                case 't': decoded = '\t'; break;
                case 'b': decoded = '\b'; break;
                case 'f': decoded = '\f'; break;
                case '"': case '\\': case '/': decoded = esc; break;
                case 'u': decoded = 0x75u; break;
                default: decoded = esc; break;
            }
            h = glorp_fnv1a64_u64(h, decoded ^ 0xA500ULL);
        } else {
            h = glorp_fnv1a64_u64(h, c);
        }
    }
    *out_end = p;
    return h;
}

static uint64_t parse_scalar_token(const uint8_t *buf, size_t len, uint32_t pos, JsonStats *st) {
    uint8_t c = buf[pos];
    if (c == 't') {
        st->bool_count++;
        return 0x74727565ULL;
    }
    if (c == 'f') {
        st->bool_count++;
        return 0x66616C7365ULL;
    }
    if (c == 'n') {
        st->null_count++;
        return 0x6E756C6CULL;
    }
    /* Numeric token */
    st->number_count++;
    uint32_t end = pos;
    while (end < len) {
        uint8_t ch = buf[end];
        if ((ch >= '0' && ch <= '9') || ch == '-' || ch == '+' || ch == '.' || ch == 'e' || ch == 'E') {
            end++;
        } else {
            break;
        }
    }
    return XXH64(buf + pos, end - pos, 0x4E554DULL);
}

bool validate_and_walk_stage2(
    const uint8_t *buf,
    size_t len,
    const uint32_t *indices,
    uint32_t count,
    JsonStats *out_stats
) {
    static constexpr uint32_t MAX_DEPTH = 128;
    ContainerKind stack_kind[MAX_DEPTH];
    uint32_t depth = 0;

    JsonStats st{};
    st.structural_count = count;
    uint64_t h = glorp_fnv1a64_init();

    ExpectKind exp = EXP_VALUE;
    for (uint32_t i = 0; i < count; i++) {
        uint32_t pos = indices[i];
        if (pos >= len) return false;
        uint8_t ch = buf[pos];

        if (exp == EXP_KEY_OR_END) {
            if (ch == '}') {
                if (depth == 0 || stack_kind[depth - 1] != CK_OBJECT) return false;
                depth--;
                exp = (depth == 0) ? EXP_VALUE : EXP_COMMA_OR_END;
                continue;
            }
            if (ch != '"') return false;
            uint32_t end_p = pos;
            uint64_t kh = hash_json_string(buf, len, pos, &end_p);
            st.string_count++;
            h = glorp_fnv1a64_u64(h, kh);
            exp = EXP_COLON;
            continue;
        }

        if (exp == EXP_COLON) {
            if (ch != ':') return false;
            exp = EXP_VALUE;
            continue;
        }

        if (exp == EXP_COMMA_OR_END) {
            if (ch == ',') {
                exp = (stack_kind[depth - 1] == CK_OBJECT) ? EXP_KEY_OR_END : EXP_VALUE;
                continue;
            }
            if (ch == '}') {
                if (depth == 0 || stack_kind[depth - 1] != CK_OBJECT) return false;
                depth--;
                exp = EXP_COMMA_OR_END;
                continue;
            }
            if (ch == ']') {
                if (depth == 0 || stack_kind[depth - 1] != CK_ARRAY) return false;
                depth--;
                exp = EXP_COMMA_OR_END;
                continue;
            }
            return false;
        }

        /* exp == EXP_VALUE */
        if (ch == '{') {
            if (depth >= MAX_DEPTH) return false;
            stack_kind[depth++] = CK_OBJECT;
            if (depth > st.max_depth) st.max_depth = depth;
            st.object_count++;
            exp = EXP_KEY_OR_END;
        } else if (ch == '[') {
            if (depth >= MAX_DEPTH) return false;
            stack_kind[depth++] = CK_ARRAY;
            if (depth > st.max_depth) st.max_depth = depth;
            st.array_count++;
            exp = EXP_VALUE;
        } else if (ch == ']') {
            if (depth == 0 || stack_kind[depth - 1] != CK_ARRAY) return false;
            depth--;
            exp = EXP_COMMA_OR_END;
        } else if (ch == '"') {
            uint32_t end_p = pos;
            uint64_t sh = hash_json_string(buf, len, pos, &end_p);
            st.string_count++;
            h = glorp_fnv1a64_u64(h, sh);
            exp = EXP_COMMA_OR_END;
        } else {
            uint64_t vh = parse_scalar_token(buf, len, pos, &st);
            h = glorp_fnv1a64_u64(h, vh);
            exp = EXP_COMMA_OR_END;
        }
    }

    st.value_hash = h;
    *out_stats = st;
    return depth == 0 && count > 0;
}
