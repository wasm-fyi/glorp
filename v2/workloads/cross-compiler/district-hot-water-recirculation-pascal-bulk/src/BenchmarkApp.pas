library BenchmarkApp;

{$mode objfpc}

var
  v_supply: array[0..191] of LongInt;
  v_return_water: array[0..191] of LongInt;
  v_demand: array[0..191] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_weather, v_node, v_sweep, v_inlet, v_outlet: LongInt;
begin
  FillChar(v_supply, SizeOf(v_supply), 0);
  FillChar(v_return_water, SizeOf(v_return_water), 0);
  FillChar(v_demand, SizeOf(v_demand), 0);
    v_digest := 17;
    v_weather := 0;
    while (v_weather < 30) do begin
      v_node := 0;
      while (v_node < 192) do begin
        v_supply[v_node] := 0;
        v_return_water[v_node] := 0;
        v_node := (v_node + 1);
      end;
      v_node := 0;
      while (v_node < 192) do begin
        v_supply[v_node] := (520 + (((13 * v_node) + (31 * v_weather)) mod 270));
        v_demand[v_node] := (8 + (((11 * v_node) + (5 * (v_weather div 3))) mod 83));
        v_node := (v_node + 1);
      end;
      v_sweep := 0;
      while (v_sweep < 22) do begin
        v_node := 0;
        while (v_node < 192) do begin
          v_inlet := v_supply[((v_node + 191) mod 192)];
          v_outlet := ((((3 * v_supply[v_node]) + v_inlet) + (4 * (780 - v_demand[v_node]))) div 8);
          v_return_water[v_node] := (((3 * v_outlet) + v_return_water[((v_node + 1) mod 192)]) div 4);
          v_supply[v_node] := v_outlet;
          v_node := (v_node + 1);
        end;
        v_sweep := (v_sweep + 1);
      end;
      v_node := 0;
      while (v_node < 192) do begin
        v_digest := v_mix(v_digest, ((v_supply[v_node] - v_return_water[v_node]) + 900));
        v_node := (v_node + 1);
      end;
      v_weather := (v_weather + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
