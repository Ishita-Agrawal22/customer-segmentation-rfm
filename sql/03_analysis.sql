-- RFM scores and segment for every customer, using only what was known before as_of.
-- Recency and frequency use fixed cut-offs: most repeat orders arrive within 90 days (80% do), and
-- quintiles of order count would split customers with identical counts. Money uses quintiles.
CREATE FUNCTION mart.rfm(as_of date)
RETURNS TABLE (customer_id int, country text, recency int, frequency int, spend numeric, avg_order numeric,
               r int, f int, m int, segment text)
LANGUAGE sql STABLE AS $$
    WITH history AS (
        SELECT o.customer_id, as_of - max(order_date) AS recency, count(*)::int AS frequency,
               avg(gross_value) AS avg_order
        FROM mart.orders o WHERE order_date < as_of GROUP BY 1
    ), money AS (
        SELECT l.customer_id, sum(value) AS spend, max(l.country) AS country
        FROM mart.lines l WHERE invoiced_at < as_of AND l.customer_id IS NOT NULL GROUP BY 1
    ), scored AS (
        SELECT h.customer_id, country, recency, frequency, spend, avg_order,
               CASE WHEN recency <= 30 THEN 5 WHEN recency <= 90 THEN 4 WHEN recency <= 180 THEN 3
                    WHEN recency <= 365 THEN 2 ELSE 1 END AS r,
               CASE WHEN frequency >= 12 THEN 5 WHEN frequency >= 7 THEN 4 WHEN frequency >= 4 THEN 3
                    WHEN frequency >= 2 THEN 2 ELSE 1 END AS f,
               ntile(5) OVER (ORDER BY spend, h.customer_id) AS m
        FROM history h JOIN money USING (customer_id)
    )
    SELECT *, CASE WHEN r = 1 THEN 'Lost'
                   WHEN r <= 3 AND f >= 3 THEN 'Slipping regulars'
                   WHEN r <= 3 THEN 'Lapsed occasional'
                   WHEN f >= 4 AND m = 5 THEN 'Champions'
                   WHEN f >= 3 THEN 'Loyal'
                   ELSE 'New or occasional' END
    FROM scored
$$;

-- The same scores, plus what each customer did in the next 183 days.
CREATE FUNCTION mart.backtest(as_of date)
RETURNS TABLE (customer_id int, recency int, frequency int, spend numeric, avg_order numeric, r int, f int, m int,
               segment text, returned boolean, later_value numeric)
LANGUAGE sql STABLE AS $$
    SELECT s.customer_id, s.recency, s.frequency, s.spend, s.avg_order, s.r, s.f, s.m, s.segment,
           count(o.invoice) > 0, coalesce(sum(o.gross_value), 0)
    FROM mart.rfm(as_of) s
    LEFT JOIN mart.orders o ON o.customer_id = s.customer_id
                           AND o.order_date >= as_of AND o.order_date < as_of + 183
    GROUP BY 1, 2, 3, 4, 5, 6, 7, 8, 9
$$;

-- Snapshots: the day after the data ends, 183 days before it, and one year before it.
CREATE TABLE mart.customers    AS SELECT * FROM mart.rfm('2011-12-10');
CREATE TABLE mart.snapshot_jun AS SELECT * FROM mart.backtest('2011-06-10');
CREATE TABLE mart.snapshot_dec AS SELECT * FROM mart.backtest('2010-12-10');

-- How often a customer silent for 91-365 days came back, by silence and past order count.
CREATE VIEW mart.return_rates AS
SELECT snapshot, r, least(f, 4) AS f, count(*) AS customers, avg(returned::int) AS return_rate
FROM (SELECT 'dec' AS snapshot, * FROM mart.snapshot_dec
      UNION ALL SELECT 'jun', * FROM mart.snapshot_jun) s
WHERE r IN (2, 3)
GROUP BY 1, 2, 3;

-- Which ranking finds the silent customers worth contacting? Each snapshot is ranked three ways and
-- compared with what those customers then spent. The combined score uses the other snapshot's return
-- rates, so it never sees the outcome it is judged on.
CREATE TABLE mart.winback_test AS
SELECT s.snapshot, s.customer_id, s.returned, s.later_value,
       row_number() OVER (PARTITION BY s.snapshot ORDER BY s.spend DESC, s.customer_id) AS rank_spend,
       row_number() OVER (PARTITION BY s.snapshot ORDER BY p.return_rate * s.avg_order DESC, s.customer_id) AS rank_score,
       row_number() OVER (PARTITION BY s.snapshot ORDER BY s.recency, s.customer_id) AS rank_recency
FROM (SELECT 'dec' AS snapshot, 'jun' AS other, * FROM mart.snapshot_dec
      UNION ALL SELECT 'jun', 'dec', * FROM mart.snapshot_jun) s
JOIN mart.return_rates p ON p.snapshot = s.other AND p.r = s.r AND p.f = least(s.f, 4);

-- The list to act on: customers silent for 91-365 days now, highest past spend first,
-- because no other ranking clearly beat it in either test and it is the simplest to run.
CREATE TABLE mart.winback_list AS
WITH pooled AS (
    SELECT r, f, sum(return_rate * customers) / sum(customers) AS return_rate
    FROM mart.return_rates GROUP BY 1, 2
)
SELECT row_number() OVER (ORDER BY spend DESC, customer_id) AS priority,
       customer_id, country, segment, recency AS days_silent, frequency AS orders, round(spend, 2) AS net_spend,
       round(avg_order, 2) AS avg_order, round(return_rate, 3) AS past_return_rate
FROM mart.customers c JOIN pooled p ON p.r = c.r AND p.f = least(c.f, 4);

-- Chance of another order within 180 days, by how many orders the customer has placed so far.
-- Only orders with a full 180 days of data after them are counted, and only customers first seen
-- from March 2010 on, because earlier ones may be older customers whose first orders are not in the data.
CREATE VIEW mart.next_order AS
SELECT least(order_no, 10) AS order_no, count(*) AS orders, avg((gap <= 180)::int) AS rate
FROM (SELECT order_no, order_date,
             first_value(order_date) OVER (PARTITION BY customer_id ORDER BY order_no) AS first_date,
             coalesce(lead(order_date) OVER (PARTITION BY customer_id ORDER BY order_no) - order_date, 9999) AS gap
      FROM mart.orders) o
WHERE order_date <= DATE '2011-12-09' - 180 AND first_date >= DATE '2010-03-01'
GROUP BY 1;

-- Days from first to second order. Same customers as above.
CREATE VIEW mart.second_order AS
SELECT day, avg((gap <= day)::int) AS rate, count(*) AS customers
FROM (SELECT customer_id, min(order_date) FILTER (WHERE order_no = 1) AS first_date,
             coalesce(min(order_date) FILTER (WHERE order_no = 2) - min(order_date), 9999) AS gap
      FROM mart.orders GROUP BY 1) c
CROSS JOIN generate_series(0, 180, 5) AS day
WHERE first_date >= DATE '2010-03-01' AND first_date <= DATE '2011-12-09' - 180
GROUP BY 1;

CREATE VIEW mart.cohorts AS
WITH firsts AS (
    SELECT customer_id, date_trunc('month', min(order_date))::date AS cohort FROM mart.orders GROUP BY 1
), sizes AS (SELECT cohort, count(*) AS size FROM firsts GROUP BY 1)
SELECT cohort, size, (extract(year FROM age(date_trunc('month', order_date), cohort)) * 12
              + extract(month FROM age(date_trunc('month', order_date), cohort)))::int AS month_no,
       count(DISTINCT customer_id) AS active
FROM mart.orders JOIN firsts USING (customer_id) JOIN sizes USING (cohort)
WHERE order_date < DATE '2011-12-01' AND cohort < DATE '2011-12-01'
GROUP BY 1, 2, 3;

CREATE VIEW mart.monthly AS
SELECT date_trunc('month', order_date)::date AS month,
       sum(gross_value) FILTER (WHERE order_no = 1) AS first_orders,
       sum(gross_value) FILTER (WHERE order_no > 1) AS repeat_orders,
       count(DISTINCT customer_id) AS customers
FROM mart.orders GROUP BY 1;
