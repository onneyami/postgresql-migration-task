# Minimal-Downtime PostgreSQL Migration to Cloud SQL via GCP DMS & Terraform

This project demonstrates an Infrastructure-as-Code (IaC) deployment on Google Cloud Platform (GCP) using **Terraform** to provision a self-managed PostgreSQL 16 database on Compute Engine, simulate live application traffic with a PHP/Apache web app, and migrate the database to **Cloud SQL for PostgreSQL** with minimal downtime using **Database Migration Service (DMS)**.

---

## Architecture & Infrastructure Concepts

The infrastructure follows a two-tier architecture isolated inside a custom Virtual Private Cloud (VPC) and relies on PostgreSQL logical replication (`pglogical`) to stream data continuously during migration.

```text
+-------------------------------------------------------------------+
| Custom VPC: pg-migration-vpc (10.10.0.0/24 - europe-north1)       |
|                                                                   |
|  +-----------------------------+      +------------------------+  |
|  | Compute Engine (e2-medium)  |      | Cloud SQL (Enterprise) |  |
|  | pg-source-vm                |      | pg-dest-cloudsql       |  |
|  |                             |      |                        |  |
|  |  [ Apache2 + PHP App ]      |      |  [ PostgreSQL 16 ]     |  |
|  |         |        |          |      |         ^              |  |
|  |  (Pre-Cutover) (Post-Cutover)------+         |              |  |
|  |         v                                    |              |  |
|  |  [ PostgreSQL 16 ] ----(DMS Continuous CDC)---+              |  |
|  |   (pglogical / 10k rows)                                    |  |
|  +-----------------------------+      +------------------------+  |
+-------------------------------------------------------------------+
```

### Core Components

1. **Custom Networking (`pg-migration-vpc`)**
   * **Isolated VPC & Regional Subnet:** Avoids reliance on a default network by defining a dedicated VPC (`auto_create_subnetworks = false`) and a `/24` subnet in `europe-north1`.
   * **Tag-Based Firewall Rules:** Applied via the `pg-source` network tag, restricting ingress traffic exclusively to:
     * **TCP `22`:** SSH access for administrative checks and cutover execution.
     * **TCP `80`:** HTTP access to the PHP web application.
     * **TCP `5432`:** PostgreSQL access allowing DMS and Cloud SQL replication workers to pull data from the source VM.

2. **Compute & Source Database Tier (`pg-source-vm`)**
   * **Automated Bootstrapping (`startup.sh`):** An Ubuntu 24.04 (`e2-medium`) instance configured automatically on boot via `metadata_startup_script`.
   * **PostgreSQL 16 & Logical Replication:** Configured with `wal_level = 'logical'`, `shared_preload_libraries = 'pglogical'`, and `output_plugin_libraries = 'pglogical_output'` (required in PostgreSQL 16+ to permit logical decoding slots). The `pglogical` extension is enabled on both `app_db` and the default `postgres` database.
   * **Seed Data & Primary Keys:** Populates `app_db.users` with 10,000 test records. Every migrated table enforces a `PRIMARY KEY` constraint, which is mandatory for DMS to replicate `UPDATE` and `DELETE` events during Change Data Capture (CDC).
   * **PHP Application (`/var/www/html/index.php`):** Served by Apache2 using PHP PDO (`php-pgsql`). Displays the active database host, total row count, the 5 most recent records, and an interactive trigger (`?write=1`) to generate live writes during migration.

3. **Target Managed Database (`pg-dest-cloudsql`)**
   * **Cloud SQL for PostgreSQL 16 (`ENTERPRISE` edition):** Provisioned in the same region (`europe-north1`) as the source VM to minimize replication latency.
   * **Authorized Networks:** Explicitly allowlists the Compute Engine VM's public IP (`/32`) so the PHP tier can connect seamlessly after cutover.
   * **Replica Lifecycle:** Provisioned as a standard primary instance, demoted into a replication target (`demote-destination`) to ingest data from DMS, and promoted back to a standalone primary during cutover.

4. **Database Migration Service (`vm-to-cloudsql-job`)**
   * **Connection Profiles:** Defines the source (`vm-postgres-source`) and destination (`cloudsql-postgres-dest`) endpoints and authentication credentials.
   * **Continuous Migration Pipeline:**
     * **Phase 1 — `FULL_DUMP`:** Takes an initial consistent snapshot of the 10,000 rows and loads them into Cloud SQL while the source database remains online.
     * **Phase 2 — `CDC` (Change Data Capture):** Streams ongoing `INSERT`/`UPDATE`/`DELETE` transactions in real time via `pglogical` replication slots until replication delay approaches `0s`.

---

## Project Structure

```text
.
├── main.tf         # VPC, subnet, firewall, Compute Engine VM, and Cloud SQL instance
├── dms.tf          # DMS source/destination connection profiles and continuous migration job
├── variables.tf    # Input variables (project_id, region, zone, db_password)
├── startup.sh      # VM bootstrap script (PostgreSQL 16, pglogical, seed data, PHP app)
└── README.md       # Project documentation and runbook
```

---

## Prerequisites

* [Terraform](https://developer.hashicorp.com/terraform/downloads) `>= 1.5.0`
* [Google Cloud CLI (`gcloud`)](https://cloud.google.com/sdk/docs/install) authenticated (`gcloud auth login` and `gcloud auth application-default login`)
* A GCP Project with billing enabled and permissions for Compute Engine, Cloud SQL (`roles/cloudsql.admin`), and Database Migration Service (`roles/datamigration.admin`)

---

## Deployment & Migration Runbook

### 1. Provision Infrastructure with Terraform

Initialize Terraform and apply the configuration:

```bash
terraform init
terraform apply -var="project_id=<YOUR_GCP_PROJECT_ID>"
```

Wait ~2 minutes after `apply` completes for `startup.sh` to finish installing PostgreSQL, seeding 10,000 rows, and starting Apache. Retrieve your application and database endpoints:

```bash
terraform output php_app_url
terraform output cloudsql_public_ip
```

Verify the source app by visiting `http://<VM_EXTERNAL_IP>/index.php` in your browser (should display **Total Users: 10000**).

---

### 2. Demote Cloud SQL & Start the DMS Migration Job

Demote the standalone Cloud SQL instance so it can accept DMS replication, then start the migration job:

```bash
# 1. Demote Cloud SQL to act as a replication target
gcloud database-migration migration-jobs demote-destination vm-to-cloudsql-job \
  --region=europe-north1

# 2. Start the continuous migration job
gcloud database-migration migration-jobs start vm-to-cloudsql-job \
  --region=europe-north1
```

Monitor the job until `STATE` is `RUNNING` and `PHASE` transitions from `FULL_DUMP` to `CDC`:

```bash
gcloud database-migration migration-jobs describe vm-to-cloudsql-job \
  --region=europe-north1 \
  --format="table(state,phase)"
```

---

### 3. Test Live Replication (CDC)

1. Open `http://<VM_EXTERNAL_IP>/index.php` in your browser.
2. Click **Insert New Test Record** several times to generate live writes (`live_user_*`) while DMS is in `CDC` mode.
3. Note the total row count.

---

### 4. Execute Minimal-Downtime Cutover

1. **Pause application writes** by stopping Apache on the source VM:
   ```bash
   gcloud compute ssh pg-source-vm --zone=europe-north1-a \
     --command="sudo systemctl stop apache2"
   ```

2. **Promote Cloud SQL to standalone primary** once replication lag reaches `0s`:
   ```bash
   gcloud database-migration migration-jobs promote vm-to-cloudsql-job \
     --region=europe-north1
   ```
   Wait until the job state reports `COMPLETED`:
   ```bash
   gcloud database-migration migration-jobs describe vm-to-cloudsql-job \
     --region=europe-north1 \
     --format="value(state)"
   ```

3. **Reset the `postgres` user password on Cloud SQL** (required because DMS overwrites destination system credentials with source VM hashes):
   ```bash
   gcloud sql users set-password postgres \
     --instance=pg-dest-cloudsql \
     --password="StrongPassword123!"
   ```

4. **Point the PHP app to Cloud SQL and resume traffic:**
   ```bash
   CLOUDSQL_IP=$(terraform output -raw cloudsql_public_ip)

   gcloud compute ssh pg-source-vm --zone=europe-north1-a \
     --command="sudo sed -i 's/127.0.0.1/${CLOUDSQL_IP}/' /var/www/html/index.php && \
                sudo sed -i \"s/\$user = 'dms_user';/\$user = 'postgres';/\" /var/www/html/index.php && \
                sudo systemctl start apache2"
   ```

---

### 5. Verify Cutover & Data Integrity

1. Refresh `http://<VM_EXTERNAL_IP>/index.php` in your browser.
2. Confirm the header displays **`Connected to Host: <CLOUDSQL_IP>`**, the **Total Users** count matches your pre-cutover count (including all `live_user_*` rows), and clicking **Insert New Test Record** writes directly to Cloud SQL.
3. *(Optional)* Verify directly inside Cloud SQL via `psql`:
   ```bash
   gcloud sql connect pg-dest-cloudsql --user=postgres --database=app_db
   ```
   ```sql
   SELECT COUNT(*) FROM users;
   SELECT * FROM users ORDER BY id DESC LIMIT 5;
   \q
   ```

---

## Teardown & Cleanup

To avoid ongoing GCP billing once testing is complete, delete the completed DMS job first (so Terraform can remove the underlying connection profiles) and then destroy all Terraform-managed resources:

```bash
# 1. Delete the DMS migration job
gcloud database-migration migration-jobs delete vm-to-cloudsql-job \
  --region=europe-north1 \
  --quiet

# 2. Destroy all Terraform infrastructure (VPC, firewall, VM, Cloud SQL, DMS profiles)
terraform destroy -var="project_id=<YOUR_GCP_PROJECT_ID>"
```