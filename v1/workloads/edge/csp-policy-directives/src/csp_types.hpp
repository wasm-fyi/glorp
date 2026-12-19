#pragma once

#include "glorp_shim.h"
#include <stddef.h>
#include <stdint.h>
#include <string.h>

inline char to_lower_ascii(char c) {
    return (c >= 'A' && c <= 'Z') ? static_cast<char>(c + 32) : c;
}

inline bool is_ascii_ws(char c) {
    return c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == '\f';
}

struct StrView {
    const char* ptr = nullptr;
    size_t len = 0;

    StrView() = default;
    StrView(const char* p, size_t l) : ptr(p), len(l) {}
    explicit StrView(const char* cstr) : ptr(cstr), len(cstr ? strlen(cstr) : 0) {}

    bool empty() const { return len == 0; }

    StrView slice(size_t start, size_t end) const {
        if (start >= len || end <= start) return StrView(ptr, 0);
        size_t e = (end > len) ? len : end;
        return StrView(ptr + start, e - start);
    }

    StrView trim() const {
        size_t s = 0;
        size_t e = len;
        while (s < e && is_ascii_ws(ptr[s])) s++;
        while (e > s && is_ascii_ws(ptr[e - 1])) e--;
        return StrView(ptr + s, e - s);
    }

    bool eq(const char* lit) const {
        size_t n = strlen(lit);
        if (len != n) return false;
        for (size_t i = 0; i < len; i++) {
            if (ptr[i] != lit[i]) return false;
        }
        return true;
    }

    bool eq(StrView o) const {
        if (len != o.len) return false;
        for (size_t i = 0; i < len; i++) {
            if (ptr[i] != o.ptr[i]) return false;
        }
        return true;
    }

    bool eq_ci(const char* lit) const {
        size_t n = strlen(lit);
        if (len != n) return false;
        for (size_t i = 0; i < len; i++) {
            if (to_lower_ascii(ptr[i]) != to_lower_ascii(lit[i])) return false;
        }
        return true;
    }

    bool eq_ci(StrView o) const {
        if (len != o.len) return false;
        for (size_t i = 0; i < len; i++) {
            if (to_lower_ascii(ptr[i]) != to_lower_ascii(o.ptr[i])) return false;
        }
        return true;
    }

    bool starts_with_ci(const char* pfx) const {
        size_t n = strlen(pfx);
        if (len < n) return false;
        for (size_t i = 0; i < n; i++) {
            if (to_lower_ascii(ptr[i]) != to_lower_ascii(pfx[i])) return false;
        }
        return true;
    }

    int find_char(char ch, size_t from = 0) const {
        for (size_t i = from; i < len; i++) {
            if (ptr[i] == ch) return static_cast<int>(i);
        }
        return -1;
    }
};

template <typename T>
struct ArenaVec {
    T* data = nullptr;
    size_t count = 0;
    size_t cap = 0;

    void push_back(const T& val) {
        if (count >= cap) {
            size_t new_cap = (cap == 0) ? 8 : cap * 2;
            T* next = static_cast<T*>(glorp_realloc(data, new_cap * sizeof(T)));
            if (!next) return;
            data = next;
            cap = new_cap;
        }
        data[count++] = val;
    }

    const T& operator[](size_t i) const { return data[i]; }
    T& operator[](size_t i) { return data[i]; }
};

enum class DirectiveKind : uint8_t {
    DefaultSrc = 0,
    ScriptSrc,
    ScriptSrcElem,
    ScriptSrcAttr,
    StyleSrc,
    StyleSrcElem,
    ConnectSrc,
    ImgSrc,
    FontSrc,
    FrameSrc,
    ChildSrc,
    WorkerSrc,
    ObjectSrc,
    FrameAncestors,
    BaseUri,
    FormAction,
    UpgradeInsecureRequests,
    COUNT,
    Unknown = 255
};

enum class SourceKind : uint8_t {
    None = 0,
    Wildcard,
    SelfOrigin,
    UnsafeInline,
    UnsafeEval,
    StrictDynamic,
    Nonce,
    HashSha256,
    HashSha384,
    HashSha512,
    SchemeOnly,
    HostExpr
};

struct SourceExpr {
    SourceKind kind = SourceKind::None;
    StrView scheme;
    StrView host;
    StrView path;
    StrView token; // nonce or hash digest
    uint16_t port = 0;
    bool has_scheme = false;
    bool wildcard_sub = false;
    bool port_any = false;
    bool has_port = false;
};

struct DirectiveEntry {
    bool present = false;
    bool has_none = false;
    bool has_wildcard = false;
    bool has_self = false;
    bool has_unsafe_inline = false;
    bool has_unsafe_eval = false;
    bool has_strict_dynamic = false;
    ArenaVec<SourceExpr> sources;
};

struct CspPolicy {
    bool report_only = false;
    bool upgrade_insecure_requests = false;
    DirectiveEntry directives[static_cast<size_t>(DirectiveKind::COUNT)];
};

struct CspPolicySet {
    ArenaVec<CspPolicy> policies;
};
