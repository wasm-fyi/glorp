(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let pixels = Array.make 4096 0
let weights = Array.make 512 0
let group_lo = Array.make 16 0
let group_hi = Array.make 16 0
let palette = Array.make 16 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let frame = ref (0) in
    while (!frame < 28) do
      let index = ref (0) in
      while (!index < 512) do
        weights.(!index) <- 0;
        index := (!index + 1);
      done;
      index := 0;
      while (!index < 4096) do
        let x = ref ((!index mod 64)) in
        let y = ref ((!index / 64)) in
        let r = ref ((((((!x / 9) + (!y / 15)) + (!frame * 31)) + (!index mod 5)) mod 8)) in
        let g = ref ((((((!y / 6) + (!x / 11)) + (!frame * 17)) + (!index mod 7)) mod 8)) in
        let b = ref ((((((!x / 11) + (!y / 13)) + (!frame * 13)) + (!index mod 3)) mod 8)) in
        let packed = ref ((((!r * 64) + (!g * 8)) + !b)) in
        pixels.(!index) <- !packed;
        weights.(!packed) <- (weights.(!packed) + 1);
        index := (!index + 1);
      done;
      group_lo.(0) <- 0;
      group_hi.(0) <- 511;
      let groups = ref (1) in
      while (!groups < 16) do
        let selected = ref (0) in
        let best = ref (0) in
        let group_id = ref (0) in
        while (!group_id < !groups) do
          let lo = ref (group_lo.(!group_id)) in
          let hi = ref (group_hi.(!group_id)) in
          let count = ref (0) in
          let color = ref (!lo) in
          while (!color <= !hi) do
            count := (!count + weights.(!color));
            color := (!color + 1);
          done;
          let cost = ref ((!count * (!hi - !lo))) in
          if (!cost > !best) then begin
            best := !cost;
            selected := !group_id;
          end;
          group_id := (!group_id + 1);
        done;
        let lo = ref (group_lo.(!selected)) in
        let hi = ref (group_hi.(!selected)) in
        let count = ref (0) in
        let color = ref (!lo) in
        while (!color <= !hi) do
          count := (!count + weights.(!color));
          color := (!color + 1);
        done;
        color := !lo;
        let left_count = ref (weights.(!color)) in
        while (((2 * !left_count) < !count) && (!color < (!hi - 1))) do
          color := (!color + 1);
          left_count := (!left_count + weights.(!color));
        done;
        group_hi.(!selected) <- !color;
        group_lo.(!groups) <- (!color + 1);
        group_hi.(!groups) <- !hi;
        groups := (!groups + 1);
      done;
      let group_id = ref (0) in
      while (!group_id < !groups) do
        let color = ref (group_lo.(!group_id)) in
        let count = ref (0) in
        let sr = ref (0) in
        let sg = ref (0) in
        let sb = ref (0) in
        while (!color <= group_hi.(!group_id)) do
          let weight = ref (weights.(!color)) in
          count := (!count + !weight);
          sr := (!sr + (!weight * (!color / 64)));
          sg := (!sg + (!weight * ((!color / 8) mod 8)));
          sb := (!sb + (!weight * (!color mod 8)));
          color := (!color + 1);
        done;
        palette.(!group_id) <- 0;
        if (!count > 0) then begin
          palette.(!group_id) <- ((((!sr / !count) * 64) + ((!sg / !count) * 8)) + (!sb / !count));
        end;
        digest := (mix (!digest) (palette.(!group_id)));
        group_id := (!group_id + 1);
      done;
      index := 0;
      while (!index < 4096) do
        let color = ref (pixels.(!index)) in
        let r = ref ((!color / 64)) in
        let g = ref (((!color / 8) mod 8)) in
        let b = ref ((!color mod 8)) in
        let distance = ref (1000) in
        let nearest = ref (0) in
        group_id := 0;
        while (!group_id < !groups) do
          color := palette.(!group_id);
          let dr = ref ((!r - (!color / 64))) in
          let dg = ref ((!g - ((!color / 8) mod 8))) in
          let db = ref ((!b - (!color mod 8))) in
          let error_value = ref (((((!dr * !dr) * 2) + ((!dg * !dg) * 3)) + (!db * !db))) in
          if (!error_value < !distance) then begin
            distance := !error_value;
            nearest := !group_id;
          end;
          group_id := (!group_id + 1);
        done;
        digest := (mix (!digest) (!nearest));
        index := (!index + 1);
      done;
      frame := (!frame + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
