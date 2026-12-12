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
function Snapshot([string]$name,[string]$manifest,[string]$tb,[string[]]$config) {
  $p=@();foreach($x in $config){$p+=@('--param',$x)}
  & $python -B "$learn/common/lpu_single_job.py" "$full/$name" $python -B "$learn/vmodel_main_icu_merge_20261201/scripts/v1_xsim.py" $root WORK $manifest "sim/program_load/$tb.sv" --marker '^PASS ' @p
}
try {
  Check 'static' { & $python -B sim/miu/static_check.py --out "$full/static" }
  Check 'ordered-xvlog' { & $python -B sim/miu/compile_manifests_xsim.py | Tee-Object -FilePath "$full/manifests.log" }
  Check 'SXM-MEM-diagonal' { & $python -B scripts/test_sxm_mem_buffered.py --sim xsim --out "$full/sxm" }
  foreach($m in 4,6,8){
    foreach($t in 2,4){Check "geometry-$m-$t" {Snapshot "geometry-$m-$t" rtl/filelist_product.f top_profile_tb @("M=$m","T=$t")}}
    foreach($kind in 'relay','load'){Check "$kind-$m" {Snapshot "$kind-$m" "sim/program_load/filelist_bparallel_$kind.f" "bparallel_${kind}_tb" @("M=$m")}}
  }
  Check 'native-chain' { & powershell -NoProfile -ExecutionPolicy Bypass -File sim/program_load/run_fu_chain.ps1 -Build "$full/native-build" -Results "$full/native" -Mode macro -M 6 }
  # Keep the W3 oracle intact. The overlay only drives Peer CSR/TCM stimulus.
  $mixed=Join-Path $full 'w3_peer.f'
  @((Get-Content -LiteralPath 'rtl/filelist_product.f')+'sim/miu/ddr4_dual_channel.sv'+'sim/miu/miu_system_tb.sv') | Set-Content -LiteralPath $mixed -Encoding ascii
  Check 'W3-Peer' {
    & $python -B "$learn/common/lpu_single_job.py" "$full/w3_peer" $python -B "$learn/vmodel_main_icu_merge_20261201/scripts/v1_xsim.py" $root WORK $mixed sim/miu/bparallel_mixed_peer_tb.sv --arg CASE=W3 --marker '(?s)PEER_MIX_CHECKED .*PASS scope=DMA_boundary case=W3 '
  }
  foreach($size in 16,32){
    $m=if($size -eq 16){4}else{6};$t=$size/8
    Check "product-$size" { & $python -B sim/miu/run_weight_xsim.py --m $m --t $t --cases W1,I_RECOVERY,QCTL,FU_LOCAL,FU_DIAG,W3,W3_PREFILL,W4,P_PLANE,BALANCE,HOL,BG_PAR,EXP_PAR --scratch $full }
  }
} finally { Pop-Location }
if($fail.Count){throw ("Failed checks: "+($fail -join ', '))}
