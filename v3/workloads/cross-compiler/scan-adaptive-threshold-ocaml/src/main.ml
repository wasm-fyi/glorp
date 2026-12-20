(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let summed = Array.make 6305 0
let squared = Array.make 6305 0
let sampled = Array.make 6144 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let scan_id = ref (0) in
    while (!scan_id < 32) do
      let x = ref (0) in
      while (!x < 97) do
        summed.(!x) <- 0;
        squared.(!x) <- 0;
        x := (!x + 1);
      done;
      let y = ref (0) in
      while (!y < 64) do
        let row_sum = ref (0) in
        let row_square = ref (0) in
        summed.(((!y + 1) * 97)) <- 0;
        squared.(((!y + 1) * 97)) <- 0;
        x := 0;
        while (!x < 96) do
          let pixel = ref ((126 + ((((!x * 13) + (19 * (!y / 11))) + (7 * !scan_id)) mod 113))) in
          if ((((!x + (!y * 7)) + ((!scan_id / 2) * 13)) mod 31) < 8) then begin
            pixel := ((!pixel / 3) + ((!x * !y) mod 19));
          end;
          sampled.(((!y * 96) + !x)) <- !pixel;
          row_sum := (!row_sum + !pixel);
          row_square := (!row_square + (!pixel * !pixel));
          summed.(((((!y + 1) * 97) + !x) + 1)) <- (!row_sum + summed.((((!y * 97) + !x) + 1)));
          squared.(((((!y + 1) * 97) + !x) + 1)) <- (!row_square + squared.((((!y * 97) + !x) + 1)));
          x := (!x + 1);
        done;
        y := (!y + 1);
      done;
      y := 0;
      while (!y < 64) do
        x := 0;
        let run = ref (0) in
        while (!x < 96) do
          let left = ref (0) in
          let right = ref (96) in
          let top = ref (0) in
          let bottom = ref (64) in
          if (!x >= 5) then begin
            left := (!x - 5);
          end;
          if (!x < 90) then begin
            right := (!x + 6);
          end;
          if (!y >= 4) then begin
            top := (!y - 4);
          end;
          if (!y < 59) then begin
            bottom := (!y + 5);
          end;
          let area = ref (((!right - !left) * (!bottom - !top))) in
          let ul = ref (((!top * 97) + !left)) in
          let ur = ref (((!top * 97) + !right)) in
          let ll = ref (((!bottom * 97) + !left)) in
          let lr = ref (((!bottom * 97) + !right)) in
          let local_sum = ref ((((summed.(!lr) + summed.(!ul)) - summed.(!ur)) - summed.(!ll))) in
          let local_square = ref ((((squared.(!lr) + squared.(!ul)) - squared.(!ur)) - squared.(!ll))) in
          let avg = ref ((!local_sum / !area)) in
          let spread = ref (((!local_square / !area) - (!avg * !avg))) in
          let cut = ref ((!avg - 9)) in
          if (!spread > 2600) then begin
            cut := (!avg - 18);
          end;
          if (sampled.(((!y * 96) + !x)) < !cut) then begin
            run := (!run + 1);
          end else if (!run > 0) then begin
            digest := (mix (!digest) ((((!x - !run) * 128) + !run)));
            run := 0;
          end;
          x := (!x + 1);
        done;
        if (!run > 0) then begin
          digest := (mix (!digest) ((((96 - !run) * 128) + !run)));
        end;
        digest := (mix (!digest) ((16384 + !y)));
        y := (!y + 1);
      done;
      scan_id := (!scan_id + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
