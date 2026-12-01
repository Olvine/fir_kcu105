#!/usr/bin/env python3
"""
Synchronize Vivado IP Integrator block designs between:

    Repository (authoritative):
        bd/

    Disposable Vivado project:
        build/vivado/<project>/<project>.srcs/sources_1/bd/

Vivado opens the block design only from the project-local copy, so everything
it generates (ipshared/, hdl/, synth/, the <bd>_wrapper, ...) stays under the
ignored build tree.

Only block-design source files are synchronized:

    <bd>/<bd>.bd
    <bd>/<bd>.bda
    <bd>/ui/*.ui
    <bd>/ip/<cell>/*.xci

AMD IP under ip/amd/ is handled by sync_ip.py and is NOT touched here.

Typical use:
    python3 scripts/sync_bd.py import --project-name fpga_project
    python3 scripts/sync_bd.py export --project-name fpga_project

'import'
    Copies repository block-design files into the project-local source tree.
    This is used after create_project so Vivado works only on local build copies.

'export'
    Copies new or modified project-local block-design files back to bd/, and
    removes files deleted in Vivado (e.g. a removed BD cell). This is used by
    the Git pre-commit hook and before recreating the project.

A sync baseline is stored under build/.vivado_bd_sync/<project>.json.
Because build/ is disposable/ignored, no sync metadata is committed to Git.

The baseline prevents a stale project-local file from silently overwriting a
file that was changed in the repository since the last import/sync.

Vivado rewrites some .xci bookkeeping lines (INTERNAL_*_UPDATED counters and
"checksum") every time it regenerates an IP, without any user change. These
lines are ignored when comparing .xci files, so a plain rebuild does not show
up as a block-design edit.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import shutil
import sys
from pathlib import Path

# .xci lines Vivado rewrites on every IP regeneration without a user change.
VOLATILE_XCI_LINE = re.compile(rb'^\s*"(INTERNAL_[A-Z0-9_]+_UPDATED|checksum)"\s*:')


def repository_root() -> Path:
    # scripts/sync_bd.py -> repository root
    return Path(__file__).resolve().parents[1]


def is_bd_source(rel: str) -> bool:
    """True for block-design source files, relative to the bd/ root."""
    parts = rel.split("/")
    if len(parts) == 2:
        bd, name = parts
        return name in (f"{bd}.bd", f"{bd}.bda")
    if len(parts) == 3 and parts[1] == "ui":
        return parts[2].endswith(".ui")
    if len(parts) == 4 and parts[1] == "ip":
        return parts[3].endswith(".xci")
    return False


def file_hash(path: Path) -> str:
    """Content hash used for all comparisons; ignores volatile .xci lines."""
    h = hashlib.sha256()
    with path.open("rb") as f:
        if path.suffix.lower() == ".xci":
            for line in f:
                if not VOLATILE_XCI_LINE.match(line):
                    h.update(line)
        else:
            for block in iter(lambda: f.read(1024 * 1024), b""):
                h.update(block)
    return h.hexdigest()


def scan_bd_files(root: Path) -> dict[str, Path]:
    """Return {relative_posix_path: absolute_path} for block-design sources."""
    result: dict[str, Path] = {}
    if not root.is_dir():
        return result

    for path in root.rglob("*"):
        if path.is_file():
            rel = path.relative_to(root).as_posix()
            if is_bd_source(rel):
                result[rel] = path
    return result


def load_json(path: Path) -> dict:
    if not path.exists():
        return {"version": 1, "files": {}}

    try:
        with path.open("r", encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, json.JSONDecodeError) as exc:
        raise RuntimeError(f"Cannot read sync manifest '{path}': {exc}") from exc

    if not isinstance(data, dict) or not isinstance(data.get("files", {}), dict):
        raise RuntimeError(f"Invalid sync manifest: {path}")

    return data


def save_json(path: Path, data: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_suffix(path.suffix + ".tmp")
    with temp.open("w", encoding="utf-8") as f:
        json.dump(data, f, indent=2, sort_keys=True)
        f.write("\n")
    temp.replace(path)


def project_paths(
    repo: Path,
    project_name: str,
    build_root_arg: str,
    repo_bd_arg: str,
) -> tuple[Path, Path, Path, Path]:
    build_root = (repo / build_root_arg).resolve()
    project_dir = build_root / project_name
    local_bd_root = (
        project_dir
        / f"{project_name}.srcs"
        / "sources_1"
        / "bd"
    )
    repo_bd_root = (repo / repo_bd_arg).resolve()
    manifest = (
        repo
        / "build"
        / ".vivado_bd_sync"
        / f"{project_name}.json"
    )
    return project_dir, local_bd_root, repo_bd_root, manifest


def remove_empty_parents(path: Path, stop: Path) -> None:
    """Remove empty directories above 'path', up to but excluding 'stop'."""
    parent = path.parent
    while parent != stop and stop in parent.parents:
        try:
            parent.rmdir()
        except OSError:
            return
        parent = parent.parent


def command_import(args: argparse.Namespace) -> int:
    repo = repository_root()
    project_dir, local_bd_root, repo_bd_root, manifest_path = project_paths(
        repo, args.project_name, args.build_root, args.repo_bd_dir
    )

    xpr = project_dir / f"{args.project_name}.xpr"
    if not xpr.exists():
        print(
            f"ERROR: Vivado project does not exist: {xpr}\n"
            "Run import only after create_project has created the project.",
            file=sys.stderr,
        )
        return 2

    repo_files = scan_bd_files(repo_bd_root)
    old_files = load_json(manifest_path).get("files", {})

    # Safety pass first. Do not copy anything until all destinations are safe.
    conflicts: list[str] = []
    for rel, src in sorted(repo_files.items()):
        dst = local_bd_root / rel
        if not dst.exists():
            continue

        src_hash = file_hash(src)
        dst_hash = file_hash(dst)
        if src_hash == dst_hash:
            continue

        base_hash = old_files.get(rel, {}).get("hash")
        if base_hash is None:
            conflicts.append(
                f"{rel}: local build copy differs from repository and no sync "
                "baseline exists"
            )
            continue

        # Import would destroy an unsynchronized local edit.
        if dst_hash != base_hash:
            if src_hash != base_hash:
                conflicts.append(f"{rel}: both repository and project-local copies changed")
            else:
                conflicts.append(f"{rel}: project-local copy has unsynchronized changes")

    if conflicts:
        print(
            "ERROR: Refusing to import because it could overwrite block-design changes:",
            file=sys.stderr,
        )
        for msg in conflicts:
            print(f"  - {msg}", file=sys.stderr)
        print(
            "\nRun 'sync_bd.py export' first, or resolve the conflicting files "
            "manually.",
            file=sys.stderr,
        )
        return 3

    new_manifest = {
        "version": 1,
        "project_name": args.project_name,
        "files": {},
    }

    for rel, src in sorted(repo_files.items()):
        dst = local_bd_root / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)

        new_manifest["files"][rel] = {
            "hash": file_hash(src),
            "repo": src.relative_to(repo).as_posix(),
            "local": dst.relative_to(repo).as_posix(),
        }

        if not args.quiet:
            print(f"IMPORT  {src.relative_to(repo)}")
            print(f"     -> {dst.relative_to(repo)}")

    save_json(manifest_path, new_manifest)

    if not args.quiet:
        print(
            f"\nImported {len(repo_files)} block-design file(s) "
            f"into the local Vivado project."
        )
    return 0


def command_export(args: argparse.Namespace) -> int:
    repo = repository_root()
    project_dir, local_bd_root, repo_bd_root, manifest_path = project_paths(
        repo, args.project_name, args.build_root, args.repo_bd_dir
    )

    xpr = project_dir / f"{args.project_name}.xpr"

    # A fresh clone, or a project without block designs, has nothing to export.
    # A Git commit must still work.
    if not xpr.exists() or not local_bd_root.is_dir():
        if not args.quiet:
            print(
                "INFO: No existing local Vivado block-design workspace found; "
                "nothing to export."
            )
        return 0

    local_files = scan_bd_files(local_bd_root)
    repo_files = scan_bd_files(repo_bd_root)
    baseline = load_json(manifest_path).get("files", {})

    conflicts: list[str] = []
    # (action, rel, source or None, destination)
    actions: list[tuple[str, str, Path | None, Path]] = []
    stale_repo_updates: list[str] = []

    for rel, local_path in sorted(local_files.items()):
        local_digest = file_hash(local_path)
        repo_path = repo_files.get(rel)
        base_digest = baseline.get(rel, {}).get("hash")

        # New file created through the Vivado GUI (e.g. a new BD cell).
        if repo_path is None:
            if base_digest is not None:
                # It used to exist in the repo but is now absent.
                if local_digest == base_digest:
                    # Treat repository deletion as intentional; do not resurrect it.
                    continue
                conflicts.append(f"{rel}: repository copy was deleted while local copy changed")
                continue
            actions.append(("NEW", rel, local_path, repo_bd_root / rel))
            continue

        repo_digest = file_hash(repo_path)

        # Already synchronized.
        if local_digest == repo_digest:
            continue

        # Existing file but no trustworthy baseline: do not guess which wins.
        if base_digest is None:
            conflicts.append(
                f"{rel}: repository and project-local copies differ and no sync "
                "baseline exists"
            )
            continue

        local_changed = local_digest != base_digest
        repo_changed = repo_digest != base_digest

        if local_changed and not repo_changed:
            # Normal case: block design edited in Vivado.
            actions.append(("UPDATE", rel, local_path, repo_path))
        elif repo_changed and not local_changed:
            # Repository was updated by Git/another developer. Never overwrite it
            # with the stale build-side copy.
            stale_repo_updates.append(rel)
        elif local_changed and repo_changed:
            conflicts.append(f"{rel}: both repository and project-local copies changed")
        else:
            # Defensive fallback; hashes differ but neither appears changed.
            conflicts.append(f"{rel}: inconsistent sync state")

    # Files deleted in Vivado (e.g. a removed BD cell). Only files with a
    # baseline are considered, so files never imported are left alone.
    for rel, repo_path in sorted(repo_files.items()):
        if rel in local_files:
            continue
        base_digest = baseline.get(rel, {}).get("hash")
        if base_digest is None:
            continue
        if file_hash(repo_path) == base_digest:
            actions.append(("DELETE", rel, None, repo_path))
        else:
            conflicts.append(f"{rel}: deleted in Vivado but changed in repository")

    if conflicts:
        print(
            "ERROR: Block-design synchronization conflict. No files were exported:",
            file=sys.stderr,
        )
        for msg in conflicts:
            print(f"  - {msg}", file=sys.stderr)
        print(
            "\nResolve the listed files manually. The repository copy "
            "has not been overwritten.",
            file=sys.stderr,
        )
        return 4

    # Apply changes only after the full conflict check has passed.
    for action, rel, src, dst in actions:
        if action == "DELETE":
            dst.unlink()
            remove_empty_parents(dst, repo_bd_root)
            if not args.quiet:
                print(f"DELETE  {dst.relative_to(repo)}")
            continue
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)
        if not args.quiet:
            print(f"{action:6}  {src.relative_to(repo)}")
            print(f"     -> {dst.relative_to(repo)}")

    # Update baseline only for files whose repo and local versions are now equal.
    # If the repository is newer than the build copy, keep the old baseline so a
    # later local edit becomes a conflict rather than overwriting the repo.
    new_files = dict(baseline)
    repo_files_after = scan_bd_files(repo_bd_root)
    local_files_after = scan_bd_files(local_bd_root)

    for rel, repo_path in repo_files_after.items():
        local_path = local_files_after.get(rel)
        if local_path is None:
            continue
        digest = file_hash(repo_path)
        if digest == file_hash(local_path):
            new_files[rel] = {
                "hash": digest,
                "repo": repo_path.relative_to(repo).as_posix(),
                "local": local_path.relative_to(repo).as_posix(),
            }

    # Remove manifest entries for files absent from both sides.
    for rel in list(new_files):
        if rel not in repo_files_after and rel not in local_files_after:
            del new_files[rel]

    save_json(
        manifest_path,
        {
            "version": 1,
            "project_name": args.project_name,
            "files": new_files,
        },
    )

    if stale_repo_updates and not args.quiet:
        print(
            "\nINFO: Repository has newer versions of these block-design files; "
            "the build copies were NOT allowed to overwrite them:"
        )
        for rel in stale_repo_updates:
            print(f"  - {rel}")
        print("Recreate/import the project before editing the block design again.")

    if not args.quiet:
        print(f"\nExport complete: {len(actions)} file(s) synchronized.")
    return 0


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Synchronize repository block designs and Vivado-local copies."
    )
    parser.add_argument("command", choices=("import", "export"))
    parser.add_argument(
        "--project-name",
        required=True,
        help="Vivado project name, e.g. fpga_project",
    )
    parser.add_argument(
        "--build-root",
        default="build/vivado",
        help="Repository-relative Vivado build root (default: build/vivado)",
    )
    parser.add_argument(
        "--repo-bd-dir",
        default="bd",
        help="Repository-relative block-design directory (default: bd)",
    )
    parser.add_argument(
        "--quiet",
        action="store_true",
        help="Only print warnings/errors.",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    try:
        if args.command == "import":
            return command_import(args)
        return command_export(args)
    except Exception as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
