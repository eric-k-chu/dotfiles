# Quota table for the Rex "Show Quota" popup. Reads `quota-axi --json` from stdin.
import datetime, json, sys

now = datetime.datetime.now(datetime.timezone.utc)
HEADERS = ("PROVIDER", "SCOPE", "LEFT", "RESETS", "LIMITED BY")


def resets_in(value):
    if not value:
        return "-"
    try:
        h = (datetime.datetime.fromisoformat(value.replace("Z", "+00:00")) - now).total_seconds() / 3600
    except ValueError:
        return value
    return "%.1fd" % (h / 24) if h >= 24 else "%.1fh" % h


def left(pct):
    if pct is None:
        return "?"
    return "%d%%%s" % (pct, " !" if pct < 20 else "")


def scope_rows(p):
    windows = {w["id"]: w for w in p.get("windows", [])}
    for a in p["quotaSemantics"]["effectiveAvailability"]:
        limiting = a.get("limitingWindowIds") or a.get("boundedBy") or []
        reset = next((windows[i].get("resetsAt") for i in limiting if i in windows), None)
        yield (p["_name"], a["scope"].replace("model:", ""), left(a.get("effectivePercentRemaining")),
               resets_in(reset), " + ".join(limiting))


def window_rows(p):
    # Providers like openrouter have spend caps but no resolved quota scope; show each window instead.
    for w in p.get("windows", []):
        label = w.get("label", w["id"])
        if "limitUsd" in w:
            label += " ($%g / $%g)" % (w.get("spentUsd", 0), w["limitUsd"])
        yield (p["_name"], "all", left(w.get("percentRemaining")),
               resets_in(w.get("resetsAt") or w.get("resetText")), label)


def provider_rows(p):
    if p.get("quotaSemantics", {}).get("effectiveAvailability"):
        return list(scope_rows(p))
    if p.get("windows"):
        return list(window_rows(p))
    return [(p["_name"], "-", "?", "-", p.get("state", {}).get("status", "unavailable"))]


def print_table(rows):
    widths = [max(len(str(r[i])) for r in [HEADERS] + rows) for i in range(len(HEADERS))]
    right = {2}

    def line(l, m, r):
        return l + m.join("─" * (w + 2) for w in widths) + r

    def cells(row):
        return "│" + "│".join(
            " " + (str(c).rjust(w) if i in right else str(c).ljust(w)) + " " for i, (c, w) in enumerate(zip(row, widths))
        ) + "│"

    print(line("┌", "┬", "┐"))
    print(cells(HEADERS))
    print(line("├", "┼", "┤"))
    for i, row in enumerate(rows):
        if i and row[0] != rows[i - 1][0]:
            print(line("├", "┼", "┤"))
        print(cells(row))
    print(line("└", "┴", "┘"))


try:
    data = json.load(sys.stdin)
except ValueError:
    print("quota-axi did not return JSON")
    sys.exit(0)

providers = [p for p in data.get("providers", []) if not p.get("notSetUp")]
counts = {}
for p in providers:
    counts[p["provider"]] = counts.get(p["provider"], 0) + 1
for p in providers:
    # Several accounts for one provider (e.g. two Claude profiles): tell them apart by plan.
    multi = counts[p["provider"]] > 1 and p.get("plan")
    p["_name"] = "%s (%s)" % (p["provider"], p["plan"]) if multi else p["provider"]

rows = [r for p in providers for r in provider_rows(p)]
if not rows:
    print("quota-axi returned no quota rows")
    sys.exit(0)
print_table(rows)
