# Roadmap

Project: **Parallel Query Processing and Data Partitioning for Large-Scale Retail Sales Analytics** (Databases 2, UACS Skopje).
Deadline: **Sunday 13 December 2026, night.** Presentation: 7 minutes (5 talk + 2 Q&A), every member presents.

This file says what is finished, what is left, who does what, and where every missing number comes from.
Anyone on the team can pick up a task from here.

## 1. Status

| Part | State | Where |
|---|---|---|
| T-SQL scripts 00-09 (schema, data, 3 designs, benchmark, plans, transactions, security, recovery) | done, run with 0 errors on 12 Dec 2026 | `sql/` |
| One-click runner (runs everything, saves output) | done | `run_all.cmd`, `tools/` |
| Report (course template, 12 pages) | done; **check the student IDs** (two members are listed as 6227) | `docs/Databases 2 Project Report.docx` |
| Slides (11 slides, speaker notes, 3 presenters) | done, PowerPoint in `docs/` | `docs/Databases 2 Presentation.pptx` |
| Benchmark results | done (SQL Server 2025 Standard Developer, Ryzen 7 9700X) | `results/`, `plans/` |
| Figures from the run (plans, isolation, masking, backup) | done, in report section 3.3 and slide 6 | `screenshots/` |

## 2. Tasks in order

### Phase 1: Run the experiment: DONE (12 Dec 2026, whole run 3 minutes, 0 errors)
Only needed again if a script changes. Rerunning changes the numbers slightly, and then the report and slides must be updated to match.

All numbers must come from **one machine**, the desktop with the Ryzen 7 9700X (8 cores / 16 threads, 31 GB RAM, NVMe SSD).

- [ ] Install **SQL Server 2025 Developer** (free): https://aka.ms/getsqlserver, run the installer, choose **Basic**. SSMS alone is not enough; it is only the client.
- [ ] Check: SSMS, Server name `localhost`, Windows Authentication, tick **Trust Server Certificate**, Connect.
- [ ] Close games, browsers and other heavy programs. Optional: Windows power plan **High performance**.
- [ ] Double-click `run_all.cmd`. Wait for "Finished" (15-30 min). Progress: `results/run_status.txt`.
- [ ] Open `results/DONE.txt`: `errors: 0` is the goal. If not, the failing script's file in `results/` shows the error after `!! ERROR`.
- [ ] Commit `results/` and `plans/` ("Add benchmark results and execution plans").

### Phase 2: Screenshots: DONE as figures drawn from the saved plans and results
Optional: take real SSMS screenshots of the same plans and paste them into the report in place of Figures 4 to 9.

Open the `.sqlplan` files with SSMS (File > Open) to get the graphical plan; press F4 on an operator for its properties.
Save as PNG in `screenshots/` with the names below.

| File | Content | Source |
|---|---|---|
| `s1_serial_vs_parallel.png` | Q3 on design A, serial plan next to parallel plan (yellow arrows, Gather Streams) | `plans/06_block1_plan1.sqlplan`, `plans/06_block2_plan1.sqlplan` |
| `s2_partition_elimination.png` | partitioned scan, Properties: Actual Partition Count = 1 | `plans/06_block3_plan2.sqlplan` |
| `s3_columnstore_batch.png` | Columnstore Index Scan, Properties: Actual Execution Mode = Batch | `plans/06_block4_plan1.sqlplan` |
| `s4_isolation.png` | blocked READ COMMITTED reader vs SNAPSHOT reader | `results/07b_isolation_demo.txt` (or redo part C of script 07 in two SSMS windows) |
| `s5_masking.png` | masked e-mail and surname for `analyst_demo` | `results/08_security_recovery.txt`, batch A4 |
| `s6_backup_restore.png` | "backup set is valid" + rows before/after restore | `results/08_security_recovery.txt`, `results/09_recovery_drill.txt` |

### Phase 3: Fill the report (30 minutes; the measured numbers are already in)
The table below shows where each number came from, so you can explain it in Q&A. Still to do: screenshots, names, IDs, responsibilities, author field.
Replace every remaining yellow `[...]` in `docs/Databases 2 Project Report.docx`. Use only measured values; never invent or round to look better.

| Placeholder | Source |
|---|---|
| Table 3, SQL Server row | `results/00_check_environment.txt` (Edition, ProductVersion) |
| Table 3, Hardware row | `results/environment_windows.txt`, LogicalCpus from `results/00_check_environment.txt` |
| Table 4 (ms at MAXDOP 1 and 4) | `results/05_benchmark_results.txt`, grid R1 (`results/csv/05_benchmark_results_01.csv`) |
| Table 5 (speed-up, gain over baseline) | R2 `speedup_dop4` and R3 (`..._02.csv`, `..._03.csv`) |
| RQ1 sentence (x, y, z, CPU/elapsed ratio) | R1 and R2 for design A, R5 for CPU vs elapsed |
| RQ2 sentence (logical reads a, b; times) | `results/06_execution_plans.txt`, block 3: the two `logical reads` lines (Baseline vs Partitioned); R4 for times |
| RQ3 sentence (MB, compression ratio) | `results/03_load_variants.txt`, grid V3 (UsedMB); R1 |
| RQ3 batch-mode sentence | Standard Developer limits batch mode to 2 threads: plan `plans/06_block4_plan1.sqlplan` shows DegreeOfParallelism 2 |
| Table 6 (space, speed-up) | V3 and R2 |
| Screenshot grid (3.3) | the six PNGs above, about 7 cm wide |
| Cover: names, IDs; Table 7 responsibilities; GitHub link | team |
| File > Info > Author | set to the team (the template still names the instructor) |

Then: update the table of contents (right-click > Update Field), check the total is **at most 12 pages**, export a PDF.

### Phase 4: Finish the slides (20 minutes)
- [x] Slides 8-11: real numbers filled in (same values as the report).
- [ ] Slide 6: replace the dashed box with `s2_partition_elimination.png` or the Q5 plan.
- [ ] Cover and footers: real names.
- [x] PowerPoint saved as `docs/Databases 2 Presentation.pptx` (edit this file for last changes).

### Phase 5: Rehearse (1 hour)
5 minutes total, then 2 minutes of questions. Speaker notes on each slide say what to say and how long.

| Member | Slides | Topic | Report chapters to know |
|---|---|---|---|
| Member 1 | 1-3 | motivation, research questions, star schema | 1, 2.1-2.2 |
| Member 2 | 4-7 | partitioning, parallel processing, Q5 example, transactions | 2.3-2.4, 3 |
| Member 3 | 8-11 | fault tolerance and security, results, evaluation, conclusion | 4, 5 |

Likely questions (everyone should be able to answer all of them):
1. Why is the speed-up at 4 workers below 4? (exchange overhead, serial final merge, memory bandwidth, Amdahl's law)
2. What is partition elimination and how do you prove it happened? (Actual Partition Count in the plan, fewer logical reads)
3. Why does partitioning not help Q1-Q4? (no date filter, every partition is read)
4. Why is columnstore faster? (reads only needed columns, compression, batch mode)
5. Is this a distributed database? (single node; partitions are the unit a shared-nothing system would place on separate nodes; next step: second instance with a distributed partitioned view)
6. READ COMMITTED vs SNAPSHOT? (locks vs row versions; snapshot readers are not blocked by writers)
7. What happens if the server dies? (restore from the verified backup; replicas need availability groups and more servers)
8. Is dynamic data masking security? (limits exposure to non-privileged users; it is not encryption)
9. How fair is the comparison? (identical data, same queries, warm cache, 3 timed runs; limitation: design B also clusters by date)

### Phase 6: Final check and submission
- [ ] Report: 8-12 pages, all seven mandatory technical requirements present (README table "Requirements checklist").
- [ ] No yellow highlight and no `[...]` or `[__]` left in report or slides.
- [ ] 10-12 slides, every member has slides.
- [ ] Division of responsibilities filled in (report chapter 7) and matches the git history.
- [ ] Final commit and push; submit the report, the PowerPoint and the repo link.

## 3. Optional extensions (only if time is left; not needed for the grade)
- Add `(8)` to the `@dops` list in `sql/04_benchmark_run.sql` (Developer edition allows 8 cores) and rerun from script 04.
- Second SQL Server instance on the laptop, linked server and a distributed partitioned view (two years per node): real data distribution.
- Separate the effect of partitioning from date clustering: a fourth design, unpartitioned but clustered on `(DateKey, SalesKey)`.

## 4. Repository map

```
run_all.cmd            one click: runs every step in tools/run_config.txt
tools/                 run_benchmark.ps1 (runner), run_config.txt (steps), server.txt (optional instance name)
sql/00-09              T-SQL scripts, run in numeric order
results/               output of each script (.txt), grids as CSV in results/csv/, test environment
plans/                 actual execution plans (.sqlplan) from script 06
screenshots/           PNGs for report and slides
docs/                  report (.docx), slides (.pptx)
```

If the runner fails: `results/run_status.txt` names the step, and that step's file in `results/` has the error.
"cannot connect" for every server means SQL Server is not installed or its service is stopped (Services > SQL Server (MSSQLSERVER) > Start).
To rerun from scratch, run everything again: script 01 drops and recreates the database.
