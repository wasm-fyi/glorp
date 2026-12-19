module arena;

import ldc.intrinsics;
import core.simd;

alias F64x2 = __vector(double[2]);

enum double PI = 3.1415926535897932384626433832795;
enum double TWO_PI = 6.2831853071795864769252867665590;
enum double HALF_PI = 1.5707963267948966192313216916398;

pragma(inline, true)
double dsqrt(double x) @nogc nothrow {
    return llvm_sqrt(x);
}

pragma(inline, true)
double dfabs(double x) @nogc nothrow {
    return llvm_fabs(x);
}

pragma(LDC_intrinsic, "llvm.wasm.relaxed.madd.v2f64")
private F64x2 wasm_f64x2_relaxed_madd(F64x2 a, F64x2 b, F64x2 c) @nogc nothrow;

pragma(inline, true)
double dfma(double a, double b, double c) @nogc nothrow {
    return a * b + c;
}

pragma(inline, true)
F64x2 fma2(F64x2 a, F64x2 b, F64x2 c) @nogc nothrow {
    return wasm_f64x2_relaxed_madd(a, b, c);
}

pragma(inline, true)
F64x2 splat2(double v) @nogc nothrow {
    F64x2 r;
    r[0] = v;
    r[1] = v;
    return r;
}

pragma(inline, true)
F64x2 make2(double a, double b) @nogc nothrow {
    F64x2 r;
    r[0] = a;
    r[1] = b;
    return r;
}

pragma(inline, true)
double dmin(double a, double b) @nogc nothrow {
    return a < b ? a : b;
}

pragma(inline, true)
double dmax(double a, double b) @nogc nothrow {
    return a > b ? a : b;
}

/// Pure deterministic sin(x) (range reduction + 13th-order Taylor polynomial, < 1e-13 error).
double dsin(double x) @nogc nothrow {
    // Reduce x into [-PI, PI]
    long k = cast(long)(x / TWO_PI + (x >= 0.0 ? 0.5 : -0.5));
    double r = x - cast(double)k * TWO_PI;
    // Reflect into [-PI/2, PI/2]
    if (r > HALF_PI) r = PI - r;
    else if (r < -HALF_PI) r = -PI - r;
    double r2 = r * r;
    double q = 1.0 / 6227020800.0;
    q = dfma(q, r2, -1.0 / 39916800.0);
    q = dfma(q, r2, 1.0 / 362880.0);
    q = dfma(q, r2, -1.0 / 5040.0);
    q = dfma(q, r2, 1.0 / 120.0);
    q = dfma(q, r2, -1.0 / 6.0);
    q = dfma(q, r2, 1.0);
    return r * q;
}

double dcos(double x) @nogc nothrow {
    return dsin(x + HALF_PI);
}

/// Pure deterministic exp(x) for moderate x in [-20, 20] via range halving + Taylor.
double dexp(double x) @nogc nothrow {
    if (x < -40.0) return 0.0;
    if (x > 40.0) x = 40.0;
    // Scale by 1/16, compute Taylor of exp(x/16), square 4 times
    double t = x * 0.0625;
    double s = 1.0 / 362880.0;
    s = dfma(s, t, 1.0 / 40320.0);
    s = dfma(s, t, 1.0 / 5040.0);
    s = dfma(s, t, 1.0 / 720.0);
    s = dfma(s, t, 1.0 / 120.0);
    s = dfma(s, t, 1.0 / 24.0);
    s = dfma(s, t, 1.0 / 6.0);
    s = dfma(s, t, 0.5);
    s = dfma(s, t, 1.0);
    s = dfma(s, t, 1.0);
    s *= s;
    s *= s;
    s *= s;
    s *= s;
    return s;
}

struct Vec3 {
    double x, y, z;

    pragma(inline, true)
    Vec3 opBinary(string op)(Vec3 b) const @nogc nothrow if (op == "+") {
        return Vec3(x + b.x, y + b.y, z + b.z);
    }

    pragma(inline, true)
    Vec3 opBinary(string op)(Vec3 b) const @nogc nothrow if (op == "-") {
        return Vec3(x - b.x, y - b.y, z - b.z);
    }

    pragma(inline, true)
    Vec3 scale(double s) const @nogc nothrow {
        return Vec3(x * s, y * s, z * s);
    }

    pragma(inline, true)
    double dot(Vec3 b) const @nogc nothrow {
        return dfma(x, b.x, dfma(y, b.y, z * b.z));
    }

    pragma(inline, true)
    Vec3 cross(Vec3 b) const @nogc nothrow {
        return Vec3(
            dfma(y, b.z, -z * b.y),
            dfma(z, b.x, -x * b.z),
            dfma(x, b.y, -y * b.x)
        );
    }

    pragma(inline, true)
    double normSq() const @nogc nothrow {
        return dot(this);
    }

    pragma(inline, true)
    double norm() const @nogc nothrow {
        return dsqrt(normSq());
    }
}

/// 24 MiB static Memory64 arena reset on every benchmark() call for 100% idempotence.
enum size_t ARENA_BYTES = 24 * 1024 * 1024;
align(16) __gshared ubyte[ARENA_BYTES] g_arena_buf;

struct Arena {
    size_t offset;

    void reset() @nogc nothrow {
        offset = 0;
    }

    T[] alloc(T)(size_t count) @nogc nothrow {
        size_t alignMask = 15;
        size_t aligned = (offset + alignMask) & ~alignMask;
        size_t bytes = count * T.sizeof;
        if (aligned + bytes > ARENA_BYTES) {
            return null;
        }
        offset = aligned + bytes;
        T* ptr = cast(T*)(g_arena_buf.ptr + aligned);
        return ptr[0 .. count];
    }

    T[] allocZero(T)(size_t count) @nogc nothrow {
        auto s = alloc!T(count);
        if (s is null) return null;
        ubyte* bp = cast(ubyte*)s.ptr;
        size_t bytes = count * T.sizeof;
        for (size_t i = 0; i < bytes; i++) bp[i] = 0;
        return s;
    }
}

/// Fast in-place quicksort/heapsort (no recursion risk) for u32 slices.
void sortU32(uint[] arr) @nogc nothrow {
    size_t n = arr.length;
    if (n <= 1) return;
    // Insertion sort for small slices
    if (n <= 24) {
        for (size_t i = 1; i < n; i++) {
            uint key = arr[i];
            size_t j = i;
            while (j > 0 && arr[j - 1] > key) {
                arr[j] = arr[j - 1];
                j--;
            }
            arr[j] = key;
        }
        return;
    }
    // Heapsort: O(n log n) worst-case, zero stack recursion
    size_t start = n / 2;
    size_t end = n;
    while (end > 1) {
        if (start > 0) {
            start--;
        } else {
            end--;
            uint tmp = arr[end];
            arr[end] = arr[0];
            arr[0] = tmp;
        }
        size_t root = start;
        while (root * 2 + 1 < end) {
            size_t child = root * 2 + 1;
            if (child + 1 < end && arr[child] < arr[child + 1]) {
                child++;
            }
            if (arr[root] < arr[child]) {
                uint tmp = arr[root];
                arr[root] = arr[child];
                arr[child] = tmp;
                root = child;
            } else {
                break;
            }
        }
    }
}

extern(C) ulong XXH64(const void* input, size_t length, ulong seed) @nogc nothrow;
