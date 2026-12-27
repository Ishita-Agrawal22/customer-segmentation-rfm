-- Every check has an expected value. build.py stops if any of them differs.
CREATE TABLE mart.checks AS
WITH overlap AS (
    SELECT invoice, stock_code, quantity, price, invoiced_at, customer_id,
           count(*) FILTER (WHERE sheet = 1) AS tab1, count(*) FILTER (WHERE sheet = 2) AS tab2
    FROM raw.lines WHERE invoiced_at >= DATE '2010-12-01' AND invoiced_at < DATE '2010-12-10'
    GROUP BY 1, 2, 3, 4, 5, 6
)
SELECT * FROM (VALUES
    (1, 'Rows loaded match the published row count',
        (SELECT count(*) FROM raw.lines), 1067371),
    (2, 'December 2010 rows that differ between the two workbook tabs',
        (SELECT count(*) FROM overlap WHERE tab1 <> tab2), 0),
    (3, 'Invoices linked to more than one customer',
        (SELECT count(*) FROM (SELECT FROM raw.lines GROUP BY invoice HAVING count(DISTINCT customer_id) > 1) x), 0),
    (4, 'Cancelled lines paired with a sale made after the cancellation',
        (SELECT count(*) FROM mart.reversed_lines r JOIN mart.lines s USING (line_id)
         WHERE NOT EXISTS (SELECT FROM mart.lines c WHERE c.is_cancellation AND c.customer_id = s.customer_id
             AND c.stock_code = s.stock_code AND c.price = s.price AND c.quantity = -s.quantity
             AND c.invoiced_at >= s.invoiced_at)), 0),
    (5, 'Customers with orders but no segment, or the reverse',
        (SELECT count(*) FROM (SELECT DISTINCT customer_id FROM mart.orders) o
         FULL JOIN mart.customers c USING (customer_id) WHERE o.customer_id IS NULL OR c.segment IS NULL), 0),
    (6, 'Order value in customer totals minus order value in the orders table',
        (SELECT round(sum(avg_order * frequency)) FROM mart.customers)::bigint
        - (SELECT round(sum(gross_value)) FROM mart.orders)::bigint, 0),
    (7, 'Win-back list customers who ordered in the last 90 days',
        (SELECT count(*) FROM mart.winback_list JOIN mart.orders USING (customer_id)
         WHERE order_date >= DATE '2011-12-10' - 90), 0)
) AS c (check_no, name, actual, expected);

-- From the raw file to the figures used, in pounds.
CREATE TABLE mart.sales_bridge AS
SELECT * FROM (VALUES
    (1, 'All rows as published',             (SELECT sum(quantity * price) FROM raw.lines)),
    (2, 'December 2010 rows counted twice', -(SELECT sum(quantity * price) FROM raw.lines
                                              WHERE sheet = 1 AND invoiced_at >= DATE '2010-12-01')),
    (3, 'Postage, fees, vouchers and adjustments',
        (SELECT sum(value) FROM mart.lines) - (SELECT sum(quantity * price) FROM raw.lines
                                               WHERE NOT (sheet = 1 AND invoiced_at >= DATE '2010-12-01'))),
    (4, 'Net product sales',                 (SELECT sum(value) FROM mart.lines)),
    (5, 'Sales with no customer id',        -(SELECT sum(value) FROM mart.lines WHERE customer_id IS NULL)),
    (6, 'Net sales to known customers',      (SELECT sum(value) FROM mart.lines WHERE customer_id IS NOT NULL))
) AS b (step, name, value);
