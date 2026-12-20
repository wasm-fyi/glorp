library BenchmarkApp;

{$mode objfpc}

var
  v_heads: array[0..1023] of LongInt;
  v_links: array[0..3071] of LongInt;
  v_sku: array[0..3071] of LongInt;
  v_price: array[0..3071] of LongInt;
  v_totals: array[0..95] of LongInt;
  v_counts: array[0..95] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_week, v_i, v_key, v_slot, v_quantity, v_record, v_region, v_group: LongInt;
begin
  FillChar(v_heads, SizeOf(v_heads), 0);
  FillChar(v_links, SizeOf(v_links), 0);
  FillChar(v_sku, SizeOf(v_sku), 0);
  FillChar(v_price, SizeOf(v_price), 0);
  FillChar(v_totals, SizeOf(v_totals), 0);
  FillChar(v_counts, SizeOf(v_counts), 0);
    v_digest := 17;
    v_week := 0;
    while (v_week < 18) do begin
      v_i := 0;
      while (v_i < 1024) do begin
        v_heads[v_i] := (-1);
        v_i := (v_i + 1);
      end;
      v_i := 0;
      while (v_i < 96) do begin
        v_totals[v_i] := 0;
        v_counts[v_i] := 0;
        v_i := (v_i + 1);
      end;
      v_i := 0;
      while (v_i < 3072) do begin
        v_key := ((((v_i * 853) + ((v_i div 9) * 149)) + (v_week * 67)) mod 2707);
        v_slot := ((v_key * 677) mod 1024);
        v_sku[v_i] := v_key;
        v_price[v_i] := ((((v_i * 557) + (v_week * 17)) mod 1909) + 1);
        v_links[v_i] := v_heads[v_slot];
        v_heads[v_slot] := v_i;
        v_i := (v_i + 1);
      end;
      v_i := 0;
      while (v_i < 8192) do begin
        v_key := ((((v_i * 619) + ((v_i div 21) * 411)) + (v_week * 107)) mod 3019);
        v_quantity := (((v_i * 17) mod 23) + 1);
        v_record := v_heads[((v_key * 677) mod 1024)];
        v_region := ((v_i div 63) mod 12);
        while (v_record >= 0) do begin
          if (v_sku[v_record] = v_key) then begin
            v_group := ((v_region * 8) + (((v_record * 11) + v_week) mod 8));
            v_totals[v_group] := (v_totals[v_group] + (v_price[v_record] * v_quantity));
            v_counts[v_group] := (v_counts[v_group] + 1);
          end;
          v_record := v_links[v_record];
        end;
        v_i := (v_i + 1);
      end;
      v_i := 0;
      while (v_i < 96) do begin
        v_digest := v_mix(v_digest, v_totals[v_i]);
        v_digest := v_mix(v_digest, v_counts[v_i]);
        v_i := (v_i + 1);
      end;
      v_week := (v_week + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
