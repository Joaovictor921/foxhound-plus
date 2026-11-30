"""Summarise a foxhound run log: the per-second lines as medians, overall and per minute.

    python scripts/logsum.py <log> [--from SECONDS] [--to SECONDS]

Seconds count from the first frame-rate line. Read with it:
- fps, ms/frame, draws: the frame line.
- prep: ms of a frame the submitting thread spends preparing ("preparing"); gpu: ms it is told the card took.
- settle: ms a frame the submitting thread waits for the card because a submission was refused for the
  card's steps (it waits until every flight has landed). While it waits, the card and the CPU run in turn,
  not side by side, and the card reads as nearly 100 % busy by the log's own count.
- busy: the log's "card about N% busy by this count" (work of ours queued, not the card's own load).
- the frame-time line: median, p95, p99 and frames over 50 / 100 ms (stutter an average hides).
"""
import re
import sys
from datetime import datetime
from statistics import median

FPS = re.compile(
    r"([\d.]+) fps, ([\d.]+) ms/frame \(([\d.]+) preparing: copies ([\d.]+) ms [\d.]+ MB, textures ([\d.]+) ms"
    r" [\d.]+ MB; ([\d.]+) on the GPU.*?\), (\d+) draws/frame"
)
BUSY = re.compile(r"card about (\d+)% busy")
SETTLE = re.compile(r"submissions sent ahead per frame: [\d.]+ in [\d.]+ settles \([\d.]+ flights each time\), ([\d.]+) ms waiting")
REFUSED = re.compile(r"submissions refused for the card's steps, per frame: ([\d.]+)")
FT = re.compile(
    r"frame times: (\d+) frames, median ([\d.]+) ms, p95 ([\d.]+), p99 ([\d.]+), longest ([\d.]+); (\d+) over 50 ms,"
    r" (\d+) over 100 ms"
)
KEYS = ("fps", "ms", "prep", "copies", "tex", "gpu", "draws", "busy", "settle", "refused",
        "ft_med", "p95", "p99", "o50", "o100")


def stamp(line):
    try:
        return datetime.fromisoformat(line[:26])
    except ValueError:
        return None


def read(path, lo, hi):
    t0 = None
    rows = []
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            m = FPS.search(line)
            if m and t0 is None:
                t0 = stamp(line)
            if t0 is None:
                continue
            t = stamp(line)
            if t is None:
                continue
            sec = (t - t0).total_seconds()
            if not lo <= sec <= hi:
                continue
            row = {"sec": sec}
            if m:
                row.update(zip(KEYS[:7], map(float, m.groups())))
            for key, pattern in (("busy", BUSY), ("settle", SETTLE), ("refused", REFUSED)):
                found = pattern.search(line)
                if found:
                    row[key] = float(found.group(1))
            found = FT.search(line)
            if found:
                g = found.groups()
                row.update(ft_med=float(g[1]), p95=float(g[2]), p99=float(g[3]), o50=int(g[5]), o100=int(g[6]))
            if len(row) > 1:
                rows.append(row)
    return rows


def med(rows, key):
    values = [r[key] for r in rows if key in r]
    return median(values) if values else float("nan")


def total(rows, key):
    return sum(r[key] for r in rows if key in r)


def main():
    args = sys.argv[1:]
    if not args:
        print(__doc__)
        return
    lo = float(args[args.index("--from") + 1]) if "--from" in args else 0.0
    hi = float(args[args.index("--to") + 1]) if "--to" in args else float("inf")
    rows = read(args[0], lo, hi)
    seconds = sum(1 for r in rows if "fps" in r)
    print(f"{args[0]}: {seconds} frame lines")
    if not seconds:
        return
    print(f"fps {med(rows, 'fps'):.1f}  ms/frame {med(rows, 'ms'):.1f}  draws {med(rows, 'draws'):.0f}")
    print(f"prep {med(rows, 'prep'):.1f} ms (copies {med(rows, 'copies'):.1f}, textures {med(rows, 'tex'):.1f})"
          f"  gpu {med(rows, 'gpu'):.1f} ms  settle {med(rows, 'settle'):.1f} ms"
          f" (refused {med(rows, 'refused'):.2f}/frame)  busy {med(rows, 'busy'):.0f} %")
    print(f"frame times: median {med(rows, 'ft_med'):.1f}  p95 {med(rows, 'p95'):.1f}  p99 {med(rows, 'p99'):.1f};"
          f" over 50 ms {total(rows, 'o50')}, over 100 ms {total(rows, 'o100')}")
    print("\nmin   fps   prep    gpu  settle  draws  busy  over50")
    minutes = {}
    for r in rows:
        minutes.setdefault(int(r["sec"] // 60), []).append(r)
    for k in sorted(minutes):
        m = minutes[k]
        if not any("fps" in r for r in m):
            continue
        print(f"{k:3d} {med(m, 'fps'):5.1f} {med(m, 'prep'):6.1f} {med(m, 'gpu'):6.1f} {med(m, 'settle'):7.1f}"
              f" {med(m, 'draws'):6.0f} {med(m, 'busy'):5.0f} {total(m, 'o50'):7d}")


if __name__ == "__main__":
    main()
