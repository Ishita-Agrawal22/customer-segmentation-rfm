"""Stops if a data check fails, then writes the dashboard and the win-back list to output/."""
import csv
import json
from datetime import date
from pathlib import Path

import psycopg2

ROOT = Path(__file__).parent
OUT = ROOT / "output"
START = date(2009, 12, 1)
SEGMENTS = ["Champions", "Loyal", "New or occasional", "Slipping regulars", "Lapsed occasional", "Lost"]

cur = psycopg2.connect("").cursor()


def q(sql):
    cur.execute(sql)
    return cur.fetchall()


checks = q("SELECT name, actual, expected FROM mart.checks ORDER BY check_no")
failed = [c for c in checks if c[1] != c[2]]
if failed:
    raise SystemExit(f"Data checks failed: {failed}")

orders = {}
for cid, day, value in q("SELECT customer_id, order_date, round(gross_value) FROM mart.orders ORDER BY customer_id, order_no"):
    orders.setdefault(cid, []).extend([(day - START).days, int(value)])

june = {c[0]: c[1:] for c in q("SELECT customer_id, r, f, segment, returned FROM mart.snapshot_jun")}
customers = []
for cid, country, spend, r, f, m, segment in q(
        "SELECT customer_id, country, round(spend), r, f, m, segment FROM mart.customers ORDER BY customer_id"):
    j = june.get(cid)
    customers.append([cid, country, int(spend), r, f, m, SEGMENTS.index(segment),
                      [j[0], j[1], SEGMENTS.index(j[2]), int(j[3])] if j else 0, orders[cid]])

cur.execute("SELECT * FROM mart.winback_list ORDER BY priority")
columns = [d.name for d in cur.description]
winback = cur.fetchall()

# Share of later order value reached at each 1% of customers contacted, per ranking.
gains = {}
for snapshot in ("jun", "dec"):
    test = q(f"SELECT later_value, returned, rank_spend, rank_score, rank_recency "
             f"FROM mart.winback_test WHERE snapshot = '{snapshot}'")
    total = sum(t[0] for t in test)
    curves = []
    for rank in (2, 3, 4):
        ranked = sorted(test, key=lambda t: t[rank])
        cut = [ranked[:round(len(ranked) * p / 100)] for p in range(101)]
        curves.append([round(float(sum(t[0] for t in c) / total), 4) for c in cut])
        if rank == 2:
            returned = [round(sum(t[1] for t in c) / len(c), 4) if c else 0 for c in cut]
    gains[snapshot] = {"n": len(test), "base": sum(t[1] for t in test) / len(test), "curves": curves, "returned": returned}

data = {
    "segments": SEGMENTS,
    "customers": customers,
    "next": [[n, o, float(r)] for n, o, r in q("SELECT * FROM mart.next_order ORDER BY 1")],
    "second": [[d, float(r), n] for d, r, n in q("SELECT * FROM mart.second_order ORDER BY 1")],
    "cohorts": [[c.isoformat()[:7], s, m, a] for c, s, m, a in q("SELECT * FROM mart.cohorts ORDER BY 1, 3")],
    "gains": gains,
    "winback": [[float(v) if hasattr(v, "is_finite") else v for v in w] for w in winback],
    "winbackColumns": columns,
    "bridge": [[n, float(v)] for n, v in q("SELECT name, value FROM mart.sales_bridge ORDER BY step")],
    "checks": checks,
}

OUT.mkdir(exist_ok=True)
page = (ROOT / "dashboard_template.html").read_text(encoding="utf-8")
payload = json.dumps(data, separators=(",", ":")).replace("</", "<\\/")
(OUT / "dashboard.html").write_text(page.replace("/*DATA*/null", payload), encoding="utf-8")
with open(OUT / "winback_list.csv", "w", newline="", encoding="utf-8") as f:
    csv.writer(f).writerows([columns, *winback])
print(f"{len(customers):,} customers, {len(winback):,} on the win-back list, {len(checks)} checks passed")
