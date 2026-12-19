#ifndef LIDAR_SIM_H
#define LIDAR_SIM_H

#include "loam_types.h"

#define SIM_MAX_BOXES     18
#define SIM_MAX_CYLINDERS 8

typedef struct {
    float cx, cy, cz;
    float hx, hy, hz;   /* half-extents */
} SimBox;

typedef struct {
    float cx, cy;
    float z_min, z_max;
    float radius;
} SimCylinder;

typedef struct {
    SimBox boxes[SIM_MAX_BOXES];
    int32_t num_boxes;
    SimCylinder cyls[SIM_MAX_CYLINDERS];
    int32_t num_cyls;
    float floor_z;
    float ceil_z;
    float wall_x_min, wall_x_max;
    float wall_y_min, wall_y_max;
} LidarWorld;

void lidar_world_init(LidarWorld *w);
void lidar_ground_truth_pose(double t_sec, SE3Pose *pose);
void lidar_simulate_sweep(const LidarWorld *w, int32_t frame_idx,
                          double dt_frame, uint64_t *rng_state,
                          LidarScan *scan);

#endif /* LIDAR_SIM_H */
