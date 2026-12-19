#ifndef SQP_PLANNER_H
#define SQP_PLANNER_H

#include "trajopt_types.h"

void trajopt_build_scenario(int32_t scenario_id, PlanningScenario *sc);

void trajopt_plan_sqp(const RobotArmModel *arm,
                      const PlanningScenario *sc,
                      double traj_out[TRAJ_VARS],
                      PlanStats *stats);

#endif /* SQP_PLANNER_H */
