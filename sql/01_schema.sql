-- One table, exactly as published. "sheet" records which workbook tab a row came from.
DROP SCHEMA IF EXISTS raw CASCADE;
CREATE SCHEMA raw;
CREATE TABLE raw.lines (
    sheet       int         NOT NULL,
    invoice     text        NOT NULL,
    stock_code  text        NOT NULL,
    description text,
    quantity    int         NOT NULL,
    invoiced_at timestamp   NOT NULL,
    price       numeric     NOT NULL,
    customer_id int,
    country     text        NOT NULL
);
