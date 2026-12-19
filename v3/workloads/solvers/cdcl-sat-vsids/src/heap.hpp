#pragma once
#include <stdint.h>
#include <wasm_simd128.h>
#include "types.hpp"
#include "vec.hpp"

namespace sat {

// Indexed binary max-heap for EVSIDS variable decision ordering.
// Ties are broken deterministically by smaller variable index so solver
// behavior is 100% deterministic across compilers and runtimes.
class EvsidsHeap {
public:
    EvsidsHeap() : activity_(nullptr) {}

    void init(const Vec<float>* activity) {
        activity_ = activity;
        heap_.clear();
        indices_.clear();
    }

    void ensure_var(Var v) {
        uint32_t need = static_cast<uint32_t>(v + 1);
        if (indices_.size() < need) {
            indices_.resize(need, -1);
        }
    }

    bool empty() const { return heap_.empty(); }
    uint32_t size() const { return heap_.size(); }

    bool in_heap(Var v) const {
        return static_cast<uint32_t>(v) < indices_.size() && indices_[static_cast<uint32_t>(v)] >= 0;
    }

    void insert(Var v) {
        ensure_var(v);
        if (in_heap(v)) return;
        int32_t pos = static_cast<int32_t>(heap_.size());
        indices_[static_cast<uint32_t>(v)] = pos;
        heap_.push(v);
        percolate_up(static_cast<uint32_t>(pos));
    }

    void increase(Var v) {
        if (!in_heap(v)) return;
        percolate_up(static_cast<uint32_t>(indices_[static_cast<uint32_t>(v)]));
    }

    Var pop_max() {
        Var top = heap_[0];
        Var last = heap_.back();
        heap_[0] = last;
        indices_[static_cast<uint32_t>(last)] = 0;
        indices_[static_cast<uint32_t>(top)] = -1;
        heap_.pop();
        if (heap_.size() > 1u) {
            percolate_down(0u);
        }
        return top;
    }

    void clear() {
        for (uint32_t i = 0; i < heap_.size(); ++i) {
            indices_[static_cast<uint32_t>(heap_[i])] = -1;
        }
        heap_.clear();
    }

    // Vectorized EVSIDS activity rescaling using Wasm 3.0 relaxed-simd
    // (f32x4.relaxed_madd with +0.0 is IEEE bit-exact for normal floats across engines).
    static void rescale_activities_simd(Vec<float>& acts, float scale) {
        uint32_t n = acts.size();
        float* p = acts.data();
        v128_t v_scale = wasm_f32x4_splat(scale);
        v128_t v_zero = wasm_f32x4_splat(0.0f);
        uint32_t i = 0u;
        for (; i + 4u <= n; i += 4u) {
            v128_t v = wasm_v128_load(p + i);
            v128_t scaled = wasm_f32x4_relaxed_madd(v, v_scale, v_zero);
            wasm_v128_store(p + i, scaled);
        }
        for (; i < n; ++i) {
            p[i] *= scale;
        }
    }

    // Vectorized maximum-activity scan using Wasm 3.0 relaxed_max
    static float max_activity_simd(const Vec<float>& acts) {
        uint32_t n = acts.size();
        const float* p = acts.data();
        v128_t vmax = wasm_f32x4_splat(0.0f);
        uint32_t i = 0u;
        for (; i + 4u <= n; i += 4u) {
            v128_t v = wasm_v128_load(p + i);
            vmax = wasm_f32x4_relaxed_max(vmax, v);
        }
        float m0 = wasm_f32x4_extract_lane(vmax, 0);
        float m1 = wasm_f32x4_extract_lane(vmax, 1);
        float m2 = wasm_f32x4_extract_lane(vmax, 2);
        float m3 = wasm_f32x4_extract_lane(vmax, 3);
        float m = (m0 > m1) ? m0 : m1;
        if (m2 > m) m = m2;
        if (m3 > m) m = m3;
        for (; i < n; ++i) {
            if (p[i] > m) m = p[i];
        }
        return m;
    }

private:
    bool higher(Var a, Var b) const {
        float aa = (*activity_)[static_cast<uint32_t>(a)];
        float ab = (*activity_)[static_cast<uint32_t>(b)];
        if (aa != ab) return aa > ab;
        return a < b;
    }

    static uint32_t parent(uint32_t i) { return (i - 1u) >> 1; }
    static uint32_t left(uint32_t i) { return (i << 1) + 1u; }
    static uint32_t right(uint32_t i) { return (i << 1) + 2u; }

    void percolate_up(uint32_t i) {
        Var x = heap_[i];
        while (i > 0u) {
            uint32_t p = parent(i);
            if (!higher(x, heap_[p])) break;
            heap_[i] = heap_[p];
            indices_[static_cast<uint32_t>(heap_[i])] = static_cast<int32_t>(i);
            i = p;
        }
        heap_[i] = x;
        indices_[static_cast<uint32_t>(x)] = static_cast<int32_t>(i);
    }

    void percolate_down(uint32_t i) {
        Var x = heap_[i];
        uint32_t sz = heap_.size();
        while (left(i) < sz) {
            uint32_t l = left(i);
            uint32_t r = right(i);
            uint32_t child = (r < sz && higher(heap_[r], heap_[l])) ? r : l;
            if (!higher(heap_[child], x)) break;
            heap_[i] = heap_[child];
            indices_[static_cast<uint32_t>(heap_[i])] = static_cast<int32_t>(i);
            i = child;
        }
        heap_[i] = x;
        indices_[static_cast<uint32_t>(x)] = static_cast<int32_t>(i);
    }

    const Vec<float>* activity_;
    Vec<Var> heap_;
    Vec<int32_t> indices_;
};

} // namespace sat
