#ifndef GLORP_CAVES_H
#define GLORP_CAVES_H

#include <stdint.h>

enum {
    TILE_FLOOR = 0,
    TILE_WALL  = 1,
    TILE_TUNNEL = 2
};

typedef struct {
    int32_t w;
    int32_t h;
    uint8_t *front;
    uint8_t *back;
    int32_t *region;
    int32_t *queue;
    int32_t *parent;
    int32_t *dist;
    int32_t initial_regions;
    int32_t tunnels_carved;
    int32_t floor_tiles;
} CaveGrid;

CaveGrid *cave_create(int32_t w, int32_t h);
void cave_seed(CaveGrid *g, uint64_t seed, uint32_t wall_pct);
void cave_step_ca(CaveGrid *g, int use_two_ring);
int32_t cave_label_regions(CaveGrid *g, int32_t min_pocket_size);
int32_t cave_connect_pockets_bfs(CaveGrid *g);

#endif
