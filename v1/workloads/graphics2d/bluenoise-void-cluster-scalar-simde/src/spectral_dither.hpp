#ifndef SPECTRAL_DITHER_HPP
#define SPECTRAL_DITHER_HPP

#include "void_cluster.hpp"
#include <stdint.h>

namespace bluenoise {

// Compute radial power spectrum (32 radial frequency bins) of the binary slice at threshold ratio
// and verify blue-noise high-pass energy characteristic.
uint64_t evaluate_radial_spectrum(const BlueNoiseContext* ctx, uint16_t threshold_rank);

// Apply tiled 64x64 blue-noise matrix to dither a 256x256 synthetic radial+sweep grayscale image.
uint64_t dither_test_image(const BlueNoiseContext* ctx);

} // namespace bluenoise

#endif
