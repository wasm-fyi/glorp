(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let x_points = Array.make 12 0
let y_points = Array.make 12 0
let next_x = Array.make 12 0
let next_y = Array.make 12 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let tile = ref (0) in
    while (!tile < 28) do
      let triangle = ref (0) in
      while (!triangle < 576) do
        let i = ref (0) in
        while (!i < 3) do
          x_points.(!i) <- (((((!triangle * 173) + (((!triangle / 17) * !i) * 31)) + (!tile * 13)) + (!i * 137)) mod 384);
          y_points.(!i) <- (((((!triangle * 131) + (((!triangle / 19) * !i) * 17)) + (!tile * 43)) + (!i * 163)) mod 384);
          i := (!i + 1);
        done;
        let count = ref (3) in
        let boundary = ref (0) in
        while ((!boundary < 4) && (!count > 0)) do
          let clips = ref (0) in
          let axis = ref ((!boundary mod 2)) in
          let cutoff = ref (64) in
          let direction = ref (1) in
          if (!boundary > 1) then begin
            cutoff := 320;
            direction := (-(1));
          end;
          i := 0;
          while (!i < !count) do
            let prior = ref ((((!i + !count) - 1) mod !count)) in
            let a = ref (x_points.(!prior)) in
            let b = ref (x_points.(!i)) in
            let av = ref (y_points.(!prior)) in
            let bv = ref (y_points.(!i)) in
            if (!axis = 1) then begin
              a := y_points.(!prior);
              b := y_points.(!i);
              av := x_points.(!prior);
              bv := x_points.(!i);
            end;
            let low = ref (((!a - !cutoff) * !direction)) in
            let high = ref (((!b - !cutoff) * !direction)) in
            if (((!low < 0) && (!high >= 0)) || ((!low >= 0) && (!high < 0))) then begin
              let other = ref ((!av + (((!bv - !av) * (!cutoff - !a)) / (!b - !a)))) in
              if (!axis = 0) then begin
                next_x.(!clips) <- !cutoff;
                next_y.(!clips) <- !other;
              end else begin
                next_x.(!clips) <- !other;
                next_y.(!clips) <- !cutoff;
              end;
              clips := (!clips + 1);
            end;
            if (!high >= 0) then begin
              next_x.(!clips) <- x_points.(!i);
              next_y.(!clips) <- y_points.(!i);
              clips := (!clips + 1);
            end;
            i := (!i + 1);
          done;
          i := 0;
          while (!i < !clips) do
            x_points.(!i) <- next_x.(!i);
            y_points.(!i) <- next_y.(!i);
            i := (!i + 1);
          done;
          count := !clips;
          boundary := (!boundary + 1);
        done;
        let signed_area = ref (0) in
        i := 0;
        while (!i < !count) do
          let next_point = ref (((!i + 1) mod !count)) in
          signed_area := ((!signed_area + (x_points.(!i) * y_points.(!next_point))) - (x_points.(!next_point) * y_points.(!i)));
          i := (!i + 1);
        done;
        if (!signed_area < 0) then begin
          signed_area := (0 - !signed_area);
        end;
        digest := (mix (!digest) (!count));
        digest := (mix (!digest) (!signed_area));
        triangle := (!triangle + 1);
      done;
      tile := (!tile + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
