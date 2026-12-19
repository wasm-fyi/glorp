#ifndef CROWD_HPP
#define CROWD_HPP

#include <stdint.h>

struct WallSeg {
    float x0, y0, x1, y1;
};

struct AgentVec4 {
    float x, y, z, w; /* packed 16-byte SIMD lane (x, y active; z, w padding/aux) */
};

struct AgentMeta {
    float radius;
    float mass;
    float desired_speed;
    float goal_x;
    float goal_y;
    int32_t group_dir; /* +1 or -1 for corridor lane order */
    uint8_t evacuated;
};

struct SpatialGrid {
    int32_t cols;
    int32_t rows;
    float cell_size;
    float origin_x;
    float origin_y;
    int32_t *cell_head;
    int32_t *agent_next;

    void init(int32_t num_agents, float ox, float oy, float w, float h, float csize);
    void rebuild(const AgentVec4 *pos, const AgentMeta *meta, int32_t num_agents);
};

struct CrowdResult {
    uint32_t evacuated_count;
    uint32_t jam_clamp_events;
    float lane_order_param;
    float mean_speed;
    uint64_t state_hash;
};

CrowdResult run_corridor_scenario(int32_t num_agents, int32_t steps, uint64_t seed);
CrowdResult run_bottleneck_scenario(int32_t num_agents, int32_t steps, uint64_t seed);

extern "C" {
    int32_t crowd_clamp_force_exn(float *fxy_ptr, float max_f);
    void crowd_verlet_pos_batch(AgentVec4 *pos, const AgentVec4 *vel, const AgentVec4 *acc,
                                int32_t count, float dt);
}

#endif
