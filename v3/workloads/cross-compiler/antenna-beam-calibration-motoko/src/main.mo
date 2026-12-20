import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Solves twenty diagonally dominant calibration systems with fixed-point Gauss-Seidel sweeps and residual checks.
let estimate = Prim.Array_init<Int32>(288, 0);
let target_signal = Prim.Array_init<Int32>(288, 0);
let diagonal = Prim.Array_init<Int32>(288, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var sweep_group : Int32 = 0;
  while (sweep_group < 20) {
    var cell : Int32 = 0;
    while (cell < 288) {
      target_signal[toIndex(cell)] := 900 + (cell * 193 + (cell / 19) * 37 + sweep_group * 79) % 2800;
      diagonal[toIndex(cell)] := 15 + (cell * 11 + sweep_group) % 8;
      estimate[toIndex(cell)] := 0;
      cell := cell + 1;
    };
    var pass_id : Int32 = 0;
    while (pass_id < 40) {
      cell := 0;
      while (cell < 288) {
        var residual : Int32 = 32 * target_signal[toIndex(cell)];
        if (cell % 24 > 0) {
          residual := residual + 2 * estimate[toIndex(cell - 1)];
        };
        if (cell % 24 < 23) {
          residual := residual + estimate[toIndex(cell + 1)];
        };
        if (cell >= 24) {
          residual := residual + 3 * estimate[toIndex(cell - 24)];
        };
        if (cell < 264) {
          residual := residual + 2 * estimate[toIndex(cell + 24)];
        };
        var coefficient : Int32 = diagonal[toIndex(cell)];
        estimate[toIndex(cell)] := residual / coefficient;
        cell := cell + 1;
      };
      pass_id := pass_id + 1;
    };
    cell := 0;
    while (cell < 288) {
      var residual : Int32 = 32 * target_signal[toIndex(cell)];
      if (cell % 24 > 0) {
        residual := residual + 2 * estimate[toIndex(cell - 1)];
      };
      if (cell % 24 < 23) {
        residual := residual + estimate[toIndex(cell + 1)];
      };
      if (cell >= 24) {
        residual := residual + 3 * estimate[toIndex(cell - 24)];
      };
      if (cell < 264) {
        residual := residual + 2 * estimate[toIndex(cell + 24)];
      };
      digest := mix(digest, estimate[toIndex(cell)]);
      digest := mix(digest, residual - diagonal[toIndex(cell)] * estimate[toIndex(cell)] + 256);
      cell := cell + 1;
    };
    sweep_group := sweep_group + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
