# 8-Tap FIR Filter on the KCU105

The FIR project of the Vivado tutorial: an 8-tap AXI4-Stream FIR filter with an AXI4-Lite register
interface, a board top that drives it, and an Integrated Logic Analyzer on the stream signals.

| Path | Contents |
|---|---|
| `rtl/modules/fir_axis.sv` | 8-tap FIR: AXI4-Stream in/out (signed 16-bit), AXI4-Lite control |
| `rtl/top/fir_axis_kcu105.sv` | Board top: clock buffer, reset synchronizer, square-wave source, AXI4-Lite manager that enables the filter and polls STATUS; `MARK_DEBUG` on the stream nets |
| `sim/tb/fir_axis_tb.sv` | Self-checking testbench (simulation top `fir_axis_tb`) |
| `constraints/pins.xdc` | Clock, reset and three LEDs |
| `constraints/timing.xdc` | 125 MHz clock, false paths on the button and LEDs |
| `constraints/debug.xdc` | ILA core `u_ila_0` (1024 samples) on `s_tdata/s_tvalid/s_tready/m_tdata/m_tvalid/m_tready` |

**Tool:** Vivado 2025.2  ·  **Board:** AMD KCU105 (xcku040-ffva1156-2-e, board part `xilinx.com:kcu105:part0:1.7`)

```bash
vivado -mode batch -source scripts/create_project.tcl   # recreate the project under build/
vivado -mode batch -source scripts/build.tcl            # or: full batch build to bitstream
```

## Continuous integration

`.github/workflows/vivado-build.yml` runs on every push to `main`, on pull requests and on demand. It needs a
**self-hosted Linux runner with Vivado 2025.2** and the extra label `vivado` (GitHub's hosted runners have no
Vivado). Set the repository variable `VIVADO_SETTINGS` if Vivado's `settings64.sh` is not at
`/opt/Xilinx/2025.2/Vivado/settings64.sh`. The build reports, bitstream and debug-probes file are kept as a
workflow artifact for 30 days.

---

## Repository template

This repository template keeps **design sources under Git** and **Vivado-generated project/build files outside source control**.

## Expected tool

Edit `tool_versions.txt` and `scripts/project_config.tcl` for the exact Vivado release and FPGA part used by your design.

## Repository layout

```text
fir_kcu105/
├── rtl/                 # Synthesizable HDL
├── constraints/         # XDC constraints
├── ip/                  # AMD XCI and custom IP source repositories
├── bd/                  # IP Integrator block design sources
├── sim/                 # Testbenches, models, vectors, wave configs
├── scripts/             # Project creation, build, and report Tcl
├── docs/                # Architecture/design documentation
├── reports/baseline/    # Optional reviewed reference reports only
├── releases/            # Optional release notes/manifest; binaries normally CI artifacts
└── build/               # GENERATED - ignored by Git
```

## First-time setup

1. Edit `scripts/project_config.tcl`:
   - project name
   - FPGA part
   - top module
   - simulation top
2. Add your RTL to `rtl/`.
3. Add constraints to `constraints/`.
4. Add XCI files to `ip/amd/` and custom packaged IP to `ip/custom/`.
5. Add testbenches to `sim/tb/`.

## Create/open project

```bash
vivado -mode batch -source scripts/create_project.tcl
vivado build/vivado/fpga_project/fpga_project.xpr
```

If you change `project_name` in `project_config.tcl`, use the resulting path instead.

## Batch build

```bash
vivado -mode batch -source scripts/build.tcl
```

Generated outputs go below `build/` and should not be committed.

## Reports

`scripts/reports.tcl` has two levels:

- `basic` (default): timing summary, utilization, DRC, methodology, clock
  interaction, route status and `build_summary.rpt`. Run automatically by
  `build.tcl` and CI.
- `full`: `basic` plus clocks, CDC, detailed timing, IO, control sets,
  RAM/clock utilization, power, QoR and design analysis. Run on demand;
  extended reports never fail a build.

```bash
# After a build, without rebuilding
vivado -mode batch -source scripts/reports.tcl -tclargs full

# Build and generate the full set in one go
vivado -mode batch -source scripts/build.tcl -tclargs full
```

In the Vivado GUI Tcl console: `set report_level full; source scripts/reports.tcl`.

Reports are written to `build/reports/` (not committed).

## Git workflow

```bash
git switch main
git pull
git switch -c feature/123-my-change

# edit/test
git status
git diff
git add rtl constraints ip bd sim scripts
git commit -m "Add my FPGA feature"
git push -u origin feature/123-my-change
```

Open a GitHub pull request from the feature branch to `main`. After review/CI passes, merge it and delete the feature branch.

## What belongs in Git

Commit HDL, XDC, Tcl, `.xci`, `.bd`, custom IP sources, testbenches, deterministic simulation vectors, wave configuration, documentation, and tool-version metadata.

Do not normally commit `.runs`, `.cache`, `.gen`, `.Xil`, simulator databases, implementation checkpoints, bitstreams, debug probes, or ordinary generated reports. Publish release binaries/reports as GitHub Actions artifacts or GitHub Releases.
