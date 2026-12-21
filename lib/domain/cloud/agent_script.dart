// GENERATED from tool/cloud_agent/agent.py (a test keeps them identical).
const cloudAgentScript = r'''#!/usr/bin/env python3
"""RepoPilot cloud agent: runs inside GitHub Actions with a real checkout.

Stdlib only. Reads the task from env, talks to an OpenAI-compatible endpoint,
edits files with search/replace patches, runs the build, pushes a branch.
"""
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

KEY = os.environ.get("REPOPILOT_LLM_KEY", "")
BASE = os.environ.get("LLM_BASE_URL", "").rstrip("/")
MODEL = os.environ.get("LLM_MODEL", "")
FALLBACK_MODELS = [m.strip() for m in os.environ.get("FALLBACK_MODELS", "").split(",") if m.strip()]
TASK = os.environ.get("TASK", "")
BRANCH = os.environ.get("BRANCH", "ai/cloud-task")
BUILD_CMD = os.environ.get("BUILD_CMD", "").strip()
MAX_STEPS = int(os.environ.get("MAX_STEPS", "45"))
OPEN_PR = os.environ.get("OPEN_PR", "true").lower() != "false"
ROOT = os.path.realpath(os.getcwd())
SECRET_ENV = {"REPOPILOT_LLM_KEY", "GITHUB_TOKEN", "ACTIONS_RUNTIME_TOKEN", "ACTIONS_ID_TOKEN_REQUEST_TOKEN"}

TOOLS = [
    {"name": "list_files", "description": "List files under a directory (default: repo root, depth-limited).",
     "parameters": {"type": "object", "properties": {"path": {"type": "string"}}}},
    {"name": "read_file", "description": "Read a text file with line numbers, optionally lines start..end (1-based). Omit the line-number prefix when copying old_text for edit_file.",
     "parameters": {"type": "object", "properties": {"path": {"type": "string"}, "start": {"type": "integer"}, "end": {"type": "integer"}}, "required": ["path"]}},
    {"name": "file_outline", "description": "List classes, functions and methods in a source file with line numbers.",
     "parameters": {"type": "object", "properties": {"path": {"type": "string"}}, "required": ["path"]}},
    {"name": "grep", "description": "Search the repo for a regex; returns file:line: text.",
     "parameters": {"type": "object", "properties": {"pattern": {"type": "string"}, "path": {"type": "string"}}, "required": ["pattern"]}},
    {"name": "lookup_docs", "description": "Look up latest package version and docs on pub.dev, npm, or PyPI before adding or upgrading dependencies.",
     "parameters": {"type": "object", "properties": {"ecosystem": {"type": "string", "description": "pub, npm, or pypi"}, "name": {"type": "string"}}, "required": ["ecosystem", "name"]}},
    {"name": "edit_file", "description": "Replace old_text (must occur exactly once) with new_text in an EXISTING file.",
     "parameters": {"type": "object", "properties": {"path": {"type": "string"}, "old_text": {"type": "string"}, "new_text": {"type": "string"}}, "required": ["path", "old_text", "new_text"]}},
    {"name": "write_file", "description": "Create a NEW file (refuses to overwrite a file over 60 lines; use edit_file).",
     "parameters": {"type": "object", "properties": {"path": {"type": "string"}, "content": {"type": "string"}}, "required": ["path", "content"]}},
    {"name": "delete_file", "description": "Delete a file inside the repository.",
     "parameters": {"type": "object", "properties": {"path": {"type": "string"}}, "required": ["path"]}},
    {"name": "git_diff", "description": "Show git diff --stat and current uncommitted diff so you can self-review before finish.",
     "parameters": {"type": "object", "properties": {}}},
    {"name": "run", "description": "Run a shell command (build, test, analyze) and return its output tail.",
     "parameters": {"type": "object", "properties": {"cmd": {"type": "string"}}, "required": ["cmd"]}},
    {"name": "finish", "description": "Call when the task is done and the build passes. Give a short factual summary.",
     "parameters": {"type": "object", "properties": {"summary": {"type": "string"}}, "required": ["summary"]}},
]

state = {"last_build_ok": None, "steps": 0, "changed": set(), "model_idx": 0}


def safe_path(p):
    full = os.path.realpath(os.path.join(ROOT, p.lstrip("/")))
    if full != ROOT and not full.startswith(ROOT + os.sep):
        raise ValueError("path escapes the repository")
    rel = os.path.relpath(full, ROOT)
    if rel == ".git" or rel.startswith(".git" + os.sep):
        raise ValueError(".git is off limits")
    if rel.startswith(".github"):
        raise ValueError(".github is off limits for the cloud agent")
    return full, rel


def clip(text, n=6000):
    return text if len(text) <= n else "..." + text[-n:]


def t_list_files(a):
    base, _ = safe_path(a.get("path") or ".")
    out = []
    for dp, dn, fn in os.walk(base):
        dn[:] = [d for d in dn if d not in (".git", "node_modules", "build", ".dart_tool", ".gradle", ".idea")]
        depth = os.path.relpath(dp, base).count(os.sep)
        if depth > 4:
            dn[:] = []
        for f in fn:
            out.append(os.path.relpath(os.path.join(dp, f), ROOT))
        if len(out) > 400:
            break
    return "\n".join(sorted(out)[:400])


def t_read_file(a):
    full, rel = safe_path(a["path"])
    with open(full, encoding="utf-8", errors="replace") as f:
        lines = f.read().split("\n")
    s = max(1, int(a.get("start") or 1))
    e = min(len(lines), int(a.get("end") or min(len(lines), s + 399)))
    numbered = ["%d: %s" % (i, lines[i - 1]) for i in range(s, e + 1)]
    body = "\n".join(numbered)
    return "%s (lines %d-%d of %d)\n%s" % (rel, s, e, len(lines), clip(body, 12000))


OUTLINE_RE = re.compile(
    r"^\s*(?:(?:export|public|private|protected|internal|abstract|sealed|final|static|async|override|data|open|suspend|pub)\s+)*"
    r"(?:class|enum|mixin|extension|interface|struct|object|trait|fun|def|function|func|fn|type)\s+\w+"
)


def t_file_outline(a):
    full, rel = safe_path(a["path"])
    with open(full, encoding="utf-8", errors="replace") as f:
        lines = f.read().split("\n")
    out = []
    for i, line in enumerate(lines, 1):
        t = line.strip()
        if t.startswith("//") or t.startswith("#") or t.startswith("*"):
            continue
        if OUTLINE_RE.match(line):
            out.append("%d: %s" % (i, t[:120]))
        if len(out) >= 150:
            break
    return "\n".join(out) or "(no declarations found in %s)" % rel


def t_grep(a):
    base, _ = safe_path(a.get("path") or ".")
    rx = re.compile(a["pattern"])
    hits = []
    for dp, dn, fn in os.walk(base):
        dn[:] = [d for d in dn if d not in (".git", "node_modules", "build", ".dart_tool", ".gradle")]
        for f in fn:
            p = os.path.join(dp, f)
            try:
                with open(p, encoding="utf-8") as fh:
                    for i, line in enumerate(fh, 1):
                        if rx.search(line):
                            hits.append("%s:%d: %s" % (os.path.relpath(p, ROOT), i, line.strip()[:160]))
                            if len(hits) >= 60:
                                return "\n".join(hits)
            except (UnicodeDecodeError, OSError):
                continue
    return "\n".join(hits) or "(no matches)"


def t_lookup_docs(a):
    eco = (a.get("ecosystem") or "").strip().lower()
    pkg = (a.get("name") or "").strip()
    if not pkg:
        return "ERROR: name is required."
    enc = urllib.parse.quote(pkg, safe="")
    try:
        if eco == "pub":
            url = "https://pub.dev/api/packages/" + enc
            with urllib.request.urlopen(url, timeout=10) as r:
                d = json.loads(r.read())
            latest = d.get("latest") or {}
            pub = latest.get("pubspec") or {}
            return "pub.dev: %s @ %s\nDescription: %s\nSDK: %s\nDeps: %s" % (
                pkg,
                latest.get("version", "unknown"),
                (pub.get("description") or "").strip()[:400],
                (pub.get("environment") or {}).get("sdk", ""),
                ", ".join(list((pub.get("dependencies") or {}).keys())[:15]),
            )
        if eco == "npm":
            url = "https://registry.npmjs.org/" + urllib.parse.quote(pkg, safe="@/")
            with urllib.request.urlopen(url, timeout=10) as r:
                d = json.loads(r.read())
            ver = (d.get("dist-tags") or {}).get("latest", "unknown")
            return "npm: %s @ %s\nDescription: %s\nREADME:\n%s" % (
                pkg,
                ver,
                (d.get("description") or "").strip()[:400],
                (d.get("readme") or "")[:1800],
            )
        if eco == "pypi":
            url = "https://pypi.org/pypi/" + enc + "/json"
            with urllib.request.urlopen(url, timeout=10) as r:
                d = json.loads(r.read())
            info = d.get("info") or {}
            return "PyPI: %s @ %s\nSummary: %s\nRequires Python: %s" % (
                pkg,
                info.get("version", "unknown"),
                (info.get("summary") or "").strip()[:400],
                info.get("requires_python", ""),
            )
        return "ERROR: unsupported ecosystem %r (use pub, npm, or pypi)." % eco
    except Exception as e:
        return "ERROR: lookup_docs failed for %s:%s (%s)" % (eco, pkg, e)


def t_edit_file(a):
    full, rel = safe_path(a["path"])
    if not os.path.isfile(full):
        return "ERROR: %s does not exist; use write_file for new files." % rel
    with open(full, encoding="utf-8") as f:
        text = f.read()
    old, new = a["old_text"], a["new_text"]
    n = text.count(old)
    if not old.strip():
        return "ERROR: old_text is empty."
    if n == 0:
        key = max((l.strip() for l in old.split("\n")), key=len, default="")[:30]
        near = ""
        if key:
            lines = text.split("\n")
            for i, l in enumerate(lines):
                if key in l:
                    near = "\nClosest lines:\n" + "\n".join(lines[max(0, i - 2):i + 5])
                    break
        return "ERROR: old_text not found; it must match exactly." + near
    if n > 1:
        return "ERROR: old_text matches %d times; add surrounding lines to make it unique." % n
    updated = text.replace(old, new, 1)
    if rel.endswith(".json"):
        try:
            json.loads(updated)
        except ValueError:
            return "ERROR: the edit would make %s invalid JSON." % rel
    with open(full, "w", encoding="utf-8") as f:
        f.write(updated)
    state["changed"].add(rel)
    return "edited %s" % rel


def t_write_file(a):
    full, rel = safe_path(a["path"])
    if os.path.isfile(full):
        with open(full, encoding="utf-8", errors="replace") as f:
            if f.read().count("\n") > 60:
                return "ERROR: %s already exists and is large; use edit_file." % rel
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w", encoding="utf-8") as f:
        f.write(a["content"])
    state["changed"].add(rel)
    return "wrote %s" % rel


def t_delete_file(a):
    full, rel = safe_path(a["path"])
    if not os.path.isfile(full):
        return "ERROR: %s does not exist." % rel
    os.remove(full)
    state["changed"].add(rel)
    return "deleted %s" % rel


def t_git_diff(_a):
    _, stat = run_cmd("git diff --stat", timeout=30)
    _, diff = run_cmd("git diff", timeout=30)
    out = (stat.strip() + "\n\n" + diff.strip()).strip()
    return clip(out, 8000) if out else "(no uncommitted changes)"


def run_cmd(cmd, timeout=1500):
    env = {k: v for k, v in os.environ.items() if k not in SECRET_ENV}
    try:
        p = subprocess.run(cmd, shell=True, cwd=ROOT, env=env, capture_output=True, text=True, timeout=timeout)
        return p.returncode, (p.stdout or "") + (p.stderr or "")
    except subprocess.TimeoutExpired:
        return 124, "command timed out after %ds" % timeout


FIRST_ERR = re.compile(r"(^e: )|Unresolved reference|error:|Error:|FAILURE:|What went wrong|Could not (resolve|find)|Test failed|\[E\]")


def first_errors(out, n=6):
    got = []
    for line in out.split("\n"):
        if FIRST_ERR.search(line) and line.strip() not in got:
            got.append(line.strip()[:220])
        if len(got) >= n:
            break
    return got


def t_run(a):
    cmd = a["cmd"]
    if re.search(r"\bgit\s+(push|remote|config)|curl|wget|printenv|\benv\b|/proc/", cmd):
        return "ERROR: that command is not allowed."
    code, out = run_cmd(cmd)
    if BUILD_CMD and cmd.strip() == BUILD_CMD:
        state["last_build_ok"] = code == 0
    errs = first_errors(out)
    head = "exit code %d\n" % code
    if code != 0 and errs:
        head += "FIRST ERRORS (fix the first one; never guess versions or touch dependencies unless named):\n- " + "\n- ".join(errs) + "\n---\n"
    return head + clip(out)


HANDLERS = {
    "list_files": t_list_files,
    "read_file": t_read_file,
    "file_outline": t_file_outline,
    "grep": t_grep,
    "lookup_docs": t_lookup_docs,
    "edit_file": t_edit_file,
    "write_file": t_write_file,
    "delete_file": t_delete_file,
    "git_diff": t_git_diff,
    "run": t_run,
}


def call_llm(messages):
    models = [MODEL] + [m for m in FALLBACK_MODELS if m != MODEL]
    headers = {"Content-Type": "application/json", "Authorization": "Bearer " + KEY}
    if "openrouter.ai" in BASE:
        headers["HTTP-Referer"] = "https://github.com/ahcrazy20-tech/ownprogramer"
        headers["X-Title"] = "RepoPilot"
    for attempt in range(5):
        active_model = models[min(state["model_idx"], len(models) - 1)]
        body = json.dumps({
            "model": active_model, "messages": messages, "tool_choice": "auto",
            "tools": [{"type": "function", "function": t} for t in TOOLS],
        }).encode()
        req = urllib.request.Request(BASE + "/chat/completions", data=body, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=180) as r:
                return json.loads(r.read())
        except urllib.error.HTTPError as e:
            detail = e.read().decode("utf-8", "replace")[:300]
            if e.code in (429, 500, 502, 503) and attempt < 4:
                if state["model_idx"] + 1 < len(models):
                    state["model_idx"] += 1
                    print("[llm] switching fallback model -> %s after HTTP %d" % (models[state["model_idx"]], e.code))
                    time.sleep(3)
                else:
                    time.sleep(15 * (attempt + 1))
                continue
            raise RuntimeError("LLM HTTP %d: %s" % (e.code, detail))
        except (urllib.error.URLError, TimeoutError) as e:
            if attempt < 4:
                time.sleep(10 * (attempt + 1))
                continue
            raise RuntimeError("LLM network error: %s" % e)


def gh_api(method, path, body=None):
    """Tiny GitHub REST client (stdlib). Returns (status, json) and never raises."""
    token = os.environ.get("GITHUB_TOKEN", "")
    api = os.environ.get("GITHUB_API_URL", "https://api.github.com").rstrip("/")
    req = urllib.request.Request(api + path, method=method,
                                 data=json.dumps(body).encode() if body is not None else None,
                                 headers={"Authorization": "Bearer " + token, "Accept": "application/vnd.github+json",
                                          "Content-Type": "application/json", "User-Agent": "repopilot-cloud-agent"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            raw = r.read().decode() or "null"
            return r.status, json.loads(raw)
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.loads(e.read().decode() or "null")
        except ValueError:
            return e.code, None
    except Exception as e:  # network trouble must not lose the pushed branch
        return 0, {"message": str(e)}


def open_pull_request(repo, branch, title, body):
    """Opens the PR from inside the run, assigns the person who started the run and
    asks them for review, so GitHub notifies them on their phone. Returns a dict."""
    st, info = gh_api("GET", "/repos/%s" % repo)
    base = (info or {}).get("default_branch", "main") if st == 200 else "main"
    st, pr = gh_api("POST", "/repos/%s/pulls" % repo, {"title": title, "head": branch, "base": base, "body": body})
    if st == 422:  # a PR for this branch may already exist
        owner = repo.split("/")[0]
        st2, lst = gh_api("GET", "/repos/%s/pulls?head=%s:%s&state=open" % (repo, owner, urllib.parse.quote(branch)))
        if st2 == 200 and lst:
            pr, st = lst[0], 200
    if st not in (200, 201) or not pr or "number" not in pr:
        return {"pr_error": "HTTP %s: %s" % (st, (pr or {}).get("message", "no PR"))}
    n = pr["number"]
    actor = os.environ.get("GITHUB_ACTOR", "")
    if actor and not actor.endswith("[bot]"):
        gh_api("POST", "/repos/%s/issues/%d/assignees" % (repo, n), {"assignees": [actor]})
        gh_api("POST", "/repos/%s/pulls/%d/requested_reviewers" % (repo, n), {"reviewers": [actor]})
    return {"pr_number": n, "pr_url": pr.get("html_url", "")}


def shrink(messages, keep=10):
    tool_idx = [i for i, m in enumerate(messages) if m.get("role") == "tool"]
    for i in tool_idx[:-keep]:
        if len(messages[i]["content"]) > 300:
            messages[i]["content"] = "[older tool output omitted]"


SYSTEM = """You are RepoPilot's cloud agent working in a real checkout of a git repository inside GitHub Actions.
Task: %s
Rules:
- Explore with list_files/grep/file_outline/read_file, then change code with edit_file (small exact patches; omit line-number prefixes from read_file). write_file only for NEW files; delete_file to remove obsolete files.
- Before adding or upgrading a dependency or using an unfamiliar package API, call lookup_docs (pub, npm, pypi) to verify the real latest version and usage. Never guess version numbers.
- Never touch dependency, plugin, gradle or version lines unless a build error names them or the task asks for it.
- %s
- When the build fails, fix the FIRST error only, then rebuild. Stop after you cannot make progress and say so honestly.
- Before calling finish, call git_diff to self-review your changes.
- Call finish with a short factual summary only when done. Never claim the build passes unless the last build run passed."""


def main():
    if not (KEY and BASE and MODEL and TASK):
        print("Missing LLM settings or task.")
        return 2
    build_rule = ("After editing, run exactly: %s (use the run tool) and make it pass." % BUILD_CMD) if BUILD_CMD else "There is no build command; re-read your edits carefully."
    messages = [{"role": "system", "content": SYSTEM % (TASK, build_rule)},
                {"role": "user", "content": "Start. The repository root is the current directory."}]
    summary = ""
    for step in range(MAX_STEPS):
        state["steps"] = step + 1
        shrink(messages)
        resp = call_llm(messages)
        msg = resp["choices"][0]["message"]
        am = {"role": "assistant", "content": msg.get("content") or ""}
        if msg.get("tool_calls"):
            am["tool_calls"] = msg["tool_calls"]
        messages.append(am)
        calls = msg.get("tool_calls") or []
        if not calls:
            if msg.get("content"):
                summary = msg["content"]
            messages.append({"role": "user", "content": "Continue with tools, or call finish if you are done."})
            if step > 3 and not state["changed"]:
                break
            continue
        done = False
        for c in calls:
            name = c["function"]["name"]
            try:
                args = json.loads(c["function"].get("arguments") or "{}")
            except ValueError:
                args = {}
            if name == "finish":
                summary = args.get("summary", summary)
                result = "ok"
                done = True
            else:
                try:
                    result = HANDLERS[name](args)
                except Exception as e:  # tool errors go back to the model
                    result = "ERROR: %s" % e
            print("[step %d] %s %s -> %s" % (step + 1, name, json.dumps(args)[:120], result.split("\n")[0][:120]))
            messages.append({"role": "tool", "tool_call_id": c["id"], "content": clip(result, 8000)})
        if done:
            break

    built = None
    if BUILD_CMD:
        code, out = run_cmd(BUILD_CMD)
        built = code == 0
        print("final build %s" % ("PASSED" if built else "FAILED"))
        if not built:
            print("\n".join(first_errors(out)))
    changed = subprocess.run("git status --porcelain", shell=True, capture_output=True, text=True, cwd=ROOT).stdout.strip()
    result = {"built": built, "steps": state["steps"], "changed": sorted(state["changed"]), "summary": summary[:500]}
    if not changed:
        print("REPOPILOT_RESULT=" + json.dumps(dict(result, pushed=False)))
        return 1
    subprocess.run(["git", "config", "user.name", "RepoPilot cloud agent"], cwd=ROOT)
    subprocess.run(["git", "config", "user.email", "repopilot@users.noreply.github.com"], cwd=ROOT)
    subprocess.run("git checkout -B %s && git add -A && git commit -q -m %s" % (
        subprocess.list2cmdline([BRANCH]), subprocess.list2cmdline(["RepoPilot cloud agent: " + TASK[:60]])), shell=True, cwd=ROOT)
    token = os.environ.get("GITHUB_TOKEN", "")
    repo = os.environ.get("GITHUB_REPOSITORY", "")
    remote = "https://x-access-token:%s@github.com/%s.git" % (token, repo) if token and repo else "origin"
    p = subprocess.run(["git", "push", "-f", remote, "HEAD:refs/heads/" + BRANCH], cwd=ROOT, capture_output=True, text=True)
    result["pushed"] = p.returncode == 0
    if p.returncode != 0:
        print("push failed: " + p.stderr.replace(token, "***") if token else p.stderr)
    if p.returncode == 0 and OPEN_PR and token and repo:
        verdict = {True: "✅ The agent ran the build in GitHub Actions and it passed.",
                   False: "⚠️ The agent could not make the build pass (see the run).",
                   None: "⚠️ No build command ran: NOT verified."}[built]
        run_url = "%s/%s/actions/runs/%s" % (os.environ.get("GITHUB_SERVER_URL", "https://github.com"), repo, os.environ.get("GITHUB_RUN_ID", ""))
        body = "%s\n\n**Verification:** %s\n\nFiles: %s\n\nModel: %s\n\nCloud run: %s" % (
            summary or TASK, verdict, ", ".join(result["changed"]) or "-", MODEL, run_url)
        result.update(open_pull_request(repo, BRANCH, TASK[:70].replace("\n", " "), body))
        print("PR: %s" % (result.get("pr_url") or result.get("pr_error")))
    print("REPOPILOT_RESULT=" + json.dumps(result))
    return 0 if p.returncode == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
''';
