# Parallel Query Processing and Data Partitioning for Large-Scale Retail Sales Analytics

Databases 2 group project, University American College Skopje (SCSIT), academic year 2026/2027.
Technology: **Microsoft SQL Server** with **SQL Server Management Studio (SSMS)**.
Status, remaining tasks and who does what: see [ROADMAP.md](ROADMAP.md).
Course areas covered: Parallel Database Systems, Advanced Database Design and Data Modelling, Modern Data Storage and Processing Architectures (columnstore).

## What the project does

A retail chain stores millions of sales transactions in a star schema. Management runs heavy analytical queries
(revenue by month, by category and region, top products, top customers). We compare **three physical designs** of the
same sales data and measure how **parallel query execution** (`MAXDOP` 1, 2, 4) and **table partitioning** change the
running time of 7 analytical queries:

| Design | Table | Storage | Partitioned |
|---|---|---|---|
| A: traditional baseline | `FactSales_Baseline` | rowstore, clustered on `SalesKey` | no |
| B: partitioned rowstore | `FactSales_Partitioned` | rowstore, clustered on `(DateKey, SalesKey)` | yes, by year, 5 filegroups |
| C: partitioned columnstore | `FactSales_Columnstore` | clustered columnstore | yes, by year, 5 filegroups |

Design A at `MAXDOP 1` is the "traditional DBMS" reference. The project also covers transactions and consistency
(ACID, isolation levels, snapshot isolation), security (roles, dynamic data masking) and fault tolerance (backup, restore drill).

## Requirements checklist (course document)

| Mandatory requirement | Where |
|---|---|
| Model / architecture diagram | report section 2.2 (ER diagram and parallel architecture) |
| Data organisation and storage | `sql/01_create_database.sql` (filegroups, star schema) |
| Partitioning / fragmentation | `sql/01_create_database.sql` (partition function and scheme) |
| Query processing example | `sql/04_benchmark_run.sql`, `sql/06_execution_plans.sql` |
| Transaction / consistency model | `sql/07_consistency_transactions.sql` |
| Scalability, performance, reliability | `sql/05_benchmark_results.sql`, `sql/08_security_recovery.sql` |
| Comparison with a traditional DBMS | design A (baseline) versus B and C |

## How to run (about 30-40 minutes in total)

Requirements: SQL Server 2016 SP1 or newer (Express, Developer or higher) and SSMS. Around 3 GB of free disk space.

**One click (recommended):** double-click `run_all.cmd` in the repo root. It finds the local SQL Server instance
(Windows login), runs the steps listed in `tools/run_config.txt` in order and writes everything they print into
`results/` (one `.txt` per script, result grids as CSV in `results/csv/`), the actual execution plans of script 06
into `plans/`, and the two-session isolation demo of script 07 (automated with two connections) into
`results/07b_isolation_demo.txt`. Progress is in `results/run_status.txt`. To force an instance, write its name
(for example `.\SQLEXPRESS`) into `tools/server.txt`.

**By hand in SSMS:** open each script, check that the connection is your local instance, and press **F5**.
Run every script **in one go** unless the script says otherwise.

| Step | Script | What it does | Time |
|---|---|---|---|
| 0 | `sql/00_check_environment.sql` | shows edition, version, cores | seconds |
| 1 | `sql/01_create_database.sql` | database, filegroups, tables, partitioning | seconds |
| 2 | `sql/02_generate_data.sql` | generates 5,000,000 sales rows and the dimensions | 1-4 min |
| 3 | `sql/03_load_variants.sql` | copies data into designs B and C, foreign keys, statistics, verification grids | 1-3 min |
| 4 | `sql/04_benchmark_run.sql` | runs the whole experiment, stores timings | 5-20 min |
| 5 | `sql/05_benchmark_results.sql` | summary tables and speed-ups for the report | seconds |
| 6 | `sql/06_execution_plans.sql` | execution plans for screenshots (run block by block, Ctrl+M on) | 5 min |
| 7 | `sql/07_consistency_transactions.sql` | atomicity and isolation demos (needs 2 query windows) | 5 min |
| 8 | `sql/08_security_recovery.sql` | roles, masking, full backup, verification | 2 min |
| 9 | `sql/09_recovery_drill.sql` | optional: delete data, restore, compare. Run LAST | 3 min |

Rules for a clean experiment: close other heavy programs, plug the laptop in and use the high-performance power plan,
do not enable "Include Actual Execution Plan" while running script 04, and do not run anything else in SSMS while it runs.

## Expected behaviour (and what to explain in the report)

* **Rowstore parallelism (A, B):** elapsed time should fall as `MAXDOP` rises while CPU time stays similar or grows;
  scaling is sub-linear because of parallel overhead, memory bandwidth and the serial parts of a plan (final merge).
* **Partitioning (B):** queries that filter on date (Q5, Q6) read only the matching partitions (partition elimination).
  Note that design B is also clustered on the date, so its gain combines elimination and clustering.
* **Columnstore (C):** usually the fastest design because of compression, reading only the needed columns and batch mode.
  On **Express** edition batch mode is limited to one thread, so design C may not speed up with a higher `MAXDOP`.
  Standard allows 2 threads, Developer/Enterprise no limit. Report what you measure and name the edition.
* **SQL Server Express limits:** at most 4 cores, 1,410 MB buffer pool, 352 MB columnstore cache,
  10 GB per database (SQL Server 2025 raised the database limit to 50 GB).
  With 5 million rows the database uses roughly 1-1.5 GB, so it fits.

## Measured results (12 Dec 2026)

SQL Server 2025 Standard Developer Edition, AMD Ryzen 7 9700X (8 cores / 16 threads), 31 GB RAM, NVMe SSD. Full output in `results/`.

* Design A, mean of 7 queries: 1,098 ms at MAXDOP 1, 389 ms at MAXDOP 4 (speed-up 2.82; per query 2.55 to 3.82).
* Partitioning: Q5 reads 1 of 4 partitions, logical reads 42,862 -> 10,800; Q6 155 -> 16 ms serially.
* Columnstore: 69.6 MB vs 329.6 MB (4.7x smaller), 8 to 38 times faster than the serial baseline;
  stops scaling at 2 workers because Standard edition limits batch mode to 2 threads.

## Troubleshooting

* *Runner says "cannot connect" to every server*: SQL Server is not installed (SSMS is only the client) or its service is stopped.
* *Not enough disk space / error 1105*: lower `@Rows` in `02_generate_data.sql` (for example 2000000) and re-run from script 01.
* *Script 02 is slow*: use 2,000,000 rows; the conclusions stay the same.
* *"Data already generated" error*: by design; re-run `01_create_database.sql` to reset everything.
* *No speed-up at higher MAXDOP*: check script 00 (cores seen by SQL Server, edition) and that nothing else is running.
* *Backup fails with access denied*: edit the `@dir` variable in script 08 to a folder the SQL Server service account can write to.

## Repository layout

```
sql/          T-SQL scripts, run in numeric order
tools/        run_benchmark.ps1 (runner used by run_all.cmd) and run_config.txt
results/      output of every script, benchmark CSVs, test environment
plans/        saved execution plans (.sqlplan) from script 06
screenshots/  screenshots used in the report and slides
docs/         final report (.docx) and presentation (.pptx)
data/sample/  small sample of the generated data (optional)
```

## Sources and academic integrity

All data is synthetic. Sources are listed in the reference chapter of the report. Each team member's contribution
is described in the report (chapter "Division of Responsibilities") and is visible in the git history.
