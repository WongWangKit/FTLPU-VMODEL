# Windows acceptance entry point. One gate admission per compile/snapshot/run.
[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot/../..").Path
$learn=(Resolve-Path "$root/../../learn").Path
$python=(Get-Command python).Source
$full=[IO.Path]::GetFullPath($Out)
if(!$full.StartsWith('D:\LPU-scratch\',[StringComparison]::OrdinalIgnoreCase) -or (Test-Path -LiteralPath $full)){throw 'Use a new directory under D:\LPU-scratch'}
New-Item -ItemType Directory -Path $full | Out-Null
Push-Location $root
$fail=[Collections.Generic.List[string]]::new()
function Check([string]$name,[scriptblock]$job){
  & $job
  if($LASTEXITCODE -ne 0){$fail.Add($name);Write-Warning "$name failed; see its own log"}
}
try {
  Check 'static' { & $python -B sim/miu/static_check.py --out "$full/static" }
  Check 'ordered-xvlog' { & $python -B sim/miu/compile_manifests_xsim.py | Tee-Object -FilePath "$full/manifests.log" }
  Check 'SXM-MEM-diagonal' { & $python -B scripts/test_sxm_mem_buffered.py --sim xsim --out "$full/sxm" }
  foreach($test in 'load','relay','overlap'){
    Check "I-$test" { & $python -B sim/dist/i_xsim.py "$full/i-$test" $test }
  }
  Check 'native-chain' { & powershell -NoProfile -ExecutionPolicy Bypass -File sim/program_load/run_fu_chain.ps1 -Build "$full/native-build" -Results "$full/native" -Mode macro }
  Check 'QCTL' { & $python -B sim/dist/qctl_run.py "$full/qctl" }
  Check 'control' { & $python -B sim/dist/run.py "$full/control" control }
  foreach($t in 2,4){
    Check "geometry-$t" { & powershell -NoProfile -ExecutionPolicy Bypass -File sim/program_load/run_fu_chain.ps1 -Build "$full/gbuild$t" -Results "$full/g$t" -Mode geometry -T $t }
    Check "D-$t" { & $python -B sim/dist/d_xsim.py "$full/d$t" --tiles $t }
    Check "Native-$t" { & $python -B sim/dist/run.py "$full/native$t" native --tiles $t }
    Check "system-$t" { & $python -B sim/dist/run.py "$full/top$t" system --tiles $t }
  }
  Check 'pair' { & $python -B sim/dist/run.py "$full/pair" system --pair }
} finally { Pop-Location }
if($fail.Count){throw ("Failed checks: "+($fail -join ', '))}
