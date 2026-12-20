module scenarios;
import tech_tree;
import search;

const int NUM_SCENARIOS = 4;

fn search::GoalSpec get_scenario(int idx) {
    search::GoalSpec g;
    g.node_budget = 35000;

    switch (idx) {
        case 0:
            // Fast 6-Marine Timing Push
            g.targets[tech_tree::ENT_BARRACKS] = 1;
            g.targets[tech_tree::ENT_MARINE] = 6;
            g.max_workers = 8;
            g.max_refineries = 0;
            g.max_barracks = 2;
            g.max_factories = 0;
            break;
        case 1:
            // Bio Medics + Marines + Academy
            g.targets[tech_tree::ENT_ACADEMY] = 1;
            g.targets[tech_tree::ENT_MARINE] = 5;
            g.targets[tech_tree::ENT_MEDIC] = 2;
            g.max_workers = 9;
            g.max_refineries = 1;
            g.max_barracks = 2;
            g.max_factories = 0;
            break;
        case 2:
            // Mech Siege Tank Push
            g.targets[tech_tree::ENT_FACTORY] = 1;
            g.targets[tech_tree::ENT_TANK] = 2;
            g.targets[tech_tree::ENT_MARINE] = 4;
            g.max_workers = 10;
            g.max_refineries = 1;
            g.max_barracks = 1;
            g.max_factories = 2;
            break;
        default:
            // Starport + Armory Tech Rush with Bio/Mech Escort
            g.targets[tech_tree::ENT_STARPORT] = 1;
            g.targets[tech_tree::ENT_ARMORY] = 1;
            g.targets[tech_tree::ENT_TANK] = 1;
            g.targets[tech_tree::ENT_MARINE] = 3;
            g.max_workers = 10;
            g.max_refineries = 1;
            g.max_barracks = 1;
            g.max_factories = 1;
            break;
    }
    return g;
}
