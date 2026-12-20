library BenchmarkApp;

{$mode objfpc}

var
  v_left: array[0..319] of LongInt;
  v_right: array[0..300] of LongInt;
  v_score: array[0..97262] of LongInt;
  v_step: array[0..97262] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_revision, v_i, v_j, v_cell, v_subCost, v_best, v_move: LongInt;
begin
  FillChar(v_left, SizeOf(v_left), 0);
  FillChar(v_right, SizeOf(v_right), 0);
  FillChar(v_score, SizeOf(v_score), 0);
  FillChar(v_step, SizeOf(v_step), 0);
    v_digest := 17;
    v_revision := 0;
    while (v_revision < 12) do begin
      v_i := 0;
      while (v_i < 320) do begin
        v_left[v_i] := (((((v_i div 7) * 8191) + (v_i * 131)) + (v_revision * (v_i mod 43))) mod 79);
        v_i := (v_i + 1);
      end;
      v_j := 0;
      while (v_j < 301) do begin
        v_right[v_j] := v_left[(v_j + ((v_j div 63) * 3))];
        if (((v_j + v_revision) mod 11) = 0) then begin
          v_right[v_j] := ((v_right[v_j] + v_j) mod 79);
        end;
        v_j := (v_j + 1);
      end;
      v_i := 0;
      while (v_i <= 320) do begin
        v_score[(v_i * 302)] := (v_i * 3);
        v_step[(v_i * 302)] := 1;
        v_i := (v_i + 1);
      end;
      v_j := 0;
      while (v_j <= 301) do begin
        v_score[v_j] := (v_j * 4);
        v_step[v_j] := 2;
        v_j := (v_j + 1);
      end;
      v_i := 1;
      while (v_i <= 320) do begin
        v_j := 1;
        while (v_j <= 301) do begin
          v_cell := ((v_i * 302) + v_j);
          v_subCost := 6;
          if (v_left[(v_i - 1)] = v_right[(v_j - 1)]) then begin
            v_subCost := 0;
          end;
          v_best := (v_score[(v_cell - 303)] + v_subCost);
          v_move := 0;
          if ((v_score[(v_cell - 302)] + 3) < v_best) then begin
            v_best := (v_score[(v_cell - 302)] + 3);
            v_move := 1;
          end;
          if ((v_score[(v_cell - 1)] + 4) < v_best) then begin
            v_best := (v_score[(v_cell - 1)] + 4);
            v_move := 2;
          end;
          v_score[v_cell] := v_best;
          v_step[v_cell] := v_move;
          v_j := (v_j + 1);
        end;
        v_i := (v_i + 1);
      end;
      v_i := 320;
      v_j := 301;
      v_digest := v_mix(v_digest, v_score[((v_i * 302) + v_j)]);
      while ((v_i <> 0) or (v_j <> 0)) do begin
        v_move := v_step[((v_i * 302) + v_j)];
        v_digest := v_mix(v_digest, v_move);
        if (v_move <> 2) then begin
          v_i := (v_i - 1);
        end;
        if (v_move <> 1) then begin
          v_j := (v_j - 1);
        end;
      end;
      v_revision := (v_revision + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
