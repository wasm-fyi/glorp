#include "autocrop.hpp"
#include "glorp_shim.h"

#include <string.h>

namespace glorp::video {

static inline uint16_t u16_min(uint16_t a, uint16_t b) { return a < b ? a : b; }
static inline uint16_t u16_max(uint16_t a, uint16_t b) { return a > b ? a : b; }

TemporalAutocrop::TemporalAutocrop(uint16_t width, uint16_t height, const AutocropConfig& cfg)
    : width_(width),
      height_(height),
      cfg_(cfg),
      row_max_(static_cast<uint8_t*>(glorp_malloc(height))),
      col_max_(static_cast<uint8_t*>(glorp_malloc(width))),
      row_active_cnt_(static_cast<uint16_t*>(glorp_malloc(sizeof(uint16_t) * height))),
      col_active_cnt_(static_cast<uint16_t*>(glorp_malloc(sizeof(uint16_t) * width))),
      confirmed_{0, 0, width, height},
      pending_expand_{0, 0, width, height},
      pending_shrink_{0, 0, width, height},
      expand_streak_(0),
      shrink_streak_(0),
      dark_frames_skipped_(0),
      transitions_(0),
      initialized_(false) {}

TemporalAutocrop::~TemporalAutocrop() {
    glorp_free(row_max_);
    glorp_free(col_max_);
    glorp_free(row_active_cnt_);
    glorp_free(col_active_cnt_);
}

CropRect TemporalAutocrop::snap_rect(CropRect r) const {
    if (!cfg_.align_even) return r;
    r.left = static_cast<uint16_t>(r.left & ~1u);
    r.top = static_cast<uint16_t>(r.top & ~1u);
    r.right = static_cast<uint16_t>((r.right + 1u) & ~1u);
    r.bottom = static_cast<uint16_t>((r.bottom + 1u) & ~1u);
    if (r.right > width_) r.right = width_;
    if (r.bottom > height_) r.bottom = height_;
    return r;
}

CropRect TemporalAutocrop::measure_frame(const uint8_t* luma, uint16_t stride, bool* is_dark_scene) const {
    memset(row_max_, 0, height_);
    memset(col_max_, 0, width_);
    memset(row_active_cnt_, 0, sizeof(uint16_t) * height_);
    memset(col_active_cnt_, 0, sizeof(uint16_t) * width_);

    const uint8_t thresh = cfg_.luma_threshold;
    uint32_t total_active_pixels = 0;

    for (uint16_t y = 0; y < height_; ++y) {
        const uint8_t* row = luma + static_cast<size_t>(y) * stride;
        uint8_t rmax = 0;
        uint16_t rcnt = 0;
        for (uint16_t x = 0; x < width_; ++x) {
            uint8_t v = row[x];
            if (v > rmax) rmax = v;
            if (v > col_max_[x]) col_max_[x] = v;
            if (v > thresh) {
                ++rcnt;
                ++col_active_cnt_[x];
            }
        }
        row_max_[y] = rmax;
        row_active_cnt_[y] = rcnt;
        total_active_pixels += rcnt;
    }

    const uint32_t total_pixels = static_cast<uint32_t>(width_) * height_;
    const uint32_t min_active_pixels = (total_pixels * cfg_.min_active_percent) / 100u;
    if (total_active_pixels < min_active_pixels) {
        if (is_dark_scene) *is_dark_scene = true;
        return confirmed_;
    }
    if (is_dark_scene) *is_dark_scene = false;

    const uint16_t row_outlier_limit = cfg_.outlier_divisor > 0
        ? static_cast<uint16_t>(width_ / cfg_.outlier_divisor) : 0;
    const uint16_t col_outlier_limit = cfg_.outlier_divisor > 0
        ? static_cast<uint16_t>(height_ / cfg_.outlier_divisor) : 0;

    auto row_is_active = [&](uint16_t y) -> bool {
        return row_max_[y] > thresh && row_active_cnt_[y] > row_outlier_limit;
    };
    auto col_is_active = [&](uint16_t x) -> bool {
        return col_max_[x] > thresh && col_active_cnt_[x] > col_outlier_limit;
    };

    uint16_t top = 0;
    while (top < height_ && !row_is_active(top)) ++top;

    uint16_t bottom = height_;
    while (bottom > top && !row_is_active(static_cast<uint16_t>(bottom - 1))) --bottom;

    uint16_t left = 0;
    while (left < width_ && !col_is_active(left)) ++left;

    uint16_t right = width_;
    while (right > left && !col_is_active(static_cast<uint16_t>(right - 1))) --right;

    if (right <= left || bottom <= top) {
        if (is_dark_scene) *is_dark_scene = true;
        return confirmed_;
    }

    return snap_rect(CropRect{left, top, right, bottom});
}

CropRect TemporalAutocrop::process_frame(const uint8_t* luma, uint16_t stride) {
    bool is_dark = false;
    CropRect inst = measure_frame(luma, stride, &is_dark);

    if (is_dark) {
        ++dark_frames_skipped_;
        shrink_streak_ = 0;
        return confirmed_;
    }

    if (!initialized_) {
        confirmed_ = inst;
        initialized_ = true;
        return confirmed_;
    }

    // Separate expansion (bars shrank -> reveal active pixels immediately after short hysteresis)
    // from shrinkage (bars grew -> guard against transient dark shadows or subtitles).
    const bool needs_expand =
        inst.left < confirmed_.left ||
        inst.top < confirmed_.top ||
        inst.right > confirmed_.right ||
        inst.bottom > confirmed_.bottom;

    if (needs_expand) {
        CropRect expanded{
            u16_min(inst.left, confirmed_.left),
            u16_min(inst.top, confirmed_.top),
            u16_max(inst.right, confirmed_.right),
            u16_max(inst.bottom, confirmed_.bottom)
        };
        if (expanded == pending_expand_) {
            ++expand_streak_;
        } else {
            pending_expand_ = expanded;
            expand_streak_ = 1;
        }
        if (expand_streak_ >= cfg_.expand_confirm_frames) {
            confirmed_ = expanded;
            expand_streak_ = 0;
            shrink_streak_ = 0;
            ++transitions_;
        }
    } else {
        expand_streak_ = 0;
    }

    // Check if inst is strictly tighter than confirmed_ (or matches a new aspect after expansion).
    const bool needs_shrink =
        inst.left > confirmed_.left ||
        inst.top > confirmed_.top ||
        inst.right < confirmed_.right ||
        inst.bottom < confirmed_.bottom;

    if (needs_shrink) {
        if (inst == pending_shrink_) {
            ++shrink_streak_;
        } else {
            pending_shrink_ = inst;
            shrink_streak_ = 1;
        }
        if (shrink_streak_ >= cfg_.shrink_confirm_frames) {
            confirmed_ = inst;
            shrink_streak_ = 0;
            ++transitions_;
        }
    } else {
        shrink_streak_ = 0;
    }

    return confirmed_;
}

void TemporalAutocrop::extract_cropped_luma(const uint8_t* src, uint16_t src_stride,
                                            const CropRect& rect, uint8_t* dst) {
    const uint16_t w = rect.width();
    const uint16_t h = rect.height();
    for (uint16_t y = 0; y < h; ++y) {
        const uint8_t* srow = src + static_cast<size_t>(rect.top + y) * src_stride + rect.left;
        memcpy(dst + static_cast<size_t>(y) * w, srow, w);
    }
}

} // namespace glorp::video
