(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let posting = Array.make 6144 0
let block_count = Array.make 96 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let index_id = ref (0) in
    while (!index_id < 32) do
      let group = ref (0) in
      let total = ref (0) in
      while (!group < 96) do
        block_count.(!group) <- 0;
        let local_pos = ref (0) in
        while (!local_pos < 64) do
          let doc = ref (((!group * 64) + !local_pos)) in
          let match_id = ref (0) in
          if (((((!doc * 83) + ((!doc / 17) * 193)) + (!index_id * 71)) mod 109) < 37) then begin
            match_id := 1;
          end;
          posting.(!doc) <- !match_id;
          block_count.(!group) <- (block_count.(!group) + !match_id);
          total := (!total + !match_id);
          local_pos := (!local_pos + 1);
        done;
        group := (!group + 1);
      done;
      let query_id = ref (0) in
      while (!query_id < 3072) do
        let doc = ref (((((!query_id * 193) + ((!query_id / 71) * 83)) + (!index_id * 137)) mod 6144)) in
        group := (!doc / 64);
        if ((!query_id mod 4) = 1) then begin
          let difference = ref ((1 - (2 * posting.(!doc)))) in
          posting.(!doc) <- (1 - posting.(!doc));
          block_count.(!group) <- (block_count.(!group) + !difference);
          total := (!total + !difference);
        end else if ((!query_id mod 4) = 2) then begin
          let wanted = ref ((1 + (((!query_id * 181) + (!index_id * 173)) mod !total))) in
          group := 0;
          let advancing = ref (1) in
          while (!advancing > 0) do
            if (!wanted > block_count.(!group)) then begin
              wanted := (!wanted - block_count.(!group));
              group := (!group + 1);
            end else begin
              advancing := 0;
            end;
          done;
          doc := (!group * 64);
          while (!wanted > 0) do
            wanted := (!wanted - posting.(!doc));
            doc := (!doc + 1);
          done;
          digest := (mix (!digest) ((!doc - 1)));
        end else begin
          let earlier = ref (0) in
          let rank = ref (0) in
          while (!earlier < !group) do
            rank := (!rank + block_count.(!earlier));
            earlier := (!earlier + 1);
          done;
          let cursor = ref ((!group * 64)) in
          while (!cursor < !doc) do
            rank := (!rank + posting.(!cursor));
            cursor := (!cursor + 1);
          done;
          digest := (mix (!digest) (!rank));
        end;
        query_id := (!query_id + 1);
      done;
      digest := (mix (!digest) (!total));
      index_id := (!index_id + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
