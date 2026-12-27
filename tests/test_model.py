"""Runs the SQL model on a small hand-made order book and checks the answers worked out by hand."""
import subprocess
from pathlib import Path

import psycopg2
import pytest

SQL = Path(__file__).parent.parent / "sql"
DB = "retail_test"

# sheet, invoice, stock code, quantity, time, price, customer
LINES = [
    # Customer 1: the same invoice sits in both workbook tabs. Postage is not a product.
    (1, "100", "10001", 10, "2010-12-03 10:00", 2, 1),
    (2, "100", "10001", 10, "2010-12-03 10:00", 2, 1),
    (2, "100", "POST", 1, "2010-12-03 10:00", 18, 1),
    # Customer 2: a huge order cancelled in full minutes later, then a real one.
    (2, "200", "10002", 74215, "2011-01-18 10:01", 1, 2),
    (2, "C201", "10002", -74215, "2011-01-18 10:17", 1, 2),
    (2, "202", "10002", 5, "2011-02-01 09:00", 1, 2),
    # Customer 3: one of two lines returned, so the order still counts.
    (2, "300", "10001", 4, "2011-03-01 09:00", 5, 3),
    (2, "300", "10003", 1, "2011-03-01 09:00", 7, 3),
    (2, "C301", "10003", -1, "2011-03-05 09:00", 7, 3),
    # Customer 4: two identical orders, one cancellation. Only the later order goes.
    (2, "400", "10001", 6, "2011-04-01 09:00", 3, 4),
    (2, "401", "10001", 6, "2011-04-10 09:00", 3, 4),
    (2, "C402", "10001", -6, "2011-04-12 09:00", 3, 4),
    # Customer 5: cancelled something bought before the data starts. Never ordered here.
    (1, "C500", "10001", -3, "2009-12-02 09:00", 3, 5),
    # Customer 6: four orders, the last exactly 90 days before 10 December 2011.
    *[(2, f"60{i}", "10001", 1, f"2011-0{i}-11 09:00", 100, 6) for i in (6, 7, 8, 9)],
    # Customer 7: four orders, the last 91 days before.
    *[(2, f"70{i}", "10001", 1, f"2011-0{i}-10 09:00", 100, 7) for i in (6, 7, 8, 9)],
    # No customer id: counted in sales, never in customer analysis.
    (2, "800", "10001", 1, "2011-05-01 09:00", 9, None),
    # Stock write-off: free of charge, not a sale.
    (2, "900", "10001", -50, "2011-05-01 09:00", 0, None),
]


@pytest.fixture(scope="module")
def db():
    subprocess.run(["dropdb", "--if-exists", DB], check=True)
    subprocess.run(["createdb", DB], check=True)
    conn = psycopg2.connect(dbname=DB)
    conn.autocommit = True
    cur = conn.cursor()
    cur.execute((SQL / "01_schema.sql").read_text())
    cur.executemany(
        "INSERT INTO raw.lines VALUES (%s, %s, %s, 'x', %s, %s, %s, %s, 'United Kingdom')", LINES)
    for name in ("02_model.sql", "03_analysis.sql"):
        cur.execute((SQL / name).read_text())
    yield cur
    conn.close()
    subprocess.run(["dropdb", DB], check=True)


def rows(cur, sql):
    cur.execute(sql)
    return cur.fetchall()


def test_an_invoice_in_both_tabs_is_counted_once_and_postage_is_left_out(db):
    assert rows(db, "SELECT invoice, gross_value FROM mart.orders WHERE customer_id = 1") == [("100", 20)]


def test_a_fully_cancelled_order_is_not_an_order(db):
    assert rows(db, "SELECT invoice, order_no FROM mart.orders WHERE customer_id = 2") == [("202", 1)]


def test_a_partly_returned_order_counts_and_spend_is_net_of_the_return(db):
    assert rows(db, "SELECT frequency, spend FROM mart.rfm('2011-12-10') WHERE customer_id = 3") == [(1, 20)]


def test_one_cancellation_removes_only_the_latest_matching_order(db):
    assert rows(db, "SELECT invoice FROM mart.orders WHERE customer_id = 4") == [("400",)]


def test_a_customer_with_only_cancellations_is_not_scored(db):
    assert rows(db, "SELECT * FROM mart.rfm('2011-12-10') WHERE customer_id = 5") == []


def test_ninety_days_is_still_active_and_ninety_one_is_slipping(db):
    assert rows(db, "SELECT customer_id, recency, segment FROM mart.rfm('2011-12-10') "
                    "WHERE customer_id IN (6, 7) ORDER BY 1") == [(6, 90, "Loyal"), (7, 91, "Slipping regulars")]


def test_scores_ignore_orders_placed_after_the_snapshot(db):
    assert rows(db, "SELECT frequency, recency, spend FROM mart.rfm('2011-08-01') WHERE customer_id = 6") == [(2, 21, 200)]


def test_backtest_reports_what_happened_after_the_snapshot(db):
    assert rows(db, "SELECT customer_id, returned, later_value FROM mart.backtest('2011-08-01') "
                    "WHERE customer_id IN (3, 6) ORDER BY 1") == [(3, False, 0), (6, True, 200)]


def test_sales_without_a_customer_stay_in_sales_but_write_offs_do_not(db):
    assert rows(db, "SELECT sum(value), count(*) FROM mart.lines WHERE customer_id IS NULL") == [(9, 1)]
