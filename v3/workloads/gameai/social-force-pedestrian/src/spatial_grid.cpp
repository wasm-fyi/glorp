#include "crowd.hpp"
#include "glorp_shim.h"

void SpatialGrid::init(int32_t num_agents, float ox, float oy, float w, float h, float csize) {
    origin_x = ox;
    origin_y = oy;
    cell_size = csize;
    cols = (int32_t)(w / csize) + 2;
    rows = (int32_t)(h / csize) + 2;
    cell_head = (int32_t *)glorp_malloc((size_t)(cols * rows) * sizeof(int32_t));
    agent_next = (int32_t *)glorp_malloc((size_t)num_agents * sizeof(int32_t));
}

void SpatialGrid::rebuild(const AgentVec4 *pos, const AgentMeta *meta, int32_t num_agents) {
    int32_t ncells = cols * rows;
    for (int32_t c = 0; c < ncells; c++) {
        cell_head[c] = -1;
    }
    for (int32_t i = 0; i < num_agents; i++) {
        if (meta[i].evacuated) {
            agent_next[i] = -1;
            continue;
        }
        int32_t cx = (int32_t)((pos[i].x - origin_x) / cell_size);
        int32_t cy = (int32_t)((pos[i].y - origin_y) / cell_size);
        if (cx < 0) cx = 0;
        if (cx >= cols) cx = cols - 1;
        if (cy < 0) cy = 0;
        if (cy >= rows) cy = rows - 1;
        int32_t cidx = cy * cols + cx;
        agent_next[i] = cell_head[cidx];
        cell_head[cidx] = i;
    }
}
