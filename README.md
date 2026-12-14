# Parallel Query Processing and Data Partitioning for Large-Scale Retail Sales Analytics

This is our group project for [Databases 2](https://github.com/QuiteNew/mastering-sql-from-scratch/tree/main/Databases%202) at University American College Skopje (School of Computer Science and Information Technology), academic year 2026/2027. We built it on Microsoft SQL Server and used SQL Server Management Studio (SSMS) to work with it. The current status and the remaining tasks are in [ROADMAP.md](ROADMAP.md).

## What the project does

A retail chain keeps millions of sales in a star schema, and management runs heavy reports on them: revenue by month, revenue by category and region, the best products and the best customers. We stored the same sales data in three physical designs and measured how parallel query execution (`MAXDOP` 1, 2 and 4) and table partitioning change the running time of seven analytical queries.

| Design | Table | Storage | Partitioned |
|---|---|---|---|
| A, traditional baseline | `FactSales_Baseline` | rowstore, clustered on `SalesKey` | no |
| B, partitioned rowstore | `FactSales_Partitioned` | rowstore, clustered on `(DateKey, SalesKey)` | by year, 5 filegroups |
| C, partitioned columnstore | `FactSales_Columnstore` | clustered columnstore | by year, 5 filegroups |

Design A running on one worker is our reference for a traditional DBMS. Besides performance, the project covers transactions and consistency (ACID, isolation levels and snapshot isolation), security (roles and dynamic data masking) and fault tolerance (a verified backup and a restore drill).

## The database schema

Everything lives in one database, `RetailSalesDW`, built as a star schema: one fact table with a row for every product line sold, surrounded by four dimension tables that describe when, what, where and to whom it was sold. The scripts generate all of the data, so anyone can rebuild exactly the same database.

```mermaid
erDiagram
    DimDate ||--o{ FactSales : "DateKey"
    DimProduct ||--o{ FactSales : "ProductKey"
    DimStore ||--o{ FactSales : "StoreKey"
    DimCustomer ||--o{ FactSales : "CustomerKey"

    FactSales {
        bigint SalesKey
        int DateKey FK
        int ProductKey FK
        int StoreKey FK
        int CustomerKey FK
        smallint Quantity
        decimal UnitPrice
        decimal DiscountPct
        decimal SalesAmount
        decimal CostAmount
    }
    DimDate {
        int DateKey PK
        date FullDate
        smallint Year
        tinyint Quarter
        tinyint Month
        nvarchar MonthName
        tinyint DayOfMonth
        tinyint DayOfWeek
        bit IsWeekend
    }
    DimProduct {
        int ProductKey PK
        nvarchar ProductName
        nvarchar Category
        nvarchar Brand
        decimal UnitPrice
        decimal UnitCost
    }
    DimStore {
        int StoreKey PK
        nvarchar StoreName
        nvarchar City
        nvarchar Region
        nvarchar StoreType
    }
    DimCustomer {
        int CustomerKey PK
        nvarchar FirstName
        nvarchar LastName
        nvarchar Email
        nvarchar Segment
        nvarchar Region
    }
```

### Dimension tables

`DimDate` has one row for every day from 1 January 2022 to 31 December 2025, 1,461 days in total. Its key is the date written as a number in the form yyyymmdd (20240615 is 15 June 2024), which keeps the key small and makes date ranges easy to read in a query. The table also stores the year, quarter, month, day of the week (1 is Monday) and whether the day falls on a weekend, so reports can group by any of them without date functions.

`DimProduct` holds 2,000 products spread evenly over eight categories: Electronics, Clothing, Home & Garden, Grocery, Sports & Outdoors, Beauty, Toys & Games and Books & Media. Each product has a brand, a selling price based on its category and a cost between 45% and 80% of that price, which gives every sale a profit margin.

`DimStore` has 50 stores in five regions (North, South, East, West and Central), and each one is a hypermarket, a supermarket or an express store.

`DimCustomer` has 100,000 customers with a region and a segment. About 60% are regular customers, 20% premium, 12% students and 8% corporate. The names are made up and the e-mail addresses use example.com. The surname and e-mail columns are masked for analysts in script 08, because in a real shop they would be personal data.

### The fact table

Each fact row is one product line on a receipt. `SalesKey` identifies the row, and the four foreign keys point to the day, product, store and customer. `Quantity` is between 1 and 5 and is usually 1 or 2. `UnitPrice` is copied from the product at the time of sale, and `DiscountPct` is 0 for 60% of the sales and 5, 10, 15 or 20 for the rest. `SalesAmount` is quantity times price minus the discount, and `CostAmount` is quantity times the product's cost, so profit is simply `SalesAmount - CostAmount`. Sales are spread evenly over the four years, 1,250,000 rows per year and 5,000,000 in total. A few products sell far more than the rest, as in real shops.

The same 5,000,000 rows are stored three times, in three tables with identical columns. Script 03 checks that all three hold the same row count and the same total revenue (810,149,468.59), so any difference in speed comes from how the data is stored, not from what is stored.

| Table | Primary key and storage | Where the rows live | Size |
|---|---|---|---|
| `FactSales_Baseline` (A) | clustered primary key on `SalesKey`, rows stored in key order | one filegroup, not partitioned | 329.6 MB |
| `FactSales_Partitioned` (B) | clustered primary key on `(DateKey, SalesKey)`, rows stored in date order | one partition per year | 329.9 MB |
| `FactSales_Columnstore` (C) | clustered columnstore index, each column stored and compressed separately | one partition per year | 69.6 MB |

All three fact tables have foreign keys to all four dimensions, twelve in total, so SQL Server rejects a sale that points to a product, store, customer or day that does not exist. Script 07 uses this to show that a failed transaction rolls back completely.

### Partitioning

Designs B and C are split by year with the partition function `pf_SalesByYear`, which uses `RANGE RIGHT` on `DateKey` with the boundaries 20230101, 20240101, 20250101 and 20260101. The partition scheme `ps_SalesByYear` places each partition in its own filegroup, from `FG_Sales_2022` to `FG_Sales_2025`, plus an empty `FG_Sales_Future` ready for 2026. Every year holds 1,250,000 rows. In production each filegroup could sit on its own disk, and old years could be made read-only and backed up once. When a query filters on the date, SQL Server reads only the partitions it needs: Q5 asks for 2024 and touches one partition out of four. The dimension tables are small and are not partitioned. In a cluster of several servers they would be copied to every node, while the fact table's partitions would be spread across the nodes.

### Other objects

Script 04 adds two small tables for the experiment. `BenchmarkQueries` stores the text of the seven queries, and `BenchmarkResults` stores every timed run with its design, `MAXDOP`, run number, elapsed time and CPU time. Script 08 adds two database roles: `AnalystRole` can only read, and `EtlRole` can read, write and see the masked columns. It also adds two test users without logins, `analyst_demo` and `etl_demo`, to show the difference.

## Where each course requirement is covered

| Requirement | Where |
|---|---|
| Model and architecture diagram | report, section 2.2 |
| Data organisation and storage | `sql/01_create_database.sql` (filegroups, star schema) |
| Partitioning and fragmentation | `sql/01_create_database.sql` (partition function and scheme) |
| Query processing example | `sql/04_benchmark_run.sql`, `sql/06_execution_plans.sql` |
| Transaction and consistency model | `sql/07_consistency_transactions.sql` |
| Scalability, performance and reliability | `sql/05_benchmark_results.sql`, `sql/08_security_recovery.sql` |
| Comparison with a traditional DBMS | design A against designs B and C |

## How to run it

You need SQL Server 2016 SP1 or newer (Express, Developer or a paid edition), SSMS and about 3 GB of free disk space. SSMS on its own is not enough, because it is only the client and the database engine is a separate install.

The easiest way is to double-click `run_all.cmd` in the repository root. It finds the local SQL Server instance with your Windows login, runs the scripts listed in `tools/run_config.txt` in order and saves what each one prints into `results/`, with the result grids as CSV in `results/csv/`. It also saves the actual execution plans from script 06 into `plans/` and runs the two-session isolation test from script 07 by itself, writing it to `results/07b_isolation_demo.txt`. You can follow the progress in `results/run_status.txt`, and if you have more than one instance you can put the name of the one to use (for example `.\SQLEXPRESS`) in `tools/server.txt`. On our machine the whole run took about three minutes.

You can also run the scripts by hand in SSMS. Open each one, check that it is connected to your local instance and press F5, running every script in one go unless its comments say otherwise.

| Step | Script | What it does |
|---|---|---|
| 0 | `sql/00_check_environment.sql` | shows the edition, version and number of cores |
| 1 | `sql/01_create_database.sql` | creates the database, filegroups, tables and partitioning |
| 2 | `sql/02_generate_data.sql` | generates the dimensions and 5,000,000 sales rows |
| 3 | `sql/03_load_variants.sql` | copies the data into designs B and C, adds foreign keys and statistics, checks the copies |
| 4 | `sql/04_benchmark_run.sql` | runs the experiment and stores the timings |
| 5 | `sql/05_benchmark_results.sql` | builds the result tables and speed-ups used in the report |
| 6 | `sql/06_execution_plans.sql` | shows the execution plans (turn on Ctrl+M and run it block by block) |
| 7 | `sql/07_consistency_transactions.sql` | atomicity and isolation tests (the isolation part needs two query windows) |
| 8 | `sql/08_security_recovery.sql` | roles, masking, a full backup and its verification |
| 9 | `sql/09_recovery_drill.sql` | deletes a month of data and restores it from the backup, so run it last |

For clean timings, close other heavy programs, keep "Include Actual Execution Plan" off while script 04 runs and do nothing else in SSMS until it finishes.

To make a backup for submission, double-click `backup_all.cmd`. It makes a full, compressed and verified backup of `RetailSalesDW`, writes restore instructions and zips both into `backups/RetailSalesDW_backup.zip`. The `backups/` folder is not committed because the file is too large for GitHub.

## What we measured

We ran everything on 12 December 2026 on SQL Server 2025 Standard Developer Edition with an AMD Ryzen 7 9700X (8 cores, 16 threads), 31 GB of RAM and an NVMe SSD. The full output of every script is in `results/`.

On design A the average time of the seven queries fell from 1,098 ms on one worker to 389 ms on four, a speed-up of 2.82, with individual queries between 2.55 and 3.82. The speed-up stays below 4 because of the cost of exchanging rows between workers, the final merge that runs on one thread and memory bandwidth. Partitioning helped the date-filtered queries: Q5 read only the 2024 partition and needed 10,800 logical reads instead of 42,862, and Q6 dropped from 155 ms to 16 ms on one worker. Design B is also stored in date order, so its gain mixes partition elimination with clustering. The columnstore table takes 69.6 MB against 329.6 MB for design A and was 8 to 38 times faster than the baseline on one worker, but it stopped scaling at two workers because Standard edition limits batch mode to two threads.

## Troubleshooting

If the runner says it cannot connect to any server, SQL Server is either not installed or its service is stopped. If you run out of disk space (error 1105) or script 02 is too slow, lower `@Rows` in `02_generate_data.sql` to 2,000,000 and start again from script 01; the conclusions stay the same. The "Data already generated" error is intentional, and running `01_create_database.sql` again resets everything. If higher `MAXDOP` values give no speed-up, check in script 00 how many cores SQL Server sees and which edition you have, and make sure nothing else is running. If the backup in script 08 fails with access denied, change the `@dir` variable to a folder the SQL Server service account can write to.

## Repository layout

```
sql/          T-SQL scripts, run in numeric order
tools/        the runner, its step list and the backup script
results/      output of every script, benchmark CSVs and the test environment
plans/        saved execution plans (.sqlplan) from script 06
screenshots/  figures used in the report and the slides
docs/         the report (.docx) and the presentation (.pptx)
data/sample/  room for a small sample of the generated data
```

## Sources

All data in the project is synthetic. The sources we used are listed in the references chapter of the report, and each member's part of the work is described in its "Division of Responsibilities" chapter.

## Team

- Ivo Sardzsoski Teovski ([IvoT7](https://github.com/IvoT7))
- Dimitar Petrov ([DimitarPetrovII](https://github.com/DimitarPetrovII))
- Konstantin Pandilovski ([QuiteNew](https://github.com/QuiteNew))
