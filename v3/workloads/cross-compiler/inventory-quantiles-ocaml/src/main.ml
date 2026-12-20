(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let bin_counts = Array.make 1025 0
let inventory = Array.make 3072 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let region = ref (0) in
    while (!region < 14) do
      let pos = ref (0) in
      while (!pos < 1025) do
        bin_counts.(!pos) <- 0;
        pos := (!pos + 1);
      done;
      let item = ref (0) in
      while (!item < 3072) do
        let price = ref ((1 + ((((!item * 23) + ((!item / 11) * 69)) + (!region * 7)) mod 1024))) in
        inventory.(!item) <- !price;
        pos := !price;
        while (!pos <= 1024) do
          bin_counts.(!pos) <- (bin_counts.(!pos) + 1);
          let step = ref (1) in
          while (((!pos / !step) mod 2) = 0) do
            step := (!step * 2);
          done;
          pos := (!pos + !step);
        done;
        item := (!item + 1);
      done;
      let order = ref (0) in
      while (!order < 3072) do
        item := (((!order * 19) + (!region * 7)) mod 3072);
        let old_price = ref (inventory.(!item)) in
        let new_price = ref ((1 + ((((!old_price * 5) + ((!order mod 17) * 39)) + !region) mod 1024))) in
        inventory.(!item) <- !new_price;
        pos := !old_price;
        while (!pos <= 1024) do
          bin_counts.(!pos) <- (bin_counts.(!pos) - 1);
          let step = ref (1) in
          while (((!pos / !step) mod 2) = 0) do
            step := (!step * 2);
          done;
          pos := (!pos + !step);
        done;
        pos := !new_price;
        while (!pos <= 1024) do
          bin_counts.(!pos) <- (bin_counts.(!pos) + 1);
          let step = ref (1) in
          while (((!pos / !step) mod 2) = 0) do
            step := (!step * 2);
          done;
          pos := (!pos + !step);
        done;
        if ((!order mod 13) = 0) then begin
          let target = ref ((1 + (((!order * 179) + (!region * 7)) mod 3072))) in
          let jump = ref (1024) in
          pos := 0;
          while (!jump > 0) do
            let candidate = ref ((!pos + !jump)) in
            if (!candidate <= 1024) then begin
              if (bin_counts.(!candidate) < !target) then begin
                target := (!target - bin_counts.(!candidate));
                pos := !candidate;
              end;
            end;
            jump := (!jump / 2);
          done;
          digest := (mix (!digest) ((!pos + 1)));
        end;
        order := (!order + 1);
      done;
      region := (!region + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
