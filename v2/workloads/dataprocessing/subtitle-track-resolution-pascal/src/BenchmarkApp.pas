library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_start: array[0..384] of LongInt;
  v_finish: array[0..384] of LongInt;
  v_rank: array[0..384] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_programme: LongInt;
  v_cue: LongInt;
  v_style: LongInt;
  v_active: LongInt;
  v_frame: LongInt;
  v_best: LongInt;
begin
  FillChar(v_start, SizeOf(v_start), 0);
  FillChar(v_finish, SizeOf(v_finish), 0);
  FillChar(v_rank, SizeOf(v_rank), 0);
  v_digest := 17;
  for v_programme := 0 to (31 - 1) do begin
    for v_cue := 0 to (385 - 1) do begin
      v_start[v_cue] := (((v_cue * 23) + ((v_cue div 13) * (19 + v_programme))) mod 2951);
      v_finish[v_cue] := ((v_start[v_cue] + 12) + (((v_cue * 7) + (v_programme * 17)) mod 111));
      v_style := ((v_cue + v_programme) mod 4);
      v_rank[v_cue] := ((v_style * 3) + (((v_cue div 7) + v_programme) mod 3));
    end;
    v_active := (-1);
    for v_frame := 0 to (3100 - 1) do begin
      v_best := (-1);
      for v_cue := 0 to (385 - 1) do begin
        if ((v_start[v_cue] <= v_frame) and (v_frame < v_finish[v_cue])) then begin
          if (((v_best < 0) or (v_rank[v_cue] < v_rank[v_best])) or ((v_rank[v_cue] = v_rank[v_best]) and (v_start[v_cue] > v_start[v_best]))) then begin
            v_best := v_cue;
          end;
        end;
      end;
      if (v_best <> v_active) then begin
        v_digest := ((((v_digest * 31) + (13 * (v_best + 1))) + v_frame) mod 16777213);
        v_active := v_best;
      end;
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
