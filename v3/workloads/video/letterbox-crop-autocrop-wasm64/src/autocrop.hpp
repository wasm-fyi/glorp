#pragma once

#include <stddef.h>
#include <stdint.h>

namespace glorp::video {

struct CropRect {
    uint16_t left;
    uint16_t top;
    uint16_t right;   // exclusive
    uint16_t bottom;  // exclusive

    uint16_t width() const { return right > left ? static_cast<uint16_t>(right - left) : 0; }
    uint16_t height() const { return bottom > top ? static_cast<uint16_t>(bottom - top) : 0; }
    bool operator==(const CropRect& o) const {
        return left == o.left && top == o.top && right == o.right && bottom == o.bottom;
    }
    bool operator!=(const CropRect& o) const { return !(*this == o); }
};

struct AutocropConfig {
    uint8_t luma_threshold;        // pixel <= threshold is black-bar candidate
    uint16_t outlier_divisor;      // allow up to span/divisor bright pixels (compression specks)
    uint16_t min_active_percent;   // below this area %, treat frame as fade-to-black
    uint8_t expand_confirm_frames; // frames needed to widen crop (un-crop bars)
    uint8_t shrink_confirm_frames; // frames needed to narrow crop (new letterbox)
    uint8_t align_even;            // snap crop edges to 2px boundary for YUV420 safety
};

class TemporalAutocrop {
public:
    TemporalAutocrop(uint16_t width, uint16_t height, const AutocropConfig& cfg);
    ~TemporalAutocrop();

    TemporalAutocrop(const TemporalAutocrop&) = delete;
    TemporalAutocrop& operator=(const TemporalAutocrop&) = delete;

    // Analyze one luma frame (stride >= width) and update temporal hysteresis state.
    CropRect process_frame(const uint8_t* luma, uint16_t stride);

    // Measure instant frame bounding box without mutating temporal state.
    CropRect measure_frame(const uint8_t* luma, uint16_t stride, bool* is_dark_scene) const;

    // Copy active cropped rectangle into dst (packed, stride = rect.width()).
    static void extract_cropped_luma(const uint8_t* src, uint16_t src_stride,
                                     const CropRect& rect, uint8_t* dst);

    CropRect confirmed() const { return confirmed_; }
    uint32_t dark_frames_skipped() const { return dark_frames_skipped_; }
    uint32_t transitions() const { return transitions_; }

private:
    uint16_t width_;
    uint16_t height_;
    AutocropConfig cfg_;

    uint8_t* row_max_;
    uint8_t* col_max_;
    uint16_t* row_active_cnt_;
    uint16_t* col_active_cnt_;

    CropRect confirmed_;
    CropRect pending_expand_;
    CropRect pending_shrink_;
    uint8_t expand_streak_;
    uint8_t shrink_streak_;
    uint32_t dark_frames_skipped_;
    uint32_t transitions_;
    bool initialized_;

    CropRect snap_rect(CropRect r) const;
};

} // namespace glorp::video
