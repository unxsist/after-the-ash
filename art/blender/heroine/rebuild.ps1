# Rebuilds the heroine on Windows with Blender's own Python (numpy is all sdf_body.py needs). From the repo root:
#   powershell -File art\blender\heroine\rebuild.ps1 [-Parts head,mantle] [-NoSdf] [-NoAnim]
# -Parts: the SDF parts to resample and decimate (default: all). -NoSdf: only the final Blender step.
param([string[]]$Parts = @(), [switch]$NoSdf, [switch]$NoAnim)
$bl = "C:\Program Files\Blender Foundation\Blender 5.2\blender.exe"
$py = "C:\Program Files\Blender Foundation\Blender 5.2\5.2\python\bin\python.exe"
$all = "head", "arm_r", "arm_l", "foot_r", "foot_l", "robe", "over", "sash", "mantle", "hair"
if ($Parts.Count -eq 0) { $Parts = $all }
$env:PYTHONUNBUFFERED = "1"
New-Item -ItemType Directory -Force art\work\heroine\log | Out-Null
if (-not $NoSdf) {
    $jobs = foreach ($p in $Parts) {
        Start-Process $py -ArgumentList "art\blender\heroine\sdf_body.py", $p -PassThru -NoNewWindow `
            -RedirectStandardOutput "art\work\heroine\log\sdf_$p.txt" -RedirectStandardError "art\work\heroine\log\sdf_$p.err"
    }
    $jobs | Wait-Process
    $jobs = foreach ($p in $Parts) {
        Start-Process $bl -ArgumentList "-b", "--python", "art\blender\heroine\build.py", "--", "--proc-only", $p, "--reproc" -PassThru -NoNewWindow `
            -RedirectStandardOutput "art\work\heroine\log\proc_$p.txt" -RedirectStandardError "art\work\heroine\log\proc_$p.err"
    }
    $jobs | Wait-Process
    foreach ($p in $Parts) { Get-Content "art\work\heroine\log\proc_$p.txt" | Select-String "tris \(" }
}
$extra = @("-b", "--python", "art\blender\heroine\build.py", "--", "--blend", "art/work/heroine/heroine.blend")
if ($NoAnim) { $extra += "--no-anim" }
& $bl @extra 2>&1 | Select-String -Pattern "heroine:|hair cards|done in|Error|Traceback|error:|faces turned|motif" | ForEach-Object { $_.Line }
