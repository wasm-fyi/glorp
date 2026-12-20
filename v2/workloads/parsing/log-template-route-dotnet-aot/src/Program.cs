using System;
using System.Globalization;
using System.Runtime.CompilerServices;
using System.Text;
using System.Text.RegularExpressions;

internal static class BasinDispatch
{
    private static readonly string[] Services = ["store", "media", "batch", "edge", "index"];
    private static readonly Regex Entry = new(
        @"^svc=(store|media|batch|edge|index) node=([0-9]{1,2}) verb=(GET|POST) status=([0-9]{3}) cost=([0-9]{1,4})(?: tag=[a-z]+)?$",
        RegexOptions.CultureInvariant | RegexOptions.NonBacktracking);
    private static readonly StringBuilder Line = new(100);
    private static readonly int[] Totals = new int[160];

    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile()
    {
        int digest = 17;
        for (int trace = 0; trace < 21; trace++)
        {
            Array.Clear(Totals);
            int invalid = 0;
            for (int i = 0; i < 783; i++)
            {
                int service = (13 * i + 17 * trace + i / 27) % Services.Length;
                int node = (17 * i + 3 * trace) % 32;
                int status = 200 + (i * 61 + trace * 23) % 332;
                int cost = 1 + (89 * i + 137 * trace) % 2100;
                bool read = (i + trace) % 7 < 5;
                Line.Clear().Append("svc=").Append(Services[service]).Append(" node=").Append(node)
                    .Append(" verb=").Append(read ? "GET" : "POST").Append(" status=").Append(status)
                    .Append(" cost=").Append(cost);
                if (i % 3 == 1)
                    Line.Append(" tag=sample");
                if (i % 53 == 0)
                    Line.Append(" truncated");
                Match entry = Entry.Match(Line.ToString());
                if (!entry.Success)
                {
                    invalid++;
                    continue;
                }
                GroupCollection values = entry.Groups;
                int route = Array.IndexOf(Services, values[1].Value);
                int host = int.Parse(values[2].ValueSpan, CultureInfo.InvariantCulture);
                int result = int.Parse(values[4].ValueSpan, CultureInfo.InvariantCulture);
                int elapsed = int.Parse(values[5].ValueSpan, CultureInfo.InvariantCulture);
                bool isRead = values[3].ValueSpan.SequenceEqual("GET");
                Totals[route * 32 + host] += elapsed + result + (isRead ? 7 : 21);
            }
            for (int route = 0; route < Totals.Length; route++)
                digest = (31 * digest + Totals[route] + 13 * route) % 16777213;
            digest = (31 * digest + invalid) % 16777213;
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
