#ifndef GLORP_WAVE_GRID_HPP
#define GLORP_WAVE_GRID_HPP

#include <stdint.h>
#include <stddef.h>

class WaveHeightfield {
public:
    static constexpr int N = 96;
    static constexpr int CELLS = N * N;
    static constexpr int MASK_WORDS = (CELLS + 63) / 64;

    WaveHeightfield();
    ~WaveHeightfield();

    WaveHeightfield(const WaveHeightfield&) = delete;
    WaveHeightfield& operator=(const WaveHeightfield&) = delete;

    void reset(double base_c, double sponge_strength);
    void set_solid(int x, int y, bool solid);
    bool is_solid(int x, int y) const;

    void add_double_slit_barrier(int wall_x, int slit1_y, int slit2_y, int half_width);
    void add_solid_disk(double cx, double cy, double radius);
    void add_refractive_lens(double cx, double cy, double radius, double speed_scale);

    void inject_droplet(double cx, double cy, double radius, double amp);
    void inject_line_emitter(int x, int y0, int y1, double val);

    void step(double dt, double dx);
    double total_energy() const;
    double caustic_flux_sum() const;

    double height(int x, int y) const { return curr_[idx(x, y)]; }
    double height_at(int i) const { return curr_[i]; }

private:
    static inline int idx(int x, int y) { return y * N + x; }

    double* prev_;
    double* curr_;
    double* next_;
    double* speed2_;
    double* damping_;
    uint64_t* solid_mask_;
};

#endif
