# Cutover runbook: Oracle 19c on premises to RDS for Oracle

The order of work for moving one database with the infrastructure in this repository. The example is the fictional `FINPRD` finance database (schemas `GL`, `AP`, `AR`, about 2 TB), with a weekend cutover window.

The approach is the usual one for a database of this size: **Data Pump for the bulk load, AWS DMS change data capture (CDC) to catch up, then a short cutover.** A full load through DMS alone is simpler and fine for small schemas; for terabytes, Data Pump is faster and carries the objects DMS does not (PL/SQL, grants, synonyms).

## 1. Prepare the source (weeks before)

- [ ] Database in `ARCHIVELOG` mode, archived logs kept long enough to cover the load plus a margin (at least 24 hours of headroom).
- [ ] Supplemental logging: minimal at database level, plus primary key (or all columns for tables without one).
- [ ] A dedicated migration user with the grants DMS documents for Binary Reader, and its credentials in the Secrets Manager secret that `migration.source_secret_arn` points to (username, password, host, port).
- [ ] Network path tested from the replication instance subnets to the listener over the VPN or Direct Connect, with native network encryption enabled on both sides.
- [ ] Feature usage reviewed (`DBA_FEATURE_USAGE_STATISTICS`): partitioning, Advanced Compression and the Diagnostics and Tuning packs are licensed separately under BYOL.
- [ ] Inventory of what DMS does not move: sequences' current values, PL/SQL, grants, synonyms, database links, scheduler jobs, external tables.

## 2. Build the target and load it (days before)

- [ ] Apply `stacks/04-workload-finance-erp` with `migration_type = "cdc"`. Tasks are created stopped.
- [ ] Create tablespaces and the application users on RDS (the master secret is in Secrets Manager).
- [ ] On the source: `expdp` with `FLASHBACK_SCN` so the export is consistent at one SCN. Record the SCN.
- [ ] Copy the dump files to the Data Pump staging bucket, then into RDS with `rdsadmin.rdsadmin_s3_tasks.download_from_s3`.
- [ ] `impdp` on RDS through `DBMS_DATAPUMP`. Recompile invalid objects, gather statistics.
- [ ] On the target, disable triggers and foreign keys on replicated tables, so CDC applies rows in the order they arrive without firing business logic twice.

## 3. Catch up with CDC (days before to cutover)

- [ ] Set `cdc_start_position = "scn:<export SCN>"`, apply, and start the `oracle-to-rds` task.
- [ ] Watch `CDCLatencySource` and `CDCLatencyTarget` in CloudWatch until both stay in seconds.
- [ ] Review DMS data validation for every table: mismatches are fixed and re-validated before cutover, not explained away.
- [ ] Optional: start the `oracle-to-s3` task so the data lake raw zone fills from the same change stream.
- [ ] Rehearse the cutover at least once on a non-production copy, timing every step.

## 4. Cutover (the window)

- [ ] Go/no-go call with the application owner, the DBA lead and finance.
- [ ] Stop the application, and confirm no sessions are writing to the source.
- [ ] Wait for CDC latency to reach zero, then stop the task.
- [ ] Control totals: row counts per table, plus business totals a finance user recognises (trial balance by ledger and period, open AP balance). They must tie.
- [ ] On the target: reset sequences above the source's last values, re-enable triggers and foreign keys, recompile.
- [ ] Point the application at the RDS endpoint (DNS change or connection string), and run the smoke tests.
- [ ] Final go/no-go.

## 5. Rollback plan

- The source stays intact and read-only until the decision to decommission. Rolling back inside the window means pointing the application back at it.
- After go-live, rollback needs a reverse path. If the business requires one, prepare a reverse DMS task (RDS to on premises) before cutover, and start it as soon as the application writes to RDS.
- Agree the rollback criteria before the window: which failures trigger it and who decides.

## 6. After go-live

- [ ] Verify automated backups and one restore test; agree the recovery objectives with the owner.
- [ ] Remove the DMS replication instance and the to-RDS task once rollback is no longer needed (the S3 task may stay as the data lake feed).
- [ ] Empty the Data Pump staging bucket (it expires objects after 30 days anyway).
- [ ] Right-size the instance from a few weeks of metrics, then commit to reserved capacity.
- [ ] Decommission the source and release its licences, or reassign them.
