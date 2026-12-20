(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let occupancy = Array.make 3072 0
let weight_map = Array.make 3072 0
let feature_x = Array.make 176 0
let feature_y = Array.make 176 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let map_tile = ref (0) in
    while (!map_tile < 18) do
      let pos = ref (0) in
      while (!pos < 3072) do
        occupancy.(!pos) <- 0;
        let col = ref ((!pos mod 64)) in
        let row = ref ((!pos / 64)) in
        weight_map.(!pos) <- (((((!col * 17) + (!row * 29)) + (!map_tile * 47)) + (((!col / 7) * (!row / 5)) * 13)) mod 11);
        pos := (!pos + 1);
      done;
      let feature = ref (0) in
      while (!feature < 176) do
        let x = ref (((((!feature * 73) + (((!feature / 13) * !map_tile) * 17)) + (!map_tile * 19)) mod 64)) in
        let y = ref (((((!feature * 31) + (((!feature / 11) * !map_tile) * 17)) + (!map_tile * 73)) mod 48)) in
        if (((!feature + !map_tile) mod 5) < 3) then begin
          x := (21 + (((!feature * 97) + (!map_tile * 17)) mod 24));
          y := (12 + (((!feature * 53) + (!map_tile * 43)) mod 21));
        end;
        feature_x.(!feature) <- !x;
        feature_y.(!feature) <- !y;
        occupancy.(((!y * 64) + !x)) <- (occupancy.(((!y * 64) + !x)) + 1);
        feature := (!feature + 1);
      done;
      feature := 0;
      while (!feature < 176) do
        let width = ref ((4 + (((!feature * 13) + (!map_tile * 17)) mod 18))) in
        let height = ref ((2 + (((!feature * 43) + (!map_tile * 31)) mod 5))) in
        let chosen = ref (8) in
        let best_x = ref (0) in
        let best_y = ref (0) in
        let winning = ref (1000000) in
        let anchor = ref (0) in
        while (!anchor < 8) do
          let left = ref (feature_x.(!feature)) in
          let top = ref (feature_y.(!feature)) in
          if ((!anchor mod 4) = 0) then begin
            left := (!left + 2);
          end else if ((!anchor mod 4) = 1) then begin
            left := ((!left - !width) - 1);
          end else if ((!anchor mod 4) = 2) then begin
            left := (!left - (!width / 2));
          end else begin
            left := (!left - (!width / 3));
          end;
          if (!anchor < 4) then begin
            top := (!top + 1);
          end else begin
            top := ((!top - !height) - 1);
          end;
          if ((!left >= 0) && (!top >= 0) && ((!left + !width) <= 64) && ((!top + !height) <= 48)) then begin
            let score = ref (!anchor) in
            let row = ref (0) in
            while (!row < !height) do
              let col = ref (0) in
              while (!col < !width) do
                pos := ((((!top + !row) * 64) + !left) + !col);
                score := ((!score + weight_map.(!pos)) + (occupancy.(!pos) * 31));
                col := (!col + 1);
              done;
              row := (!row + 1);
            done;
            if (!score < !winning) then begin
              winning := !score;
              chosen := !anchor;
              best_x := !left;
              best_y := !top;
            end;
          end;
          anchor := (!anchor + 1);
        done;
        digest := (mix (!digest) (!chosen));
        if (!chosen < 8) then begin
          let row = ref (0) in
          while (!row < !height) do
            let col = ref (0) in
            while (!col < !width) do
              pos := ((((!best_y + !row) * 64) + !best_x) + !col);
              occupancy.(!pos) <- (occupancy.(!pos) + 1);
              col := (!col + 1);
            done;
            row := (!row + 1);
          done;
          digest := (mix (!digest) (!winning));
          digest := (mix (!digest) (((!best_y * 64) + !best_x)));
        end;
        feature := (!feature + 1);
      done;
      map_tile := (!map_tile + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
