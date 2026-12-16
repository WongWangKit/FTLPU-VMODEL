# Run native/compact macro against the CSR I-ring. The machine-wide gate and
# content-addressed XSim runner retain per-run traces without cloning snapshots.
param([Parameter(Mandatory=$true)][string]$Build,[Parameter(Mandatory=$true)][string]$Results,
      [ValidateSet('native','macro','sxm','geometry')][string]$Mode='native',
      [ValidateSet(2,4)][int]$T=4)
$ErrorActionPreference='Stop'
if($Mode -ne 'geometry' -and $T -ne 4){throw 'native_chain_tb models the four-tile physical datapath'}
$repo=(Resolve-Path "$PSScriptRoot/../..").Path
$learn=(Resolve-Path "$repo/../../learn").Path
foreach($p in @($Build,$Results)){
  if(![IO.Path]::GetFullPath($p).StartsWith('D:\LPU-scratch\',[StringComparison]::OrdinalIgnoreCase)){throw 'Choose new directories inside D:\LPU-scratch'}
  if(Test-Path -LiteralPath $p){throw "Directory exists: $p"}
  New-Item -ItemType Directory -Path $p | Out-Null
}
$manifest=Join-Path $Build 'sources.f'
$src=Get-Content -LiteralPath "$repo/rtl/filelist_product.f"
if($Mode -ne 'geometry'){$src+= 'sim/miu/ddr4_dual_channel.sv'}
$src | Set-Content -LiteralPath $manifest -Encoding ascii
$tb=if($Mode -eq 'geometry'){'top_profile_tb'}else{'native_chain_tb'}
foreach($case in $(if($Mode -in 'macro','sxm'){@(0,1)}else{@(0)})){
  $v=@()
  if($Mode -eq 'geometry'){$v+=@('--param',"T=$T")}
  elseif($Mode -eq 'sxm'){
    $v+=@('--arg','SXM_FIFO')
    if($case -eq 1){$v+=@('--arg','SXM_DIAGONAL')}
  }elseif($case -eq 1){$v+=@('--arg','STREAM_MXM')}
  & python -B "$learn/vmodel_main_icu_merge_20261201/scripts/v1_admit.py" "$Results/case$case" (Get-Command python).Source -B "$learn/vmodel_main_icu_merge_20261201/scripts/v1_xsim.py" $repo WORK $manifest "sim/program_load/$tb.sv" --marker '^PASS ' @v
  if($LASTEXITCODE){exit $LASTEXITCODE}
}
