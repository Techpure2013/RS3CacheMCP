"""A forcing plan from coverage.py's reasons: at each line that stopped code, the values that make its
condition go the other way. Only simple conditions: a name or a.b.c path compared with nil, a literal, a
number, its length or next(); anything with a call in it is left out.

usage: python -I forceplan.py <plugin dir> <report.md.why.json> <plan.lua>
"""
import json
import re
import sys

PATH = r"[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*"
LIT = r'"[^"]*"|-?\d+(?:\.\d+)?|true|false'


def split_top(text, word):
    """text split on a word outside brackets."""
    out, depth, cur, i = [], 0, "", 0
    while i < len(text):
        ch = text[i]
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
        if depth == 0 and re.match(r"\s%s\s" % word, text[i:]):
            out.append(cur)
            cur = ""
            i += len(word) + 2
            continue
        cur += ch
        i += 1
    out.append(cur)
    return [p.strip() for p in out]


def lit(text):
    if text.startswith('"'):
        return {"lit": text[1:-1]}
    if text in ("true", "false"):
        return {"lit": text == "true"}
    return {"lit": float(text) if "." in text else int(text)}


def action(path, value):
    parts = path.split(".")
    return {"root": parts[0], "path": parts[1:], "value": value}


def atom(text, want):
    """Assignments that make one comparison come out as want, or None."""
    t = text.strip()
    while t.startswith("(") and t.endswith(")"):
        t = t[1:-1].strip()
    m = re.fullmatch(r"not\s+(.+)", t)
    if m:
        return atom(m.group(1), not want)
    m = re.fullmatch(r"(%s)\s*(==|~=)\s*nil" % PATH, t)
    if m:
        is_nil = (m.group(2) == "==") == want
        return [action(m.group(1), {"none": True} if is_nil else {"probe": True})]
    m = re.fullmatch(r"#(%s)\s*(==|~=|>|>=|<|<=)\s*(\d+)" % PATH, t)
    if m:
        op, n = m.group(2), int(m.group(3))
        good = {"==": n, "~=": n + 1, ">": n + 1, ">=": n, "<": max(n - 1, 0), "<=": n}[op]
        bad = {"==": n + 1, "~=": n, ">": n, ">=": max(n - 1, 0), "<": n, "<=": n + 1}[op]
        size = good if want else bad
        return [action(m.group(1), {"list": size} if size > 0 else {"empty": True})]
    m = re.fullmatch(r"next\((%s)\)\s*(==|~=)\s*nil" % PATH, t) or re.fullmatch(r"next\((%s)\)()" % PATH, t)
    if m:
        has = (m.group(2) in ("~=", "")) == want
        return [action(m.group(1), {"list": 1} if has else {"empty": True})]
    m = re.fullmatch(r"(%s)\s*(==|~=)\s*(%s)" % (PATH, LIT), t)
    if m:
        equal = (m.group(2) == "==") == want
        return [action(m.group(1), lit(m.group(3)) if equal else {"probe": True})]
    m = re.fullmatch(r"(%s)\s*(>=|>|<=|<)\s*(-?\d+)" % PATH, t)
    if m:
        op, n = m.group(2), int(m.group(3))
        ok = {">": n + 1, ">=": n, "<": n - 1, "<=": n}[op]
        not_ok = {">": n, ">=": n - 1, "<": n, "<=": n + 1}[op]
        return [action(m.group(1), {"lit": ok if want else not_ok})]
    if re.fullmatch(PATH, t):
        return [action(t, {"probe": True} if want else {"none": True})]
    return None


def cond(text, want):
    """Assignments for a whole condition, or None when any needed part can't be set."""
    ors = split_top(text, "or")
    if len(ors) > 1:
        if want:
            for part in ors:
                got = cond(part, True)
                if got:
                    return got
            return None
        out = []
        for part in ors:
            got = cond(part, False)
            if got is None:
                return None
            out += got
        return out
    ands = split_top(text, "and")
    if len(ands) > 1:
        if not want:
            for part in ands:
                got = cond(part, False)
                if got:
                    return got
            return None
        out = []
        for part in ands:
            got = cond(part, True)
            if got is None:
                return None
            out += got
        return out
    return atom(text, want)


def plan_for(root):
    """Actions for one stopping line, from its kind and text."""
    kind, text = root["kind"], root.get("text") or ""
    head = text.split(" … ")[0]
    m = re.match(r"(?:else)?if\s+(.+?)\s+then\b", head)
    if kind == "condition never true" and m:
        return cond(m.group(1), True)
    if kind in ("condition always true", "returned before here") and m:
        return cond(m.group(1), False)
    if kind == "loop never had an item":
        m = re.match(r"for\s+.+?\s+in\s+i?pairs\((%s)\)\s+do" % PATH, text)
        if m:
            return [action(m.group(1), {"list": 1})]
        m = re.match(r"for\s+\w+\s*=\s*\d+\s*,\s*#(%s)\s+do" % PATH, text)
        if m:
            return [action(m.group(1), {"list": 1})]
    return None


def lua(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v)
    if isinstance(v, str):
        return '"' + v.replace("\\", "\\\\").replace('"', '\\"') + '"'
    if isinstance(v, list):
        return "{" + ", ".join(lua(x) for x in v) + "}"
    if isinstance(v, dict):
        return "{" + ", ".join("%s = %s" % (k, lua(x)) for k, x in v.items()) + "}"
    raise ValueError(v)


def main():
    root_dir, why_path, out = sys.argv[1].replace("\\", "/").rstrip("/") + "/", sys.argv[2], sys.argv[3]
    data = json.load(open(why_path, encoding="utf-8"))
    by_source, planned, skipped = {}, 0, 0
    calls, seen = [], set()
    for it in data["items"]:
        if "functionLine" in it:
            key = (it["file"], it["functionLine"])
            if key not in seen:
                seen.add(key)
                calls.append({"source": "@" + root_dir + it["file"], "line": it["functionLine"],
                              "name": it.get("function") or "?", "holds": it["lines"]})
    for g in data["roots"]:
        r = g["root"]
        actions = plan_for(r)
        if not actions:
            skipped += 1
            continue
        source = "@" + root_dir + r["file"]
        by_source.setdefault(source, {})[r["line"]] = {"actions": actions, "text": r.get("text") or "",
                                                      "holds": g["lines"]}
        planned += 1
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        f.write("-- forcing plan, from forceplan.py\nreturn {\n")
        for source, lines in sorted(by_source.items()):
            f.write("  [%s] = {\n" % lua(source))
            for line, e in sorted(lines.items()):
                f.write("    [%d] = %s,\n" % (line, lua(e)))
            f.write("  },\n")
        f.write("  __calls = {\n")
        for c in calls:
            f.write("    %s,\n" % lua(c))
        f.write("  },\n")
        f.write("}\n")
    print("%d stopping lines planned, %d left out (a call in the condition, or a shape not parsed); "
          "%d functions never run, to call directly -> %s" % (planned, skipped, len(calls), out))


if __name__ == "__main__":
    main()
