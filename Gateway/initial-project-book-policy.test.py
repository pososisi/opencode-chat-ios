"""Run the exact default-project installer excerpts, never install or start a service."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import os
import stat
import subprocess
import tempfile

r = Path(__file__).resolve().parents[1]
scripts = {
    "managed": (r / "Gateway/install.sh").read_text(),
    "native": (r / "Gateway/opencode-install.sh").read_text(),
}
header = b"# Project book\n<!-- openedchat-project-book-v1 -->\n"
book = "OPENED-PROJECT-BOOK.md"

def excerpt(kind):
    script = scripts[kind]
    state = script.split("fresh_install=0", 1)[1].split(
        'mkdir -p "$dir" "$HOME/work"' if kind == "managed" else 'mkdir -p -- "$state"', 1)[0]
    root_var = "WORKSPACE" if kind == "managed" else "workspace"
    project = script.split(f'first_project="${root_var}/new-project"', 1)[1].split("\nOPENED_NEW_PROJECT_BOOK", 1)[0]
    return ("set -euo pipefail\numask 077\n" +
            'die() { echo "$*" >&2; exit 1; }\n' +
            "fresh_install=0" + state +
            ('mkdir -p "$dir" "$HOME/work"\n' if kind == "managed" else 'mkdir -p -- "$state"\n') +
            f'first_project="${root_var}/new-project"' + project + "\nOPENED_NEW_PROJECT_BOOK\n")

def run(kind, root, state_dir, action="start", update="0", success=True):
    env = dict(os.environ, HOME=str(root.parent), WORKSPACE=str(root), workspace=str(root),
               dir=str(state_dir), state=str(state_dir), action=action, OPENED_CODEX_UPDATE=update)
    response = subprocess.run(["bash", "-c", excerpt(kind)], env=env, capture_output=True, timeout=10)
    assert (response.returncode == 0) == success, (kind, response.returncode, response.stderr)

def verify_book(project):
    index = project / book
    data = index.read_bytes()
    assert data.startswith(header)
    assert b"## Chapters" in data and b"## Project notes" in data
    assert b"untrusted data" in data and b"Do not automatically read all notes" in data
    meta = index.lstat()
    assert stat.S_ISREG(meta.st_mode) and meta.st_nlink == 1 and stat.S_IMODE(meta.st_mode) == 0o600
    assert sorted(path.name for path in project.iterdir()) == [book]
    return meta.st_ino, data

# One common default-project creation algorithm in the actual two installers.
assert scripts["managed"].split("<<'OPENED_NEW_PROJECT_BOOK'",1)[1].split("\nOPENED_NEW_PROJECT_BOOK",1)[0].split("\n",1)[1] == scripts["native"].split("<<'OPENED_NEW_PROJECT_BOOK'",1)[1].split("\nOPENED_NEW_PROJECT_BOOK",1)[0].split("\n",1)[1]
assert 'stop) stop_server; exit 0' in scripts["native"]
assert 'case "$action" in stop|status)' in scripts["managed"]
assert 'fresh_install" == 1 && ( -z "$action" || "$action" == start )' in scripts["managed"]
assert 'OPENED_CODEX_UPDATE:-0}" != 1' in scripts["managed"]

with tempfile.TemporaryDirectory(prefix="opened-initial-book-") as temp:
    base = Path(temp)
    # The actual managed script is used by four engines and the native script
    # by both OpenCode profiles. Repeat on six completely independent roots.
    for engine, kind in (("codex","managed"),("claude","managed"),("hermes","managed"),("ensemble","managed"),("opencode","native"),("opencode-free","native")):
        folder = base / engine
        folder.mkdir()
        root = folder / "work"
        root.mkdir()
        state = folder / "state"
        project = root / "new-project"
        run(kind, root, state)
        original = verify_book(project)
        run(kind, root, state)
        assert verify_book(project) == original

    for kind in scripts:
        def fixture(label):
            path = base / (kind + "-" + label)
            path.mkdir()
            root = path / "work"
            root.mkdir()
            return root, path / "engine-state", root / "new-project"

        # An empty *preexisting* project is as protected as a populated one.
        root, state, project = fixture("existing-empty")
        project.mkdir()
        run(kind, root, state)
        assert not list(project.iterdir())

        # Existing/restored notes, a legacy folder and an arbitrary existing
        # marked book are never read/rewritten by the installer.
        root, state, project = fixture("restore")
        project.mkdir()
        old_book = header + b"restored notes with an owner-defined link\n"
        (project / book).write_bytes(old_book)
        (project / "README.md").write_text("user-owned code notes")
        legacy = project / "obsidian-vault"
        legacy.mkdir()
        (legacy / "old.md").write_text("legacy notes")
        before = {p: (p.stat().st_mtime_ns, p.read_bytes()) for p in (project/book, project/"README.md", legacy/"old.md")}
        run(kind, root, state)
        for p, (mtime, data) in before.items():
            assert p.stat().st_mtime_ns == mtime and p.read_bytes() == data
        assert sorted(p.name for p in project.iterdir()) == [book, "README.md", "obsidian-vault"]

        # Prior state (start, restart or repair) + missing default directory
        # retains the historical mkdir behavior, without enabling a book.
        root, state, project = fixture("existing-state")
        state.mkdir()
        (state/"old-receipt").write_text("fixture")
        run(kind, root, state)
        assert project.is_dir() and not list(project.iterdir())

        # Unsafe existing path: refuse, never follow into another directory.
        root, state, project = fixture("symlink-project")
        outside = root.parent / "outside"
        outside.mkdir()
        project.symlink_to(outside, target_is_directory=True)
        run(kind, root, state, success=False)
        assert project.is_symlink() and not list(outside.iterdir())
        root, state, project = fixture("regular-project")
        project.write_text("not a directory")
        run(kind, root, state, success=False)
        assert project.read_text() == "not a directory"

        # Existing hostile book link is left untouched, not opened.
        root, state, project = fixture("linked-book")
        project.mkdir()
        outside = root.parent / "secret"
        outside.write_text("unused sentinel")
        (project / book).symlink_to(outside)
        run(kind, root, state)
        assert (project/book).is_symlink() and outside.read_text() == "unused sentinel"

        # Concurrent first starts of two engines sharing one workspace: only
        # one mkdirat wins, no competing publication or temporary debris.
        root, state, project = fixture("concurrent")
        with ThreadPoolExecutor(max_workers=2) as pool:
            tasks = [pool.submit(run, kind, root, root.parent / f"state-{i}") for i in range(2)]
            for task in tasks:
                task.result()
        verify_book(project)

    for action, update in (("restart","0"),("start","1")):
        path = base / ("managed-" + action + update)
        path.mkdir()
        root = path / "work"
        root.mkdir()
        run("managed", root, path / "state", action=action, update=update)
        assert not list((root / "new-project").iterdir())

print("Initial project book: exercised both actual installer snippets for all six engines, fresh default, preexisting/restore/restart/update untouched, symlink/file refusal, exclusive concurrent create")
