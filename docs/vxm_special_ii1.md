# FP32 special-function throughput experiment

The standalone `lpu_vxm_special_pair_ii1` covers one Lane at one physical
function position in two adjacent Tiles. Each Tile reads its own copy of
the same LUT. The experiment uses the existing arithmetic with
`EXPERIMENTAL_FP32_II1` enabled and requires an exclusive one-cycle LUT
response. The parameter defaults to off in `lpu_vxm_special_alu`.
The production slice and its shared LUT stay unchanged.

An input accepted on edge C produces output on edge C+7, counting the
accepting edge as the first of eight stages. Both Tiles can accept one
operand per cycle. Outputs have no backpressure. Program all 64 entries
of each required function before issuing and only reprogram when idle.

## Reproduce

From the repository root in PowerShell with Vivado 2023.2 installed, set
the path to the local Vivado bin directory and run

```powershell
& ./sim/run_vxm_special_ii1.ps1 -VivadoBin 'D:/Apps/Xilinx/Vivado/2023.2/bin'
```

The script runs XSIM one test at a time. It uses `xelab --O0 --mt off`
because the default optimizer crashed on the existing FP16 package in
the Windows test environment. Check both logs under `build/vxm_special_ii1/`.

| Log | Serial ALU comparisons | Same-function dual reads with distinct addresses |
| --- | ---: | ---: |
| `ii1_exp.log` | 96 | 37 |
| `ii1_recip.log` (alternating RECIP and RSQRT) | 96 | 34 |

Both runs must print `PASS II1`. The bench compares bit patterns against
serial ALUs, checks 32 consecutive cycles followed by independent bubbles,
and tests uninitialized tables, illegal opcodes, writes in flight and reset.
It uses synthetic LUT contents to test scheduling and data integrity.
Full-slice and NVX2 integration, H3 model accuracy, synthesis area and
timing closure remain untested.
