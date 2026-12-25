#!/usr/bin/env python3
"""Rebuild the generated part of README.md (between the auto markers).

    python3 tools/readme.py            # rewrite
    python3 tools/readme.py --check    # exit 1 if README.md is stale

The skill table follows skills/: a new skill appears with the first sentence of
its description, and wording you edit in the second column is kept.
"""
import json, os, re, subprocess, sys

KIT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
START, END = "<!-- auto:start -->", "<!-- auto:end -->"
ROW = re.compile(r"^\| \[`([\w-]+)`\]\(skills/[^)]+\) \| (.+?) \|", re.M)

def read(*parts):
    with open(os.path.join(KIT, *parts), encoding="utf-8") as f:
        return f.read()

def count(skill, sub):
    total = 0
    for _, dirs, files in os.walk(os.path.join(KIT, "skills", skill, sub)):
        dirs[:] = [d for d in dirs if d != "__pycache__"]
        total += sum(not f.startswith(".") for f in files)
    return total

def block(old):
    keep = dict(ROW.findall(old))
    skills = sorted(n for n in os.listdir(os.path.join(KIT, "skills"))
                    if os.path.isfile(os.path.join(KIT, "skills", n, "SKILL.md")))
    rows, totals = [], [0, 0, 0]
    for name in skills:
        what = keep.get(name)
        if not what:
            raw = re.search(r"^description:\s*(.*)$", read("skills", name, "SKILL.md"), re.M).group(1)
            desc = json.loads(raw) if raw.startswith('"') else raw
            what = re.split(r"(?<=\.)\s", desc)[0].replace("|", "\\|")
        n = [count(name, s) for s in ("references", "templates", "scripts")]
        totals = [a + b for a, b in zip(totals, n)]
        has = ", ".join(f"{v} {w}{'s' * (v != 1)}" for v, w in zip(n, ("reference", "template", "script")) if v)
        rows.append(f"| [`{name}`](skills/{name}/SKILL.md) | {what} | {has or '-'} |")
    helptext = subprocess.run([sys.executable, os.path.join(KIT, "skills/c64-toolchain/scripts/c64.py"), "--help"],
                              capture_output=True, text=True, check=True).stdout
    commands = re.search(r"\{([\w,-]+)\}", helptext).group(1).split(",")
    agents = sorted(f[:-3] for f in os.listdir(os.path.join(KIT, "agents", "claude-code")) if f.endswith(".md"))
    return "\n".join([
        f"**{len(skills)} skills**, {totals[0]} reference files, {totals[1]} templates and {totals[2]} scripts. "
        + "`c64.py` commands: " + ", ".join(f"`{c}`" for c in commands) + ".", "",
        "| Skill | What your agent can do with it | Includes |", "|---|---|---|", *rows, "",
        "Claude Code subagents: " + ", ".join(f"[`{a}`](agents/claude-code/{a}.md)" for a in agents)
        + " (runs a review in its own context)."])

def main():
    old = read("README.md")
    if old.count(START) != 1 or old.count(END) != 1:
        sys.exit("README.md needs exactly one pair of auto markers")
    new = old[:old.index(START) + len(START)] + "\n" + block(old) + "\n" + old[old.index(END):]
    if "--check" in sys.argv:
        sys.exit(0 if new == old else "README.md is stale: run tools/readme.py")
    with open(os.path.join(KIT, "README.md"), "w", encoding="utf-8") as f:
        f.write(new)
    print("README.md", "updated" if new != old else "already current")

if __name__ == "__main__":
    main()
