import std/math
import shell_mesh

proc accumulateBendingForces*(
  mesh: ShellMesh,
  kBend: float64
): float64 =
  ## Discrete Kirchhoff-Love triangle-flap hinge bending (Grinspun et al. / Bridson et al.)
  ## using dihedral angle theta and exact 4-vertex stencil gradients.
  var totalEnergy = 0.0
  for i in 0 ..< int(mesh.nHinges):
    let h = mesh.hinges[i]
    let x0 = mesh.pos[h.e0]
    let x1 = mesh.pos[h.e1]
    let x2 = mesh.pos[h.opp0]
    let x3 = mesh.pos[h.opp1]

    let e = x1 - x0
    let eLen = norm(e)
    if eLen < 1.0e-12: continue

    let n1 = cross(x1 - x0, x2 - x0)
    let n2 = cross(x3 - x0, x1 - x0)
    let n1Len2 = norm2(n1)
    let n2Len2 = norm2(n2)
    if n1Len2 < 1.0e-16 or n2Len2 < 1.0e-16: continue

    let n1Len = sqrt(n1Len2)
    let n2Len = sqrt(n2Len2)
    let u1 = n1 * (1.0 / n1Len)
    let u2 = n2 * (1.0 / n2Len)
    let eHat = e * (1.0 / eLen)

    let cosT = clamp(dot(u1, u2), -1.0, 1.0)
    let sinT = dot(eHat, cross(u1, u2))
    let theta = arctan2(sinT, cosT)

    var dTheta = theta - h.restTheta
    while dTheta > PI: dTheta -= 2.0 * PI
    while dTheta < -PI: dTheta += 2.0 * PI

    let stiff = kBend * h.restBendingFactor
    totalEnergy += 0.5 * stiff * dTheta * dTheta

    # Exact dihedral angle gradients wrt x0, x1, x2, x3 (Bridson et al. 2003):
    # grad_x2 theta = (|e| / |n1|^2) * n1
    # grad_x3 theta = (|e| / |n2|^2) * n2
    let invN1_2 = 1.0 / n1Len2
    let invN2_2 = 1.0 / n2Len2
    let dThDx2 = n1 * (eLen * invN1_2)
    let dThDx3 = n2 * (eLen * invN2_2)

    let a20 = dot(x2 - x0, e) / (eLen * eLen)
    let a21 = dot(x1 - x2, e) / (eLen * eLen)
    let a30 = dot(x3 - x0, e) / (eLen * eLen)
    let a31 = dot(x1 - x3, e) / (eLen * eLen)

    let dThDx0 = dThDx2 * (-a21) + dThDx3 * (-a31)
    let dThDx1 = dThDx2 * (-a20) + dThDx3 * (-a30)

    let torque = -stiff * dTheta
    mesh.force[h.e0] = mesh.force[h.e0] + dThDx0 * torque
    mesh.force[h.e1] = mesh.force[h.e1] + dThDx1 * torque
    mesh.force[h.opp0] = mesh.force[h.opp0] + dThDx2 * torque
    mesh.force[h.opp1] = mesh.force[h.opp1] + dThDx3 * torque

  totalEnergy
