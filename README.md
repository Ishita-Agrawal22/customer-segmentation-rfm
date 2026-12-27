# Customer segmentation: who to keep and who to win back

**[Open the live dashboard](https://ishita-agrawal22.github.io/customer-segmentation-rfm/output/dashboard.html)**

An RFM (recency, frequency, monetary) analysis of 1.07 million invoice lines from a UK online gift wholesaler, built in PostgreSQL with an interactive HTML dashboard. This is a personal portfolio project on a public dataset. It is not client or employer work.

**The question:** which customers bring in the money, which of them have gone quiet, and who should be contacted first?

![Overview of the dashboard](output/images/overview.png)

## Findings

Data covers 1 December 2009 to 9 December 2011: 36,346 orders from 5,839 customers, worth £16.4m after returns.

1. **15% of customers bring in 66% of sales.** These 864 Champions order often, recently, and spend the most.
2. **544 regular customers have gone quiet.** They placed four or more orders, then nothing for 91 to 365 days. They have spent £1.40m so far.
3. **Quiet regulars are worth more attention than recent one-time buyers.** In a June 2011 snapshot, 71% of customers with four or more orders who had been silent for 91 to 180 days came back within 183 days. For customers with one order in the last 90 days it was 47%. In December 2010 the figures were 51% and 25%.
4. **The second order is the hardest to get.** 55% of new customers place it within 180 days. After five orders, the chance of another is 83%.
5. **Past spend is the best simple way to rank a win-back list.** In the June 2011 test, the top 20% by past spend held 54% of what silent customers went on to order. Ranking by most recent order found 30%, and a combined return-rate score found 51%. In December 2010 past spend and the combined score were level (50% and 51%).

## Recommendations

| Priority | Action | Basis |
|---|---|---|
| 1 | Contact the first 275 customers on the [win-back list](output/winback_list.csv) | They are 20% of the silent group and 63% of its past spend |
| 2 | Alert the sales team when a customer with four or more orders passes 90 days of silence | 83% of repeat orders arrive within 90 days; return rates fall after 180 days |
| 3 | Give new customers a reason to place a second order in the first 90 days | Finding 4 |
| 4 | Leave a random part of the win-back list uncontacted | Some customers return anyway, so only a comparison group shows what the campaign added |

## Dashboard

[`output/dashboard.html`](output/dashboard.html) is one file that also works offline. [Open it live](https://ishita-agrawal22.github.io/customer-segmentation-rfm/output/dashboard.html).

| View | What you can do |
|---|---|
| Overview | Compare each segment's share of customers with its share of sales, by market |
| RFM grid | Switch cells between customers, sales and return rate, and open a cell to see who is in it |
| Movement | Follow each segment from June to December 2011 |
| Repeat purchase | Read second-order timing and monthly cohorts |
| Win-back | Set how many customers you can contact, compare ranking methods, download the list |
| Customer lookup | See every order for one customer |
| Data and checks | Trace the raw file to the figures used |

![Return rate by recency and frequency](output/images/rfm_grid.png)
![Win-back test](output/images/winback.png)

## A problem in the source file

The workbook has two tabs, and both contain 1 to 9 December 2010, line for line (22,523 rows). Stacking the tabs, the obvious way to load the file, counts £377,000 of net sales twice. The model reads that period from the second tab only, and a check confirms that the two copies are identical.

Two other cleaning rules change results:

- **Cancelled orders.** The file does not say which invoice a cancellation refers to. Each one is paired with the latest earlier sale of the same product, price and quantity to the same customer. An order cancelled in full is not counted. One such order was for 74,215 jars, cancelled 16 minutes later.
- **Non-products.** Postage, fees, vouchers and manual adjustments are left out.

## How it works

| File | What it does |
|---|---|
| `load.py`, `sql/01_schema.sql` | Load both workbook tabs unchanged |
| `sql/02_model.sql` | Clean the lines, pair cancellations, build one row per order |
| `sql/03_analysis.sql` | RFM scores for any date, snapshots, win-back test, cohorts and repeat purchase |
| `sql/04_checks.sql` | Seven data checks and the bridge from raw to final sales |
| `build.py` | Stops if a check fails, then writes the dashboard and win-back list |
| `tests/test_model.py` | Runs the SQL on a small hand-made order book with answers worked out by hand |

You need PostgreSQL, Python 3, `curl` and `unzip`:

```bash
pip install -r requirements.txt
createdb retail
./run.sh
pytest
```

`run.sh` downloads the data and rebuilds the `raw` and `mart` schemas in the `retail` database. `pytest` creates and drops a separate `retail_test` database.

## Segments

| Segment | Last order | Orders | Customers | Share of sales |
|---|---|---|---|---|
| Champions | 90 days or less | 7 or more, top fifth by spend | 864 | 65.6% |
| Loyal | 90 days or less | 4 or more, not a Champion | 986 | 11.0% |
| New or occasional | 90 days or less | 1 to 3 | 1,026 | 4.3% |
| Slipping regulars | 91 to 365 days | 4 or more | 544 | 8.5% |
| Lapsed occasional | 91 to 365 days | 1 to 3 | 830 | 3.3% |
| Lost | Over 365 days | Any | 1,589 | 7.2% |

Recency and frequency use fixed cut-offs instead of quintiles, because quintiles would put customers with the same number of orders in different groups. Only spend uses quintiles.

## Limits

- The win-back test shows which silent customers later spent more. It does not show what contacting them would add.
- 14% of net product sales have no customer id and cannot be segmented.
- The data starts in December 2009, so customers who bought before then look newer than they are. Second-order figures leave out anyone first seen before March 2010.
- The June 2011 test period includes the Christmas season and the December 2010 one does not, so return rates differ between them.
- Orders cancelled in full are removed from every snapshot, even if the cancellation came later. This affects fewer than 25 orders per snapshot.

## Data

Chen, D. (2012). [Online Retail II](https://archive.ics.uci.edu/dataset/502/online+retail+ii). UCI Machine Learning Repository. Licensed under CC BY 4.0. The raw file is not included in this repository.
