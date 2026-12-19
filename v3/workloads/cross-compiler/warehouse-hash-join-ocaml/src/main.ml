(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let heads = Array.make 1024 0
let links = Array.make 3072 0
let sku = Array.make 3072 0
let price = Array.make 3072 0
let totals = Array.make 96 0
let counts = Array.make 96 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let week = ref (0) in
    while (!week < 18) do
      let i = ref (0) in
      while (!i < 1024) do
        heads.(!i) <- (-(1));
        i := (!i + 1);
      done;
      i := 0;
      while (!i < 96) do
        totals.(!i) <- 0;
        counts.(!i) <- 0;
        i := (!i + 1);
      done;
      i := 0;
      while (!i < 3072) do
        let key = ref (((((!i * 853) + ((!i / 9) * 149)) + (!week * 67)) mod 2707)) in
        let slot = ref (((!key * 677) mod 1024)) in
        sku.(!i) <- !key;
        price.(!i) <- ((((!i * 557) + (!week * 17)) mod 1909) + 1);
        links.(!i) <- heads.(!slot);
        heads.(!slot) <- !i;
        i := (!i + 1);
      done;
      i := 0;
      while (!i < 8192) do
        let key = ref (((((!i * 619) + ((!i / 21) * 411)) + (!week * 107)) mod 3019)) in
        let quantity = ref ((((!i * 17) mod 23) + 1)) in
        let record = ref (heads.(((!key * 677) mod 1024))) in
        let region = ref (((!i / 63) mod 12)) in
        while (!record >= 0) do
          if (sku.(!record) = !key) then begin
            let group = ref (((!region * 8) + (((!record * 11) + !week) mod 8))) in
            totals.(!group) <- (totals.(!group) + (price.(!record) * !quantity));
            counts.(!group) <- (counts.(!group) + 1);
          end;
          record := links.(!record);
        done;
        i := (!i + 1);
      done;
      i := 0;
      while (!i < 96) do
        digest := (mix (!digest) (totals.(!i)));
        digest := (mix (!digest) (counts.(!i)));
        i := (!i + 1);
      done;
      week := (!week + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
