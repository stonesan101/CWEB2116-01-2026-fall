# Story #17 helper: runs the guide's steps 5-7 on the approved sample dataset.
# Run from the ml-object-classifier folder with the venv active:
#   .\tools\run_story17.ps1 -Source "<the .zip file OR the already extracted poki-sample-cards-v1 folder>"
# Nothing here touches Git. Data stays in C:\ml-data (outside OneDrive and the repo).
param([Parameter(Mandatory=$true)][string]$Source, [string]$Who = "mussals")
$ErrorActionPreference = "Stop"
$base = "C:\ml-data"
New-Item -ItemType Directory -Force $base | Out-Null
if (-not (Test-Path "$base\raw")) {
  $src = $Source
  if ($Source -like "*.zip") { Expand-Archive $Source -DestinationPath $base; $src = "$base\poki-sample-cards-v1" }
  Copy-Item "$src\raw" "$base\raw" -Recurse
}

# Step 4: wrong-class photos (found by looking at every photo) -> move to the right class
Move-Item "$base\raw\flarefin-002\aa_s2_017.jpg" "$base\raw\sparkit-001\aa_s2_017.jpg"
Move-Item "$base\raw\mossling-003\aa_s2_017.jpg" "$base\raw\ripplet-004\aa_s2_017.jpg"

# Step 5: clean
foreach ($d in "clean","poki-cards-v1") { if (Test-Path "$base\$d") { throw "$base\$d already exists - delete it or rename it first" } }
python tools\clean_images.py --source "$base\raw" --dest "$base\clean" --report "$base\clean_report.csv"

# Manual-review removals (confirm them by looking at the photos!)
$log = @("file,class,reason,who")
$log += "aa_s2_017.jpg,flarefin-002,wrong class (Sparkit card) - moved to sparkit-001,$Who"
$log += "aa_s2_017.jpg,mossling-003,wrong class (Ripplet card) - moved to ripplet-004,$Who"
$rm = @(
  @("flarefin-002","bb_s2_017.jpg","photo of a (fake) student ID - personal information"),
  @("flarefin-002","bb_s1_016.jpg","unusable: extremely blurry"),
  @("mossling-003","bb_s1_016.jpg","unusable: extremely blurry"),
  @("ripplet-004","bb_s1_016.jpg","unusable: extremely blurry"))
foreach ($r in $rm) { Remove-Item "$base\clean\$($r[0])\$($r[1])"; $log += "$($r[1]),$($r[0]),$($r[2]),$Who" }
$log | Set-Content "$base\removal_log.csv"

# Steps 6-7: split + verify
python split_dataset.py --source "$base\clean" --dest "$base\poki-cards-v1" --val-ratio 0.15 --test-ratio 0.15 --seed 42
python tools\check_splits.py --root "$base\poki-cards-v1"
