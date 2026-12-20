#ifndef MOG2_HPP
#define MOG2_HPP

#include <stdint.h>

static constexpr int MOG2_MAX_K = 5;

struct alignas(16) GaussianComponent {
    float mean_r;
    float mean_g;
    float mean_b;
    float variance;
    float weight;
    float pad[3];
};

struct PixelMixture {
    GaussianComponent modes[MOG2_MAX_K];
    uint8_t num_modes;
    uint8_t pad[3];
};

class Mog2Subtractor {
public:
    Mog2Subtractor(int width, int height);
    ~Mog2Subtractor();

    // Processes an RGB(A-pad) float frame and writes mask:
    // 0 = background, 127 = shadow, 255 = foreground.
    // Returns number of active foreground pixels after morphological cleanup.
    int apply(const float *rgba_frame, uint8_t *mask_out, float learning_rate);

    uint32_t total_active_modes() const;

private:
    int width_;
    int height_;
    int num_pixels_;
    PixelMixture *mixtures_;
    uint8_t *raw_mask_;

    static constexpr float VAR_INIT = 225.0f;
    static constexpr float VAR_MIN  = 16.0f;
    static constexpr float VAR_MAX  = 1800.0f;
    static constexpr float TB_THRESH = 16.0f;    // Mahalanobis squared threshold (4 sigma)^2
    static constexpr float TG_THRESH = 9.0f;     // Model match threshold (3 sigma)^2
    static constexpr float BG_RATIO  = 0.85f;    // T_bg cumulative weight
    static constexpr float CT_PRIOR  = 0.04f;    // Zivkovic Dirichlet negative prior
    static constexpr float SHADOW_TAU = 0.50f;
};

#endif
