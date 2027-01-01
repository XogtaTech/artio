"""Gates and SARIF conversion for security-scan.yml.

Run with `python3 -I report.py <command> ...`. Standard library only.

The gate rule is the same for every tool: a finding at medium or above that is
not suppressed fails the job; a low finding is listed in the job summary and
the SARIF, and does not fail. In SARIF terms, level "error" (high or critical)
and "warning" (medium) fail; "note" and "none" (low, info, style) do not. A
result with no level takes its rule's default level, and "warning" when the
rule has none, as the SARIF specification says. A rule tagged with a
severity (LOW, MEDIUM, HIGH, CRITICAL), as gosec's are, is gated by that tag.

Dependency advisories (Trivy, OSV-Scanner, pip-audit) fail when a fixed
version exists and the severity is medium or above, or unknown. One with no fix
yet fails from high on: waiting for a fix is a decision, written down with its
reason, and with the day it is looked at again (`expired_at` in
.trivyignore.yaml, `ignoreUntil` in osv-scanner.toml). At medium it is reported. pip-audit states no severity; an
unfixed one is reported there, and gated by OSV-Scanner, which reads the same
requirements files.

Commands:
  sarif-gate <tool> <file.sarif>...        gate SARIF files
  shellcheck-sarif <json1> <out.sarif>     convert `shellcheck -f json1`
  psscriptanalyzer-sarif <json> <out.sarif>
                                           convert what psscriptanalyzer.ps1 wrote
  actionlint-sarif <json> <out.sarif>      convert actionlint `{{json .}}`
  trivy-gate <trivy.json>                  gate a Trivy JSON report
  osv-gate <osv.json>                      gate an OSV-Scanner JSON report
  pip-audit-gate <out.sarif> <requirements>=<file.json>...
                                           gate pip-audit JSON, write SARIF
  pinned <requirements.txt>                exit 0 if every requirement is ==-pinned
  unlink-maven <directory>                 take its own modules out of its POMs' dependencies
  self-test                                the gate's own rule for advisories
  rebase <prefix> <file.sarif>             prefix every artifact URI with a directory
"""

import contextlib
import io
import json
import os
import re
import sys
import tempfile

FAIL_LEVELS = {"error", "warning"}
SEVERITY_TAGS = [("CRITICAL", "error"), ("HIGH", "error"), ("MEDIUM", "warning"), ("LOW", "note")]
MEDIUM_UP = {"CRITICAL", "HIGH", "MEDIUM", "UNKNOWN", ""}
HIGH_UP = {"CRITICAL", "HIGH"}
MAX_ANNOTATIONS = 50


def summary(text):
    path = os.environ.get("GITHUB_STEP_SUMMARY")
    if path:
        with open(path, "a", encoding="utf-8") as f:
            f.write(text + "\n")
    print(text)


def esc(s):
    """Escape a value for a workflow command (::error ...::msg)."""
    return str(s).replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def esc_prop(s):
    return esc(s).replace(":", "%3A").replace(",", "%2C")


def annotate(kind, path, line, msg):
    props = []
    if path:
        props.append("file=" + esc_prop(path))
        if line:
            props.append("line=%d" % int(line))
    print("::%s %s::%s" % (kind, ",".join(props), esc(msg)))


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def location(result):
    for loc in result.get("locations") or []:
        phys = loc.get("physicalLocation") or {}
        uri = (phys.get("artifactLocation") or {}).get("uri", "")
        line = (phys.get("region") or {}).get("startLine")
        if uri.startswith("file://"):
            uri = uri[len("file://"):]
        ws = os.environ.get("SECSCAN_SRC", "")
        if ws and uri.startswith(ws.rstrip("/") + "/"):
            uri = uri[len(ws.rstrip("/")) + 1:]
        for p in ("/src/", "./"):
            if uri.startswith(p):
                uri = uri[len(p):]
        return uri, line
    return "", None


def sarif_findings(path):
    doc = load(path)
    out = []
    for run in doc.get("runs") or []:
        rules = {}
        driver = (run.get("tool") or {}).get("driver") or {}
        for r in driver.get("rules") or []:
            rules[r.get("id")] = r
        for res in run.get("results") or []:
            if res.get("kind", "fail") != "fail":
                continue
            if any(s.get("status", "accepted") == "accepted" for s in res.get("suppressions") or []):
                continue
            rule = rules.get(res.get("ruleId")) or {}
            level = res.get("level")
            if not level:
                level = (rule.get("defaultConfiguration") or {}).get("level", "warning")
            # gosec states the severity as a rule tag and maps LOW to SARIF
            # "warning" and MEDIUM to "error"; the tag decides.
            tags = {str(t).upper() for t in (rule.get("properties") or {}).get("tags") or []}
            for sev, lvl in SEVERITY_TAGS:
                if sev in tags:
                    level = lvl
                    break
            uri, line = location(res)
            msg = (res.get("message") or {}).get("text", "")
            out.append((level, res.get("ruleId", ""), uri, line, msg))
    return out


def report(tool, failing, low):
    for i, (rule, uri, line, msg) in enumerate(failing):
        if i < MAX_ANNOTATIONS:
            annotate("error", uri, line, "%s %s: %s" % (tool, rule, msg))
        else:
            print("%s %s %s:%s %s" % (tool, rule, uri, line or "", msg))
    for rule, uri, line, msg in low:
        print("low: %s %s %s:%s %s" % (tool, rule, uri, line or "", msg.splitlines()[0] if msg else ""))
    verdict = "FAIL" if failing else "pass"
    summary("- **%s** %s: %d at medium or above, %d low or unfixed (reported only)" % (tool, verdict, len(failing), len(low)))
    return 1 if failing else 0


def cmd_sarif_gate(tool, *files):
    failing, low = [], []
    for f in files:
        if not os.path.exists(f):
            annotate("error", "", None, "%s: no SARIF output at %s; the scan did not run" % (tool, f))
            return 1
        for level, rule, uri, line, msg in sarif_findings(f):
            (failing if level in FAIL_LEVELS else low).append((rule, uri, line, msg))
    return report(tool, failing, low)


def sarif_doc(tool, uri, version, rules, results):
    return {
        "$schema": "https://json.schemastore.org/sarif-2.1.0.json",
        "version": "2.1.0",
        "runs": [{
            "tool": {"driver": {"name": tool, "informationUri": uri, "version": version,
                                "rules": [{"id": r} for r in sorted(rules)]}},
            "results": results,
        }],
    }


def result(rule, level, msg, uri, line=None, col=None):
    region = {}
    if line:
        region["startLine"] = int(line)
    if col:
        region["startColumn"] = int(col)
    loc = {"artifactLocation": {"uri": uri}}
    if region:
        loc["region"] = region
    return {"ruleId": rule, "level": level, "message": {"text": msg},
            "locations": [{"physicalLocation": loc}]}


def write(path, doc):
    with open(path, "w", encoding="utf-8") as f:
        json.dump(doc, f, indent=1)


def cmd_shellcheck_sarif(src, dst):
    levels = {"error": "error", "warning": "warning", "info": "note", "style": "note"}
    data = load(src) if os.path.getsize(src) else {"comments": []}
    rules, results = set(), []
    for c in data.get("comments") or []:
        rule = "SC%d" % c["code"]
        rules.add(rule)
        uri = c["file"][2:] if c["file"].startswith("./") else c["file"]
        results.append(result(rule, levels.get(c.get("level"), "warning"), c["message"],
                              uri, c.get("line"), c.get("column")))
    write(dst, sarif_doc("ShellCheck", "https://www.shellcheck.net", "0.11.0", rules, results))
    return 0


def cmd_actionlint_sarif(src, dst):
    data = load(src) if os.path.getsize(src) else []
    rules, results = set(), []
    for e in data or []:
        rule = e.get("kind", "actionlint")
        rules.add(rule)
        results.append(result(rule, "error", e["message"], e["filepath"], e.get("line"), e.get("column")))
    write(dst, sarif_doc("actionlint", "https://github.com/rhysd/actionlint", "1.7.12", rules, results))
    return 0


def cmd_psscriptanalyzer_sarif(src, dst):
    levels = {"ParseError": "error", "Error": "error", "Warning": "warning"}
    rules, results = set(), []
    for e in load(src):
        rules.add(e["rule"])
        results.append(result(e["rule"], levels.get(e["severity"], "note"), e["message"], e["path"], e["line"], e["column"]))
    write(dst, sarif_doc("PSScriptAnalyzer", "https://github.com/PowerShell/PSScriptAnalyzer", "1.25.0", rules, results))
    return 0


def cmd_trivy_gate(path):
    data = load(path)
    failing, low = [], []
    for r in data.get("Results") or []:
        target = r.get("Target", "")
        for v in r.get("Vulnerabilities") or []:
            sev = (v.get("Severity") or "").upper()
            msg = "%s %s %s (fixed in %s)" % (v.get("PkgName"), v.get("InstalledVersion"),
                                              v.get("Title") or "", v.get("FixedVersion") or "no release yet")
            entry = (v.get("VulnerabilityID", ""), target, None, "%s: %s" % (sev, msg))
            (failing if sev in (MEDIUM_UP if v.get("FixedVersion") else HIGH_UP) else low).append(entry)
    return report("trivy", failing, low)


def osv_fixed(vuln, pkg):
    for a in vuln.get("affected") or []:
        p = a.get("package") or {}
        if p.get("name") != pkg.get("name") or p.get("ecosystem", "").split(":")[0] != pkg.get("ecosystem", "").split(":")[0]:
            continue
        for rng in a.get("ranges") or []:
            if any("fixed" in ev for ev in rng.get("events") or []):
                return True
    return False


def cmd_osv_gate(path):
    data = load(path) if os.path.getsize(path) else {}
    failing, low = [], []
    for r in data.get("results") or []:
        src = ((r.get("source") or {}).get("path") or "")
        ws = os.environ.get("SECSCAN_SRC", "")
        if ws and src.startswith(ws.rstrip("/") + "/"):
            src = src[len(ws.rstrip("/")) + 1:]
        for p in r.get("packages") or []:
            pkg = p.get("package") or {}
            vulns = {v.get("id"): v for v in p.get("vulnerabilities") or []}
            for g in p.get("groups") or []:
                ids = g.get("ids") or []
                fixed = any(osv_fixed(vulns[i], pkg) for i in ids if i in vulns)
                sev = g.get("max_severity") or ""
                try:
                    gated = float(sev) >= (4.0 if fixed else 7.0)
                except ValueError:
                    gated = fixed  # unknown severity counts as medium
                msg = "%s %s %s: %s (severity %s, %s)" % (pkg.get("ecosystem"), pkg.get("name"), pkg.get("version"),
                                                         ", ".join(ids), sev or "unknown",
                                                         "fix available" if fixed else "no fix yet")
                (failing if gated else low).append((ids[0] if ids else "", src, None, msg))
    return report("osv-scanner", failing, low)


def cmd_pip_audit_gate(dst, *files):
    rules, results, failing, low = set(), [], [], []
    for pair in files:
        req, _, f = pair.partition("=")
        data = load(f)
        for d in data.get("dependencies") or []:
            for v in d.get("vulns") or []:
                fixes = v.get("fix_versions") or []
                msg = "%s %s: %s (fixed in %s)" % (d.get("name"), d.get("version"), v.get("id"),
                                                   ", ".join(fixes) or "no release yet")
                rules.add(v.get("id"))
                results.append(result(v.get("id"), "warning" if fixes else "note", msg, req))
                (failing if fixes else low).append((v.get("id"), req, None, msg))
    write(dst, sarif_doc("pip-audit", "https://github.com/pypa/pip-audit", "2.10.1", rules, results))
    return report("pip-audit", failing, low)


REQ_LINE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*(\[[^\]]*\])?\s*==\s*[^\s;,]+\s*(;.*)?$")


def cmd_pinned(path):
    with open(path, encoding="utf-8") as f:
        for raw in f:
            line = raw.split(" #", 1)[0].strip()
            if not line or line.startswith("#"):
                continue
            if line.startswith("--hash") or line.endswith("\\"):
                return 1
            if not REQ_LINE.match(line):
                return 1
    return 0


def cmd_rebase(prefix, path):
    doc = load(path)
    prefix = prefix.strip("/").removeprefix("./")
    if not prefix or prefix == ".":
        return 0
    for run in doc.get("runs") or []:
        for res in run.get("results") or []:
            for loc in res.get("locations") or []:
                al = (loc.get("physicalLocation") or {}).get("artifactLocation") or {}
                uri = al.get("uri")
                if uri and "://" not in uri and not uri.startswith("/"):
                    al["uri"] = prefix + "/" + uri.removeprefix("./")
    write(path, doc)
    return 0


def cmd_unlink_maven(root):
    """Take the repository's own modules out of each other's dependencies.

    They are on no public repository, so OSV-Scanner cannot look them up, and
    then looks up nothing that the module depends on. Each is scanned through
    its own POM. Changes the files: for a checkout that is scanned and left.
    """
    poms = {}
    for here, dirs, files in os.walk(root):
        dirs[:] = [d for d in dirs if d not in (".git", "node_modules")]
        if "pom.xml" in files:
            path = os.path.join(here, "pom.xml")
            with open(path, encoding="utf-8") as f:
                poms[path] = f.read()
    plain = {p: re.sub(r"<!--.*?-->", "", t, flags=re.S) for p, t in poms.items()}

    def tag(text, name):
        m = re.search(r"<%s>\s*([^<\s]+)\s*</%s>" % (name, name), text)
        return m.group(1) if m else ""

    own = set()
    for text in plain.values():
        parent = re.search(r"<parent>.*?</parent>", text, re.S)
        # The project's own coordinates stand before its first list.
        head = re.split(r"<(?:dependencies|dependencyManagement|build|profiles|modules|properties)>", text.replace(parent.group(0), "") if parent else text)[0]
        own.add((tag(head, "groupId") or (tag(parent.group(0), "groupId") if parent else ""), tag(head, "artifactId")))
    for path, text in plain.items():
        out = []

        def keep(m):
            group, name = tag(m.group(0), "groupId"), tag(m.group(0), "artifactId")
            # A group given as a property, ${project.groupId} as a rule, is the project's.
            if (group, name) in own or (group.startswith("${") and name in {n for _, n in own}):
                out.append(name)
                return ""
            return m.group(0)
        new = re.sub(r"<dependency>.*?</dependency>", keep, text, flags=re.S)
        if out:
            with open(path, "w", encoding="utf-8") as f:
                f.write(new)
            print("%s: scanned without %s, which has a POM here" % (os.path.relpath(path, root), ", ".join(sorted(set(out)))))
    return 0


def cmd_self_test():
    """Which dependency advisories fail: each severity, with a fix and without."""
    bad = []
    for sev, score, fixed, want in [
            ("CRITICAL", "9.8", True, 1), ("CRITICAL", "9.8", False, 1), ("HIGH", "7.0", False, 1),
            ("MEDIUM", "6.9", True, 1), ("MEDIUM", "6.9", False, 0), ("LOW", "3.9", True, 0),
            ("UNKNOWN", "", True, 1), ("UNKNOWN", "", False, 0)]:
        vuln = {"VulnerabilityID": "T-1", "Severity": sev, "PkgName": "p", "FixedVersion": "2" if fixed else ""}
        pkg = {"name": "p", "ecosystem": "PyPI", "version": "1"}
        osv = {"id": "T-1", "affected": [{"package": pkg, "ranges": [{"events": [{"introduced": "0"}] + ([{"fixed": "2"}] if fixed else [])}]}]}
        docs = {cmd_trivy_gate: {"Results": [{"Target": "t", "Vulnerabilities": [vuln]}]},
                cmd_osv_gate: {"results": [{"packages": [{"package": pkg, "vulnerabilities": [osv],
                                                          "groups": [{"ids": ["T-1"], "max_severity": score}]}]}]}}
        for gate, doc in docs.items():
            with tempfile.NamedTemporaryFile("w", suffix=".json") as f, contextlib.redirect_stdout(io.StringIO()):
                json.dump(doc, f)
                f.flush()
                summary_path = os.environ.pop("GITHUB_STEP_SUMMARY", None)
                got = gate(f.name)
                if summary_path:
                    os.environ["GITHUB_STEP_SUMMARY"] = summary_path
            if got != want:
                bad.append("%s: %s, %s: exit %d, not %d" % (gate.__name__, sev, "fixed" if fixed else "no fix", got, want))
    print("\n".join(bad) or "the gate fails what it should")
    return 1 if bad else 0


COMMANDS = {
    "self-test": cmd_self_test,
    "unlink-maven": cmd_unlink_maven,
    "sarif-gate": cmd_sarif_gate,
    "shellcheck-sarif": cmd_shellcheck_sarif,
    "actionlint-sarif": cmd_actionlint_sarif,
    "psscriptanalyzer-sarif": cmd_psscriptanalyzer_sarif,
    "trivy-gate": cmd_trivy_gate,
    "osv-gate": cmd_osv_gate,
    "pip-audit-gate": cmd_pip_audit_gate,
    "pinned": cmd_pinned,
    "rebase": cmd_rebase,
}

if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] not in COMMANDS:
        print(__doc__)
        sys.exit(2)
    sys.exit(COMMANDS[sys.argv[1]](*sys.argv[2:]))
