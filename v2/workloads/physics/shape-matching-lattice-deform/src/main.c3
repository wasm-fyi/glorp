module main;
import deform;
import scenes;

ShapeWorld g_world;

fn ulong benchmark() @export("benchmark")
{
    if (!scenes::verify_polar_decomposition()) return 0xDEAD0001UL;

    ulong h = 0x53484150454D4132UL; // "SHAPEMA2"

    h = scenes::run_scene_jelly_bounce(&g_world, h);
    if ((h & 0xFFFF0000UL) == 0xDEAD0000UL) return h;

    h = scenes::run_scene_plastic_dent(&g_world, h);
    if ((h & 0xFFFF0000UL) == 0xDEAD0000UL) return h;

    h = scenes::run_scene_jelly_beam(&g_world, h);
    return h;
}
