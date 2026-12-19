(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let offsets = Array.make 769 0
let links = Array.make 6912 0
let rank_scores = Array.make 768 0
let next_scores = Array.make 768 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let crawl = ref (0) in
    while (!crawl < 8) do
      let page = ref (0) in
      let used = ref (0) in
      while (!page < 768) do
        offsets.(!page) <- !used;
        let degree = ref (((((!page * 7) + (!page / 11)) + (!crawl * 3)) mod 10)) in
        let j = ref (0) in
        while (!j < !degree) do
          let neighbor = ref ((((((!page * 13) + ((!j * !j) * 31)) + (!j * (!crawl + 47))) + (!crawl * 11)) mod 768)) in
          if (!j < 3) then begin
            neighbor := (((!page / 24) * 24) + ((((!page * 7) + (!j * 5)) + !crawl) mod 24));
          end;
          links.(!used) <- !neighbor;
          used := (!used + 1);
          j := (!j + 1);
        done;
        rank_scores.(!page) <- 10000;
        page := (!page + 1);
      done;
      offsets.(768) <- !used;
      let round = ref (0) in
      while (!round < 36) do
        let dangling = ref (0) in
        page := 0;
        while (!page < 768) do
          next_scores.(!page) <- 0;
          page := (!page + 1);
        done;
        page := 0;
        while (!page < 768) do
          let j = ref (offsets.(!page)) in
          let edge_end = ref (offsets.((!page + 1))) in
          if (!j = !edge_end) then begin
            dangling := (!dangling + rank_scores.(!page));
          end else begin
            let share = ref ((rank_scores.(!page) / (!edge_end - !j))) in
            while (!j < !edge_end) do
              let neighbor = ref (links.(!j)) in
              next_scores.(!neighbor) <- (next_scores.(!neighbor) + !share);
              j := (!j + 1);
            done;
          end;
          page := (!page + 1);
        done;
        page := 0;
        while (!page < 768) do
          rank_scores.(!page) <- (1300 + (((next_scores.(!page) + (!dangling / 768)) * 87) / 100));
          page := (!page + 1);
        done;
        digest := (mix (!digest) (!dangling));
        round := (!round + 1);
      done;
      page := 0;
      while (!page < 768) do
        digest := (mix (!digest) (rank_scores.(!page)));
        page := (!page + 1);
      done;
      crawl := (!crawl + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
