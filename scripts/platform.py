#!/usr/bin/env python3
"""The Artio platform version: one number for every part of one drop.

platform.json at the top of this repository names the platform version (1.0.0),
its service pack (0 for GA, 100 for SP1, 101 for SP1's first cumulative
hotfix), the build number and every part's release. A part's full version in a
platform drop is

    <part's own semver>.<platform>.<service pack>-<build>

so artio-ingest 1.7.0 in Artio 1.0.0 GA, build 1, is 1.7.0.1.0.0.0-1 (the
scheme of Cloudera Runtime's 3.1.1.7.3.1.700-158). The platform tag is
v<platform> for GA and v<platform>.<service pack> after it.

Commands (run from anywhere inside the checkout):

  check                 the manifest agrees with the submodule pins: each pin is
                        exactly a part's release tag, named in the manifest, the
                        README names no other release of a part, and
                        required-checks.json has every repository's branch rule
  tag | string          the platform tag (v1.0.0) or string (1.0.0.0-1)
  components [--format tsv|json|md|notes|stamps]
                        each part with its tag and full version (notes: the
                        release notes; stamps: path=full pairs for
                        package-estate.sh's XOGTA_COMPONENT_VERSIONS)
  readme                write the parts' releases into the README: its release
                        block, and each "<part> vX.Y.Z" and release link
  protection            read each repository's branch rule for main from GitHub
                        (needs gh and an administrator's login) and write
                        required-checks.json, which the release notes show
  prepare --platform X.Y.Z [--sp N] [--new-build] [--no-commit]
                        set the release being prepared, refresh every part from
                        the pins and their tags, take the next build number, and
                        commit platform.json and README.md for a pull request.
                        It never tags.

The build number is the one counter for the platform, committed here: prepare
sets it to one more than the highest build of any platform tag, so preparing
again before the tag keeps it, and the release after a tag takes the next.
When packages of a build were tested and the release needs a change after all,
--new-build takes the next number, so that no two sets of packages have one
number. A number that no tag has was such a candidate: 1.0.0.105 was tested as
build 8 and 9, and released as build 10.
Nothing in CI derives it, so a re-run of a release workflow stamps the same
number.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import datetime
import json
import os
import re
import subprocess
import sys
from pathlib import Path

MANIFEST = "platform.json"
README = "README.md"
BEGIN = "<!-- platform-release:begin (scripts/platform.py readme) -->"
END = "<!-- platform-release:end -->"
PROTECTION = "required-checks.json"
# What SECURITY.md says of every repository of the platform.
RULE = ("ci-required", "security-scan / semgrep", "security-scan / gosec, govulncheck", "security-scan / bandit, pip-audit",
        "security-scan / trivy, osv-scanner", "security-scan / checkov, hadolint, shellcheck, actionlint", "security-scan / gitleaks")
THIS = "artio"
SEMVER_TAG = re.compile(r"v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)")
PLATFORM = re.compile(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)")


class Fail(Exception):
    pass


def git(*args: str, cwd: Path | None = None) -> str:
    out = subprocess.run(["git", *args], cwd=cwd, check=True, capture_output=True, text=True)
    return out.stdout


def top() -> Path:
    here = Path(__file__).resolve().parent
    return Path(git("rev-parse", "--show-toplevel", cwd=here).strip())


def load(root: Path) -> dict:
    try:
        m = json.loads((root / MANIFEST).read_text())
    except FileNotFoundError:
        raise Fail(f"no {MANIFEST} in {root}")
    if not isinstance(m.get("platform"), str) or not PLATFORM.fullmatch(m["platform"]):
        raise Fail(f"platform must be X.Y.Z, got {m.get('platform')!r}")
    sp = m.get("service_pack")
    if not isinstance(sp, int) or isinstance(sp, bool) or not 0 <= sp <= 999:
        raise Fail(f"service_pack must be an integer from 0 to 999, got {sp!r}")
    b = m.get("build")
    if not isinstance(b, int) or isinstance(b, bool) or b < 1:
        raise Fail(f"build must be a positive integer, got {b!r}")
    if not isinstance(m.get("components"), list):
        raise Fail("components must be a list")
    return m


def platform_tag(m: dict) -> str:
    return f"v{m['platform']}" + (f".{m['service_pack']}" if m["service_pack"] else "")


def platform_string(m: dict) -> str:
    return f"{m['platform']}.{m['service_pack']}-{m['build']}"


def full(m: dict, version: str) -> str:
    return f"{version}.{platform_string(m)}"


def pins(root: Path) -> dict[str, str]:
    """Submodule path -> pinned commit, from HEAD's tree (no checkout needed)."""
    out = {}
    for line in git("ls-tree", "-r", "HEAD", cwd=root).splitlines():
        meta, path = line.split("\t", 1)
        mode, kind, sha = meta.split()
        if kind == "commit":
            out[path] = sha
    return out


def repo_urls(root: Path) -> dict[str, str]:
    """Submodule path -> a fetchable URL. .gitmodules names siblings relatively
    (../artio-ingest.git); they resolve against this repository's GitHub owner,
    over https so that a runner needs no SSH key."""
    cfg = git("config", "-f", ".gitmodules", "--get-regexp", r"^submodule\..*\.url$", cwd=root)
    try:
        origin = git("remote", "get-url", "origin", cwd=root).strip()
    except subprocess.CalledProcessError:
        origin = ""
    m = re.search(r"github\.com[:/]([^/]+)/", origin)
    base = os.environ.get("ARTIO_GIT_BASE") or f"https://github.com/{(m.group(1) if m else 'xogtatech').lower()}/"
    out = {}
    paths = {}
    for line in git("config", "-f", ".gitmodules", "--get-regexp", r"^submodule\..*\.path$", cwd=root).splitlines():
        key, val = line.split(" ", 1)
        paths[key[: -len(".path")]] = val
    for line in cfg.splitlines():
        key, url = line.split(" ", 1)
        path = paths[key[: -len(".url")]]
        if url.startswith("../"):
            url = base + url[3:]
        out[path] = url
    return out


def remote_tags(url: str) -> dict[str, list[str]]:
    """commit -> tags pointing at it (annotated tags peeled)."""
    out: dict[str, list[str]] = {}
    for line in git("ls-remote", "--tags", url).splitlines():
        sha, ref = line.split("\t", 1)
        # An annotated tag's peeled line (^{}) carries the commit; its other
        # line, the tag object, matches no pin and does no harm.
        out.setdefault(sha, []).append(ref.removeprefix("refs/tags/").removesuffix("^{}"))
    return out


def release_tags(root: Path) -> dict[str, str]:
    """Submodule path -> the part's release tag at its pinned commit: the one
    plain vMAJOR.MINOR.PATCH tag there (module tags such as artio-run/v1.6.0
    are each module's own and are not the part's release)."""
    p, urls = pins(root), repo_urls(root)
    with concurrent.futures.ThreadPoolExecutor(8) as ex:
        found = dict(zip(p, ex.map(lambda path: remote_tags(urls[path]), p)))
    out, errors = {}, []
    for path, sha in sorted(p.items()):
        tags = sorted({t for t in found[path].get(sha, []) if SEMVER_TAG.fullmatch(t)})
        if len(tags) != 1:
            others = sorted(set(found[path].get(sha, [])))
            errors.append(
                f"{path}: pinned {sha[:12]} is "
                + (f"tagged {', '.join(tags)}: more than one release" if tags
                   else "not a release tag" + (f" (only {', '.join(others)})" if others else ""))
            )
            continue
        out[path] = tags[0]
    if errors:
        raise Fail("every pin must be exactly one part's release tag:\n  " + "\n  ".join(errors))
    return out


def check(root: Path, m: dict, offline: bool = False) -> list[str]:
    errors = []
    p = pins(root)
    listed = {c.get("path"): c for c in m["components"]}
    for path in sorted(set(p) | set(listed)):
        c = listed.get(path)
        if path not in p:
            errors.append(f"{path}: in {MANIFEST} but not a submodule")
            continue
        if c is None:
            errors.append(f"{path}: a submodule missing from {MANIFEST}")
            continue
        if c.get("commit") != p[path]:
            errors.append(f"{path}: {MANIFEST} says {str(c.get('commit'))[:12]}, the pin is {p[path][:12]}")
        tag = c.get("tag", "")
        if not SEMVER_TAG.fullmatch(tag) or c.get("version") != tag[1:]:
            errors.append(f"{path}: tag {tag!r} and version {c.get('version')!r} must be vX.Y.Z and X.Y.Z")
    if not offline and not errors:
        try:
            tags = release_tags(root)
        except Fail as e:
            errors.append(str(e))
        else:
            for path, tag in tags.items():
                if listed[path]["tag"] != tag:
                    errors.append(f"{path}: {MANIFEST} names {listed[path]['tag']}, the pin is {tag}")
    readme = root / README
    if readme.exists() and render_readme(readme.read_text(), m) != readme.read_text():
        errors.append(f"{README}: it names other releases than {MANIFEST}; run scripts/platform.py readme")
    notes_file = root / "release-notes" / f"{platform_tag(m)}.md"
    if not notes_file.is_file() or not notes_file.read_text().strip():
        errors.append(f"release-notes/{notes_file.name}: missing; it says what this release changes, cures and asks of whoever upgrades")
    return errors + check_protection(root, m)


SCAN = (".github/workflows/security-scan.yml", ".github/security-scan")


def old_scans(root: Path) -> list[str]:
    """The parts that call an older security scan than the one here. A change
    to the scan reaches a part only when that part's pin of it is raised."""
    out = []
    for path in sorted(pins(root)):
        caller = root / path / ".github/workflows/security.yml"
        if not caller.is_file():
            continue
        used = re.findall(r"XogtaTech/artio/\.github/workflows/security-scan\.yml@([0-9a-f]{40})", caller.read_text())
        for sha in used or [""]:
            if not sha:
                out.append(f"{path}: its security.yml does not pin the scan by commit")
                continue
            try:
                git("cat-file", "-e", f"{sha}^{{commit}}", cwd=root)
            except subprocess.CalledProcessError:
                out.append(f"{path}: not compared, as this checkout has no history: it pins the security scan at {sha[:12]}")
                continue
            if git("diff", "--name-only", sha, "HEAD", "--", *SCAN, cwd=root).strip():
                out.append(f"{path}: pins the security scan at {sha[:12]}, which is not the one here")
    return out


def rows(m: dict) -> list[dict]:
    return [
        {"path": c["path"], "repository": c["repository"], "tag": c["tag"],
         "version": c["version"], "commit": c["commit"], "full": full(m, c["version"])}
        for c in m["components"]
    ]


def check_protection(root: Path, m: dict) -> list[str]:
    try:
        rules = json.loads((root / PROTECTION).read_text())["repositories"]
    except (OSError, ValueError, KeyError) as e:
        return [f"{PROTECTION}: {e}; run scripts/platform.py protection"]
    errors = []
    for repo in [THIS] + [c["repository"] for c in m["components"]]:
        r = rules.get(repo)
        if r is None:
            errors.append(f"{PROTECTION}: nothing about {repo}")
            continue
        lacks = [c for c in RULE + (("demo-required",) if repo == THIS else ()) if c not in r.get("required_checks", [])]
        if lacks:
            errors.append(f"{PROTECTION}: {repo} does not require {', '.join(lacks)}, which SECURITY.md says")
        if r.get("administrators_too") is not True or r.get("force_pushes") is not False or r.get("deletions") is not False:
            errors.append(f"{PROTECTION}: {repo} is not held as SECURITY.md says (administrators, force-pushes, deletions)")
    return errors


def read_protection(m: dict) -> dict:
    out = {}
    for repo in [THIS] + [c["repository"] for c in m["components"]]:
        raw = subprocess.run(["gh", "api", f"repos/XogtaTech/{repo}/branches/main/protection"],
                             capture_output=True, text=True, check=False)
        if raw.returncode:
            raise Fail(f"{repo}: GitHub does not give its branch rule: {raw.stderr.strip()}")
        b = json.loads(raw.stdout)
        out[repo] = {
            "required_checks": sorted(b.get("required_status_checks", {}).get("contexts", [])),
            "administrators_too": b.get("enforce_admins", {}).get("enabled"),
            "force_pushes": b.get("allow_force_pushes", {}).get("enabled"),
            "deletions": b.get("allow_deletions", {}).get("enabled"),
        }
    return {"read": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%MZ"), "branch": "main", "repositories": out}


def protection_md(root: Path) -> str:
    d = json.loads((root / PROTECTION).read_text())
    lines = [f"**Required before a merge into `{d['branch']}`**, read from each repository's branch-protection settings on {d['read']}"
             f" (`{PROTECTION}`). Administrators are held to it too; force-pushes and deletions are refused.", "",
             "| Repository | Required checks |", "|---|---|"]
    for repo, r in d["repositories"].items():
        lines.append(f"| {repo} | {'; '.join(r['required_checks'])} |")
    return "\n".join(lines) + "\n"


def matrix_md(m: dict) -> str:
    lines = [
        f"**Artio {m['platform']}**"
        + (f" service pack {m['service_pack']}" if m["service_pack"] else "")
        + f", build {m['build']}: tag `{platform_tag(m)}`, platform `{platform_string(m)}`.",
        "",
        "| Part | Release | Version in this platform |",
        "|---|---|---|",
    ]
    for r in rows(m):
        lines.append(
            f"| `{r['path']}/` | [{r['tag']}](https://github.com/xogtatech/{r['repository']}/releases/tag/{r['tag']}) | `{r['full']}` |"
        )
    return "\n".join(lines) + "\n"


def notes(m: dict, root: Path) -> str:
    return matrix_md(m) + f"""
Every part at the commit this tag pins, and every artifact built for this drop
stamped with its version in the table: binaries' `-version`, image tags and
annotations, Helm `appVersion`, the estate archives. GitHub's own source
archives below leave the submodule folders empty; use
`artio-{platform_tag(m)}-full-source.zip` (or `.tar.gz`) instead.
`platform.json` is the manifest this release was built from.

""" + protection_md(root)


def render_readme(text: str, m: dict) -> str:
    if BEGIN not in text or END not in text:
        return text
    head, rest = text.split(BEGIN, 1)
    _, tail = rest.split(END, 1)
    return named(head, m) + BEGIN + "\n" + matrix_md(m) + END + named(tail, m)


def named(text: str, m: dict) -> str:
    """The text with each part's release as the manifest has it: "<part> vX.Y.Z", also over a line's end, and links."""
    for c in m["components"]:
        repo, tag = re.escape(c["repository"]), c["tag"]
        text = re.sub(rf"(?<![\w/.-]){repo}(\s+)v\d+\.\d+\.\d+(?![\w.-]*\d)", lambda x: c["repository"] + x[1] + tag, text)
        text = re.sub(rf"\[v[\d.]+\](\(https://github\.com/[Xx]ogta[Tt]ech/{repo}/releases/tag/)v[\d.]+\)",
                      lambda x: f"[{tag}]{x[1]}{tag})", text)
    return text


def released_builds(root: Path, exclude_head: bool = True) -> dict[str, int]:
    """Platform tag -> its build, for every tag whose commit has a manifest."""
    head = git("rev-parse", "HEAD", cwd=root).strip()
    out = {}
    for t in git("tag", "-l", "v*", cwd=root).split():
        try:
            sha = git("rev-list", "-n1", t, cwd=root).strip()
            if exclude_head and sha == head:
                continue
            out[t] = json.loads(git("show", f"{t}:{MANIFEST}", cwd=root))["build"]
        except (subprocess.CalledProcessError, ValueError, KeyError, TypeError):
            continue  # a date tag from before platform.json
    return out


def write(root: Path, m: dict) -> None:
    (root / MANIFEST).write_text(json.dumps(m, indent=2) + "\n")
    readme = root / README
    readme.write_text(render_readme(readme.read_text(), m))


def prepare(root: Path, platform: str, sp: int, commit: bool, new_build: bool = False) -> dict:
    if not PLATFORM.fullmatch(platform):
        raise Fail(f"--platform must be X.Y.Z, got {platform!r}")
    if not 0 <= sp <= 999:
        raise Fail("--sp must be from 0 to 999")
    subprocess.run(["git", "fetch", "-q", "--tags", "origin"], cwd=root, check=False)
    try:
        current = load(root)
    except Fail:
        current = {"build": 0}
    released = released_builds(root)
    highest = max(released.values(), default=0)
    m = {"platform": platform, "service_pack": sp, "build": 0, "components": []}
    tag = platform_tag(m)
    if tag in released:
        raise Fail(f"{tag} is already released (build {released[tag]}); a release is immutable")
    # One more than any release, and the same number while this one is
    # prepared again before its tag.
    m["build"] = max(highest + 1, current.get("build", 0) if current.get("build", 0) > highest else 0)
    if new_build:
        m["build"] = max(m["build"], current.get("build", 0) + 1)
    tags, p = release_tags(root), pins(root)
    urls = repo_urls(root)
    for path in sorted(p):
        repo = urls[path].rstrip("/").rsplit("/", 1)[-1].removesuffix(".git")
        m["components"].append({"path": path, "repository": repo, "tag": tags[path],
                                "version": tags[path][1:], "commit": p[path]})
    write(root, m)
    if commit:
        git("add", MANIFEST, README, cwd=root)
        subprocess.run(["git", "commit", "-q", "-m",
                        f"Prepare Artio {tag} (build {m['build']})\n\n{matrix_md(m)}"],
                       cwd=root, check=True)
    return m


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("check")
    c.add_argument("--offline", action="store_true", help="skip asking each part's repository for its tags")
    sub.add_parser("tag")
    sub.add_parser("string")
    f = sub.add_parser("components")
    f.add_argument("--format", choices=["tsv", "json", "md", "notes", "stamps"], default="tsv")
    sub.add_parser("readme")
    pr = sub.add_parser("prepare")
    pr.add_argument("--platform", required=True)
    pr.add_argument("--sp", type=int, default=0)
    pr.add_argument("--no-commit", action="store_true")
    pr.add_argument("--new-build", action="store_true", help="packages with the present number were tested: take the next one")
    sub.add_parser("protection")
    a = ap.parse_args()
    root = top()
    try:
        if a.cmd == "prepare":
            m = prepare(root, a.platform, a.sp, not a.no_commit, a.new_build)
            print(f"prepared {platform_tag(m)} build {m['build']} ({platform_string(m)})")
            sys.stdout.write(matrix_md(m))
            return 0
        m = load(root)
        if a.cmd == "check":
            errors = check(root, m, a.offline)
            for e in errors:
                print(f"PLATFORM: {e}", file=sys.stderr)
            for w in old_scans(root):
                print(f"PLATFORM: note: {w}", file=sys.stderr)
            if not errors:
                print(f"{platform_tag(m)} build {m['build']}: {len(m['components'])} parts, every pin its release tag")
            return 1 if errors else 0
        if a.cmd == "tag":
            print(platform_tag(m))
        elif a.cmd == "string":
            print(platform_string(m))
        elif a.cmd == "protection":
            (root / PROTECTION).write_text(json.dumps(read_protection(m), indent=2) + "\n")
            print(f"{PROTECTION}: written")
        elif a.cmd == "readme":
            write(root, m)
        elif a.cmd == "components":
            r = rows(m)
            if a.format == "json":
                print(json.dumps({"tag": platform_tag(m), "platform": platform_string(m), "components": r}, indent=2))
            elif a.format == "md":
                sys.stdout.write(matrix_md(m))
            elif a.format == "notes":
                sys.stdout.write(notes(m, root))
            elif a.format == "stamps":
                print(" ".join(f"{x['path']}={x['full']}" for x in r))
            else:
                for x in r:
                    print(f"{x['path']}\t{x['tag']}\t{x['full']}")
        return 0
    except Fail as e:
        print(f"PLATFORM: {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
