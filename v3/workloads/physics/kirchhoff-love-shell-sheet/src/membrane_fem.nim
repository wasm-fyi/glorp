import shell_mesh

proc accumulateMembraneForces*(
  mesh: ShellMesh,
  lambdaMem, muMem: float64
): float64 =
  ## Constant Strain Triangle (CST) Saint-Venant Kirchhoff membrane energy:
  ## E = 0.5 * (F^T F - I),  S = lambda * tr(E) * I + 2 * mu * E
  var totalEnergy = 0.0
  for i in 0 ..< int(mesh.nTris):
    let t = mesh.tris[i]
    let x0 = mesh.pos[t.v0]
    let x1 = mesh.pos[t.v1]
    let x2 = mesh.pos[t.v2]

    let ds0 = x1 - x0
    let ds1 = x2 - x0

    # Deformation gradient F = [f0, f1] (two 3D tangent columns) = Ds * Dm^-1
    let f0 = ds0 * t.dmInv00 + ds1 * t.dmInv10
    let f1 = ds0 * t.dmInv01 + ds1 * t.dmInv11

    # First fundamental form I = F^T F and Green-Lagrange strain E = 0.5 * (I - Id)
    let e00 = 0.5 * (dot(f0, f0) - 1.0)
    let e01 = 0.5 * dot(f0, f1)
    let e11 = 0.5 * (dot(f1, f1) - 1.0)

    let trE = e00 + e11
    let trE2 = e00 * e00 + 2.0 * e01 * e01 + e11 * e11
    totalEnergy += t.restArea * (0.5 * lambdaMem * trE * trE + muMem * trE2)

    # Second Piola-Kirchhoff stress S
    let s00 = lambdaMem * trE + 2.0 * muMem * e00
    let s01 = 2.0 * muMem * e01
    let s11 = lambdaMem * trE + 2.0 * muMem * e11

    # First Piola-Kirchhoff stress P = F * S
    let p0 = f0 * s00 + f1 * s01
    let p1 = f0 * s01 + f1 * s11

    # Nodal force matrix H = -Area * P * Dm^-T
    let area = t.restArea
    let g1 = (p0 * t.dmInv00 + p1 * t.dmInv01) * (-area)
    let g2 = (p0 * t.dmInv10 + p1 * t.dmInv11) * (-area)
    let g0 = (g1 + g2) * (-1.0)

    mesh.force[t.v0] = mesh.force[t.v0] + g0
    mesh.force[t.v1] = mesh.force[t.v1] + g1
    mesh.force[t.v2] = mesh.force[t.v2] + g2

  totalEnergy
