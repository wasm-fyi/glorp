module sector;

const int MAX_SECTORS = 12;
const int MAX_WALLS_PER_SECTOR = 10;

struct Wall {
    double x0;
    double z0;
    double x1;
    double z1;
    int portal_target;   // -1 if solid wall, >= 0 if portal to another sector
    uint base_color;     // 0xRRGGBB
    uint trim_color;     // upper/lower wall color around portal
}

struct Sector {
    int id;
    int num_walls;
    double floor_y;
    double ceil_y;
    uint floor_color;
    uint ceil_color;
    double light_level;
    Wall[MAX_WALLS_PER_SECTOR] walls;
}

struct Level {
    int num_sectors;
    Sector[MAX_SECTORS] sectors;
}

fn void add_wall(Sector* s, double x0, double z0, double x1, double z1, int portal_target, uint base_col, uint trim_col) {
    if (s.num_walls >= MAX_WALLS_PER_SECTOR) return;
    int idx = s.num_walls++;
    s.walls[idx] = (Wall) {
        .x0 = x0, .z0 = z0,
        .x1 = x1, .z1 = z1,
        .portal_target = portal_target,
        .base_color = base_col,
        .trim_color = trim_col,
    };
}

fn void init_sector(Sector* s, int id, double fy, double cy, uint fcol, uint ccol, double light) {
    s.id = id;
    s.num_walls = 0;
    s.floor_y = fy;
    s.ceil_y = cy;
    s.floor_color = fcol;
    s.ceil_color = ccol;
    s.light_level = light;
}

// Build a 10-sector interconnected 3D architectural level with convex polygon rooms,
// varying floor/ceiling elevations, stepped doorways, and a looped side wing.
fn void build_architectural_level(Level* lvl) {
    lvl.num_sectors = 10;

    // Sector 0: Entry Hall (x in [-4, 4], z in [0, 8])
    Sector* s0 = &lvl.sectors[0];
    init_sector(s0, 0, 0.0, 3.6, 0x383E48, 0x22262E, 0.92);
    add_wall(s0, -4.0, 8.0, -1.6, 8.0, -1, 0xB87333, 0x8A5626);
    add_wall(s0, -1.6, 8.0,  1.6, 8.0,  1, 0xA06030, 0x9E6B40); // Portal N -> Sector 1
    add_wall(s0,  1.6, 8.0,  4.0, 8.0, -1, 0xB87333, 0x8A5626);
    add_wall(s0,  4.0, 8.0,  4.0, 5.5, -1, 0xA86B38, 0x7A4E28);
    add_wall(s0,  4.0, 5.5,  4.0, 2.5,  4, 0x905A30, 0x885832); // Portal E -> Sector 4
    add_wall(s0,  4.0, 2.5,  4.0, 0.0, -1, 0xA86B38, 0x7A4E28);
    add_wall(s0,  4.0, 0.0, -4.0, 0.0, -1, 0x8C5830, 0x6A4020);
    add_wall(s0, -4.0, 0.0, -4.0, 3.0, -1, 0xA86B38, 0x7A4E28);
    add_wall(s0, -4.0, 3.0, -4.0, 6.0,  7, 0x885830, 0x946238); // Portal W -> Sector 7 (window)
    add_wall(s0, -4.0, 6.0, -4.0, 8.0, -1, 0xA86B38, 0x7A4E28);

    // Sector 1: Grand Rotunda (octagonal convex room, z in [8, 18], sunken floor -0.35, high dome 5.4)
    Sector* s1 = &lvl.sectors[1];
    init_sector(s1, 1, -0.35, 5.4, 0x2F4858, 0x1D2D3A, 1.0);
    add_wall(s1, -1.6,  8.0, -5.0, 10.5, -1, 0x4E8098, 0x3A6073);
    add_wall(s1, -5.0, 10.5, -5.0, 15.0,  3, 0x407088, 0x5A8CA4); // Portal W -> Sector 3
    add_wall(s1, -5.0, 15.0, -2.0, 18.0, -1, 0x4E8098, 0x3A6073);
    add_wall(s1, -2.0, 18.0,  2.0, 18.0,  2, 0x407088, 0x6296AE); // Portal N -> Sector 2
    add_wall(s1,  2.0, 18.0,  5.0, 15.0, -1, 0x4E8098, 0x3A6073);
    add_wall(s1,  5.0, 15.0,  5.0, 11.0,  5, 0x407088, 0x5A8CA4); // Portal E -> Sector 5
    add_wall(s1,  5.0, 11.0,  1.6,  8.0, -1, 0x4E8098, 0x3A6073);
    add_wall(s1,  1.6,  8.0, -1.6,  8.0,  0, 0x407088, 0x5A8CA4); // Portal S -> Sector 0

    // Sector 2: Raised Altar / Gallery (x in [-3, 3], z in [18, 24], elevated floor 0.65, ceil 4.6)
    Sector* s2 = &lvl.sectors[2];
    init_sector(s2, 2, 0.65, 4.6, 0x5B4A3F, 0x2E2520, 0.88);
    add_wall(s2, -2.0, 18.0, -3.0, 18.0, -1, 0xC89F5D, 0x9C7B46);
    add_wall(s2, -3.0, 18.0, -3.0, 24.0, -1, 0xB88E4D, 0x8A6A38);
    add_wall(s2, -3.0, 24.0, -1.2, 24.0, -1, 0xC89F5D, 0x9C7B46);
    add_wall(s2, -1.2, 24.0,  1.2, 24.0,  6, 0xA88040, 0xBA9355); // Portal N -> Sector 6
    add_wall(s2,  1.2, 24.0,  3.0, 24.0, -1, 0xC89F5D, 0x9C7B46);
    add_wall(s2,  3.0, 24.0,  3.0, 21.0, -1, 0xB88E4D, 0x8A6A38);
    add_wall(s2,  3.0, 21.0,  3.0, 18.5,  9, 0xA88040, 0xBA9355); // Portal E -> Sector 9
    add_wall(s2,  3.0, 18.5,  3.0, 18.0, -1, 0xB88E4D, 0x8A6A38);
    add_wall(s2,  3.0, 18.0,  2.0, 18.0, -1, 0xC89F5D, 0x9C7B46);
    add_wall(s2,  2.0, 18.0, -2.0, 18.0,  1, 0xA88040, 0xBA9355); // Portal S -> Sector 1

    // Sector 3: West Cloister (x in [-9, -5], z in [9.5, 16.5], floor 0.15, ceil 3.5)
    Sector* s3 = &lvl.sectors[3];
    init_sector(s3, 3, 0.15, 3.5, 0x3D4F3D, 0x222D22, 0.80);
    add_wall(s3, -5.0, 15.0, -5.0, 16.5, -1, 0x6A994E, 0x4E7339);
    add_wall(s3, -5.0, 16.5, -9.0, 16.5, -1, 0x588157, 0x3E5C3E);
    add_wall(s3, -9.0, 16.5, -9.0,  9.5, -1, 0x6A994E, 0x4E7339);
    add_wall(s3, -9.0,  9.5, -8.2,  9.5, -1, 0x588157, 0x3E5C3E);
    add_wall(s3, -8.2,  9.5, -5.8,  9.5,  7, 0x4F774E, 0x689167); // Portal S -> Sector 7
    add_wall(s3, -5.8,  9.5, -5.0,  9.5, -1, 0x588157, 0x3E5C3E);
    add_wall(s3, -5.0,  9.5, -5.0, 10.5, -1, 0x6A994E, 0x4E7339);
    add_wall(s3, -5.0, 10.5, -5.0, 15.0,  1, 0x4F774E, 0x689167); // Portal E -> Sector 1

    // Sector 4: East Guardroom (x in [4, 9], z in [1, 7], floor 0.0, ceil 3.1)
    Sector* s4 = &lvl.sectors[4];
    init_sector(s4, 4, 0.0, 3.1, 0x4A3A4A, 0x261E26, 0.78);
    add_wall(s4, 4.0, 2.5, 4.0, 1.0, -1, 0x9E5A8A, 0x734164);
    add_wall(s4, 4.0, 1.0, 9.0, 1.0, -1, 0x8A4E78, 0x643857);
    add_wall(s4, 9.0, 1.0, 9.0, 7.0, -1, 0x9E5A8A, 0x734164);
    add_wall(s4, 9.0, 7.0, 8.0, 7.0, -1, 0x8A4E78, 0x643857);
    add_wall(s4, 8.0, 7.0, 5.2, 7.0,  5, 0x7A4469, 0x8E567C); // Portal N -> Sector 5
    add_wall(s4, 5.2, 7.0, 4.0, 7.0, -1, 0x8A4E78, 0x643857);
    add_wall(s4, 4.0, 7.0, 4.0, 5.5, -1, 0x9E5A8A, 0x734164);
    add_wall(s4, 4.0, 5.5, 4.0, 2.5,  0, 0x7A4469, 0x8E567C); // Portal W -> Sector 0

    // Sector 5: East Mezzanine (x in [5, 10], z in [7, 16.5], floor 0.4, ceil 4.1)
    Sector* s5 = &lvl.sectors[5];
    init_sector(s5, 5, 0.4, 4.1, 0x4E4234, 0x2B241C, 0.85);
    add_wall(s5,  5.0, 11.0,  5.0,  7.0, -1, 0xC46D5E, 0x934F43);
    add_wall(s5,  5.0,  7.0,  5.2,  7.0, -1, 0xB05C4E, 0x824238);
    add_wall(s5,  5.2,  7.0,  8.0,  7.0,  4, 0x9E5245, 0xB2685B); // Portal S -> Sector 4
    add_wall(s5,  8.0,  7.0, 10.0,  7.0, -1, 0xB05C4E, 0x824238);
    add_wall(s5, 10.0,  7.0, 10.0, 16.5, -1, 0xC46D5E, 0x934F43);
    add_wall(s5, 10.0, 16.5,  8.8, 16.5, -1, 0xB05C4E, 0x824238);
    add_wall(s5,  8.8, 16.5,  6.0, 16.5,  8, 0x9E5245, 0xB2685B); // Portal N -> Sector 8
    add_wall(s5,  6.0, 16.5,  5.0, 16.5, -1, 0xB05C4E, 0x824238);
    add_wall(s5,  5.0, 16.5,  5.0, 15.0, -1, 0xC46D5E, 0x934F43);
    add_wall(s5,  5.0, 15.0,  5.0, 11.0,  1, 0x9E5245, 0xB2685B); // Portal W -> Sector 1

    // Sector 6: North Vault (x in [-4, 4], z in [24, 30], floor 1.0, ceil 5.0)
    Sector* s6 = &lvl.sectors[6];
    init_sector(s6, 6, 1.0, 5.0, 0x353555, 0x1D1D33, 0.95);
    add_wall(s6, -1.2, 24.0, -4.0, 24.0, -1, 0x7272B8, 0x54548C);
    add_wall(s6, -4.0, 24.0, -4.0, 30.0, -1, 0x6060A0, 0x46467A);
    add_wall(s6, -4.0, 30.0,  4.0, 30.0, -1, 0x8484D0, 0x6060A0);
    add_wall(s6,  4.0, 30.0,  4.0, 24.0, -1, 0x6060A0, 0x46467A);
    add_wall(s6,  4.0, 24.0,  1.2, 24.0, -1, 0x7272B8, 0x54548C);
    add_wall(s6,  1.2, 24.0, -1.2, 24.0,  2, 0x585898, 0x7676B8); // Portal S -> Sector 2

    // Sector 7: Southwest Armory (x in [-9, -4], z in [2, 9.5], raised window floor 0.85, ceil 3.0)
    Sector* s7 = &lvl.sectors[7];
    init_sector(s7, 7, 0.85, 3.0, 0x4B443B, 0x26221D, 0.74);
    add_wall(s7, -4.0, 6.0, -4.0, 9.5, -1, 0x998870, 0x706352);
    add_wall(s7, -4.0, 9.5, -5.8, 9.5, -1, 0x887862, 0x645848);
    add_wall(s7, -5.8, 9.5, -8.2, 9.5,  3, 0x776855, 0x8F7F6A); // Portal N -> Sector 3
    add_wall(s7, -8.2, 9.5, -9.0, 9.5, -1, 0x887862, 0x645848);
    add_wall(s7, -9.0, 9.5, -9.0, 2.0, -1, 0x998870, 0x706352);
    add_wall(s7, -9.0, 2.0, -4.0, 2.0, -1, 0x887862, 0x645848);
    add_wall(s7, -4.0, 2.0, -4.0, 3.0, -1, 0x998870, 0x706352);
    add_wall(s7, -4.0, 3.0, -4.0, 6.0,  0, 0x776855, 0x8F7F6A); // Portal E -> Sector 0

    // Sector 8: Northeast Tower (x in [5, 11], z in [16.5, 22], floor 0.85, ceil 5.6)
    Sector* s8 = &lvl.sectors[8];
    init_sector(s8, 8, 0.85, 5.6, 0x3A4A48, 0x1E2827, 0.90);
    add_wall(s8,  6.0, 16.5,  5.0, 16.5, -1, 0x5BA8A0, 0x427B75);
    add_wall(s8,  5.0, 16.5,  5.0, 18.5, -1, 0x4D948D, 0x386B66);
    add_wall(s8,  5.0, 18.5,  5.0, 21.0,  9, 0x45857F, 0x5FA39C); // Portal W -> Sector 9
    add_wall(s8,  5.0, 21.0,  5.0, 22.0, -1, 0x4D948D, 0x386B66);
    add_wall(s8,  5.0, 22.0, 11.0, 22.0, -1, 0x5BA8A0, 0x427B75);
    add_wall(s8, 11.0, 22.0, 11.0, 16.5, -1, 0x4D948D, 0x386B66);
    add_wall(s8, 11.0, 16.5,  8.8, 16.5, -1, 0x5BA8A0, 0x427B75);
    add_wall(s8,  8.8, 16.5,  6.0, 16.5,  5, 0x45857F, 0x5FA39C); // Portal S -> Sector 5

    // Sector 9: Secret Passage (x in [3, 5], z in [18.5, 21.0], floor 0.75, ceil 3.3)
    Sector* s9 = &lvl.sectors[9];
    init_sector(s9, 9, 0.75, 3.3, 0x523E2D, 0x291E15, 0.72);
    add_wall(s9, 3.0, 21.0, 5.0, 21.0, -1, 0xC97D42, 0x965B2E);
    add_wall(s9, 5.0, 21.0, 5.0, 18.5,  8, 0xB56E38, 0xC9844E); // Portal E -> Sector 8
    add_wall(s9, 5.0, 18.5, 3.0, 18.5, -1, 0xC97D42, 0x965B2E);
    add_wall(s9, 3.0, 18.5, 3.0, 21.0,  2, 0xB56E38, 0xC9844E); // Portal W -> Sector 2
}
