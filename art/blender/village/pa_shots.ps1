param([string]$Prefix = "after", [string]$Views = "")
# Real-game shots from one load: the same cameras before and after. Run from the repository root.
$all = "plaza@11:2:30,plaza@17.6:2:30,village@11:2:30,village@17.6:2:30,village-far@17.6:2:30,site@11:2:30," +
       "b-jar@11:2:30,b-jar@11:2:30:near,b-jar@17.6:2:30,b-pots_a@11:2:30,b-pots_a@11:2:30:near,b-pot_tall@11:2:30,b-pot_tall@11:2:30:near,b-basket@11:2:30,b-basket@11:2:30:near," +
       "b-lantern_post@11:2:30,b-lantern_post@11:2:30:near,b-lantern_post@17.6:2:30,b-lantern_post@19.5:2:30,b-totem_prayer@11:2:30,b-totem_prayer@11:2:30:near,b-totem_prayer@17.6:2:30,b-totem_prayer@19.5:2:30"
if ($Views -ne "") { $all = $Views }
$out = "build/props/$Prefix"
New-Item -ItemType Directory -Force $out | Out-Null
Push-Location game
$log = godot_console --rendering-driver vulkan -- --view=village --shot=$out/x.png --shot-size=2560x1440 --timescale=0 --no-mission --village-totems --perf-views=$all --views-out=$out --views-prefix=$Prefix --views-clean 2>&1
$log | Out-File -Encoding utf8 "..\$out\views.log"
($log | Select-String -Pattern "SCRIPT ERROR|ERROR: |perf-views: buildings|village kit: .* has|no material" | Select-Object -First 12 | ForEach-Object { $_.Line }) -join "`n"
git checkout default_bus_layout.tres 2>$null
Pop-Location
(Get-ChildItem $out -Filter *.jpg | Measure-Object).Count
