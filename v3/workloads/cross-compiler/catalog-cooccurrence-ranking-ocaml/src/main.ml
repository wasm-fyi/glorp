(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let cooccurrence = Array.make 16384 0
let basket = Array.make 12 0
let priority = Array.make 128 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let period = ref (0) in
    while (!period < 22) do
      let pos = ref (0) in
      while (!pos < 16384) do
        cooccurrence.(!pos) <- 0;
        pos := (!pos + 1);
      done;
      let transaction = ref (0) in
      while (!transaction < 640) do
        let count = ref ((4 + (((!transaction * 19) + (!period * 31)) mod 9))) in
        let item = ref (0) in
        while (!item < !count) do
          let family = ref (((((!transaction * 71) + ((!transaction / 17) * 13)) + (!period * 41)) mod 16)) in
          basket.(!item) <- ((!family * 8) + ((((!transaction * (7 + !item)) + ((!item / 3) * 13)) + (!period * 19)) mod 8));
          if ((!item mod 4) = 0) then begin
            basket.(!item) <- ((((!transaction * 97) + (!item * 71)) + (!period * 19)) mod 128);
          end;
          item := (!item + 1);
        done;
        item := 0;
        while (!item < !count) do
          let first = ref (basket.(!item)) in
          let next = ref ((!item + 1)) in
          while (!next < !count) do
            let second = ref (basket.(!next)) in
            if (!first <> !second) then begin
              pos := ((!first * 128) + !second);
              cooccurrence.(!pos) <- (cooccurrence.(!pos) + 1);
              pos := ((!second * 128) + !first);
              cooccurrence.(!pos) <- (cooccurrence.(!pos) + 1);
            end;
            next := (!next + 1);
          done;
          item := (!item + 1);
        done;
        transaction := (!transaction + 1);
      done;
      let sku = ref (0) in
      while (!sku < 128) do
        let other = ref (0) in
        while (!other < 128) do
          priority.(!other) <- cooccurrence.(((!sku * 128) + !other));
          other := (!other + 1);
        done;
        let index = ref (0) in
        while (!index < 6) do
          let selected = ref (0) in
          other := 1;
          while (!other < 128) do
            if (priority.(!other) > priority.(!selected)) then begin
              selected := !other;
            end;
            other := (!other + 1);
          done;
          digest := (mix (!digest) (!selected));
          digest := (mix (!digest) (priority.(!selected)));
          priority.(!selected) <- (-(1));
          index := (!index + 1);
        done;
        sku := (!sku + 1);
      done;
      period := (!period + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
