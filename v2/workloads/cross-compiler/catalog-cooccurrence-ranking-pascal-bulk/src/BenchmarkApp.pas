library BenchmarkApp;

{$mode objfpc}

var
  v_cooccurrence: array[0..16383] of LongInt;
  v_basket: array[0..11] of LongInt;
  v_priority: array[0..127] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_period, v_pos, v_transaction, v_count, v_item, v_family, v_first, v_next, v_second, v_sku, v_other, v_index, v_selected: LongInt;
begin
  FillChar(v_cooccurrence, SizeOf(v_cooccurrence), 0);
  FillChar(v_basket, SizeOf(v_basket), 0);
  FillChar(v_priority, SizeOf(v_priority), 0);
    v_digest := 17;
    v_period := 0;
    while (v_period < 22) do begin
      v_pos := 0;
      while (v_pos < 16384) do begin
        v_cooccurrence[v_pos] := 0;
        v_pos := (v_pos + 1);
      end;
      v_transaction := 0;
      while (v_transaction < 640) do begin
        v_count := (4 + (((v_transaction * 19) + (v_period * 31)) mod 9));
        v_item := 0;
        while (v_item < v_count) do begin
          v_family := ((((v_transaction * 71) + ((v_transaction div 17) * 13)) + (v_period * 41)) mod 16);
          v_basket[v_item] := ((v_family * 8) + ((((v_transaction * (7 + v_item)) + ((v_item div 3) * 13)) + (v_period * 19)) mod 8));
          if ((v_item mod 4) = 0) then begin
            v_basket[v_item] := ((((v_transaction * 97) + (v_item * 71)) + (v_period * 19)) mod 128);
          end;
          v_item := (v_item + 1);
        end;
        v_item := 0;
        while (v_item < v_count) do begin
          v_first := v_basket[v_item];
          v_next := (v_item + 1);
          while (v_next < v_count) do begin
            v_second := v_basket[v_next];
            if (v_first <> v_second) then begin
              v_pos := ((v_first * 128) + v_second);
              v_cooccurrence[v_pos] := (v_cooccurrence[v_pos] + 1);
              v_pos := ((v_second * 128) + v_first);
              v_cooccurrence[v_pos] := (v_cooccurrence[v_pos] + 1);
            end;
            v_next := (v_next + 1);
          end;
          v_item := (v_item + 1);
        end;
        v_transaction := (v_transaction + 1);
      end;
      v_sku := 0;
      while (v_sku < 128) do begin
        v_other := 0;
        while (v_other < 128) do begin
          v_priority[v_other] := v_cooccurrence[((v_sku * 128) + v_other)];
          v_other := (v_other + 1);
        end;
        v_index := 0;
        while (v_index < 6) do begin
          v_selected := 0;
          v_other := 1;
          while (v_other < 128) do begin
            if (v_priority[v_other] > v_priority[v_selected]) then begin
              v_selected := v_other;
            end;
            v_other := (v_other + 1);
          end;
          v_digest := v_mix(v_digest, v_selected);
          v_digest := v_mix(v_digest, v_priority[v_selected]);
          v_priority[v_selected] := (-1);
          v_index := (v_index + 1);
        end;
        v_sku := (v_sku + 1);
      end;
      v_period := (v_period + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
