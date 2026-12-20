package main

const NumBodies = 18

const (
	JointRevX = 0
	JointRevY = 1
	JointRevZ = 2
	JointPrisZ = 3
)

type Body struct {
	Parent    int
	JointType int
	TreeXform PluckerXform
	Ibody     SpatialMat
	S         SpatialVec
}

type RigidBodyTree struct {
	Bodies [NumBodies]Body
}

func setBody(b *Body, parent, jtype int, offset Vec3, mass float64, com Vec3, diagI Vec3) {
	b.Parent = parent
	b.JointType = jtype
	m3SetIdentity(&b.TreeXform.E)
	b.TreeXform.R = offset
	for k := 0; k < 6; k++ {
		b.S[k] = 0.0
	}
	switch jtype {
	case JointRevX:
		b.S[0] = 1.0
	case JointRevY:
		b.S[1] = 1.0
	case JointRevZ:
		b.S[2] = 1.0
	case JointPrisZ:
		b.S[5] = 1.0
	}
	icom := Mat3{
		diagI[0], 0, 0,
		0, diagI[1], 0,
		0, 0, diagI[2],
	}
	buildSpatialInertia(mass, com, &icom, &b.Ibody)
}

func initWholeBodyHumanoidTree(tree *RigidBodyTree) {
	// Trunk & Head (0..2)
	setBody(&tree.Bodies[0], -1, JointRevZ, Vec3{0, 0, 0.90}, 12.5, Vec3{0, 0, 0.05}, Vec3{0.22, 0.24, 0.18})
	setBody(&tree.Bodies[1], 0, JointRevY, Vec3{0, 0, 0.28}, 16.0, Vec3{0, 0, 0.18}, Vec3{0.34, 0.29, 0.21})
	setBody(&tree.Bodies[2], 1, JointRevZ, Vec3{0, 0, 0.42}, 4.2, Vec3{0, 0, 0.10}, Vec3{0.032, 0.034, 0.024})

	// Left Arm (3..6) branched from Upper Torso (1)
	setBody(&tree.Bodies[3], 1, JointRevY, Vec3{0, 0.22, 0.34}, 2.4, Vec3{0, 0.04, -0.08}, Vec3{0.018, 0.018, 0.008})
	setBody(&tree.Bodies[4], 3, JointRevX, Vec3{0, 0.05, -0.14}, 1.9, Vec3{0, 0, -0.11}, Vec3{0.014, 0.014, 0.005})
	setBody(&tree.Bodies[5], 4, JointRevY, Vec3{0, 0, -0.26}, 1.5, Vec3{0, 0, -0.10}, Vec3{0.010, 0.010, 0.004})
	setBody(&tree.Bodies[6], 5, JointRevZ, Vec3{0, 0, -0.22}, 0.85, Vec3{0, 0, -0.04}, Vec3{0.003, 0.003, 0.002})

	// Right Arm (7..10) branched from Upper Torso (1)
	setBody(&tree.Bodies[7], 1, JointRevY, Vec3{0, -0.22, 0.34}, 2.4, Vec3{0, -0.04, -0.08}, Vec3{0.018, 0.018, 0.008})
	setBody(&tree.Bodies[8], 7, JointRevX, Vec3{0, -0.05, -0.14}, 1.9, Vec3{0, 0, -0.11}, Vec3{0.014, 0.014, 0.005})
	setBody(&tree.Bodies[9], 8, JointRevY, Vec3{0, 0, -0.26}, 1.5, Vec3{0, 0, -0.10}, Vec3{0.010, 0.010, 0.004})
	setBody(&tree.Bodies[10], 9, JointRevZ, Vec3{0, 0, -0.22}, 0.85, Vec3{0, 0, -0.04}, Vec3{0.003, 0.003, 0.002})

	// Left Leg (11..14) branched from Pelvis (0), including prismatic shock damper (14)
	setBody(&tree.Bodies[11], 0, JointRevY, Vec3{0, 0.12, -0.06}, 6.2, Vec3{0, 0, -0.18}, Vec3{0.085, 0.085, 0.025})
	setBody(&tree.Bodies[12], 11, JointRevX, Vec3{0, 0, -0.04}, 3.8, Vec3{0, 0, -0.16}, Vec3{0.055, 0.055, 0.018})
	setBody(&tree.Bodies[13], 12, JointRevY, Vec3{0, 0, -0.38}, 3.1, Vec3{0, 0, -0.17}, Vec3{0.042, 0.042, 0.012})
	setBody(&tree.Bodies[14], 13, JointPrisZ, Vec3{0, 0, -0.36}, 1.4, Vec3{0.03, 0, -0.03}, Vec3{0.009, 0.012, 0.006})

	// Right Leg (15..17) branched from Pelvis (0)
	setBody(&tree.Bodies[15], 0, JointRevY, Vec3{0, -0.12, -0.06}, 6.2, Vec3{0, 0, -0.18}, Vec3{0.085, 0.085, 0.025})
	setBody(&tree.Bodies[16], 15, JointRevY, Vec3{0, 0, -0.42}, 3.1, Vec3{0, 0, -0.17}, Vec3{0.042, 0.042, 0.012})
	setBody(&tree.Bodies[17], 16, JointRevY, Vec3{0, 0, -0.36}, 1.4, Vec3{0.03, 0, -0.03}, Vec3{0.009, 0.012, 0.006})
}

func computeJointTransform(b *Body, q float64, out *PluckerXform) {
	var eJ Mat3
	rJ := b.TreeXform.R
	switch b.JointType {
	case JointRevX:
		m3RotX(q, &eJ)
	case JointRevY:
		m3RotY(q, &eJ)
	case JointRevZ:
		m3RotZ(q, &eJ)
	case JointPrisZ:
		m3SetIdentity(&eJ)
		zParent := m3TmulVec(&b.TreeXform.E, Vec3{0, 0, q})
		rJ = Vec3{rJ[0] + zParent[0], rJ[1] + zParent[1], rJ[2] + zParent[2]}
	default:
		m3SetIdentity(&eJ)
	}
	m3Mul(&eJ, &b.TreeXform.E, &out.E)
	out.R = rJ
}
