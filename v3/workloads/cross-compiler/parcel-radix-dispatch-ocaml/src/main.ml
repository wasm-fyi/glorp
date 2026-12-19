(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let parcel_keys = Array.make 2048 0
let parcel_weights = Array.make 2048 0
let sorted_keys = Array.make 2048 0
let sorted_weights = Array.make 2048 0
let buckets = Array.make 32 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let depot = ref (0) in
    while (!depot < 24) do
      let i = ref (0) in
      while (!i < 2048) do
        let destination = ref (((((!i * !i) + (!depot * 13)) + ((!i / 19) * 17)) mod 113)) in
        let service = ref (((((!i * 13) + (!depot * 7)) + (!i / 37)) mod 6)) in
        parcel_keys.(!i) <- ((128 * !service) + !destination);
        parcel_weights.(!i) <- (((((!i * 31) + ((!i / 13) * 17)) + (!depot * 13)) mod 983) + 17);
        i := (!i + 1);
      done;
      let radix = ref (1) in
      while (!radix <= 32) do
        let bucket = ref (0) in
        while (!bucket < 32) do
          buckets.(!bucket) <- 0;
          bucket := (!bucket + 1);
        done;
        i := 0;
        while (!i < 2048) do
          bucket := ((parcel_keys.(!i) / !radix) mod 32);
          buckets.(!bucket) <- (buckets.(!bucket) + 1);
          i := (!i + 1);
        done;
        bucket := 0;
        let offset = ref (0) in
        while (!bucket < 32) do
          let count = ref (buckets.(!bucket)) in
          buckets.(!bucket) <- !offset;
          offset := (!offset + !count);
          bucket := (!bucket + 1);
        done;
        i := 0;
        while (!i < 2048) do
          bucket := ((parcel_keys.(!i) / !radix) mod 32);
          offset := buckets.(!bucket);
          sorted_keys.(!offset) <- parcel_keys.(!i);
          sorted_weights.(!offset) <- parcel_weights.(!i);
          buckets.(!bucket) <- (!offset + 1);
          i := (!i + 1);
        done;
        i := 0;
        while (!i < 2048) do
          parcel_keys.(!i) <- sorted_keys.(!i);
          parcel_weights.(!i) <- sorted_weights.(!i);
          i := (!i + 1);
        done;
        radix := (!radix * 32);
      done;
      let weight = ref (0) in
      let prev = ref (parcel_keys.(0)) in
      i := 0;
      while (!i < 2048) do
        let key = ref (parcel_keys.(!i)) in
        if (!key <> !prev) then begin
          digest := (mix (!digest) (!prev));
          digest := (mix (!digest) (!weight));
          weight := 0;
          prev := !key;
        end;
        weight := (!weight + parcel_weights.(!i));
        digest := (mix (!digest) (parcel_weights.(!i)));
        i := (!i + 1);
      done;
      digest := (mix (!digest) (!prev));
      digest := (mix (!digest) (!weight));
      depot := (!depot + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
