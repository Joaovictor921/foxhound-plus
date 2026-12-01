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

## Taking the wait away: tried, no gain, and the title stops progressing

`VICTORY_PLACED_READS=1` is the switch written for this wait: a fill behind a copy at its place reads the copy's
source on the card instead of the submission waiting. Two runs in the prison part of the prologue, same settings:

| Run | fps | ms/frame | preparing | settle wait | refused/frame | settled for |
|---|---|---|---|---|---|---|
| `VICTORY_PLACED_READS=1` | 18.8 | 53.3 | 12.8 | 31.9 | 1.00 | title memory read 31.7 |
| and `VICTORY_PLACED_AHEAD_OK=1` | 20.1 | 49.7 | 14.0 | 9.2 | 0.00 | lists in the air 8.5 |
| both, DLSS Performance | 19.7 | 50.7 | 15.4 | 8.6 | 0.00 | lists in the air |

With the wait gone, a quarter fewer pixels still gave nothing (19.7 fps, the card 95-99 % "busy"): what keeps
the card's queue full is not the resolution. Fixing the stall below would not buy frame rate on this card.

- **`VICTORY_PLACED_READS` alone made it worse.** Its guard `placed_read_on_cpu` refused a submission every
  frame instead of 0.65-0.87. A counter added for it (the log line `submissions with a step reading a copy at
  its place's destination ... ahead of it / behind it`) put all of them on one kind: **fills ahead of the
  copy** (0.96-1.00 a frame, nothing behind it). A step ahead of the copy is to read what was there before it,
  so `VICTORY_PLACED_AHEAD_OK=1` (new, off) lets those through and keeps refusing the ones behind.
- **With both, no submission was refused** and the wait fell from ~27 ms to ~9 ms a frame, but the frame rate
  did not move: the card then had work of ours queued all the time (`nothing of ours queued 0.0 ms`) and the
  landing thread waited ~34 ms a frame for it. Once the CPU and the card overlap, at 1440p with DLSS Balanced
  this card is the wall in this scene.
- **In the first two runs the title stopped progressing** where the player follows a guard to the cells: the
  character stood at the bars and the scene did not go on. In the third (both switches, DLSS Performance) the
  same player went past it into the next chapter, as in the runs without them: the switches are not shown to
  cause it, nor cleared of it. No visual fault was seen in the three recordings (skin, faces). The switches
  stay off because they buy nothing on this card.

## The Series S profile: the first real gain

Same settings, `-SeriesS` (the title draws as on the smaller console), no other switch, about six minutes from
the cell to the robbery:

| Run | fps | ms/frame | preparing | settle wait | refused/frame | draws |
|---|---|---|---|---|---|---|
| Series X, DLSS Balanced | 19.9 | 50.2 | 13.7 | 25.8 | 0.65 | ~5,000 |
| Series S, DLSS Balanced | 25.9 | 38.7 | 18.0 | 13.2 | 0.45 | 3,082 |

- Per minute 22-28 fps in the prison; the robbery (9,600 draws) still falls to 15 fps with 39.5 ms preparing:
  in the heaviest scenes the submitting thread is the wall whatever the card.
- No visual fault in the recording; the player went past the guard into the next chapter.

## Faces and objects black or flickering: two causes, both fixed (2026-12-01)

The page file was raised to 32-48 GB first (commit limit 63 GB): with Windows' 8.7 GB the commit left was about
1 GB, `critical_commit` held texture prefetch to 16 MB a frame, and faces showed only hair and lips.

- **Free RAM, not commit, then kept prefetch throttled.** `residency::next_pressure` begins at 3 GB of free RAM
  and ends at 5. On 32 GB the title leaves 2.7-2.9 GB free in play, so pressure began a minute in and never ended:
  10,000-15,000 textures picked by index waited for over a minute in the cell scene (people and objects drawn
  black, then right). `VICTORY_PRESSURE_PHYS_MB` (new; 3072 when unset) moves that floor; at 1024, with 17-23 GB of
  commit left, a backlog of 19,600 fell to 2,700 in 40 s against over 70 s before. Free RAM still fell under 1 GB
  twice in eleven minutes (pressure, then cleared once). The launchers now set 1024.
- **A face at a camera cut was a dark mask with white eyes for one frame.** Seen frame by frame in a recording:
  the frame after the cut, then right. `VICTORY_SHOW_NEW_LATER=1` (on in the launchers, ported from an AMD fork
  against device losses) holds a slot whose texture was made while earlier lists ran on the neutral texture until
  they finish: 3,083 such slots in five minutes. Off, six minutes on the Series X profile with no dark face and no
  loss. The launchers turn it off on NVIDIA cards only.

## The Series S profile's faults

In the same days the Series S profile showed what Series X did not: people in the yard's fog as dark silhouettes,
faces flickering. The yard was not reached again with its volumetric light left out, so whether that fix (below)
or the profile itself is to blame is open. On the boat it was not faster: 20.7 fps against 22.5 on Series X (the
Series X run shorter, mostly cutscene). Series X stays the profile to play.

- On 32-lane cards the untiled `CS_TransmissionVolumetrics` the Series S profile uses (`6871d6e4b3ac9a10`) was
  refused ("no wave32 lowering") and its dispatches dropped every frame; its digest is now among the programs whose
  branches are taken wave-wide (17 branches), and it translates. `CS_CollectTriangles_Meshlets`
  (`6b82bc7d22016cb5`) is still refused: its own LDS is the whole 32 KiB of a host group.

## Where the card's time goes (timing run, Series X, opening)

`VICTORY_GPU_TIMING=1` in the diagnostics build: the title's commands took 32-34 ms of the card a frame, spread
over some 930 kinds; the longest kind 2.4 ms a frame (an indirect draw), no translated program far out of line.
Indirect commands and dispatches are 28 of the 33 ms, work that does not shrink with the resolution (why DLSS
Performance gave nothing). The layer's own copies were 1.7 ms. On this card the Series X profile's ceiling is the
title's own work: about 20-22 fps with the picture right.

## A translation closer to the console's on 32-lane cards (2026-12-01)

The 752 compute programs of one run, translated as on a 32-lane host (NVIDIA): 102 console wave64 programs need
a retry; 23 ended "local waves (APPROXIMATE)", each half-wave giving its own results where the console's wave
gives one. 18 of them translate exactly with their per-lane branches taken wave-wide; 16 are now (`exact_on_32` in
`victory-shader/src/emit/mod.rs`, `VICTORY_WAVE_EXACT=0` turns it off): the irradiance cache (three programs), the
hair's shadow masks, the world-space light clusters, the sky probe's fallbacks, a decal resolve, the mip scans and
others. The particle light atlas's two are left out (they lost the card wave-wide before). Five shadow and decal
programs stay approximate. Five minutes on the boat, no loss; 16.2-16.6 -> 15.0-15.8 fps.

## Two limits on the light, from ProjectLeonida/mandy (GPL-3.0)

Without the ray structures the title's rays find the sky from everywhere. Two of its results keep that:

- `CS_UpdateHistory`'s kept reflections: bounded to `VICTORY_REFLECT_MOST` (0.5) times the light around, colours far
  from grey pulled to it (white eyes, an oily sheen on floors). mandy's `LEONIDA_REFLECT_MOST`, after
  maren-halv/VIctory-DXR.
- `CS_SpatialFilterAlpha`'s volume, the light of particles and dust: bounded to `VICTORY_AMBIENT_ALPHA` (4) times it
  (specks all over rooms). mandy's `LEONIDA_AMBIENT_ALPHA`, from KyleS98/VIctory-Neo.
- A cell of the air's light that is no number is zeroed (black or white patches), after voidopcode/vilocity via mandy.

Both run (the log names roles `Reflect` 1484x835 and `Alpha` 32x16); the opening cutscene's close-ups were clean and
the frame rate the same (25.3 against 25.9 fps). The launchers set both.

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
