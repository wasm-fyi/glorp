package main

// Fill molecular benchmark suite (coordinates in atomic units / Bohr) into static array.
func fillMolecules(mols *[6]Molecule) {

	// 1. Water (H2O) - classic Szabo & Ostlund STO-3G test (7 basis functions, 10 electrons)
	mols[0] = Molecule{
		NAtoms: 3,
		NElec:  10,
		Atoms: [MaxAtoms]Atom{
			{Z: 8, Pos: Vec3{0.0, 0.0, 0.0}},
			{Z: 1, Pos: Vec3{0.0, 1.43233673, -1.10866041}},
			{Z: 1, Pos: Vec3{0.0, -1.43233673, -1.10866041}},
		},
	}

	// 2. Hydrogen fluoride (HF) (6 basis functions, 10 electrons)
	mols[1] = Molecule{
		NAtoms: 2,
		NElec:  10,
		Atoms: [MaxAtoms]Atom{
			{Z: 9, Pos: Vec3{0.0, 0.0, 0.0}},
			{Z: 1, Pos: Vec3{0.0, 0.0, 1.7328}},
		},
	}

	// 3. Ammonia (NH3) (8 basis functions, 10 electrons)
	mols[2] = Molecule{
		NAtoms: 4,
		NElec:  10,
		Atoms: [MaxAtoms]Atom{
			{Z: 7, Pos: Vec3{0.0, 0.0, 0.219}},
			{Z: 1, Pos: Vec3{0.0, 1.772, -0.511}},
			{Z: 1, Pos: Vec3{1.5346, -0.886, -0.511}},
			{Z: 1, Pos: Vec3{-1.5346, -0.886, -0.511}},
		},
	}

	// 4. Methane (CH4) tetrahedral (9 basis functions, 10 electrons)
	const ch = 1.1888
	mols[3] = Molecule{
		NAtoms: 5,
		NElec:  10,
		Atoms: [MaxAtoms]Atom{
			{Z: 6, Pos: Vec3{0.0, 0.0, 0.0}},
			{Z: 1, Pos: Vec3{ch, ch, ch}},
			{Z: 1, Pos: Vec3{ch, -ch, -ch}},
			{Z: 1, Pos: Vec3{-ch, ch, -ch}},
			{Z: 1, Pos: Vec3{-ch, -ch, ch}},
		},
	}

	// 5. Carbon monoxide (CO) (10 basis functions, 14 electrons)
	mols[4] = Molecule{
		NAtoms: 2,
		NElec:  14,
		Atoms: [MaxAtoms]Atom{
			{Z: 6, Pos: Vec3{0.0, 0.0, 0.0}},
			{Z: 8, Pos: Vec3{0.0, 0.0, 2.132}},
		},
	}

	// 6. Ethylene (C2H4) (14 basis functions, 16 electrons)
	mols[5] = Molecule{
		NAtoms: 6,
		NElec:  16,
		Atoms: [MaxAtoms]Atom{
			{Z: 6, Pos: Vec3{0.0, 0.0, -1.265}},
			{Z: 6, Pos: Vec3{0.0, 0.0, 1.265}},
			{Z: 1, Pos: Vec3{0.0, 1.745, -2.338}},
			{Z: 1, Pos: Vec3{0.0, -1.745, -2.338}},
			{Z: 1, Pos: Vec3{0.0, 1.745, 2.338}},
			{Z: 1, Pos: Vec3{0.0, -1.745, 2.338}},
		},
	}
}
