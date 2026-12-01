# Starts your own copy of the title on foxhound with the settings tested on an RTX 4070 SUPER (Series X profile,
# 2560x1440 output, DLSS Quality when NVIDIA Streamline is set up).
#
#   .\scripts\play-foxhound.ps1 -Exe 'D:\MyDump\game_scarlett_master.exe'
#   .\scripts\play-foxhound.ps1 -Exe ... -Dlss off            the title's own upscaling, no DLSS
#   .\scripts\play-foxhound.ps1 -Exe ... -Dlss balanced -FrameGen
#   .\scripts\play-foxhound.ps1 -Exe ... -SeriesS             Series S profile (1280x720 inside, faster, softer)
#   .\scripts\play-foxhound.ps1 -Exe ... -Build diag          diagnostics build (slower; captures, timelines)
#   .\scripts\play-foxhound.ps1 -Exe ... -More @{VICTORY_AMBIENT_SPECULAR='0'}   add or override switches
#   .\scripts\play-foxhound.ps1 -Exe ... -PrepareOnly         translate shaders and compile pipelines, do not start
#   .\scripts\play-foxhound.ps1 -Exe ... -NoPrepare           start at once (the run compiles what is missing: stutter)
#   .\scripts\play-foxhound.ps1 -Exe ... -NoProgressWindow    no window with a 0-100 % bar while pipelines compile
#
# Before the title starts, the launcher translates the title's shaders (a few minutes, once per build of foxhound
# and per set of switches) and compiles every pipeline earlier runs asked for (minutes after a new build or driver,
# seconds otherwise). Both use the very switches of the run: translations made with other switches are not found
# by the run, which then translates and compiles while you play.
#
# Build first (README). Run from a normal window, not as administrator. Each run writes a log to
# %LOCALAPPDATA%\victory\logs. Every VICTORY_... switch is described in a comment where the code reads it.
param(
    [Parameter(Mandatory)][string]$Exe,
    [ValidateSet('diag', 'release')][string]$Build = 'release',
    [switch]$SeriesS,
    # 1440: output and scene 2560x1440 (Series X, the image is patched); 1080to1440: scene 1920x1080 upscaled by
    # the title; 4k: the stock Series X output (3840x2160).
    [ValidateSet('1440', '1080to1440', '4k')][string]$Res = '1440',
    # DLSS Super Resolution in place of the title's upscaling; needs NVIDIA Streamline (README).
    [ValidateSet('off', 'dlaa', 'quality', 'balanced', 'performance')][string]$Dlss = 'balanced',
    # DLSS Frame Generation (RTX 40 or later, hardware-accelerated GPU scheduling on); needs DLSS.
    [switch]$FrameGen,
    # Frames begin every 1/Fps s whatever the title asks (it asks 1/30); the frame time is the layer's limit.
    [ValidateRange(1, 1000)][int]$Fps = 0,
    [switch]$PrepareOnly,
    [switch]$NoPrepare,
    [switch]$NoProgressWindow,
    [hashtable]$More = @{}
)
$repo = Split-Path $PSScriptRoot -Parent
$settings = @{
    # Submission and copy machinery
    VICTORY_THIN = '1'; VICTORY_JOIN_PARTS = '8'; VICTORY_RELAY = '2'; VICTORY_RELAY_COPY = '1'; VICTORY_WIDE_BACK = '1'
    VICTORY_CARD_REHASH_RUNS = '1'; VICTORY_JOIN_COPIES = '1'; VICTORY_CARD_STEPS = '2'; VICTORY_CARD_AWAKE = '1'
    VICTORY_CARD_BUFFERS_MIN_KB = '64'; VICTORY_INDIRECT_WINDOW = '1'; VICTORY_INDIRECT_BATCH = '2'
    VICTORY_UPLOAD_AHEAD = '1'; VICTORY_SHOW_AFTER = '1'; VICTORY_MAP_THREADS = '1'
    # Shader writes into big write-combined copies stay on the card (-5 ms a frame)
    VICTORY_WC_NO_BACK = '1'; VICTORY_WC_NO_BACK_MIN_KB = '1024'
    # The title's page-mapping copies kept without Windows views (no cutscene freezes at scene cuts)
    VICTORY_SOFT_VIEWS = 'copies'
    # Textures: pool with no blocks made ahead, 16 ms a pass, no catch-up, levels not on demand (sharp)
    VICTORY_TEXTURE_POOL = '1'; VICTORY_RIPE_BLOCKS = '0'; VICTORY_TEXTURE_NO_WAIT = '1'; VICTORY_TEXTURE_CATCHUP = '0'
    VICTORY_TEXTURE_STAGE_MS = '16'; VICTORY_LEVELS_ON_DEMAND = '0'
    VICTORY_PRELUDE_UPLOADS = '1'; VICTORY_SHOW_NEW_LATER = '1'; VICTORY_POOL_SMALL = '0'; VICTORY_TABLED_REREAD = '1'
    VICTORY_QUEUE_HOST_TEXTURES = '0'
    # A frame's texture passes within 8 ms together; helpers woken at each submission's start (PR #13)
    VICTORY_TEXSPK_PASS_MS = '8'; VICTORY_PASSES_HOT = '1'
    VICTORY_SUBMIT_SPLIT = '1'; VICTORY_ASK_FIRST = '1'; VICTORY_OFF_LINE = '1'
    # Write faults without the guards' lock (issue #8): title threads waited 13-17 ms a frame; 2-3 % faster
    VICTORY_FAULT_UNLOCKED = '1'
    # Stores into guarded memory done beside the guard; blocks written again and again left open for 50 ms
    # (2026-11-28: waits for the guards 8.7 -> 2.5 ms a frame, changes of protection 14.3 -> 8.7 ms)
    VICTORY_STORE_BESIDE = '1'; VICTORY_GUARD_HOT = '50'
    # Descriptor heaps' records
    VICTORY_HEAP_SYNC_FIRST = '1'; VICTORY_SYNC_IN_PLACE = '1'; VICTORY_SPANS_QUICK = '1'; VICTORY_SYNC_FINE = '1'
    VICTORY_HEAP_SYNC_AT_SUBMIT = '1'
    # The layer's own threads that a frame waits for run above normal priority (one run each: cutscene frame time
    # mean 37.2 -> 36.6 ms, worst second 74.8 -> 63.8, median unchanged)
    VICTORY_HELPER_PRIORITY = '1'
    # Light without the title's ray tracing: an estimate of indirect light and of reflections
    VICTORY_AMBIENT = '0.8'; VICTORY_AMBIENT_AIR = '1.5'; VICTORY_AMBIENT_SPECULAR = '1'
    # Kept reflections no brighter than half the light around, and the light of particles and dust in a room's air at
    # most 4 times it (white eyes, oily floors and specks; ported from ProjectLeonida/mandy, GPL-3.0)
    VICTORY_REFLECT_MOST = '0.5'; VICTORY_AMBIENT_ALPHA = '4'
    # Pixel programs keep the console's early depth test
    VICTORY_EARLY_DEPTH = '1'
    # Left out: the decal heap's defragmentation (5.6 ms of GPU a frame), the heat-haze pass (smeared blocks), the water's
    # tiled light (5dc3b..., 6f225...: darker, bluer water) and the reflective caustics' resolve (34fb5...): on an RTX 3060
    # driving the boat 15.4-15.8 -> 16.2-16.5 fps (2026-12-01)
    # and the motion blur's first pass (CS_MotionBlurDownSample*, four variants): it blurs by one frame's movement, so
    # at 15-25 fps its smears are long and break into blocks on camera turns (ProjectLeonida/mandy, voidopcode/vilocity)
    VICTORY_LEAVE_OUT = '02384a60fda6f2d0,731a39171b568298,5dc3b25986622949,6f225b641c5b0708,34fb51b8a0312e82,51e19585b4753814,aaabcd7a8ec90db8,9f3ecb8d133084bf,2a00e6082220d9a5'
    # Pipelines the title makes are written down, so `victory warm` can make them ahead
    VICTORY_PIPELINE_BOOK = '1'
    # Texture prefetch throttled below 1 GB of free RAM instead of 3: a 32 GB PC sits at 2.7-2.9 GB in play, so it
    # stayed throttled all session and 10,000-15,000 textures waited for a minute (faces and objects black)
    VICTORY_PRESSURE_PHYS_MB = '1024'
}
# NVIDIA: a new texture is shown at once. Held back (its slot on the neutral texture until the lists sent before it
# had run, a guard against AMD device losses) a face at a camera cut was a dark mask for a frame; off on an RTX 3060,
# none seen in a session and no loss (2026-12-01)
if (@(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object Name) -match 'NVIDIA') {
    $settings.VICTORY_SHOW_NEW_LATER = '0'
}
if (-not $SeriesS) {
    if ($Res -eq '1440') { $settings.VICTORY_NATIVE_1440P = '1' }
    elseif ($Res -eq '1080to1440') { $settings.VICTORY_RENDER_1080P = '1' }
}
if ($Dlss -ne 'off') {
    $sl = if ($env:VICTORY_STREAMLINE_DIR) { $env:VICTORY_STREAMLINE_DIR } else { 'C:\dev\sdk\streamline-sdk-v2.14.16\bin\x64' }
    if (Test-Path (Join-Path $sl 'sl.interposer.dll')) {
        $settings.VICTORY_DLSS = '1'; $settings.VICTORY_DLSS_MODE = $Dlss; $settings.VICTORY_STREAMLINE_DIR = $sl
        if ($FrameGen) { $settings.VICTORY_FRAMEGEN = '1' }
    } else {
        Write-Host "No NVIDIA Streamline in $sl (set VICTORY_STREAMLINE_DIR, see README): running without DLSS."
    }
}
if ($Fps -gt 0) { $settings.VICTORY_FRAME_INTERVAL_US = [string][int][math]::Round(1000000 / $Fps) }
foreach ($k in $More.Keys) { $settings[$k] = $More[$k] }
$console = if ($SeriesS) { 'series-s' } else { 'series-x' }

$victory = Join-Path $repo "target\$Build\victory.exe"
if (-not (Test-Path $victory)) { Write-Host "No $victory. Build it first (README)."; return }
if (-not (Test-Path -LiteralPath $Exe)) { Write-Host "No $Exe."; return }
# A folder in place of the executable: the one .exe in it (of several, the one whose name begins with 'game').
if (Test-Path -LiteralPath $Exe -PathType Container) {
    $found = @(Get-ChildItem -LiteralPath $Exe -Filter *.exe -File)
    if ($found.Count -gt 1) { $found = @($found | Where-Object Name -like 'game*') }
    if ($found.Count -ne 1) { Write-Host "$Exe is a folder without one clear executable: give the title's .exe."; return }
    $Exe = $found[0].FullName
}
# Switches left over in this window are cleared; path settings stay (victory.toml gives them otherwise).
$paths = 'VICTORY_CONFIG', 'VICTORY_GAME_DIR', 'VICTORY_CACHE_DIR', 'VICTORY_DATA_DIR', 'VICTORY_STREAMLINE_DIR'
Get-ChildItem Env:VICTORY_* -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin $paths } | ForEach-Object { Remove-Item "Env:$($_.Name)" }
foreach ($k in $settings.Keys) { Set-Item "Env:$k" $settings[$k] }

$logs = Join-Path $env:LOCALAPPDATA 'victory\logs'; New-Item -ItemType Directory -Force $logs | Out-Null
if (-not $NoPrepare) {
    # The tools cannot ask the card as a run does: NVIDIA and Intel cards run waves of 32 lanes, AMD cards the
    # console's 64 (no setting). With several cards the run uses the fast one, which an NVIDIA card is taken to be.
    $cards = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object Name)
    if ($cards -match 'NVIDIA' -or -not ($cards -match 'AMD|Radeon')) { $env:VICTORY_HOST_WAVE = '32' }
    Push-Location $repo
    try {
        # Shaders: once per build and per set of switches (some change a translation; what is translated
        # already is found again, so a needless pass costs half a minute).
        $exeInfo = Get-Item $victory
        $stamp = "$($exeInfo.Length) $($exeInfo.LastWriteTimeUtc.Ticks) $env:VICTORY_HOST_WAVE " + (($settings.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ' ')
        $stampFile = Join-Path $env:LOCALAPPDATA "victory\prepared-$Build.txt"
        if ((Get-Content $stampFile -Raw -ErrorAction SilentlyContinue) -ne $stamp) {
            Write-Host 'Translating the title''s shaders (once per build: a few minutes, up to 15 on a first install; it uses the processor, not the card)...'
            & $victory shaders (Split-Path -Parent $Exe) 2>&1 | ForEach-Object { $l = "$_"; if ($l -match '^\d+ shaders in the cache') { Write-Host "  $l" } elseif ($l -notmatch '^\d{4}-\d\d-\d\dT') { $l } } | Select-Object -Last 3
            if ($LASTEXITCODE -eq 0) { [IO.File]::WriteAllText($stampFile, $stamp) }
        }
        Write-Host 'Compiling the pipelines earlier runs asked for (seconds, or minutes after a new build or driver)...'
        # A small window with a bar from 0 to 100 % while they compile (-NoProgressWindow: none). It reads
        # "<done> <all> <seconds>" from a file the lines below write, and closes when the step ends.
        $progressFile = Join-Path $env:TEMP "foxhound-warm-$PID.txt"
        Remove-Item $progressFile -ErrorAction SilentlyContinue
        $window = $null
        if (-not $NoProgressWindow) {
            $windowScript = @'
param([string]$Progress)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$f = New-Object Windows.Forms.Form
$f.Text = 'Foxhound: compiling pipelines'; $f.Size = New-Object Drawing.Size(480, 150); $f.TopMost = $true
$f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.StartPosition = 'CenterScreen'
$bar = New-Object Windows.Forms.ProgressBar
$bar.Location = New-Object Drawing.Point(20, 20); $bar.Size = New-Object Drawing.Size(420, 30)
$label = New-Object Windows.Forms.Label
$label.Location = New-Object Drawing.Point(20, 62); $label.Size = New-Object Drawing.Size(420, 40)
$label.Font = New-Object Drawing.Font('Segoe UI', 10); $label.Text = 'Starting...'
$f.Controls.Add($bar); $f.Controls.Add($label)
$t = New-Object Windows.Forms.Timer; $t.Interval = 1000
$t.Add_Tick({
    $words = "$(Get-Content $Progress -ErrorAction SilentlyContinue)" -split ' '
    if ($words.Count -lt 3) { return }
    $done = [double]$words[0]; $all = [double]$words[1]; $spent = [double]$words[2]
    if ($all -le 0) { return }
    $p = [int][Math]::Floor(100 * $done / $all); $bar.Value = [Math]::Min(100, $p)
    $left = if ($done -gt 0) { ($all - $done) * $spent / $done } else { 0 }
    $rest = if ($left -ge 90) { 'about {0:0} min left' -f ($left / 60) } else { 'about {0:0} s left' -f $left }
    $label.Text = '{0} %   ({1:N0} of {2:N0}, {3})' -f $p, $done, $all, $rest
})
$t.Start(); [void]$f.ShowDialog()
'@
            # (powershell's own -WindowStyle Hidden hides its console only; Start-Process's would hide the form too)
            $windowFile = Join-Path $env:TEMP 'foxhound-warm-window.ps1'
            [IO.File]::WriteAllText($windowFile, $windowScript)
            $window = Start-Process powershell -PassThru -ArgumentList '-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', $windowFile, '-Progress', $progressFile
        }
        try {
            & $victory warm 2>&1 | ForEach-Object {
                $l = "$_"
                if ($l -match '^(\d+) of (\d+), (\d+) s') { Write-Host "  $l"; [IO.File]::WriteAllText($progressFile, "$($Matches[1]) $($Matches[2]) $($Matches[3])") }
                elseif ($l -notmatch '^\d{4}-\d\d-\d\dT') { $l }
            } | Select-Object -Last 2
        } finally {
            if ($window -and -not $window.HasExited) { Stop-Process -Id $window.Id -ErrorAction SilentlyContinue }
            Remove-Item $progressFile -ErrorAction SilentlyContinue
        }
    } finally { Pop-Location; Remove-Item Env:VICTORY_HOST_WAVE -ErrorAction SilentlyContinue }
}
if ($PrepareOnly) { return }
$log = Join-Path $logs ('foxhound-{0:yyyyMMdd-HHmmss}.log' -f (Get-Date))
$writer = [IO.StreamWriter]::new($log, $false, [Text.UTF8Encoding]::new($false)); $writer.AutoFlush = $true
$writer.WriteLine("# console=$console build=$Build switches: " + (($settings.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ' '))
Write-Host "Log: $log"
Push-Location $repo   # victory.toml is read from here
try { & $victory run $Exe --console $console --execute 2>&1 | ForEach-Object { $line = "$_"; $writer.WriteLine($line); $line } }
finally { Pop-Location; $writer.Dispose() }
