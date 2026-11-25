"""Writes tools/forever_diff.txt: recipe sources that changed between the Classic build
(AuctionX/Sources.lua.classic.bak) and the current Forever AuctionX/Sources.lua."""
import os
import re
import gen_sources as g

HERE = os.path.dirname(os.path.abspath(__file__))


def load(path):
    text = open(path, encoding="utf-8").read()
    return {k: g.lua_table(re.search(r"^AX\.%s = (\{.*?^\})" % k, text, re.S | re.M).group(1))
            for k in ("SOURCES", "VENDORS")}


def desc(s, vendors):
    if not s:
        return "-"
    out = s[5] + (" item %s" % s[7] if s[7] else "")
    if s[5] == "vendor":
        ids = s[9] if len(s) > 9 and s[9] else []
        out += " %s [%s]" % (s[6], ", ".join("%s (%s)" % (vendors[n][0], vendors[n][2] or "?") for n in ids[:4]) +
                             (" +%d" % (len(ids) - 4) if len(ids) > 4 else ""))
    return out


old, new = load(g.CLASSIC), load(g.OUT)
_, info = g.recipe_names()
rows, added, removed, changed = [], 0, 0, 0
for sid in sorted(set(old["SOURCES"]) | set(new["SOURCES"])):
    o, n = old["SOURCES"].get(sid), new["SOURCES"].get(sid)
    key = lambda s: s and (s[5], s[7], tuple(s[9]) if len(s) > 9 and s[9] else ())
    if key(o) == key(n):
        continue
    added += o is None
    removed += n is None
    changed += bool(o and n)
    tag = "ADDED" if o is None else "REMOVED" if n is None else "CHANGED"
    rows.append("%s\t%d\t%s\t%s\t->\t%s" % (tag, sid, info.get(sid, (0, "?"))[1], desc(o, old["VENDORS"]), desc(n, new["VENDORS"])))
with open(os.path.join(HERE, "forever_diff.txt"), "w", encoding="utf-8", newline="\r\n") as f:
    f.write("# Classic -> Forever recipe sources. added %d, removed %d, changed %d\n" % (added, removed, changed))
    f.write("# tag\tspell\trecipe\told how [vendors]\t->\tnew how [vendors]\n")
    f.write("\n".join(rows) + "\n")
print("added", added, "removed", removed, "changed", changed)
