#ifndef DIAGNOSTICS_HPP
#define DIAGNOSTICS_HPP

#include <stdint.h>

struct SpectralStats {
    double mean_wavenumber;
    double domain_length;
    double peak_power;
    uint64_t spectrum_hash;
};

SpectralStats analyze_structure_factor(const double *phi, uint32_t n);

#endif
