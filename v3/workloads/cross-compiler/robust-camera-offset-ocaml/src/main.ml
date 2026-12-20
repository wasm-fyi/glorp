(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let delta_x = Array.make 288 0
let delta_y = Array.make 288 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let frame = ref (0) in
    while (!frame < 34) do
      let original_x = ref (((((!frame * 17) + 41) mod 73) - 36)) in
      let original_y = ref (((((!frame * 19) + 71) mod 85) - 42)) in
      let i = ref (0) in
      while (!i < 288) do
        let nx = ref ((((((!i * 37) + (!frame * 31)) + ((!i / 17) * 19)) mod 11) - 5)) in
        let ny = ref ((((((!i * 47) + (!frame * 43)) + ((!i / 19) * 31)) mod 13) - 6)) in
        if ((((!i * 71) + (!frame * 13)) mod 97) < 27) then begin
          nx := ((((!i * 71) + (!frame * 13)) mod 119) - 59);
          ny := ((((!i * 37) + (!frame * 73)) mod 139) - 69);
        end;
        delta_x.(!i) <- (!original_x + !nx);
        delta_y.(!i) <- (!original_y + !ny);
        i := (!i + 1);
      done;
      let trial = ref (0) in
      let inlier_best = ref (0) in
      let cost_best = ref (10000000) in
      let pick_x = ref (0) in
      let pick_y = ref (0) in
      while (!trial < 80) do
        let candidate = ref ((((!trial * 71) + (!frame * 31)) mod 288)) in
        let x = ref (delta_x.(!candidate)) in
        let y = ref (delta_y.(!candidate)) in
        let count = ref (0) in
        let cost = ref (0) in
        i := 0;
        while (!i < 288) do
          let dx = ref ((delta_x.(!i) - !x)) in
          let dy = ref ((delta_y.(!i) - !y)) in
          let error_value = ref (((!dx * !dx) + (!dy * !dy))) in
          if (!error_value <= 113) then begin
            count := (!count + 1);
            cost := (!cost + !error_value);
          end;
          i := (!i + 1);
        done;
        if ((!count > !inlier_best) || ((!count = !inlier_best) && (!cost < !cost_best))) then begin
          inlier_best := !count;
          cost_best := !cost;
          pick_x := !x;
          pick_y := !y;
        end;
        trial := (!trial + 1);
      done;
      let sum_x = ref (0) in
      let sum_y = ref (0) in
      i := 0;
      while (!i < 288) do
        let x = ref (delta_x.(!i)) in
        let y = ref (delta_y.(!i)) in
        let dx = ref ((!x - !pick_x)) in
        let dy = ref ((!y - !pick_y)) in
        if (((!dx * !dx) + (!dy * !dy)) <= 113) then begin
          sum_x := (!sum_x + !x);
          sum_y := (!sum_y + !y);
        end;
        i := (!i + 1);
      done;
      let center_x = ref ((!sum_x / !inlier_best)) in
      let center_y = ref ((!sum_y / !inlier_best)) in
      digest := (mix (!digest) ((!center_x + 1024)));
      digest := (mix (!digest) ((!center_y + 1024)));
      digest := (mix (!digest) (!inlier_best));
      digest := (mix (!digest) (!cost_best));
      frame := (!frame + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
