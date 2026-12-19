#pragma once

#include "bsp_world.hpp"

namespace bsp {

static constexpr uint32_t FB_WIDTH = 160;
static constexpr uint32_t FB_HEIGHT = 120;

struct FrustumPlane {
    Vec3 normal;
    float dist;
};

struct Camera {
    Vec3 pos;
    Vec3 forward;
    Vec3 right;
    Vec3 up;
    float fov_x_tan;
    float fov_y_tan;
    float near_z;
    float far_z;
    FrustumPlane frustum[5]; // near, left, right, bottom, top
};

struct RenderStats {
    uint32_t nodes_visited;
    uint32_t nodes_frustum_culled;
    uint32_t leaves_tested;
    uint32_t leaves_pvs_culled;
    uint32_t leaves_rendered;
    uint32_t faces_submitted;
    uint32_t pixels_drawn;
    uint32_t pixels_z_rejected;
    uint64_t leaf_order_hash;
};

struct Framebuffer {
    uint8_t rgb[FB_WIDTH * FB_HEIGHT * 3];
    float zbuf[FB_WIDTH * FB_HEIGHT];
};

Camera make_camera(const Vec3& pos, float yaw_rad, float pitch_rad);
void render_bsp_frame(const BspWorld* world, const Camera& cam, Framebuffer* fb, RenderStats* stats);

} // namespace bsp
