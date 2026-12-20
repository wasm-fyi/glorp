library BenchmarkApp;

{$mode objfpc}

var
  v_dist: array[0..767] of LongInt;
  v_todo: array[0..767] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_relax(v_here: LongInt; v_there: LongInt; v_weight: LongInt): LongInt; forward;
function v_benchmark: LongInt; cdecl; forward;

function v_relax(v_here: LongInt; v_there: LongInt; v_weight: LongInt): LongInt;
begin
    if ((v_todo[v_there] = 0) and ((v_dist[v_here] + v_weight) < v_dist[v_there])) then begin
      v_dist[v_there] := (v_dist[v_here] + v_weight);
    end;
    Exit(0);
  end;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_source, v_i, v_work, v_here, v_best, v_cost: LongInt;
begin
  FillChar(v_dist, SizeOf(v_dist), 0);
  FillChar(v_todo, SizeOf(v_todo), 0);
    v_digest := 17;
    v_source := 0;
    while (v_source < 8) do begin
      v_i := 0;
      while (v_i < 768) do begin
        v_dist[v_i] := 100000;
        v_todo[v_i] := 0;
        v_i := (v_i + 1);
      end;
      v_dist[(v_source * 91)] := 0;
      v_work := 0;
      while (v_work < 768) do begin
        v_here := (-1);
        v_best := 100000;
        v_i := 0;
        while (v_i < 768) do begin
          if ((v_todo[v_i] = 0) and (v_dist[v_i] < v_best)) then begin
            v_here := v_i;
            v_best := v_dist[v_i];
          end;
          v_i := (v_i + 1);
        end;
        if (v_here < 0) then begin
          Break;
        end;
        v_todo[v_here] := 1;
        v_cost := (((v_here * 97) + (v_source * 11)) mod 31);
        if (((v_here mod 32) <> 0) and (v_cost <> 5)) then begin
          v_relax(v_here, (v_here - 1), (v_cost + 1));
        end;
        if (((v_here mod 32) <> 31) and (v_cost <> 7)) then begin
          v_relax(v_here, (v_here + 1), (v_cost + 3));
        end;
        if ((v_here >= 32) and (v_cost <> 11)) then begin
          v_relax(v_here, (v_here - 32), (((v_cost * 3) mod 19) + 2));
        end;
        if ((v_here < 736) and (v_cost <> 13)) then begin
          v_relax(v_here, (v_here + 32), (((v_cost * 7) mod 23) + 1));
        end;
        v_work := (v_work + 1);
      end;
      v_i := 0;
      while (v_i < 768) do begin
        v_digest := v_mix(v_digest, v_dist[v_i]);
        v_i := (v_i + 1);
      end;
      v_source := (v_source + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
