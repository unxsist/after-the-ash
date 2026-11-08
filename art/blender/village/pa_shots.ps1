param([string]$Prefix = "after", [string]$Views = "", [switch]$Import)
# Real-game shots from one load: the same cameras before and after. Run from the repository root.
# Views: view@hour:quality:frames[:tags]. Props: p-ID[-N] holds the Nth copy nearest the plaza in the middle of the picture (tags altNN, tiltNN, headNN, near).
$all = "plaza@11:2:30,plaza@17.6:2:30,village@11:2:30,village@17.6:2:30,village-far@17.6:2:30,site@11:2:30," +
       "p-jar@11:2:30,p-jar@11:2:30:near,p-jar@17.6:2:30,p-pots_a@11:2:30,p-pots_a@11:2:30:near,p-pot_tall@11:2:30,p-pot_tall@11:2:30:near,p-basket@11:2:30,p-basket@11:2:30:near," +
       "p-lantern_post@11:2:30,p-lantern_post@11:2:30:near,p-lantern_post@17.6:2:30,p-lantern_post@19.5:2:30,p-totem_prayer@11:2:30,p-totem_prayer@11:2:30:near,p-totem_prayer@17.6:2:30,p-totem_prayer@19.5:2:30"
if ($Views -ne "") { $all = $Views }
$out = "build/props/$Prefix"
New-Item -ItemType Directory -Force $out | Out-Null
Push-Location game
if ($Import) { godot_console --headless --import 2>&1 | Out-Null }
$log = godot_console --rendering-driver vulkan -- --view=village --shot=$out/x.png --shot-size=2560x1440 --timescale=0 --no-mission --village-totems --perf-views=$all --views-out=$out --views-prefix=$Prefix --views-clean --views-timeout=420 2>&1
$log | Out-File -Encoding utf8 "..\$out\views.log"
($log | Select-String -Pattern "SCRIPT ERROR|ERROR: |copies of|village kit: .* has|no material" | Select-Object -First 16 | ForEach-Object { $_.Line }) -join "`n"
git checkout default_bus_layout.tres 2>$null
Pop-Location
(Get-ChildItem $out -Filter *.jpg | Measure-Object).Count
