module city;

import math_det;
import tensor_field;
import streamline;
import planar_graph;
import lot_subdivision;

@nogc nothrow:

struct CityWorkspace {
    TensorField field;
    StreamlineState sl;
    PlanarGraphState pg;
    LotSubdivState lots;
}

struct CityMetrics {
    int streamlineCount;
    int streamlinePoints;
    PlanarStats planar;
    LotStats lots;
    ulong combinedHash;
    bool invariantsOk;
}

private CityMetrics runCityPipeline(
    ref CityWorkspace ws,
    ref const StreamlineParams slCfg,
    double snapRadius,
    ulong rngSeed
) pure @trusted {
    CityMetrics m;
    SplitMix64 rng;
    rng.state = rngSeed;

    // Stage 1: RK4 Hyperstreamline Road Network Generation
    generateRoadStreamlines(ws.sl, ws.field, slCfg, rng);
    m.streamlineCount = ws.sl.slCount;
    m.streamlinePoints = ws.sl.ptCount;

    // Stage 2: Planar Straight-Line Graph Snapping, Pruning & DCEL City Block Extraction
    m.planar = buildPlanarGraphAndBlocks(
        ws.pg, ws.sl, ws.field,
        snapRadius,
        90.0,       // minBlockArea
        220000.0    // maxBlockArea
    );

    // Stage 3: OBB-Aligned Recursive Building Lot Subdivision & Footprints
    m.lots = subdivideBlocksIntoLots(ws.lots, ws.pg, ws.field, rng);

    // Verify rich topological & geometric invariants
    bool areaConserved = m.lots.totalBlockArea > 1000.0
        && m.lots.totalLotArea > 0.95 * m.lots.totalBlockArea
        && m.lots.totalLotArea < 1.01 * m.lots.totalBlockArea;

    bool footprintValid = m.lots.totalFootprintArea > 0.15 * m.lots.totalLotArea
        && m.lots.totalFootprintArea < 0.96 * m.lots.totalLotArea;

    m.invariantsOk = (m.streamlineCount > 60)
        && (m.planar.intersectionCount > 100)
        && (m.planar.activeVerts > 100)
        && (m.planar.activeEdges > 100)
        && m.planar.eulerValid
        && (m.planar.blockCount > 25)
        && (m.lots.lotCount > 100)
        && (m.lots.streetFrontageLots > m.lots.lotCount / 2)
        && areaConserved
        && footprintValid;

    // Compute deterministic combined hash over all pipeline outputs
    ulong h = fnv1aInit();
    h = fnv1aMixI32(h, m.streamlineCount);
    h = fnv1aMixI32(h, m.streamlinePoints);
    h = fnv1aMixI32(h, m.planar.rawSegCount);
    h = fnv1aMixI32(h, m.planar.snappedEndpoints);
    h = fnv1aMixI32(h, m.planar.intersectionCount);
    h = fnv1aMixI32(h, m.planar.activeVerts);
    h = fnv1aMixI32(h, m.planar.activeEdges);
    h = fnv1aMixI32(h, m.planar.prunedStubEdges);
    h = fnv1aMixI32(h, m.planar.components);
    h = fnv1aMixI32(h, m.planar.rawFaceCount);
    h = fnv1aMixI32(h, m.planar.blockCount);
    h = fnv1aMixI32(h, m.planar.eulerValid ? 1 : 0);
    h = fnv1aMixDouble(h, m.planar.totalBlockArea);

    h = fnv1aMixI32(h, m.lots.lotCount);
    h = fnv1aMixI32(h, m.lots.streetFrontageLots);
    h = fnv1aMixI32(h, m.lots.maxFloors);
    h = fnv1aMixDouble(h, m.lots.totalLotArea);
    h = fnv1aMixDouble(h, m.lots.totalFootprintArea);
    h = fnv1aMixDouble(h, m.lots.totalFloorArea);
    h = fnv1aMixU64(h, m.lots.geometryHash);
    h = fnv1aMixI32(h, m.invariantsOk ? 1 : 0);

    // Also hash sampled planar vertex coordinates for geometric sensitivity
    int vStride = maxInt(1, ws.pg.vertCount / 128);
    for (int v = 0; v < ws.pg.vertCount; v += vStride) {
        h = fnv1aMixDouble(h, ws.pg.vertPos[v].x);
        h = fnv1aMixDouble(h, ws.pg.vertPos[v].y);
    }

    m.combinedHash = h;
    return m;
}

// Preset 1: "Metropolis" — 1000x1000 city with rotated Manhattan grid,
// secondary uptown grid, 2 radial plazas, sinuous river with 3 bridges, and outer hills.
CityMetrics runMetropolisCity(ref CityWorkspace ws) pure @trusted {
    initTensorField(ws.field, 1000.0, 1000.0, 20.0);

    // Primary rotated Manhattan grid + localized uptown rotated district
    addGridBasis(ws.field, 500.0, 500.0, 0.22, 1.0, 0.0, true);
    addGridBasis(ws.field, 740.0, 740.0, 0.78, 1.55, 220.0, false);

    // Downtown radial plaza + historic eastern roundabout
    addRadialBasis(ws.field, 350.0, 380.0, 2.5, 165.0, 18.0);
    addRadialBasis(ws.field, 730.0, 300.0, 2.0, 130.0, 16.0);

    // Winding horizontal river channel with strong waterfront alignment & 3 bridge corridors
    setRiverChannel(
        ws.field,
        575.0,
        46.0, 0.0072, 0.4,
        18.0, 0.0155, 1.7,
        21.0, 88.0, 2.2,
        24.0
    );
    addRiverBridge(ws.field, 250.0);
    addRiverBridge(ws.field, 520.0);
    addRiverBridge(ws.field, 790.0);

    // Gentle surrounding terrain hills biasing outer arterials along iso-contours
    addHillPeak(ws.field, 140.0, 840.0, 72.0, 135.0);
    addHillPeak(ws.field, 870.0, 820.0, 64.0, 130.0);
    addHillPeak(ws.field, 120.0, 160.0, 58.0, 125.0);
    ws.field.contourWeight = 0.55;

    StreamlineParams cfg;
    cfg.arterialStep = 5.0;
    cfg.arterialSep = 32.0;
    cfg.arterialTest = 20.0;
    cfg.arterialSeedInterval = 5;
    cfg.localStep = 4.5;
    cfg.localSep = 15.0;
    cfg.localTest = 10.0;
    cfg.localSeedInterval = 4;
    cfg.localDensityThreshold = 0.14;
    cfg.maxArterials = 420;
    cfg.maxTotalStreamlines = 960;
    cfg.maxStepsPerDir = 300;

    return runCityPipeline(ws, cfg, 7.5, 0xA1B2C3D4E5F60718UL);
}

// Preset 2: "Twin-Core Harbor" — 1000x1000 coastal city with dual competing district grids,
// central radial hub, waterfront plaza, sinuous harbor channel with 2 bridges, and coastal hills.
CityMetrics runTwinCoreHarborCity(ref CityWorkspace ws) pure @trusted {
    initTensorField(ws.field, 1000.0, 1000.0, 20.0);

    // Subtle global grid + dual competing west/east district orientations
    addGridBasis(ws.field, 500.0, 500.0, 0.05, 0.45, 0.0, true);
    addGridBasis(ws.field, 250.0, 540.0, -0.36, 1.45, 310.0, false);
    addGridBasis(ws.field, 760.0, 520.0, 0.48, 1.45, 310.0, false);

    // Central grand radial hub + western waterfront plaza
    addRadialBasis(ws.field, 500.0, 540.0, 2.7, 175.0, 20.0);
    addRadialBasis(ws.field, 285.0, 325.0, 1.85, 120.0, 15.0);

    // Lower sinuous harbor channel with 2 harbor bridges
    setRiverChannel(
        ws.field,
        195.0,
        34.0, 0.0065, 1.1,
        14.0, 0.0170, 0.3,
        20.0, 82.0, 2.0,
        24.0
    );
    addRiverBridge(ws.field, 340.0);
    addRiverBridge(ws.field, 690.0);

    // Stronger coastal ridge & twin hills creating organic curved contour boulevards
    addHillPeak(ws.field, 170.0, 830.0, 85.0, 145.0);
    addHillPeak(ws.field, 520.0, 875.0, 78.0, 130.0);
    addHillPeak(ws.field, 855.0, 800.0, 82.0, 140.0);
    addHillPeak(ws.field, 860.0, 360.0, 62.0, 120.0);
    ws.field.contourWeight = 0.72;

    StreamlineParams cfg;
    cfg.arterialStep = 5.0;
    cfg.arterialSep = 31.0;
    cfg.arterialTest = 19.5;
    cfg.arterialSeedInterval = 5;
    cfg.localStep = 4.5;
    cfg.localSep = 14.5;
    cfg.localTest = 9.5;
    cfg.localSeedInterval = 4;
    cfg.localDensityThreshold = 0.14;
    cfg.maxArterials = 430;
    cfg.maxTotalStreamlines = 980;
    cfg.maxStepsPerDir = 300;

    return runCityPipeline(ws, cfg, 7.5, 0x517CC1B727220A95UL);
}
