# XSIM only, one Lane at a time. No full-chip elaboration.
param([string]$VivadoBin = "", [ValidateSet("exp", "recip", "both")][string]$Kind = "both")
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$run = Join-Path $root "build/vxm_special_ii1"
New-Item -ItemType Directory -Force -Path $run | Out-Null
function Invoke-XsimTool([string]$name, [string[]]$arguments) {
  if ($VivadoBin) { $name = Join-Path $VivadoBin $name }
  & $name @arguments
  if ($LASTEXITCODE -ne 0) { throw "$name returned $LASTEXITCODE" }
}
Push-Location $run
try {
  $files = Get-Content (Join-Path $root "sim/filelist.f") |
    Where-Object { $_ -match '^rtl/(core/lpu_pkg|vxm/lpu_vxm_(math_pkg|fp16_pkg|mul8x8|csa3_2|significand_multiplier|shared_float_multiplier|special_coefficient_multiplier|recip_linear_fixed|fp32_newton_multiplier|rsqrt_linear_fixed|fp32_rsqrt_correction|float_unpack|lut_sram|tile_pair_lut|special_alu))\.sv$' }
  $files += "rtl/vxm/lpu_vxm_special_pair_ii1.sv", "sim/tb/vxm/lpu_vxm_special_pair_ii1_tb.sv"
  $sources = $files | ForEach-Object { Join-Path $root $_ }
  Invoke-XsimTool "xvlog.bat" (@("--sv") + $sources)
  foreach ($fn in "exp", "recip") {
    if ($Kind -ne "both" -and $Kind -ne $fn) { continue }
    $top = "lpu_vxm_special_pair_ii1_tb_$fn"
    $snap = "ii1_$fn"
    $expMode = [int]($fn -eq "exp")
    # Vivado 2023.2 on Windows crashes optimizing lpu_vxm_fp16_pkg.
    Invoke-XsimTool "xelab.bat" @("--O0", "--mt", "off", "--debug", "off", $top, "-s", $snap)
    $log = "$snap.log"
    Invoke-XsimTool "xsim.bat" @($snap, "-R", "-log", $log)
    if (!(Select-String -Path $log -SimpleMatch "PASS II1 EXP_MODE=$expMode ") -or
        (Select-String -Path $log -Pattern "^(Error|Fatal):")) {
      throw "Failed II1 differential test for $fn. Check $log."
    }
  }
} finally {
  Pop-Location
}
