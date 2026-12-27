-- Clean product lines, then one row per customer order.
DROP SCHEMA IF EXISTS mart CASCADE;
CREATE SCHEMA mart;

-- Both workbook tabs contain 1-9 December 2010, line for line, so that week is read from tab 2 only.
-- Postage, fees, vouchers and manual adjustments are not products and are left out.
CREATE TABLE mart.lines AS
SELECT row_number() OVER (ORDER BY invoiced_at, invoice, stock_code, quantity, price) AS line_id,
       invoice, upper(stock_code) AS stock_code, description, quantity, invoiced_at, price,
       quantity * price AS value, customer_id, country,
       invoice LIKE 'C%' AS is_cancellation
FROM raw.lines
WHERE NOT (sheet = 1 AND invoiced_at >= DATE '2010-12-01')
  AND upper(stock_code) ~ '^(\d{5}|DCGS|PADS|SP1002)'
  AND price > 0
  AND (quantity > 0 OR invoice LIKE 'C%');

CREATE INDEX ON mart.lines (customer_id, stock_code, price);

-- A cancellation names no original invoice. Pair it with the latest earlier sale by the
-- same customer of the same product, price and quantity.
CREATE TABLE mart.reversed_lines AS
SELECT DISTINCT s.line_id
FROM mart.lines c
CROSS JOIN LATERAL (
    SELECT line_id FROM mart.lines s
    WHERE NOT s.is_cancellation AND s.customer_id = c.customer_id AND s.stock_code = c.stock_code
      AND s.price = c.price AND s.quantity = -c.quantity AND s.invoiced_at <= c.invoiced_at
    ORDER BY s.invoiced_at DESC, s.line_id DESC LIMIT 1
) s
WHERE c.is_cancellation;

-- An order counts unless every one of its lines was later cancelled.
CREATE TABLE mart.orders AS
SELECT customer_id, invoice, min(invoiced_at) AS ordered_at, min(invoiced_at)::date AS order_date,
       sum(value) AS gross_value,
       row_number() OVER (PARTITION BY customer_id ORDER BY min(invoiced_at), invoice) AS order_no
FROM mart.lines LEFT JOIN mart.reversed_lines r USING (line_id)
WHERE NOT is_cancellation AND customer_id IS NOT NULL
GROUP BY customer_id, invoice
HAVING bool_or(r.line_id IS NULL);

CREATE INDEX ON mart.orders (customer_id, order_date);
