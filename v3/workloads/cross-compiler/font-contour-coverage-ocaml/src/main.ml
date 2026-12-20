(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let vertices_x = Array.make 20 0
let vertices_y = Array.make 20 0
let crossings = Array.make 20 0
let coverage = Array.make 64 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let glyph = ref (0) in
    while (!glyph < 48) do
      let vertex = ref (0) in
      while (!vertex < 20) do
        let x = ref ((18 + (((!vertex * 37) + (!glyph * 17)) mod 29))) in
        let y = ref ((8 + (((!vertex * 73) + (!glyph * 23)) mod 112))) in
        if ((!vertex mod 10) >= 5) then begin
          x := (102 - !x);
        end;
        vertices_x.(!vertex) <- !x;
        vertices_y.(!vertex) <- !y;
        vertex := (!vertex + 1);
      done;
      let row = ref (0) in
      while (!row < 64) do
        let col = ref (0) in
        while (!col < 64) do
          coverage.(!col) <- 0;
          col := (!col + 1);
        done;
        let subpixel = ref (0) in
        while (!subpixel < 2) do
          let position = ref (((2 * !row) + !subpixel)) in
          let n = ref (0) in
          vertex := 0;
          while (!vertex < 20) do
            let next_vertex = ref ((!vertex + 1)) in
            if ((!vertex mod 10) = 9) then begin
              next_vertex := (!vertex - 9);
            end;
            let low = ref (!vertex) in
            let high = ref (!next_vertex) in
            if (vertices_y.(!low) > vertices_y.(!high)) then begin
              low := !next_vertex;
              high := !vertex;
            end;
            let y_low = ref (vertices_y.(!low)) in
            let y_high = ref (vertices_y.(!high)) in
            if ((!position >= !y_low) && (!position < !y_high)) then begin
              let x_low = ref (vertices_x.(!low)) in
              let x_high = ref (vertices_x.(!high)) in
              let dy = ref ((!y_high - !y_low)) in
              let numerator = ref (((!x_low * (!y_high - !position)) + (!x_high * (!position - !y_low)))) in
              let crossing = ref ((!numerator / !dy)) in
              let slot = ref (!n) in
              let moving = ref (1) in
              while ((!slot > 0) && (!moving > 0)) do
                if (crossings.((!slot - 1)) > !crossing) then begin
                  crossings.(!slot) <- crossings.((!slot - 1));
                  slot := (!slot - 1);
                end else begin
                  moving := 0;
                end;
              done;
              crossings.(!slot) <- !crossing;
              n := (!n + 1);
            end;
            vertex := (!vertex + 1);
          done;
          let pair_index = ref (0) in
          while ((!pair_index + 1) < !n) do
            let px = ref (crossings.(!pair_index)) in
            let stop = ref (crossings.((!pair_index + 1))) in
            while (!px < !stop) do
              col := (!px / 2);
              coverage.(!col) <- (coverage.(!col) + 1);
              px := (!px + 1);
            done;
            pair_index := (!pair_index + 2);
          done;
          subpixel := (!subpixel + 1);
        done;
        col := 0;
        while (!col < 64) do
          digest := (mix (!digest) (coverage.(!col)));
          col := (!col + 1);
        done;
        row := (!row + 1);
      done;
      glyph := (!glyph + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
