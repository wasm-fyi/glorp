#include "wfc.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

namespace wfc {

static inline int popcnt128(Mask128 m) {
    return __builtin_popcountll(m.lo) + __builtin_popcountll(m.hi);
}

static inline int mask_first_bit(Mask128 m) {
    if (m.lo != 0ULL) return __builtin_ctzll(m.lo);
    return 64 + __builtin_ctzll(m.hi);
}

static inline bool mask_test(Mask128 m, int idx) {
    if (idx < 64) return ((m.lo >> idx) & 1ULL) != 0ULL;
    return ((m.hi >> (idx - 64)) & 1ULL) != 0ULL;
}

static inline void mask_set(Mask128 &m, int idx) {
    if (idx < 64) m.lo |= (1ULL << idx);
    else m.hi |= (1ULL << (idx - 64));
}

static inline v128_t mask_to_v128(Mask128 m) {
    return wasm_u64x2_make(m.lo, m.hi);
}

static inline Mask128 v128_to_mask(v128_t v) {
    return Mask128{wasm_u64x2_extract_lane(v, 0), wasm_u64x2_extract_lane(v, 1)};
}

static void rotate_pat(const uint8_t src[9], uint8_t dst[9]) {
    for (int y = 0; y < 3; y++) {
        for (int x = 0; x < 3; x++) {
            dst[y * 3 + x] = src[(2 - x) * 3 + y];
        }
    }
}

static void reflect_pat(const uint8_t src[9], uint8_t dst[9]) {
    for (int y = 0; y < 3; y++) {
        for (int x = 0; x < 3; x++) {
            dst[y * 3 + x] = src[y * 3 + (2 - x)];
        }
    }
}

static void add_or_inc_pattern(OverlappingModel &m, const uint8_t pat[9]) {
    for (int i = 0; i < m.num_patterns; i++) {
        if (memcmp(m.patterns[i].tiles, pat, 9) == 0) {
            m.patterns[i].weight += 1;
            return;
        }
    }
    if (m.num_patterns >= kMaxPatterns) return;
    Pattern &p = m.patterns[m.num_patterns++];
    memcpy(p.tiles, pat, 9);
    p.weight = 1;
    p.w_log_w = 0.0f;
}

static bool patterns_agree(const Pattern &a, const Pattern &b, int dx, int dy) {
    int xmin = (dx < 0) ? 0 : dx;
    int xmax = (dx < 0) ? (3 + dx) : 3;
    int ymin = (dy < 0) ? 0 : dy;
    int ymax = (dy < 0) ? (3 + dy) : 3;
    for (int y = ymin; y < ymax; y++) {
        for (int x = xmin; x < xmax; x++) {
            if (a.tiles[y * 3 + x] != b.tiles[(y - dy) * 3 + (x - dx)]) {
                return false;
            }
        }
    }
    return true;
}

void build_model_from_exemplar(const uint8_t *grid, int w, int h, bool periodic,
                               bool include_symmetries, OverlappingModel &out) {
    memset(&out, 0, sizeof(out));
    int max_y = periodic ? h : (h - 2);
    int max_x = periodic ? w : (w - 2);

    uint8_t base[9];
    uint8_t sym[8][9];

    for (int y = 0; y < max_y; y++) {
        for (int x = 0; x < max_x; x++) {
            for (int py = 0; py < 3; py++) {
                for (int px = 0; px < 3; px++) {
                    int gx = (x + px) % w;
                    int gy = (y + py) % h;
                    base[py * 3 + px] = grid[gy * w + gx];
                }
            }
            add_or_inc_pattern(out, base);
            if (include_symmetries) {
                memcpy(sym[0], base, 9);
                reflect_pat(sym[0], sym[1]);
                rotate_pat(sym[0], sym[2]);
                reflect_pat(sym[2], sym[3]);
                rotate_pat(sym[2], sym[4]);
                reflect_pat(sym[4], sym[5]);
                rotate_pat(sym[4], sym[6]);
                reflect_pat(sym[6], sym[7]);
                for (int s = 1; s < 8; s++) {
                    add_or_inc_pattern(out, sym[s]);
                }
            }
        }
    }

    out.total_weight = 0;
    out.total_w_log_w = 0.0f;
    out.all_mask = {0ULL, 0ULL};
    for (int i = 0; i < out.num_patterns; i++) {
        float wf = static_cast<float>(out.patterns[i].weight);
        out.patterns[i].w_log_w = wf * logf(wf);
        out.total_weight += out.patterns[i].weight;
        out.total_w_log_w += out.patterns[i].w_log_w;
        mask_set(out.all_mask, i);
    }
    float tw = static_cast<float>(out.total_weight);
    out.base_entropy = logf(tw) - (out.total_w_log_w / tw);

    const int dirs[4][2] = {{1, 0}, {-1, 0}, {0, 1}, {0, -1}};
    for (int d = 0; d < 4; d++) {
        for (int p = 0; p < out.num_patterns; p++) {
            Mask128 m{0ULL, 0ULL};
            for (int q = 0; q < out.num_patterns; q++) {
                if (patterns_agree(out.patterns[p], out.patterns[q], dirs[d][0], dirs[d][1])) {
                    mask_set(m, q);
                }
            }
            out.compat[d][p] = m;
        }
    }
}

WfcSolver::WfcSolver(const OverlappingModel &model)
    : model_(model), heap_size_(0), ac3_top_(0), last_attempts_(0) {
    cells_ = new WaveCell[kOutCells];
    heap_ = new HeapNode[kOutCells * 10];
    ac3_stack_ = new int[kOutCells * 8];
    out_tiles_ = new uint8_t[kOutCells];
}

void WfcSolver::reset_wave() {
    heap_size_ = 0;
    ac3_top_ = 0;
    for (int i = 0; i < kOutCells; i++) {
        cells_[i].mask = model_.all_mask;
        cells_[i].count = model_.num_patterns;
        cells_[i].sum_w = model_.total_weight;
        cells_[i].sum_w_log_w = model_.total_w_log_w;
        cells_[i].entropy = model_.base_entropy;
    }
}

void WfcSolver::heap_push(float entropy, int cell_idx) {
    if (heap_size_ >= kOutCells * 10) return;
    int idx = heap_size_++;
    heap_[idx] = {entropy, cell_idx};
    while (idx > 0) {
        int parent = (idx - 1) >> 1;
        if (heap_[parent].entropy <= heap_[idx].entropy) break;
        HeapNode tmp = heap_[parent];
        heap_[parent] = heap_[idx];
        heap_[idx] = tmp;
        idx = parent;
    }
}

HeapNode WfcSolver::heap_pop() {
    HeapNode top = heap_[0];
    heap_[0] = heap_[--heap_size_];
    int idx = 0;
    while (true) {
        int left = idx * 2 + 1;
        int right = left + 1;
        int smallest = idx;
        if (left < heap_size_ && heap_[left].entropy < heap_[smallest].entropy) {
            smallest = left;
        }
        if (right < heap_size_ && heap_[right].entropy < heap_[smallest].entropy) {
            smallest = right;
        }
        if (smallest == idx) break;
        HeapNode tmp = heap_[idx];
        heap_[idx] = heap_[smallest];
        heap_[smallest] = tmp;
        idx = smallest;
    }
    return top;
}

void WfcSolver::recompute_cell_stats(int cell_idx, uint64_t jitter_bits) {
    Mask128 m = cells_[cell_idx].mask;
    int cnt = popcnt128(m);
    cells_[cell_idx].count = cnt;
    if (cnt <= 1) {
        cells_[cell_idx].entropy = 0.0f;
        return;
    }
    uint32_t sw = 0;
    float swl = 0.0f;
    for (int word = 0; word < 2; word++) {
        uint64_t wbits = (word == 0) ? m.lo : m.hi;
        int base = word * 64;
        while (wbits) {
            int bit = __builtin_ctzll(wbits);
            wbits &= wbits - 1;
            int p = base + bit;
            sw += model_.patterns[p].weight;
            swl += model_.patterns[p].w_log_w;
        }
    }
    cells_[cell_idx].sum_w = sw;
    cells_[cell_idx].sum_w_log_w = swl;
    float swf = static_cast<float>(sw);
    float noise = static_cast<float>(jitter_bits & 0xFFFFULL) * 1e-8f;
    cells_[cell_idx].entropy = logf(swf) - (swl / swf) + noise;
}

bool WfcSolver::observe(int cell_idx, uint64_t &rng) {
    WaveCell &cell = cells_[cell_idx];
    if (cell.count == 0) return false;
    if (cell.count == 1) return true;

    rng = glorp_splitmix64(&rng);
    uint32_t target = static_cast<uint32_t>(rng % cell.sum_w);
    uint32_t acc = 0;
    int chosen = -1;

    for (int word = 0; word < 2 && chosen < 0; word++) {
        uint64_t wbits = (word == 0) ? cell.mask.lo : cell.mask.hi;
        int base = word * 64;
        while (wbits) {
            int bit = __builtin_ctzll(wbits);
            wbits &= wbits - 1;
            int p = base + bit;
            acc += model_.patterns[p].weight;
            if (acc > target) {
                chosen = p;
                break;
            }
        }
    }
    if (chosen < 0) chosen = mask_first_bit(cell.mask);

    cell.mask = {0ULL, 0ULL};
    mask_set(cell.mask, chosen);
    cell.count = 1;
    cell.sum_w = model_.patterns[chosen].weight;
    cell.sum_w_log_w = model_.patterns[chosen].w_log_w;
    cell.entropy = 0.0f;

    if (ac3_top_ < kOutCells * 8) {
        ac3_stack_[ac3_top_++] = cell_idx;
    }
    return true;
}

bool WfcSolver::propagate() {
    const int dx[4] = {1, -1, 0, 0};
    const int dy[4] = {0, 0, 1, -1};
    uint64_t jitter = 0x9E3779B97F4A7C15ULL;

    while (ac3_top_ > 0) {
        int cur = ac3_stack_[--ac3_top_];
        int cx = cur % kOutW;
        int cy = cur / kOutW;
        Mask128 cur_mask = cells_[cur].mask;
        if (cur_mask.lo == 0ULL && cur_mask.hi == 0ULL) return false;

        for (int d = 0; d < 4; d++) {
            int nx = cx + dx[d];
            int ny = cy + dy[d];
            if (nx < 0 || nx >= kOutW || ny < 0 || ny >= kOutH) continue;
            int nidx = ny * kOutW + nx;
            v128_t old_v = mask_to_v128(cells_[nidx].mask);

            v128_t allowed_v = wasm_u64x2_splat(0ULL);
            for (int word = 0; word < 2; word++) {
                uint64_t wbits = (word == 0) ? cur_mask.lo : cur_mask.hi;
                int base = word * 64;
                while (wbits) {
                    int bit = __builtin_ctzll(wbits);
                    wbits &= wbits - 1;
                    allowed_v = wasm_v128_or(allowed_v, mask_to_v128(model_.compat[d][base + bit]));
                }
            }

            v128_t new_v = wasm_v128_and(old_v, allowed_v);
            Mask128 new_mask = v128_to_mask(new_v);
            if (new_mask.lo == 0ULL && new_mask.hi == 0ULL) return false;

            if (new_mask.lo != cells_[nidx].mask.lo || new_mask.hi != cells_[nidx].mask.hi) {
                cells_[nidx].mask = new_mask;
                jitter = glorp_splitmix64(&jitter);
                recompute_cell_stats(nidx, jitter ^ static_cast<uint64_t>(nidx));
                if (cells_[nidx].count > 1) {
                    heap_push(cells_[nidx].entropy, nidx);
                }
                if (ac3_top_ < kOutCells * 8) {
                    ac3_stack_[ac3_top_++] = nidx;
                }
            }
        }
    }
    return true;
}

bool WfcSolver::solve(uint64_t seed, int max_attempts) {
    for (int attempt = 0; attempt < max_attempts; attempt++) {
        last_attempts_ = attempt + 1;
        uint64_t rng = seed + static_cast<uint64_t>(attempt) * 0x9E3779B97F4A7C15ULL;
        reset_wave();

        for (int i = 0; i < kOutCells; i++) {
            rng = glorp_splitmix64(&rng);
            float e = model_.base_entropy + static_cast<float>(rng & 0xFFFFULL) * 1e-7f;
            cells_[i].entropy = e;
            heap_push(e, i);
        }

        bool ok = true;
        while (true) {
            int chosen = -1;
            while (heap_size_ > 0) {
                HeapNode top = heap_pop();
                if (cells_[top.cell_idx].count > 1) {
                    chosen = top.cell_idx;
                    break;
                }
            }
            if (chosen < 0) {
                for (int i = 0; i < kOutCells; i++) {
                    if (cells_[i].count > 1) {
                        chosen = i;
                        break;
                    }
                    if (cells_[i].count == 0) {
                        ok = false;
                        break;
                    }
                }
                if (!ok || chosen < 0) break;
            }
            if (!observe(chosen, rng)) {
                ok = false;
                break;
            }
            if (!propagate()) {
                ok = false;
                break;
            }
        }

        if (ok) {
            for (int i = 0; i < kOutCells; i++) {
                if (cells_[i].count != 1) {
                    ok = false;
                    break;
                }
                int p = mask_first_bit(cells_[i].mask);
                out_tiles_[i] = model_.patterns[p].tiles[0];
            }
            if (ok && verify_output()) return true;
        }
    }
    return false;
}

bool WfcSolver::verify_output() const {
    for (int y = 0; y < kOutH; y++) {
        for (int x = 0; x < kOutW; x++) {
            int idx = y * kOutW + x;
            if (cells_[idx].count != 1) return false;
            int p = mask_first_bit(cells_[idx].mask);
            if (x + 1 < kOutW) {
                int q = mask_first_bit(cells_[idx + 1].mask);
                if (!mask_test(model_.compat[0][p], q)) return false;
            }
            if (y + 1 < kOutH) {
                int q = mask_first_bit(cells_[idx + kOutW].mask);
                if (!mask_test(model_.compat[2][p], q)) return false;
            }
        }
    }
    return true;
}

uint64_t WfcSolver::hash_output(uint64_t seed) const {
    return XXH64(out_tiles_, kOutCells, seed);
}

} // namespace wfc
