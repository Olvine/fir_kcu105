# Vivado Project Workflow for GitLab Version Control

## Core rule
Keep authoritative design sources under Git; keep Vivado-generated project/build output disposable. A clean clone should be able to recreate the project and rebuild from scripts.

## Source of truth
Commit RTL, XDC, Tcl, XCI configuration, BD sources, custom IP, testbench code/data, wave configuration, documentation, and tool-version metadata.

## Generated material
Keep `.runs`, `.cache`, `.gen`, `.Xil`, simulator databases, generated checkpoints, bitstreams, debug probes, and routine implementation reports below `build/` and out of normal Git history.

## Daily GitLab workflow
1. Update `main`.
2. Create a feature/bugfix branch tied to an Issue where practical.
3. Modify source files only; rebuild from the scripted project.
4. Review `git diff` before committing.
5. Push the branch and create a Merge Request.
6. Let CI/reviewer validate the change.
7. Merge into protected `main`.
8. Publish tagged production outputs as GitLab Release/CI artifacts.

See `README.md` and `scripts/` for the executable template.
