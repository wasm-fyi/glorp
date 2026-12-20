exception StopLoop
exception NextIteration

let v_x = Array.make 12 0
let v_y = Array.make 12 0
let v_crossing = Array.make 12 0
let v_raster = Array.make 4608 0

let rec p_blend argument_asset argument_layer =
  let v_asset = ref argument_asset in
  let v_layer = ref argument_layer in
  let v_cx = ref ((38 + (((!v_asset * 7) + (!v_layer * 3)) mod 18))) in
  let v_cy = ref ((18 + (((!v_asset * 7) + (!v_layer * 5)) mod 12))) in
  let v_outer = ref ((10 + (((!v_asset * 11) + (!v_layer * 7)) mod 17))) in
  let v_inner = ref ((4 + (((!v_asset * 13) + (!v_layer * 2)) mod 8))) in
  v_x.(0) <- (!v_cx - !v_outer);
  v_y.(0) <- (!v_cy - 2);
  v_x.(1) <- (!v_cx - !v_inner);
  v_y.(1) <- (!v_cy - 4);
  v_x.(2) <- (!v_cx - ((!v_outer * 2) / 3));
  v_y.(2) <- (!v_cy - ((!v_outer * 2) / 3));
  v_x.(3) <- !v_cx;
  v_y.(3) <- (!v_cy - !v_inner);
  v_x.(4) <- (!v_cx + ((!v_outer * 2) / 3));
  v_y.(4) <- (!v_cy - ((!v_outer * 2) / 3));
  v_x.(5) <- (!v_cx + !v_inner);
  v_y.(5) <- (!v_cy - 3);
  v_x.(6) <- (!v_cx + !v_outer);
  v_y.(6) <- !v_cy;
  v_x.(7) <- (!v_cx + !v_inner);
  v_y.(7) <- (!v_cy + 3);
  v_x.(8) <- (!v_cx + ((!v_outer * 2) / 3));
  v_y.(8) <- (!v_cy + ((!v_outer * 2) / 3));
  v_x.(9) <- !v_cx;
  v_y.(9) <- (!v_cy + !v_inner);
  v_x.(10) <- (!v_cx - ((!v_outer * 2) / 3));
  v_y.(10) <- (!v_cy + ((!v_outer * 2) / 3));
  v_x.(11) <- (!v_cx - !v_inner);
  v_y.(11) <- (!v_cy + 4);
  let v_opacity = ref ((47 + (((!v_asset * 5) + (!v_layer * 23)) mod 128))) in
  let v_foreground = ref ((64 + (((!v_asset * 13) + (!v_layer * 31)) mod 192))) in
  (begin
    let v_row = ref (0) in
    while (!v_row < 48) do
      let v_hits = ref (0) in
      let v_ordinate = ref (((!v_row * 2) + 1)) in
      (begin
        let v_edge = ref (0) in
        while (!v_edge < 12) do
          let v_next = ref (((!v_edge + 1) mod 12)) in
          let v_lower = ref (!v_edge) in
          let v_upper = ref (!v_next) in
          (if (v_y.(!v_lower) > v_y.(!v_upper)) then begin
            v_lower := !v_next;
            v_upper := !v_edge;
            ()
          end else begin
            ()
          end);
          (if (((2 * v_y.(!v_lower)) <= !v_ordinate) && (!v_ordinate < (2 * v_y.(!v_upper)))) then begin
            let v_height = ref ((2 * (v_y.(!v_upper) - v_y.(!v_lower)))) in
            let v_numerator = ref ((((2 * v_x.(!v_lower)) * !v_height) + ((2 * (v_x.(!v_upper) - v_x.(!v_lower))) * (!v_ordinate - (2 * v_y.(!v_lower)))))) in
            let v_boundary = ref ((((!v_numerator + !v_height) - 1) / (2 * !v_height))) in
            let v_spot = ref (!v_hits) in
            (begin
              while ((!v_spot > 0) && (!v_boundary < v_crossing.((!v_spot - 1)))) do
                v_crossing.(!v_spot) <- v_crossing.((!v_spot - 1));
                v_spot := (!v_spot - 1);
                ();
                ()
              done
            end);
            v_crossing.(!v_spot) <- !v_boundary;
            v_hits := (!v_hits + 1);
            ()
          end else begin
            ()
          end);
          ();
          v_edge := (!v_edge + 1);
          ();
          ()
        done
      end);
      let v_leftEdge = ref (0) in
      (begin
        while ((!v_leftEdge + 1) < !v_hits) do
          (begin
            let v_column = ref (v_crossing.(!v_leftEdge)) in
            while (!v_column < v_crossing.((!v_leftEdge + 1))) do
              let v_cell = ref (((!v_row * 96) + !v_column)) in
              v_raster.(!v_cell) <- ((((v_raster.(!v_cell) * (255 - !v_opacity)) + (!v_foreground * !v_opacity)) + 127) / 255);
              ();
              v_column := (!v_column + 1);
              ();
              ()
            done
          end);
          v_leftEdge := (!v_leftEdge + 2);
          ();
          ()
        done
      end);
      ();
      v_row := (!v_row + 1);
      ();
      ()
    done
  end);
  ()

and benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_asset = ref (0) in
    while (!v_asset < 31) do
      (begin
        let v_cell = ref (0) in
        while (!v_cell < 4608) do
          v_raster.(!v_cell) <- (((((!v_cell mod 96) * 3) + ((!v_cell / 96) * 7)) + (!v_asset * 13)) mod 53);
          ();
          v_cell := (!v_cell + 1);
          ();
          ()
        done
      end);
      (begin
        let v_layer = ref (0) in
        while (!v_layer < 8) do
          ignore (p_blend (!v_asset) (!v_layer));
          ();
          v_layer := (!v_layer + 1);
          ();
          ()
        done
      end);
      (begin
        let v_cell = ref (0) in
        while (!v_cell < 4608) do
          v_digest := ((((!v_digest * 31) + v_raster.(!v_cell)) + (!v_cell mod 17)) mod 16777213);
          ();
          v_cell := (!v_cell + 1);
          ();
          ()
        done
      end);
      ();
      v_asset := (!v_asset + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
