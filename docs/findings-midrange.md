# What was learned on an RTX 3060 12 GB (2026-11-30)

One PC: Ryzen 7 9700X (8 cores, 16 threads), 32 GB, GeForce RTX 3060 12 GB (PCIe 4.0 x16, driver 621.40),
Windows 11, Series X profile, 2560x1440, the launcher's switches (`scripts/play-foxhound.ps1`). Release build
of upstream `7281175`. Two runs of about five minutes each in the same part of the prologue, summarised with
`scripts/logsum.py` (medians of the per-second lines, the first minute of play left out).

## Where a frame goes

| Run | fps | ms/frame | preparing | "on the GPU" | settle wait | refused/frame | card "busy" | frames > 50 ms / > 100 ms |
|---|---|---|---|---|---|---|---|---|
| DLSS Balanced | 19.9 | 50.2 | 13.7 | 25.7 | 25.8 | 0.65 | 97 % | 4,423 / 163 in 95 s |
| DLSS Performance | 20.5 | 48.9 | 13.2 | 28.1 | 27.3 | 0.81 | 98 % | 3,044 / 136 in 77 s |

- **A smaller scene did not help.** DLSS Performance renders about a quarter fewer pixels than Balanced, and the
  frame stayed at 49-50 ms. What the card does per frame is not what limits it.
- **The submitting thread waits for the card about 27 ms a frame, and that is nearly all of "on the GPU".**
  The log's own breakdown: `of the waiting for the card in settles, per frame, by what settled: ... title
  memory read 27.2` (`a fill of upload memory`), with `submissions refused for the card's steps: 0.87 a copy at
  its place in a list writes what it reads, or reads or writes what it writes` (`BEHIND_PLACED` in
  `host/card_steps.rs`). Each refusal drains every flight before the submission is prepared, so the CPU and the
  card take turns instead of overlapping. The card reads as 97-99 % "busy" because work of ours is queued the
  whole time, not because it is computing all of it.
- The preparing itself is 13 ms, well under the title's 33.3 ms: on this CPU the submitting thread is not the
  wall in ordinary gameplay (it is in the heaviest scenes: 44 ms preparing at 11,800 draws, one second seen).
- On the RTX 4070 SUPER of `findings.md` the same wait was 9-14 ms a frame (0.2-0.5 refusals of about 30 ms).
  A card that drains its queue more slowly pays more for every drain: on this card it is the largest cost.

## What to try first

`VICTORY_PLACED_READS=1` is the switch written for this case: a fill behind a copy at its place reads the
copy's source on the card instead of the submission waiting. Off in the launcher because in two of four runs
on the RTX 4070 SUPER a character's skin was drawn as coloured noise; the guard `placed_read_on_cpu` was added
for the cause found since, "not tested enough to be on". To test: the same part of the prologue with
`-More @{VICTORY_PLACED_READS='1'}`, compare the settle wait and the frame time with the table above, and look
at faces, skin and the water around boats.

## Also seen

- **Things appear late at a scene's start** (buildings, a face, for some seconds). No draw is dropped for want
  of a pipeline after the loading screen (`being made` stays 0); all draws dropped are the ray-tracing passes
  left out on purpose. The late ones are the title's own streaming, unpacked on the CPU by threads below normal
  priority (`VICTORY_DSTORAGE_PRIORITY=-1`).
- **Hair and fur look broken**, glass reflects wrongly, a door showed black: glass and dark places follow from
  ray tracing being off (README). Hair is not in the known list; its dithered transparency is resolved by the
  upscaler, so a sharper DLSS mode is worth comparing.
- **The frame recorder ends the title on this PC** (diagnostics build, `VICTORY_RECORD`): no message, no event
  in Windows' log, right after `lists are recorded from now on`. 32 GB of RAM and a page file Windows manages;
  the title alone commits about 48 GB, the recorder several more.
- The card's memory is not short in these minutes: 8.9 GB in use of a 10.7 GB budget, room in the texture queue.
