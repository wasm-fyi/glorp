module winograd_types;

const usz MAX_C = 96;
const usz MAX_H = 32;
const usz MAX_W = 32;
const usz MAX_TENSOR = MAX_C * MAX_H * MAX_W;           // 98,304 floats
const usz MAX_WEIGHTS = MAX_C * MAX_C * 9;              // 82,944 floats
const usz MAX_TILES = 16 * 16;                          // 256 tiles (for up to 32x32 output)
// Packed U: [16][MAX_C/4][MAX_C][4] = 16 * 96 * 96 = 147,456 floats
const usz MAX_U_PACKED = 16 * MAX_C * MAX_C;
// Packed V: [16][MAX_TILES/4][MAX_C][4] = 16 * 256 * 96 = 393,216 floats
const usz MAX_V_PACKED = 16 * MAX_TILES * MAX_C;
// Spectral M: [16][MAX_C][MAX_TILES] = 16 * 96 * 256 = 393,216 floats
const usz MAX_M_BUF = 16 * MAX_C * MAX_TILES;

struct WinoLayerConfig
{
    uint c_in;
    uint c_out;
    uint h_in;
    uint w_in;
    uint pad_h;
    uint pad_w;
    bool relu;
}

struct WinoWorkspace
{
    float[MAX_TENSOR] buf_a;
    float[MAX_TENSOR] buf_b;
    float[MAX_TENSOR] buf_skip;
    float[MAX_TENSOR] ref_out;
    float[MAX_WEIGHTS] weights;
    float[MAX_C] bias;
    float[MAX_U_PACKED] u_packed;
    float[MAX_V_PACKED] v_packed;
    float[MAX_M_BUF] m_buf;
}

fn uint calc_out_h(WinoLayerConfig* cfg) @inline
{
    return cfg.h_in + 2 * cfg.pad_h - 2;
}

fn uint calc_out_w(WinoLayerConfig* cfg) @inline
{
    return cfg.w_in + 2 * cfg.pad_w - 2;
}

fn uint calc_tiles_y(uint h_out) @inline
{
    return (h_out + 1) / 2;
}

fn uint calc_tiles_x(uint w_out) @inline
{
    return (w_out + 1) / 2;
}
