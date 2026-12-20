(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let depth = Array.make 2304 0
let materials = Array.make 2304 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let render_id = ref (0) in
    while (!render_id < 16) do
      let cell = ref (0) in
      while (!cell < 2304) do
        depth.(!cell) <- 65536;
        materials.(!cell) <- 0;
        cell := (!cell + 1);
      done;
      let triangle = ref (0) in
      while (!triangle < 160) do
        let x0 = ref ((((!triangle * 97) + (!render_id * 59)) mod 190)) in
        let x1 = ref (((!x0 + 3) + (((!triangle * 31) + (!render_id * 17)) mod 34))) in
        let x2 = ref ((!x0 + (((!triangle * 71) + (!render_id * 19)) mod 37))) in
        let y0 = ref ((((!triangle * 43) + (!render_id * 71)) mod 190)) in
        let y1 = ref ((!y0 + (((!triangle * 83) + (!render_id * 13)) mod 39))) in
        let y2 = ref (((!y0 + 3) + (((!triangle * 59) + (!render_id * 29)) mod 32))) in
        let z0 = ref ((32 + (((!triangle * 71) + (!render_id * 31)) mod 919))) in
        let z1 = ref ((32 + (((!triangle * 59) + (!render_id * 53)) mod 919))) in
        let z2 = ref ((32 + (((!triangle * 131) + (!render_id * 13)) mod 919))) in
        let right = ref (!x1) in
        if (!x2 > !right) then begin
          right := !x2;
        end;
        let bottom = ref (!y1) in
        if (!y2 > !bottom) then begin
          bottom := !y2;
        end;
        let area = ref ((((!x1 - !x0) * (!y2 - !y0)) - ((!y1 - !y0) * (!x2 - !x0)))) in
        if (!area <> 0) then begin
          let direction = ref (1) in
          if (!area < 0) then begin
            area := (0 - !area);
            direction := (-(1));
          end;
          let y = ref ((!y0 / 4)) in
          while ((!y < 48) && (((!y * 4) + 2) <= !bottom)) do
            let x = ref ((!x0 / 4)) in
            while ((!x < 48) && (((!x * 4) + 2) <= !right)) do
              let test_x = ref (((!x * 4) + 2)) in
              let test_y = ref (((!y * 4) + 2)) in
              let w0 = ref (((((!x2 - !x1) * (!test_y - !y1)) - ((!y2 - !y1) * (!test_x - !x1))) * !direction)) in
              let w1 = ref (((((!x0 - !x2) * (!test_y - !y2)) - ((!y0 - !y2) * (!test_x - !x2))) * !direction)) in
              let w2 = ref (((!area - !w0) - !w1)) in
              if ((!w0 >= 0) && (!w1 >= 0) && (!w2 >= 0)) then begin
                cell := ((!y * 48) + !x);
                let estimated = ref (((((!w0 * !z0) + (!w1 * !z1)) + (!w2 * !z2)) / !area)) in
                if (!estimated < depth.(!cell)) then begin
                  depth.(!cell) <- !estimated;
                  materials.(!cell) <- (1 + (((!triangle * 31) + (!render_id * 17)) mod 79));
                end;
              end;
              x := (!x + 1);
            done;
            y := (!y + 1);
          done;
        end;
        triangle := (!triangle + 1);
      done;
      cell := 0;
      while (!cell < 2304) do
        if (materials.(!cell) > 0) then begin
          digest := (mix (!digest) (!cell));
          digest := (mix (!digest) (((materials.(!cell) * 1024) + depth.(!cell))));
        end;
        cell := (!cell + 1);
      done;
      render_id := (!render_id + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
