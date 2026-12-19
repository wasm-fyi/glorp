#pragma once
#include <stddef.h>
#include <stdint.h>
#include "glorp_shim.h"

namespace glorp_wasm {

// Wasm 1.0 MVP value types & block types
enum class ValType : uint8_t {
    Void = 0x40,
    I32  = 0x7F,
    I64  = 0x7E,
    F32  = 0x7D,
    F64  = 0x7C,
};

inline bool is_valid_val_type(uint8_t b) {
    return b == 0x7F || b == 0x7E || b == 0x7D || b == 0x7C;
}

inline bool is_valid_block_type(uint8_t b) {
    return b == 0x40 || is_valid_val_type(b);
}

// Section IDs (Wasm 1.0 spec)
enum class SectionId : uint8_t {
    Custom   = 0,
    Type     = 1,
    Import   = 2,
    Function = 3,
    Table    = 4,
    Memory   = 5,
    Global   = 6,
    Export   = 7,
    Start    = 8,
    Element  = 9,
    Code     = 10,
    Data     = 11,
};

enum class ExportKind : uint8_t {
    Func   = 0,
    Table  = 1,
    Memory = 2,
    Global = 3,
};

enum class Status : uint32_t {
    Ok = 0,
    ErrInvalidMagic,
    ErrInvalidVersion,
    ErrUnexpectedEof,
    ErrMalformedLeb,
    ErrInvalidSection,
    ErrInvalidType,
    ErrUnsupportedImport,
    ErrValidation,
    ErrOutOfMemory,
    ErrExportNotFound,
    ErrArgMismatch,
    TrapUnreachable,
    TrapDivByZero,
    TrapIntOverflow,
    TrapInvalidConversion,
    TrapOutOfBoundsMemory,
    TrapCallStackExhausted,
    TrapOperandStackExhausted,
    TrapUndefinedElement,
    TrapIndirectTypeMismatch,
};

// 64-bit untagged value slot storing i32 / i64 / f32 / f64 payloads
struct Val {
    uint64_t bits = 0;

    static inline Val from_i32(int32_t v) {
        Val r;
        r.bits = static_cast<uint64_t>(static_cast<uint32_t>(v));
        return r;
    }
    static inline Val from_u32(uint32_t v) {
        Val r;
        r.bits = static_cast<uint64_t>(v);
        return r;
    }
    static inline Val from_i64(int64_t v) {
        Val r;
        r.bits = static_cast<uint64_t>(v);
        return r;
    }
    static inline Val from_u64(uint64_t v) {
        Val r;
        r.bits = v;
        return r;
    }
    static inline Val from_f32_bits(uint32_t b) {
        Val r;
        r.bits = static_cast<uint64_t>(b);
        return r;
    }
    static inline Val from_f64_bits(uint64_t b) {
        Val r;
        r.bits = b;
        return r;
    }
    static inline Val from_f32(float f) {
        union { float f; uint32_t u; } u;
        u.f = f;
        return from_f32_bits(u.u);
    }
    static inline Val from_f64(double d) {
        union { double d; uint64_t u; } u;
        u.d = d;
        return from_f64_bits(u.u);
    }

    inline int32_t  as_i32() const { return static_cast<int32_t>(static_cast<uint32_t>(bits)); }
    inline uint32_t as_u32() const { return static_cast<uint32_t>(bits); }
    inline int64_t  as_i64() const { return static_cast<int64_t>(bits); }
    inline uint64_t as_u64() const { return bits; }
    inline uint32_t as_f32_bits() const { return static_cast<uint32_t>(bits); }
    inline uint64_t as_f64_bits() const { return bits; }
    inline float as_f32() const {
        union { float f; uint32_t u; } u;
        u.u = static_cast<uint32_t>(bits);
        return u.f;
    }
    inline double as_f64() const {
        union { double d; uint64_t u; } u;
        u.u = bits;
        return u.d;
    }
};

struct NameSlice {
    const uint8_t* ptr = nullptr;
    uint32_t len = 0;

    bool equals(const char* cstr) const {
        uint32_t i = 0;
        while (cstr[i] != '\0') {
            if (i >= len || ptr[i] != static_cast<uint8_t>(cstr[i])) return false;
            i++;
        }
        return i == len;
    }
};

// Minimal freestanding dynamic array backed by glorp_malloc/glorp_free (zero libstdc++)
template <typename T>
class Vec {
public:
    Vec() = default;
    ~Vec() { reset(); }

    Vec(const Vec&) = delete;
    Vec& operator=(const Vec&) = delete;

    Vec(Vec&& other) noexcept
        : data_(other.data_), size_(other.size_), cap_(other.cap_) {
        other.data_ = nullptr;
        other.size_ = 0;
        other.cap_ = 0;
    }

    Vec& operator=(Vec&& other) noexcept {
        if (this != &other) {
            reset();
            data_ = other.data_;
            size_ = other.size_;
            cap_ = other.cap_;
            other.data_ = nullptr;
            other.size_ = 0;
            other.cap_ = 0;
        }
        return *this;
    }

    void reset() {
        if (data_) {
            for (uint32_t i = 0; i < size_; i++) {
                data_[i].~T();
            }
            glorp_free(data_);
            data_ = nullptr;
        }
        size_ = 0;
        cap_ = 0;
    }

    bool reserve(uint32_t new_cap) {
        if (new_cap <= cap_) return true;
        uint32_t alloc_cap = cap_ == 0 ? 8u : cap_;
        while (alloc_cap < new_cap) {
            if (alloc_cap > 0x40000000u) return false;
            alloc_cap *= 2u;
        }
        T* next = static_cast<T*>(glorp_malloc(static_cast<size_t>(alloc_cap) * sizeof(T)));
        if (!next) return false;
        for (uint32_t i = 0; i < size_; i++) {
            new (&next[i]) T(static_cast<T&&>(data_[i]));
            data_[i].~T();
        }
        if (data_) glorp_free(data_);
        data_ = next;
        cap_ = alloc_cap;
        return true;
    }

    bool resize(uint32_t new_size) {
        if (new_size > cap_) {
            if (!reserve(new_size)) return false;
        }
        if (new_size > size_) {
            for (uint32_t i = size_; i < new_size; i++) {
                new (&data_[i]) T();
            }
        } else {
            for (uint32_t i = new_size; i < size_; i++) {
                data_[i].~T();
            }
        }
        size_ = new_size;
        return true;
    }

    bool push_back(const T& v) {
        if (size_ == cap_ && !reserve(size_ + 1u)) return false;
        new (&data_[size_]) T(v);
        size_++;
        return true;
    }

    bool push_back(T&& v) {
        if (size_ == cap_ && !reserve(size_ + 1u)) return false;
        new (&data_[size_]) T(static_cast<T&&>(v));
        size_++;
        return true;
    }

    void pop_back() {
        if (size_ > 0) {
            size_--;
            data_[size_].~T();
        }
    }

    T& operator[](uint32_t i) { return data_[i]; }
    const T& operator[](uint32_t i) const { return data_[i]; }
    T& back() { return data_[size_ - 1u]; }
    const T& back() const { return data_[size_ - 1u]; }
    T* data() { return data_; }
    const T* data() const { return data_; }
    uint32_t size() const { return size_; }
    bool empty() const { return size_ == 0; }

private:
    T* data_ = nullptr;
    uint32_t size_ = 0;
    uint32_t cap_ = 0;
};

// Complete Wasm 1.0 MVP opcode table
namespace Op {
    // Control flow
    inline constexpr uint8_t Unreachable   = 0x00;
    inline constexpr uint8_t Nop           = 0x01;
    inline constexpr uint8_t Block         = 0x02;
    inline constexpr uint8_t Loop          = 0x03;
    inline constexpr uint8_t If            = 0x04;
    inline constexpr uint8_t Else          = 0x05;
    inline constexpr uint8_t End           = 0x0B;
    inline constexpr uint8_t Br            = 0x0C;
    inline constexpr uint8_t BrIf          = 0x0D;
    inline constexpr uint8_t BrTable       = 0x0E;
    inline constexpr uint8_t Return        = 0x0F;
    inline constexpr uint8_t Call          = 0x10;
    inline constexpr uint8_t CallIndirect  = 0x11;

    // Parametric
    inline constexpr uint8_t Drop          = 0x1A;
    inline constexpr uint8_t Select        = 0x1B;

    // Variable
    inline constexpr uint8_t LocalGet      = 0x20;
    inline constexpr uint8_t LocalSet      = 0x21;
    inline constexpr uint8_t LocalTee      = 0x22;
    inline constexpr uint8_t GlobalGet     = 0x23;
    inline constexpr uint8_t GlobalSet     = 0x24;

    // Memory
    inline constexpr uint8_t I32Load       = 0x28;
    inline constexpr uint8_t I64Load       = 0x29;
    inline constexpr uint8_t F32Load       = 0x2A;
    inline constexpr uint8_t F64Load       = 0x2B;
    inline constexpr uint8_t I32Load8S     = 0x2C;
    inline constexpr uint8_t I32Load8U     = 0x2D;
    inline constexpr uint8_t I32Load16S    = 0x2E;
    inline constexpr uint8_t I32Load16U    = 0x2F;
    inline constexpr uint8_t I64Load8S     = 0x30;
    inline constexpr uint8_t I64Load8U     = 0x31;
    inline constexpr uint8_t I64Load16S    = 0x32;
    inline constexpr uint8_t I64Load16U    = 0x33;
    inline constexpr uint8_t I64Load32S    = 0x34;
    inline constexpr uint8_t I64Load32U    = 0x35;
    inline constexpr uint8_t I32Store      = 0x36;
    inline constexpr uint8_t I64Store      = 0x37;
    inline constexpr uint8_t F32Store      = 0x38;
    inline constexpr uint8_t F64Store      = 0x39;
    inline constexpr uint8_t I32Store8     = 0x3A;
    inline constexpr uint8_t I32Store16    = 0x3B;
    inline constexpr uint8_t I64Store8     = 0x3C;
    inline constexpr uint8_t I64Store16    = 0x3D;
    inline constexpr uint8_t I64Store32    = 0x3E;
    inline constexpr uint8_t MemorySize    = 0x3F;
    inline constexpr uint8_t MemoryGrow    = 0x40;

    // Constants
    inline constexpr uint8_t I32Const      = 0x41;
    inline constexpr uint8_t I64Const      = 0x42;
    inline constexpr uint8_t F32Const      = 0x43;
    inline constexpr uint8_t F64Const      = 0x44;

    // i32 comparisons
    inline constexpr uint8_t I32Eqz        = 0x45;
    inline constexpr uint8_t I32Eq         = 0x46;
    inline constexpr uint8_t I32Ne         = 0x47;
    inline constexpr uint8_t I32LtS        = 0x48;
    inline constexpr uint8_t I32LtU        = 0x49;
    inline constexpr uint8_t I32GtS        = 0x4A;
    inline constexpr uint8_t I32GtU        = 0x4B;
    inline constexpr uint8_t I32LeS        = 0x4C;
    inline constexpr uint8_t I32LeU        = 0x4D;
    inline constexpr uint8_t I32GeS        = 0x4E;
    inline constexpr uint8_t I32GeU        = 0x4F;

    // i64 comparisons
    inline constexpr uint8_t I64Eqz        = 0x50;
    inline constexpr uint8_t I64Eq         = 0x51;
    inline constexpr uint8_t I64Ne         = 0x52;
    inline constexpr uint8_t I64LtS        = 0x53;
    inline constexpr uint8_t I64LtU        = 0x54;
    inline constexpr uint8_t I64GtS        = 0x55;
    inline constexpr uint8_t I64GtU        = 0x56;
    inline constexpr uint8_t I64LeS        = 0x57;
    inline constexpr uint8_t I64LeU        = 0x58;
    inline constexpr uint8_t I64GeS        = 0x59;
    inline constexpr uint8_t I64GeU        = 0x5A;

    // f32 comparisons
    inline constexpr uint8_t F32Eq         = 0x5B;
    inline constexpr uint8_t F32Ne         = 0x5C;
    inline constexpr uint8_t F32Lt         = 0x5D;
    inline constexpr uint8_t F32Gt         = 0x5E;
    inline constexpr uint8_t F32Le         = 0x5F;
    inline constexpr uint8_t F32Ge         = 0x60;

    // f64 comparisons
    inline constexpr uint8_t F64Eq         = 0x61;
    inline constexpr uint8_t F64Ne         = 0x62;
    inline constexpr uint8_t F64Lt         = 0x63;
    inline constexpr uint8_t F64Gt         = 0x64;
    inline constexpr uint8_t F64Le         = 0x65;
    inline constexpr uint8_t F64Ge         = 0x66;

    // i32 arithmetic & bitwise
    inline constexpr uint8_t I32Clz        = 0x67;
    inline constexpr uint8_t I32Ctz        = 0x68;
    inline constexpr uint8_t I32Popcnt     = 0x69;
    inline constexpr uint8_t I32Add        = 0x6A;
    inline constexpr uint8_t I32Sub        = 0x6B;
    inline constexpr uint8_t I32Mul        = 0x6C;
    inline constexpr uint8_t I32DivS       = 0x6D;
    inline constexpr uint8_t I32DivU       = 0x6E;
    inline constexpr uint8_t I32RemS       = 0x6F;
    inline constexpr uint8_t I32RemU       = 0x70;
    inline constexpr uint8_t I32And        = 0x71;
    inline constexpr uint8_t I32Or         = 0x72;
    inline constexpr uint8_t I32Xor        = 0x73;
    inline constexpr uint8_t I32Shl        = 0x74;
    inline constexpr uint8_t I32ShrS       = 0x75;
    inline constexpr uint8_t I32ShrU       = 0x76;
    inline constexpr uint8_t I32Rotl       = 0x77;
    inline constexpr uint8_t I32Rotr       = 0x78;

    // i64 arithmetic & bitwise
    inline constexpr uint8_t I64Clz        = 0x79;
    inline constexpr uint8_t I64Ctz        = 0x7A;
    inline constexpr uint8_t I64Popcnt     = 0x7B;
    inline constexpr uint8_t I64Add        = 0x7C;
    inline constexpr uint8_t I64Sub        = 0x7D;
    inline constexpr uint8_t I64Mul        = 0x7E;
    inline constexpr uint8_t I64DivS       = 0x7F;
    inline constexpr uint8_t I64DivU       = 0x80;
    inline constexpr uint8_t I64RemS       = 0x81;
    inline constexpr uint8_t I64RemU       = 0x82;
    inline constexpr uint8_t I64And        = 0x83;
    inline constexpr uint8_t I64Or         = 0x84;
    inline constexpr uint8_t I64Xor        = 0x85;
    inline constexpr uint8_t I64Shl        = 0x86;
    inline constexpr uint8_t I64ShrS       = 0x87;
    inline constexpr uint8_t I64ShrU       = 0x88;
    inline constexpr uint8_t I64Rotl       = 0x89;
    inline constexpr uint8_t I64Rotr       = 0x8A;

    // f32 arithmetic
    inline constexpr uint8_t F32Abs        = 0x8B;
    inline constexpr uint8_t F32Neg        = 0x8C;
    inline constexpr uint8_t F32Ceil       = 0x8D;
    inline constexpr uint8_t F32Floor      = 0x8E;
    inline constexpr uint8_t F32Trunc      = 0x8F;
    inline constexpr uint8_t F32Nearest    = 0x90;
    inline constexpr uint8_t F32Sqrt       = 0x91;
    inline constexpr uint8_t F32Add        = 0x92;
    inline constexpr uint8_t F32Sub        = 0x93;
    inline constexpr uint8_t F32Mul        = 0x94;
    inline constexpr uint8_t F32Div        = 0x95;
    inline constexpr uint8_t F32Min        = 0x96;
    inline constexpr uint8_t F32Max        = 0x97;
    inline constexpr uint8_t F32Copysign   = 0x98;

    // f64 arithmetic
    inline constexpr uint8_t F64Abs        = 0x99;
    inline constexpr uint8_t F64Neg        = 0x9A;
    inline constexpr uint8_t F64Ceil       = 0x9B;
    inline constexpr uint8_t F64Floor      = 0x9C;
    inline constexpr uint8_t F64Trunc      = 0x9D;
    inline constexpr uint8_t F64Nearest    = 0x9E;
    inline constexpr uint8_t F64Sqrt       = 0x9F;
    inline constexpr uint8_t F64Add        = 0xA0;
    inline constexpr uint8_t F64Sub        = 0xA1;
    inline constexpr uint8_t F64Mul        = 0xA2;
    inline constexpr uint8_t F64Div        = 0xA3;
    inline constexpr uint8_t F64Min        = 0xA4;
    inline constexpr uint8_t F64Max        = 0xA5;
    inline constexpr uint8_t F64Copysign   = 0xA6;

    // Conversions & reinterprets
    inline constexpr uint8_t I32WrapI64        = 0xA7;
    inline constexpr uint8_t I32TruncF32S      = 0xA8;
    inline constexpr uint8_t I32TruncF32U      = 0xA9;
    inline constexpr uint8_t I32TruncF64S      = 0xAA;
    inline constexpr uint8_t I32TruncF64U      = 0xAB;
    inline constexpr uint8_t I64ExtendI32S     = 0xAC;
    inline constexpr uint8_t I64ExtendI32U     = 0xAD;
    inline constexpr uint8_t I64TruncF32S      = 0xAE;
    inline constexpr uint8_t I64TruncF32U      = 0xAF;
    inline constexpr uint8_t I64TruncF64S      = 0xB0;
    inline constexpr uint8_t I64TruncF64U      = 0xB1;
    inline constexpr uint8_t F32ConvertI32S    = 0xB2;
    inline constexpr uint8_t F32ConvertI32U    = 0xB3;
    inline constexpr uint8_t F32ConvertI64S    = 0xB4;
    inline constexpr uint8_t F32ConvertI64U    = 0xB5;
    inline constexpr uint8_t F32DemoteF64      = 0xB6;
    inline constexpr uint8_t F64ConvertI32S    = 0xB7;
    inline constexpr uint8_t F64ConvertI32U    = 0xB8;
    inline constexpr uint8_t F64ConvertI64S    = 0xB9;
    inline constexpr uint8_t F64ConvertI64U    = 0xBA;
    inline constexpr uint8_t F64PromoteF32     = 0xBB;
    inline constexpr uint8_t I32ReinterpretF32 = 0xBC;
    inline constexpr uint8_t I64ReinterpretF64 = 0xBD;
    inline constexpr uint8_t F32ReinterpretI32 = 0xBE;
    inline constexpr uint8_t F64ReinterpretI64 = 0xBF;

    // Internal VM sentinel for function epilogue
    inline constexpr uint8_t FuncEnd           = 0xFF;
} // namespace Op

} // namespace glorp_wasm

// Placement new for freestanding C++20 without <new>
inline void* operator new(size_t, void* p) noexcept { return p; }
inline void  operator delete(void*, void*) noexcept {}
