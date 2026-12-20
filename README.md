# Oracle to AWS migration landing zone

Terraform for the AWS foundation that an Oracle database migration lands on: a multi-account structure with guardrails, central audit logging, a Transit Gateway network hub with a link to the data center, and a production account with RDS for Oracle, AWS DMS replication and a data lake landing bucket.

It is written as a reference for the first weeks of a migration program: what I would have in place before the first database moves, and the reasoning behind each choice. The scenario is fictional: a finance ERP database on Oracle 19c Enterprise Edition, on premises, moving to AWS with a weekend cutover.

> **Status:** reference code, not deployed. Every configuration passes `terraform validate`, 17 plan tests run against a mocked AWS provider, and a checkov scan reports no open findings (16 skips, each with its reason in the code). Applying it creates billable resources (NAT gateways, a Transit Gateway, Multi-AZ RDS, DMS); see [Deploy it](#deploy-it).

## What it shows

- **Multi-account structure:** organizational units for security, infrastructure, workloads (prod and nonprod) and sandbox, one Terraform stack per account
- **Preventive guardrails:** service control policies for approved regions, no root user, protected audit logging, no internet gateways or public databases in workload accounts, encryption required, no spending commitments in sandboxes
- **Audit logging that can't be quietly changed:** an organization-wide CloudTrail trail and every VPC's flow logs in one bucket in a separate account, encrypted with its own key and write-protected with S3 Object Lock
- **Hub-and-spoke network:** a Transit Gateway shared through AWS RAM, prod and nonprod segments that can't reach each other, central NAT egress, and a site-to-site VPN to the data center
- **The Oracle target:** RDS for Oracle Enterprise Edition (BYOL, multitenant 19c), Multi-AZ, private, encrypted with a customer managed key, native network encryption required, master password kept by RDS in Secrets Manager, S3 integration for Data Pump
- **The move itself:** a DMS replication instance with full load and change data capture, row-level data validation, and a second task that lands the same change stream in S3 as Parquet for analytics
- **Cost guardrails:** a tag policy for cost allocation, a monthly budget with alerts, and settings that make the expensive choices explicit
- **Tested without an AWS account:** `terraform test` with a mocked provider checks the rules that matter (no license-included Enterprise Edition, prod and nonprod isolated, SCPs under the size limit, tasks created stopped)

## Architecture

```mermaid
flowchart LR
    subgraph dc["Data center"]
        src[("Oracle 19c EE<br/>FINPRD")]
        apps["ERP application servers"]
    end

    subgraph net["Network account"]
        tgw{{"Transit Gateway<br/>segments: prod, nonprod, shared"}}
        egress["Egress VPC<br/>NAT gateways"]
    end

    subgraph prod["Workload account: finance-erp-prod"]
        subgraph vpc["VPC, private subnets only"]
            dms["DMS replication instance<br/>full load + CDC"]
            rds[("RDS for Oracle 19c<br/>EE BYOL, Multi-AZ")]
            vpce["VPC endpoints<br/>S3, KMS, Secrets Manager, logs"]
        end
        staging[("S3: Data Pump staging")]
        landing[("S3: data lake landing<br/>Parquet")]
    end

    subgraph logs["Log archive account"]
        trail[("S3: org CloudTrail + flow logs<br/>KMS, Object Lock")]
    end

    subgraph mgmt["Management account"]
        org["Organizations<br/>OUs, SCPs, tag policy"]
    end

    src -- "VPN / Direct Connect" --- tgw
    apps --- tgw
    tgw --- vpc
    tgw --- egress
    egress --> internet(("Internet"))
    src -. "redo via DMS" .-> dms
    dms --> rds
    dms --> landing
    staging -- "S3 integration" --> rds
    org -. "org trail" .-> trail
    vpc -. "flow logs" .-> trail
```

Organizational units and where each stack runs:

```
Root                         02-organization (management account): OUs, SCPs, tag policy, org trail
├── Security                 01-log-archive: central log bucket and key
├── Infrastructure           03-network: Transit Gateway, egress VPC, VPN
├── Workloads
│   ├── Prod                 04-workload-finance-erp: VPC, RDS for Oracle, DMS, S3
│   └── NonProd
└── Sandbox
```

## Design decisions and trade-offs

| Decision | Why | Trade-off |
|---|---|---|
| Terraform, not CDK or CloudFormation | Most enterprise platform teams already run Terraform, and HCL reads as a design document for architects who don't write code. `terraform test` covers the rules without an account. | CDK would give real loops and types; CloudFormation StackSets would deploy to new accounts automatically. |
| Plain Terraform rather than Control Tower and Account Factory for Terraform (AFT) | Every guardrail is visible and reviewable in one place, which is the point of a reference. | In a real program I would start from Control Tower for account vending and managed controls, and keep code like this for what it doesn't cover (network, workload baseline). The OUs and SCPs here map onto it directly. |
| One stack per account, run with that account's role | Small state files, a small blast radius, and permissions that match ownership: the network team can't change a database and the reverse. | Outputs are passed between stacks by hand (or through a pipeline); the Transit Gateway association needs a second pass. |
| No internet gateways in workload accounts; central egress | One place to inspect and control outbound traffic, fewer NAT gateways overall. An SCP enforces it, so it holds even if someone clicks in the console. | Transit Gateway data processing is charged per GB, so chatty internet traffic costs more than local NAT. |
| Prod and nonprod as separate Transit Gateway segments | A test server can't reach a production database, by routing rather than by security group discipline alone. | Shared services that both need go in the shared segment, which needs care. |
| RDS for Oracle as the first target | Replatform keeps the database engine, PL/SQL and the team's skills, while AWS takes over patching, backups and Multi-AZ failover. It is the lowest-risk first move. | No OS access, no RAC, some features unavailable. See [Choosing the Oracle target](#choosing-the-oracle-target). |
| Multitenant (`oracle-ee-cdb`) engine | Oracle supports only the multitenant architecture after 19c, so starting there avoids a second conversion at the next upgrade. | Some older tooling assumes a non-CDB database. |
| Data Pump for the bulk load, DMS for change data capture | Data Pump moves terabytes faster and carries code objects; DMS keeps the target current until a short cutover. | Two tools to run and a rehearsal to plan. Small schemas can use DMS full load alone (the default here). |
| Credentials only in Secrets Manager | The master password is generated and kept by RDS; the DMS endpoint secrets are created by the DBA team. No password is ever in code, `tfvars` or state. | The secrets have to exist before the stack is applied. |
| Native network encryption required on the database | Encrypts every Oracle Net connection, DMS included, without managing TLS wallets. It is part of every Oracle edition and needs no Advanced Security licence. | Old clients that can't negotiate it are refused, which is the intent. |
| One customer managed KMS key per workload | Access to the data can be revoked or audited in one place, and the key policy, not just IAM, decides who can decrypt. | More keys to govern than AWS managed keys. |
| DMS tasks created stopped | Starting replication is a step in the runbook, with a person deciding, not a side effect of `terraform apply`. | One manual step. |
| Object Lock (governance mode) on audit logs | Logs can't be altered or deleted for a year, even by an administrator of the log account, without an explicit, logged bypass. | Retention mistakes take a year to clean up, so the period is a variable. |

## Choosing the Oracle target

| Target | When it fits | What to watch |
|---|---|---|
| **RDS for Oracle** (this repo) | Most packaged and custom applications on a single-instance database. | No RAC, no OS access, a fixed set of options. Enterprise Edition is BYOL only. |
| **RDS Custom for Oracle** | Applications that need OS or database customization: E-Business Suite, custom patches, third-party agents. | You share responsibility for the configuration; fewer automated safeguards. |
| **Oracle on EC2** | Full control: Data Guard topologies, ASM, very specific versions. | You run backups, patching and high availability yourself. |
| **Oracle Database@AWS** | Exadata or RAC workloads that must stay on Oracle-managed infrastructure, with the database inside an AWS region. | A separate commercial and operating model with Oracle; check region availability. |
| **Aurora PostgreSQL** (refactor) | The goal is to leave Oracle licensing, and the code base is mostly SQL with moderate PL/SQL. | Code conversion and testing effort. DMS Schema Conversion gives an assessment report to size it. |

**Licensing.** RDS for Oracle offers License Included only for Standard Edition 2; Enterprise Edition is bring your own licence, and the module rejects any other combination. Under Oracle's cloud licensing policy, licences are counted per vCPU (two vCPUs per processor licence with multithreading enabled), and Standard Edition 2 is limited to small instances. That makes right-sizing from AWR data, and RDS's option to reduce active cores, worth real money. Options and packs (Partitioning, Advanced Compression, Diagnostics and Tuning) are licensed separately, so I review feature usage before choosing the edition. Every licensing conclusion should be confirmed against the customer's own Oracle agreements.

**When to refactor instead.** I usually recommend moving to RDS for Oracle first and refactoring later. Changing the platform and the engine at the same time doubles the risk in one cutover. Once the database is on AWS, the DMS Schema Conversion assessment shows how much converts automatically, and the business case for Aurora PostgreSQL can be made with real numbers. The DMS module here already lands the data in S3, which a later refactor or analytics platform can use.

## Cost guardrails

- **Budget:** a monthly budget per workload account, with an alert at 80% of actual and 100% of forecast spend.
- **Tagging:** a tag policy fixes the spelling of `CostCenter`, `Environment` and `DataClassification`, and blocks any other `Environment` value on instances, databases and buckets. Every stack applies default tags.
- **Sandbox:** an SCP blocks reserved instance and Savings Plans purchases, so no one signs the company up for three years by accident.
- **Explicit cost choices:** one NAT gateway per AZ or one in total (`nat_gateway_per_az`), interface endpoints as a list, Multi-AZ as a flag, storage autoscaling with a ceiling.
- **Temporary by design:** the DMS replication instance and the Data Pump bucket exist for the migration; the runbook removes the first, and the second expires its files after 30 days.
- **After go-live:** right-size from a few weeks of metrics, then buy reserved capacity for the database.

## Well-Architected view

| Pillar | Where it shows |
|---|---|
| Operational excellence | Everything as code in small stacks, a CI workflow that checks every change, a [cutover runbook](docs/cutover-runbook.md) with go/no-go and rollback steps |
| Security | SCP guardrails, no internet gateways in workloads, customer managed keys, Secrets Manager, native network encryption, central immutable audit logs |
| Reliability | Multi-AZ database and replication instance, three AZs, automated backups, deletion protection, tested cutover with a rollback path |
| Performance efficiency | gp3 storage with autoscaling, sizing from AWR data, Binary Reader for low-impact change capture on the source |
| Cost optimization | Budgets, tag policy, central NAT, temporary migration resources, BYOL sizing, reserved capacity after stabilization |
| Sustainability | Shared egress and network instead of per-account copies, storage tiering and expiry on every bucket |

## How I'd run this migration

1. **Assess** (2 to 4 weeks). Inventory the Oracle estate: versions, sizes, features in use, dependencies, AWR workload profiles and licences. Sort each database with the 7 Rs (rehost, replatform, refactor, and so on). Pick a first wave that is real but not critical, and agree what success means with the business owner.
2. **Mobilize** (4 to 8 weeks). Stand up the landing zone (this repository), connectivity and DNS to the data center, identity and access, and the operating model: who approves changes, who is on call. Run a pilot migration end to end, including a rehearsed cutover and rollback.
3. **Migrate in waves.** Group databases with the applications that depend on them. For each: build the target, load with Data Pump, catch up with DMS CDC, validate, cut over in an agreed window, then hand over to operations. Each wave makes the runbook better and the next wave faster.
4. **Optimize and modernize.** Right-size and commit to reserved capacity, retire the source and its licences, and use the data already landing in S3 for analytics. Then decide, database by database, whether a refactor to Aurora PostgreSQL pays off.

The step-by-step database cutover is in [docs/cutover-runbook.md](docs/cutover-runbook.md).

## Repository layout

```
modules/
  workload-vpc/            private-only VPC: app, data and Transit Gateway subnets, endpoints, flow logs
  oracle-rds/              RDS for Oracle with parameter and option groups, monitoring, S3 integration
  dms-migration/           replication instance, endpoints, tasks to RDS and (optionally) to S3
  landing-bucket/          private, versioned, SSE-KMS bucket with lifecycle rules
stacks/
  01-log-archive/          log archive account: central log bucket and key
  02-organization/         management account: OUs, SCPs, tag policy, organization trail
    policies/              the SCP and tag policy documents
  03-network/              network account: Transit Gateway, segments, egress VPC, VPN
  04-workload-finance-erp/ production workload account: VPC, KMS, buckets, Oracle, DMS, budget
docs/cutover-runbook.md    the database cutover, step by step
scripts/check.sh           every check that needs no AWS account
.github/workflows/         runs the checks on every push
```

Each stack has `terraform.tfvars.example` and `backend.hcl.example`; tests live next to the code they test, in `tests/`.

## Run the checks

No AWS account or credentials needed. Requires Terraform 1.10 or later; checkov is optional.

```bash
./scripts/check.sh
```

It runs `terraform fmt`, then `init`, `validate` and `test` in every module and stack, then checkov if it is installed. The tests plan each configuration against a mocked AWS provider and check, among other things, that:

- Enterprise Edition can't be configured as license-included
- the database is private, encrypted, Multi-AZ and has no password in code
- prod and nonprod attachments land in separate segments and only propagate to the shared one
- every SCP is valid JSON and under the 5,120-character limit, and the region guardrail lists exactly the approved regions
- DMS tasks are created stopped, with data validation on, and CDC can start from a Data Pump SCN

## Deploy it

I have not deployed this code. If you try it in a sandbox organization, expect charges for NAT gateways, the Transit Gateway, interface endpoints, Multi-AZ RDS and DMS while they run.

1. Prerequisites: AWS Organizations with all features, SCP and tag policies enabled, trusted access for CloudTrail and RAM, a state bucket, and the accounts placed in their OUs.
2. `01-log-archive` in the log archive account.
3. `02-organization` in the management account, with the log bucket and key from step 2.
4. `03-network` in the network account, sharing the Transit Gateway with the Workloads OU.
5. Create the two DMS endpoint secrets in the workload account, then apply `04-workload-finance-erp` there.
6. Back in `03-network`, add the workload's attachment to `workload_attachments` and apply again.

Each stack runs with that account's credentials, for example `AWS_PROFILE=network terraform -chdir=stacks/03-network plan`. Commit the `.terraform.lock.hcl` files after the first `init`.

## What I'd add next

- AWS Control Tower and AFT for account vending, with this baseline layered on top
- GuardDuty, Security Hub and AWS Config with a delegated administrator in the security account
- IAM Identity Center permission sets per team, mapped to the corporate directory
- Route 53 Resolver endpoints for hybrid DNS, so AWS and the data center resolve each other's names
- Direct Connect as the primary link, with the VPN as backup
- AWS Backup with a cross-account, cross-region vault for the database
- A nonprod workload stack built from the same modules

## About

Written by Marius Sabau, data and enterprise architect. More at [mariussabau.com](https://mariussabau.com).

All company names, account numbers and addresses in this repository are fictional or documentation placeholders. Released under the [MIT License](LICENSE).
