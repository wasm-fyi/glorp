(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let timestamps = Array.make 192 0
let positions = Array.make 192 0
let tangent = Array.make 192 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let shaft = ref (0) in
    while (!shaft < 36) do
      let tick = ref (0) in
      let value = ref (2048) in
      let point = ref (0) in
      while (!point < 192) do
        tick := ((!tick + 4) + ((((!point * 41) + (!shaft * 29)) + ((!point / 17) * 11)) mod 17));
        let speed = ref ((((((!point * 17) + (!shaft * 31)) + ((!point / 23) * 7)) mod 71) - 30)) in
        value := (!value + !speed);
        timestamps.(!point) <- !tick;
        positions.(!point) <- !value;
        tangent.(!point) <- 0;
        point := (!point + 1);
      done;
      point := 1;
      while (!point < 191) do
        let left = ref ((positions.(!point) - positions.((!point - 1)))) in
        let right = ref ((positions.((!point + 1)) - positions.(!point))) in
        if ((!left * !right) > 0) then begin
          let dtl = ref ((timestamps.(!point) - timestamps.((!point - 1)))) in
          let dtr = ref ((timestamps.((!point + 1)) - timestamps.(!point))) in
          tangent.(!point) <- (((!left + !right) * 64) / (!dtl + !dtr));
          let low = ref (((!left * 64) / !dtl)) in
          let high = ref (((!right * 64) / !dtr)) in
          if (!low < 0) then begin
            low := (0 - !low);
          end;
          if (!high < 0) then begin
            high := (0 - !high);
          end;
          if (!high < !low) then begin
            low := !high;
          end;
          if (tangent.(!point) > (2 * !low)) then begin
            tangent.(!point) <- (2 * !low);
          end;
          if (tangent.(!point) < (0 - (2 * !low))) then begin
            tangent.(!point) <- (0 - (2 * !low));
          end;
        end;
        point := (!point + 1);
      done;
      let span = ref (0) in
      let filtered = ref (positions.(0)) in
      let previous = ref (positions.(0)) in
      let last_slope = ref (0) in
      tick := timestamps.(0);
      while (!tick < timestamps.(191)) do
        while (timestamps.((!span + 1)) <= !tick) do
          span := (!span + 1);
        done;
        let interval = ref ((timestamps.((!span + 1)) - timestamps.(!span))) in
        let offset = ref ((((!tick - timestamps.(!span)) * 64) / !interval)) in
        let t2 = ref (((!offset * !offset) / 64)) in
        let t3 = ref (((!t2 * !offset) / 64)) in
        let a = ref ((((2 * !t3) - (3 * !t2)) + 64)) in
        let b = ref (((!t3 - (2 * !t2)) + !offset)) in
        let c = ref (((3 * !t2) - (2 * !t3))) in
        let d = ref ((!t3 - !t2)) in
        let left_slope = ref (((tangent.(!span) * !interval) / 64)) in
        let right_slope = ref (((tangent.((!span + 1)) * !interval) / 64)) in
        value := (((((!a * positions.(!span)) + (!b * !left_slope)) + (!c * positions.((!span + 1)))) + (!d * !right_slope)) / 64);
        filtered := (((3 * !filtered) + !value) / 4);
        let slope = ref ((!filtered - !previous)) in
        let acceleration = ref ((!slope - !last_slope)) in
        digest := (mix (!digest) (((8192 + (!filtered * 2)) + !acceleration)));
        previous := !filtered;
        last_slope := !slope;
        tick := (!tick + 3);
      done;
      shaft := (!shaft + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
