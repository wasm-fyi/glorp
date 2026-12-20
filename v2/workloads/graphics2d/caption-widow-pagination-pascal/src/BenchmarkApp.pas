library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_page_lines: array[0..255] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_chapter: LongInt;
  v_page: LongInt;
  v_occupied: LongInt;
  v_max_lines: LongInt;
  v_paragraph: LongInt;
  v_lines: LongInt;
  v_left: LongInt;
  generated_0: LongInt;
  v_take: LongInt;
  v_index: LongInt;
begin
  FillChar(v_page_lines, SizeOf(v_page_lines), 0);
  v_digest := 17;
  for v_chapter := 0 to (47 - 1) do begin
    v_page := 0;
    v_occupied := 0;
    v_max_lines := (29 + (v_chapter mod 12));
    for v_paragraph := 0 to (150 - 1) do begin
      v_lines := (2 + ((((v_paragraph * 17) + ((v_paragraph div 7) * 29)) + (v_chapter * 17)) mod 52));
      while (v_lines > 0) do begin
        v_left := (v_max_lines - v_occupied);
        if (v_left < 2) then begin
          v_page_lines[v_page] := v_occupied;
          Inc(v_page);
          v_occupied := 0;
          Continue;
        end;
        if (v_lines <= v_left) then begin
          v_occupied := (v_occupied + v_lines);
          v_lines := 0;
        end else begin
          if ((v_lines - v_left) = 1) then begin
            generated_0 := (v_left - 1);
          end else begin
            generated_0 := v_left;
          end;
          v_take := generated_0;
          if (v_take >= 2) then begin
            v_occupied := (v_occupied + v_take);
            v_lines := (v_lines - v_take);
          end;
          v_page_lines[v_page] := v_occupied;
          Inc(v_page);
          v_occupied := 0;
        end;
      end;
      if ((v_occupied > 0) and (v_occupied < v_max_lines)) then begin
        Inc(v_occupied);
      end;
    end;
    v_page_lines[v_page] := v_occupied;
    for v_index := 0 to ((v_page + 1) - 1) do begin
      v_digest := ((((v_digest * 31) + (13 * v_page_lines[v_index])) + v_index) mod 16777213);
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
