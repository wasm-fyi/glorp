(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let arm_sine angle =
  try
    let q = ref (((angle + 72) mod 24)) in
    let sign = ref (1) in
    if (!q >= 12) then begin
      q := (!q - 12);
      sign := (-(1));
    end;
    if (!q > 6) then begin
      q := (12 - !q);
    end;
    let y = ref (0) in
    if (!q = 1) then begin
      y := 265;
    end else if (!q = 2) then begin
      y := 512;
    end else if (!q = 3) then begin
      y := 724;
    end else if (!q = 4) then begin
      y := 887;
    end else if (!q = 5) then begin
      y := 989;
    end else if (!q = 6) then begin
      y := 1024;
    end;
    raise (Result ((!sign * !y)));
    0
  with Result n -> n

let arm_error first second last x y =
  try
    let a1 = ref (first) in
    let a2 = ref ((first + second)) in
    let a3 = ref (((first + second) + last)) in
    let dx = ref (((((((arm_sine ((!a1 + 6))) * 83) + ((arm_sine ((!a2 + 6))) * 61)) + ((arm_sine ((!a3 + 6))) * 43)) / 1024) - x)) in
    let dy = ref (((((((arm_sine (!a1)) * 83) + ((arm_sine (!a2)) * 61)) + ((arm_sine (!a3)) * 43)) / 1024) - y)) in
    raise (Result (((!dx * !dx) + (!dy * !dy))));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let cell = ref (0) in
    while (!cell < 34) do
      let a = ref (0) in
      let b = ref (0) in
      let c = ref (0) in
      let waypoint = ref (0) in
      while (!waypoint < 160) do
        let x = ref ((((((!waypoint * 71) + ((!waypoint / 17) * 19)) + (!cell * 83)) mod 273) - 136)) in
        let y = ref ((((((!waypoint * 119) + ((!waypoint / 11) * 31)) + (!cell * 53)) mod 273) - 136)) in
        let error_value = ref ((arm_error (!a) (!b) (!c) (!x) (!y))) in
        let trial = ref (0) in
        while (!trial < 9) do
          let candidate = ref (0) in
          let winner = ref (0) in
          let best = ref (!error_value) in
          while (!candidate < 6) do
            let direction = ref (1) in
            if ((!candidate mod 2) = 0) then begin
              direction := (-(1));
            end;
            let aa = ref (!a) in
            let bb = ref (!b) in
            let cc = ref (!c) in
            if (!candidate < 2) then begin
              aa := (!a + !direction);
            end else if (!candidate < 4) then begin
              bb := (!b + !direction);
            end else begin
              cc := (!c + !direction);
            end;
            let score = ref (((arm_error (!aa) (!bb) (!cc) (!x) (!y)) + 1)) in
            if (!score < !best) then begin
              best := !score;
              winner := (!candidate + 1);
            end;
            candidate := (!candidate + 1);
          done;
          if (!winner > 0) then begin
            let adjustment = ref (1) in
            if ((!winner mod 2) = 1) then begin
              adjustment := (-(1));
            end;
            if (!winner <= 2) then begin
              a := (((!a + 24) + !adjustment) mod 24);
            end else if (!winner <= 4) then begin
              b := (((!b + 24) + !adjustment) mod 24);
            end else begin
              c := (((!c + 24) + !adjustment) mod 24);
            end;
            error_value := (!best - 1);
          end else begin
            trial := 9;
          end;
          trial := (!trial + 1);
        done;
        digest := (mix (!digest) ((((!a * 576) + (!b * 24)) + !c)));
        digest := (mix (!digest) (!error_value));
        waypoint := (!waypoint + 1);
      done;
      cell := (!cell + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
