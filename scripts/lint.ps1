[CmdletBinding()]
param([string]$Distribution='Ubuntu-22.04',[string]$Verilator='verilator')
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
$linuxRoot=(& wsl.exe -d $Distribution -- wslpath -a -u $repoRoot).Trim()
if($LASTEXITCODE -ne 0){throw 'Unable to resolve the repository in WSL.'}
foreach($top in @('bparallel_load_tb','program_mem_native_tb','program_frontends_tb','program_qctl_tb')){
  $manifest=if ($top -eq 'program_qctl_tb') {'sim/dist/qctl.f'} else {'sim/filelist.f'}
  & wsl.exe -d $Distribution --cd $linuxRoot -- $Verilator --lint-only --timing --Wall -Wno-fatal -f $manifest "sim/program_load/$top.sv" --top-module $top
  if($LASTEXITCODE -ne 0){throw "Verilator lint failed: $top"}
}
