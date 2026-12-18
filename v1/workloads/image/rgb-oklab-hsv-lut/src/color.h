#ifndef COLOR_H
#define COLOR_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    float r, g, b;
} ColorRgb;

typedef struct {
    float x, y, z;
} ColorXyz;

typedef struct {
    float L, a, b;
} ColorLab;

typedef struct {
    float L, a, b;
} ColorOklab;

typedef struct {
    float h, s, v;
} ColorHsv;

#define LUT_SIZE 17

typedef struct {
    ColorRgb table[LUT_SIZE * LUT_SIZE * LUT_SIZE];
} Lut3D;

float srgb_comp_to_linear(float c);
float linear_comp_to_srgb(float c);

ColorRgb srgb_to_linear(ColorRgb c);
ColorRgb linear_to_srgb(ColorRgb c);

ColorXyz linear_to_xyz(ColorRgb c);
ColorRgb xyz_to_linear(ColorXyz xyz);

ColorLab xyz_to_lab(ColorXyz xyz);
ColorXyz lab_to_xyz(ColorLab lab);

ColorOklab linear_to_oklab(ColorRgb c);
ColorRgb oklab_to_linear(ColorOklab c);
ColorRgb oklab_to_linear_clamped(ColorOklab c);

ColorHsv srgb_to_hsv(ColorRgb c);
ColorRgb hsv_to_srgb(ColorHsv hsv);

void lut3d_build_oklab(Lut3D *lut, float chroma_boost, float hue_shift_rad, float contrast);
ColorRgb lut3d_sample_trilinear(const Lut3D *lut, ColorRgb srgb);

#endif
