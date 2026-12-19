#include "blosc2_codec.hpp"
#include "blosc2_format.hpp"
#include "datasets.hpp"
#include "simd_shuffle.hpp"

extern "C" {
#include "glorp_shim.h"
#include "xxhash.h"
}

#include <string.h>

namespace {

using namespace blosc2;

struct PipelineSpec {
    uint8_t  typesize;
    uint32_t blocksize;
    CodecId  codec;
    int      clevel;
    bool     split_streams;
    uint8_t  f0;
    uint8_t  f1;
    uint8_t  meta0;
    bool     lossy;
};

static uint64_t run_chunk_roundtrip(
    const PipelineSpec& spec,
    const uint8_t* input,
    size_t nbytes,
    uint8_t* comp_buf,
    size_t comp_cap,
    uint8_t* decomp_buf,
    uint64_t& total_cbytes
) {
    CompressParams params{};
    params.typesize = spec.typesize;
    params.blocksize = spec.blocksize;
    params.codec = spec.codec;
    params.clevel = spec.clevel;
    params.split_streams = spec.split_streams;
    params.filters[0] = spec.f0;
    params.filters[1] = spec.f1;
    params.filters_meta[0] = spec.meta0;

    int32_t cbytes = compress_chunk(params, input, nbytes, comp_buf, comp_cap);
    if (cbytes <= 0) __builtin_trap();

    int32_t dbytes = decompress_chunk(comp_buf, static_cast<size_t>(cbytes), decomp_buf, nbytes);
    if (dbytes != static_cast<int32_t>(nbytes)) __builtin_trap();

    if (!spec.lossy) {
        if (memcmp(input, decomp_buf, nbytes) != 0) __builtin_trap();
    }

    total_cbytes += static_cast<uint64_t>(cbytes);

    uint64_t h = XXH64(comp_buf, static_cast<size_t>(cbytes), 0x517cc1b727220a95ULL);
    h ^= XXH64(decomp_buf, nbytes, 0x243f6a8885a308d3ULL) * 0x9e3779b97f4a7c15ULL;
    return h;
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    // Columnar scientific datasets (total ~144 KiB raw typed arrays)
    constexpr size_t N_F32   = 8192;   // 32 KiB float32 seismic waveforms
    constexpr size_t N_F64   = 4096;   // 32 KiB float64 orbital mechanics
    constexpr size_t N_I32   = 8192;   // 32 KiB int32 timestamps
    constexpr size_t N_I16   = 16384;  // 32 KiB int16 ADC waveform
    constexpr size_t N_LIDAR = 4099;   // odd count exercises both SIMD + scalar saturating f2i tail!

    float*   seismic = static_cast<float*>(glorp_malloc(N_F32 * sizeof(float)));
    double*  orbital = static_cast<double*>(glorp_malloc(N_F64 * sizeof(double)));
    int32_t* tstamp  = static_cast<int32_t*>(glorp_malloc(N_I32 * sizeof(int32_t)));
    int16_t* adc     = static_cast<int16_t*>(glorp_malloc(N_I16 * sizeof(int16_t)));
    float*   lidar_f = static_cast<float*>(glorp_malloc(N_LIDAR * sizeof(float)));
    int32_t* lidar_q = static_cast<int32_t*>(glorp_malloc(N_LIDAR * sizeof(int32_t)));

    constexpr size_t MAX_RAW = 32768 + 1024;
    constexpr size_t COMP_CAP = MAX_RAW + 8192;
    uint8_t* comp_buf   = static_cast<uint8_t*>(glorp_malloc(COMP_CAP));
    uint8_t* decomp_buf = static_cast<uint8_t*>(glorp_malloc(MAX_RAW));

    if (!seismic || !orbital || !tstamp || !adc || !lidar_f || !lidar_q || !comp_buf || !decomp_buf) {
        __builtin_trap();
    }

    gen_seismic_f32(seismic, N_F32, 0x1001ULL);
    gen_orbital_f64(orbital, N_F64, 0x2002ULL);
    gen_timestamps_i32(tstamp, N_I32, 0x3003ULL);
    gen_adc_waveform_i16(adc, N_I16, 0x4004ULL);
    gen_lidar_extreme_f32(lidar_f, N_LIDAR, 0x5005ULL);

    // Quantize extreme-range float32 LiDAR column to int32 using saturating float-to-int
    quantize_f32_to_i32_sat(lidar_f, lidar_q, N_LIDAR, 4096.0f);

    uint64_t digest = glorp_fnv1a64_init();
    uint64_t total_cbytes = 0;
    uint64_t total_nbytes = 0;

    // 1. Float32 seismic: SIMD128 byte-shuffle + split streams + LZ4
    {
        PipelineSpec p{4, 8192, CODEC_LZ4, 1, true, FILTER_SHUFFLE, FILTER_NONE, 0, false};
        size_t nb = N_F32 * sizeof(float);
        total_nbytes += nb;
        digest = glorp_fnv1a64_u64(digest, run_chunk_roundtrip(
            p, reinterpret_cast<const uint8_t*>(seismic), nb, comp_buf, COMP_CAP, decomp_buf, total_cbytes));
    }

    // 2. Float32 seismic: SIMD128 bit-shuffle + LZ4
    {
        PipelineSpec p{4, 8192, CODEC_LZ4, 1, true, FILTER_BITSHUFFLE, FILTER_NONE, 0, false};
        size_t nb = N_F32 * sizeof(float);
        total_nbytes += nb;
        digest = glorp_fnv1a64_u64(digest, run_chunk_roundtrip(
            p, reinterpret_cast<const uint8_t*>(seismic), nb, comp_buf, COMP_CAP, decomp_buf, total_cbytes));
    }

    // 3. Float32 seismic: TRUNC_PREC (14 mantissa bits) + SIMD128 byte-shuffle + BloscLZ
    {
        PipelineSpec p{4, 8192, CODEC_BLOSCLZ, 1, false, FILTER_TRUNC_PREC, FILTER_SHUFFLE, 14, true};
        size_t nb = N_F32 * sizeof(float);
        total_nbytes += nb;
        digest = glorp_fnv1a64_u64(digest, run_chunk_roundtrip(
            p, reinterpret_cast<const uint8_t*>(seismic), nb, comp_buf, COMP_CAP, decomp_buf, total_cbytes));
    }

    // 4. Float64 orbital vectors: 8-byte SIMD128 byte-shuffle + split streams + LZ4HC
    {
        PipelineSpec p{8, 8192, CODEC_LZ4HC, 6, true, FILTER_SHUFFLE, FILTER_NONE, 0, false};
        size_t nb = N_F64 * sizeof(double);
        total_nbytes += nb;
        digest = glorp_fnv1a64_u64(digest, run_chunk_roundtrip(
            p, reinterpret_cast<const uint8_t*>(orbital), nb, comp_buf, COMP_CAP, decomp_buf, total_cbytes));
    }

    // 5. Float64 orbital vectors: 8-byte SIMD128 bit-shuffle + BloscLZ
    {
        PipelineSpec p{8, 8192, CODEC_BLOSCLZ, 1, true, FILTER_BITSHUFFLE, FILTER_NONE, 0, false};
        size_t nb = N_F64 * sizeof(double);
        total_nbytes += nb;
        digest = glorp_fnv1a64_u64(digest, run_chunk_roundtrip(
            p, reinterpret_cast<const uint8_t*>(orbital), nb, comp_buf, COMP_CAP, decomp_buf, total_cbytes));
    }

    // 6. Int32 monotonic timestamps: SIMD128 DELTA + SIMD128 byte-shuffle + LZ4HC
    {
        PipelineSpec p{4, 8192, CODEC_LZ4HC, 6, true, FILTER_DELTA, FILTER_SHUFFLE, 0, false};
        size_t nb = N_I32 * sizeof(int32_t);
        total_nbytes += nb;
        digest = glorp_fnv1a64_u64(digest, run_chunk_roundtrip(
            p, reinterpret_cast<const uint8_t*>(tstamp), nb, comp_buf, COMP_CAP, decomp_buf, total_cbytes));
    }

    // 7. Int16 ADC waveform: 2-byte SIMD128 DELTA + bit-shuffle + LZ4
    {
        PipelineSpec p{2, 8192, CODEC_LZ4, 1, true, FILTER_DELTA, FILTER_BITSHUFFLE, 0, false};
        size_t nb = N_I16 * sizeof(int16_t);
        total_nbytes += nb;
        digest = glorp_fnv1a64_u64(digest, run_chunk_roundtrip(
            p, reinterpret_cast<const uint8_t*>(adc), nb, comp_buf, COMP_CAP, decomp_buf, total_cbytes));
    }

    // 8. Saturating-quantized LiDAR int32 (odd element count): SIMD128 bit-shuffle + LZ4
    {
        PipelineSpec p{4, 4096, CODEC_LZ4, 1, false, FILTER_BITSHUFFLE, FILTER_NONE, 0, false};
        size_t nb = N_LIDAR * sizeof(int32_t);
        total_nbytes += nb;
        digest = glorp_fnv1a64_u64(digest, run_chunk_roundtrip(
            p, reinterpret_cast<const uint8_t*>(lidar_q), nb, comp_buf, COMP_CAP, decomp_buf, total_cbytes));
    }

    // Verify genuine columnar compression happened overall (compressed < 85% of raw)
    if (total_cbytes * 100 >= total_nbytes * 85) {
        __builtin_trap();
    }

    digest = glorp_fnv1a64_u64(digest, total_nbytes);
    digest = glorp_fnv1a64_u64(digest, total_cbytes);
    return digest;
}
