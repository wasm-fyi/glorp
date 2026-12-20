(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let original = Array.make 4096 0
let residuals = Array.make 4096 0
let restored = Array.make 4096 0
let modes = Array.make 64 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let image_predictor mode a b c =
  try
    let value = ref (0) in
    if (mode = 1) then begin
      value := a;
    end else if (mode = 2) then begin
      value := b;
    end else if (mode = 3) then begin
      value := ((a + b) / 2);
    end else if (mode = 4) then begin
      let guess = ref (((a + b) - c)) in
      let da = ref ((!guess - a)) in
      let db = ref ((!guess - b)) in
      let dc = ref ((!guess - c)) in
      if (!da < 0) then begin
        da := (0 - !da);
      end;
      if (!db < 0) then begin
        db := (0 - !db);
      end;
      if (!dc < 0) then begin
        dc := (0 - !dc);
      end;
      value := c;
      if ((!da <= !db) && (!da <= !dc)) then begin
        value := a;
      end else if (!db <= !dc) then begin
        value := b;
      end;
    end;
    raise (Result (!value));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let frame = ref (0) in
    while (!frame < 24) do
      let pixel = ref (0) in
      while (!pixel < 4096) do
        let x = ref ((!pixel mod 64)) in
        let y = ref ((!pixel / 64)) in
        let pattern = ref ((((((!x * 31) + (!y * 43)) + (((!x / 9) * (!y / 7)) * 71)) + (!frame * 41)) mod 256)) in
        if (((((!x / 16) + (!y / 17)) + !frame) mod 3) = 0) then begin
          pattern := ((((!x * 13) + (!y * 7)) + (!frame * 17)) mod 256);
        end;
        original.(!pixel) <- !pattern;
        pixel := (!pixel + 1);
      done;
      let row = ref (0) in
      while (!row < 64) do
        let mode = ref (0) in
        let chosen = ref (0) in
        let winning = ref (100000) in
        while (!mode < 5) do
          let col = ref (0) in
          let cost = ref (0) in
          while (!col < 64) do
            pixel := ((!row * 64) + !col);
            let a = ref (0) in
            let b = ref (0) in
            let c = ref (0) in
            if (!col > 0) then begin
              a := original.((!pixel - 1));
            end;
            if (!row > 0) then begin
              b := original.((!pixel - 64));
              if (!col > 0) then begin
                c := original.((!pixel - 65));
              end;
            end;
            let prediction = ref ((image_predictor (!mode) (!a) (!b) (!c))) in
            let error_value = ref ((((original.(!pixel) - !prediction) + 256) mod 256)) in
            if (!error_value > 127) then begin
              error_value := (256 - !error_value);
            end;
            cost := (!cost + !error_value);
            col := (!col + 1);
          done;
          if (!cost < !winning) then begin
            winning := !cost;
            chosen := !mode;
          end;
          mode := (!mode + 1);
        done;
        modes.(!row) <- !chosen;
        digest := (mix (!digest) (!chosen));
        let col = ref (0) in
        while (!col < 64) do
          pixel := ((!row * 64) + !col);
          let a = ref (0) in
          let b = ref (0) in
          let c = ref (0) in
          if (!col > 0) then begin
            a := original.((!pixel - 1));
          end;
          if (!row > 0) then begin
            b := original.((!pixel - 64));
            if (!col > 0) then begin
              c := original.((!pixel - 65));
            end;
          end;
          let prediction = ref ((image_predictor (!chosen) (!a) (!b) (!c))) in
          residuals.(!pixel) <- (((original.(!pixel) - !prediction) + 256) mod 256);
          col := (!col + 1);
        done;
        row := (!row + 1);
      done;
      pixel := 0;
      while (!pixel < 4096) do
        let a = ref (0) in
        let b = ref (0) in
        let c = ref (0) in
        if ((!pixel mod 64) > 0) then begin
          a := restored.((!pixel - 1));
        end;
        if (!pixel >= 64) then begin
          b := restored.((!pixel - 64));
          if ((!pixel mod 64) > 0) then begin
            c := restored.((!pixel - 65));
          end;
        end;
        let mode = ref (modes.((!pixel / 64))) in
        let prediction = ref ((image_predictor (!mode) (!a) (!b) (!c))) in
        restored.(!pixel) <- ((residuals.(!pixel) + !prediction) mod 256);
        digest := (mix (!digest) (restored.(!pixel)));
        pixel := (!pixel + 1);
      done;
      frame := (!frame + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
