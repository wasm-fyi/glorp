library BenchmarkApp;

{$mode objfpc}

var
  v_interchange: array[0..4095] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_snapshot, v_pos, v_origin, v_destination, v_weight, v_via, v_first_leg, v_cost: LongInt;
begin
  FillChar(v_interchange, SizeOf(v_interchange), 0);
    v_digest := 17;
    v_snapshot := 0;
    while (v_snapshot < 16) do begin
      v_pos := 0;
      while (v_pos < 4096) do begin
        v_origin := (v_pos div 64);
        v_destination := (v_pos mod 64);
        v_weight := 8192;
        if (v_origin = v_destination) then begin
          v_weight := 0;
        end else if (((((v_origin * 17) + (v_destination * 31)) + (v_snapshot * 13)) mod 97) < 10) then begin
          v_weight := (1 + (((v_pos * 29) + (v_snapshot * 43)) mod 149));
        end else if (v_destination = ((v_origin + 1) mod 64)) then begin
          v_weight := (8 + ((v_origin + v_snapshot) mod 23));
        end;
        v_interchange[v_pos] := v_weight;
        v_pos := (v_pos + 1);
      end;
      v_via := 0;
      while (v_via < 64) do begin
        v_origin := 0;
        while (v_origin < 64) do begin
          v_first_leg := v_interchange[((v_origin * 64) + v_via)];
          v_destination := 0;
          while (v_destination < 64) do begin
            v_pos := ((v_origin * 64) + v_destination);
            v_cost := (v_first_leg + v_interchange[((v_via * 64) + v_destination)]);
            if (v_cost < v_interchange[v_pos]) then begin
              v_interchange[v_pos] := v_cost;
            end;
            v_destination := (v_destination + 1);
          end;
          v_origin := (v_origin + 1);
        end;
        v_via := (v_via + 1);
      end;
      v_pos := 0;
      while (v_pos < 4096) do begin
        v_digest := v_mix(v_digest, v_interchange[v_pos]);
        v_pos := (v_pos + 1);
      end;
      v_snapshot := (v_snapshot + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
