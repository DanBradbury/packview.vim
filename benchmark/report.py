"""Render a Professor Vim bench or compare JSON report as Markdown."""
import argparse
import json
import sys
from pathlib import Path


def diagnostics(times):
    def present(*names):
        return all(name in times for name in names)

    if present("startup_10", "startup_100", "startup_500"):
        early = (times["startup_100"] - times["startup_10"]) * 1000 / 90
        late = (times["startup_500"] - times["startup_100"]) * 1000 / 400
        ratio = f" ({late / early:.2f}×)" if early > 0 and late > 0 else ""
        yield (f"Startup cost per additional declaration was **{early:.1f} µs** from "
               f"10 to 100 and **{late:.1f} µs** from 100 to 500{ratio}.")

    if present("dashboard_dev", "dashboard_dev_plain"):
        extra = times["dashboard_dev"] - times["dashboard_dev_plain"]
        yield (f"On first open, five Git checkouts changed latency by **{extra:+.2f} ms** "
               f"versus five plain folders ({extra / 5:+.2f} ms per checkout on average).")
    if present("dashboard_dev_one", "dashboard_dev_plain"):
        extra = times["dashboard_dev_one"] - times["dashboard_dev_plain"]
        yield f"One Git checkout among five folders changed first open by **{extra:+.2f} ms**."
    if present("dashboard_dev_repaint", "dashboard_dev"):
        yield (f"With five Git checkouts, first open took **{times['dashboard_dev']:.2f} ms**. "
               f"Repainting the open dashboard took **{times['dashboard_dev_repaint']:.2f} ms**.")


    if present("dashboard_dev_ready"):
        yield f"Opening and waiting for all five Git statuses took **{times['dashboard_dev_ready']:.2f} ms**."


def render(data, diagnostics_only=False):
    targets = data["targets"]
    labels = []
    for target in targets:
        ref = target["ref"].replace("|", "\\|").replace("`", "")
        sha = target.get("commit", "")[:12]
        labels.append(f"`{ref}`" + (f" (`{sha}`)" if sha else ""))
    rows = data["benchmarks"]
    lines = ["# Packview performance", "",
             f"{data['vim'][0]} · {data['platform']} · {data['samples']} measured rounds "
             f"after {data['warmups']} discarded per case and target", ""]
    for i, label in enumerate(labels):
        times = {row["name"]: row["results"][i]["median_ms"] for row in rows}
        notes = list(diagnostics(times))
        if notes:
            lines.extend([f"## {label}", "", *(f"- {note}" for note in notes), ""])

    if diagnostics_only:
        return "\n".join(lines)
    headers = ["Benchmark", *labels]
    if len(labels) == 2:
        headers += ["Change", "Paired Δ (ms)"]
    lines.extend(["## Timings", "", "Median ± median absolute deviation, in milliseconds per operation.",
                  "", "| " + " | ".join(headers) + " |", "| --- |" + " ---: |" * (len(headers) - 1)])
    for row in rows:
        cells = [f"`{row['name']}`"]
        cells += [f"{r['median_ms']:.4f} ± {r['mad_ms']:.4f}" for r in row["results"]]
        if len(labels) == 2:
            change = row["change_pct"]
            cells += ["n/a" if change is None else f"{change:+.1f}%", f"{row['paired_delta_ms']:+.4f}"]
        lines.append("| " + " | ".join(cells) + " |")
    if len(labels) == 2:
        lines.extend(["", "Positive change means slower. Paired Δ is the median of within-round differences."])
    lines.extend(["", "Startup excludes Vim launch. Dashboard timings exclude terminal painting. "
                  "Differences between fixture sizes use separate medians. Small differences can reflect noise."])
    return "\n".join(lines)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path, help="JSON from professor bench or compare --json")
    parser.add_argument("--diagnostics", action="store_true", help="Omit the generic timing table")
    args = parser.parse_args()
    try:
        print(render(json.loads(args.input.read_text(encoding="utf-8")), args.diagnostics))
    except (OSError, ValueError, KeyError, TypeError, IndexError) as exc:
        sys.exit(f"Cannot render {args.input}: {exc}")
