library BenchmarkApp;

{$mode objfpc}

var
  v_cooling: array[0..31] of LongInt;
  v_evaporator: array[0..31] of LongInt;
  v_defrost: array[0..31] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_week, v_circuit, v_clock, v_draw, v_ambient: LongInt;
begin
  FillChar(v_cooling, SizeOf(v_cooling), 0);
  FillChar(v_evaporator, SizeOf(v_evaporator), 0);
  FillChar(v_defrost, SizeOf(v_defrost), 0);
    v_digest := 17;
    v_week := 0;
    while (v_week < 46) do begin
      v_circuit := 0;
      while (v_circuit < 32) do begin
        v_cooling[v_circuit] := 0;
        v_defrost[v_circuit] := 0;
        v_circuit := (v_circuit + 1);
      end;
      v_circuit := 0;
      while (v_circuit < 32) do begin
        v_evaporator[v_circuit] := (190 + (((17 * v_circuit) + (v_week * 11)) mod 79));
        v_circuit := (v_circuit + 1);
      end;
      v_clock := 0;
      while (v_clock < 1320) do begin
        v_draw := 0;
        v_circuit := 0;
        while (v_circuit < 32) do begin
          v_ambient := (1 + ((((9 * (v_clock div 11)) + (v_week * 7)) + v_circuit) mod 7));
          if (((v_clock + (23 * v_circuit)) mod 137) = 0) then begin
            v_defrost[v_circuit] := (4 + (v_circuit mod 7));
          end;
          if (v_defrost[v_circuit] > 0) then begin
            v_cooling[v_circuit] := 0;
            v_defrost[v_circuit] := (v_defrost[v_circuit] - 1);
          end else if (v_evaporator[v_circuit] > (211 + (v_circuit mod 11))) then begin
            v_cooling[v_circuit] := 1;
          end else if (v_evaporator[v_circuit] < (174 + (v_circuit mod 7))) then begin
            v_cooling[v_circuit] := 0;
          end;
          v_evaporator[v_circuit] := ((v_evaporator[v_circuit] + v_ambient) - (v_cooling[v_circuit] * (5 + (v_circuit mod 6))));
          v_draw := ((v_draw + (v_cooling[v_circuit] * (83 + v_circuit))) + (v_defrost[v_circuit] * 9));
          v_circuit := (v_circuit + 1);
        end;
        if ((v_clock mod 13) = 12) then begin
          v_digest := v_mix(v_digest, v_draw);
        end;
        v_clock := (v_clock + 1);
      end;
      v_week := (v_week + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
