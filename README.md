# Quick Demo: S3 Access Points (Internal and Cross-Account Clients)

*Version française : [README.fr.md](README.fr.md)*

**Duration:** about 17 minutes (+ 3 minutes for the optional variant)
**Format:** 50/50. Before class, CloudFormation and a script prepare the accounts, the roles and the data. In class, everything happens **in the console**: bucket policy, access points, and checks by switching roles.
**Story:** a retail group runs a central **data lake**. Three clients use it: two internal teams (Marketing, Finance) and an external logistics partner (TransAlp, in another AWS account). Today, Marketing can read the Finance payroll. We fix it **on the data side only**: one door (access point) per client, a bucket that only opens through these doors, and a partner that manages its own door without ever seeing the other clients.

```
 Account 1: data lake                                        Account 2: partner
 +-----------------------------------------------------+    +--------------------------+
 |  QuickDemo-Marketing --> [marketing-ap] --+         |    |                          |
 |  QuickDemo-Finance   --> [finance-ap]   --+         |    |  QuickDemo-TransAlp      |
 |                                           v         |    |        |                 |
 |  QuickDemo-DataAdmin ----------> bucket quick-demo-datalake-...  <---- [transalp-ap] |
 |   (only direct access)          marketing/ finance/ transalp/  |    |  (cross-account) |
 +-----------------------------------------------------+    +--------------------------+
```

| Persona | Account | Role | Folder | Gets in through |
|---|---|---|---|---|
| Marketing (internal client) | 1 | `QuickDemo-Marketing` | `marketing/` | `marketing-ap` |
| Finance (internal client) | 1 | `QuickDemo-Finance` | `finance/` (revenue, **payroll**) | `finance-ap` |
| TransAlp (external client) | 2 | `QuickDemo-TransAlp` | `transalp/` | `transalp-ap`, created **in account 2** |
| Data lake admin | 1 | `QuickDemo-DataAdmin` | everything | the bucket, directly (the only exception) |

## Files

| File | Role |
|---|---|
| [bootstrap/datalake-account.yaml](bootstrap/datalake-account.yaml) | Account 1: bucket (SSE-S3, Block Public Access, Bucket owner enforced), roles Marketing, Finance, DataAdmin |
| [bootstrap/partner-account.yaml](bootstrap/partner-account.yaml) | Account 2: role TransAlp and its IAM policy |
| [bootstrap/bootstrap.sh](bootstrap/bootstrap.sh) / [.ps1](bootstrap/bootstrap.ps1) | Deploys both stacks, uploads [data/](data/), renders the policies into `generated/`, writes `generated/demo-links.md` |
| [bootstrap/verify.sh](bootstrap/verify.sh) / [.ps1](bootstrap/verify.ps1) | Rehearsal: tests the 18 cases of the allow/deny matrix with the real roles (CLI) |
| [bootstrap/cleanup.sh](bootstrap/cleanup.sh) / [.ps1](bootstrap/cleanup.ps1) | Deletes everything, in the right order |
| [policies/](policies/) | Policy templates. **Paste the rendered copies from `generated/`**, which contain your account IDs |
| [data/](data/) | Fictional datasets, one folder per client |

The policies to paste, in demo order:

| File in `generated/` | Where | Step |
|---|---|---|
| `1-bucket-policy.json` | Account 1, bucket > Permissions > Bucket policy | 2 |
| `2-marketing-ap-policy.json` | Account 1, creation of `marketing-ap` | 3 |
| `3-finance-ap-policy.json` | Account 1, creation of `finance-ap` | 3 |
| `4-transalp-ap-policy.json` | **Account 2**, creation of `transalp-ap` | 4 |
| `5-bucket-policy-with-transalp.json` | Account 1, bucket policy (replaces 1) | 4 |
| `variant-bucket-policy-with-transalp-too-broad.json` | Account 1, bucket policy | optional variant |

## Before Class (10 min)

**Prerequisites**
- Two AWS accounts, with an AWS CLI profile for each (here `main` and `partner`). With only one account, run the bootstrap without `--partner-profile` and skip step 4.
- A console identity in each account that can **switch roles**. The root user can't. An IAM user or an IAM Identity Center session works.
- Recommended: enable **multi-session support** in the console (account menu > *Turn on multi-session support*). It gives one tab per persona (DataAdmin, Marketing, Finance, TransAlp), colored differently.

**Bootstrap**
```bash
./bootstrap/bootstrap.sh --datalake-profile main --partner-profile partner --region eu-west-1
```
```powershell
.\bootstrap\bootstrap.ps1 -DataLakeProfile main -PartnerProfile partner -Region eu-west-1
```
Then open `generated/demo-links.md`: it holds the **Switch role** links (one color per persona) and the **direct console links** to each access point, already positioned on the right folder. Keep it on a second screen.

## The Demo (~17 min)

### 1. The data lake... and the Wild West (2 min)
Account 1, with your own identity: S3 > bucket `quick-demo-datalake-...`. Show the three folders (`marketing/`, `finance/`, `transalp/`) and the files.

Switch to **Marketing**, open the link *Bucket, finance/payroll/*, and open `2026-10-payroll-by-department.csv`: **Marketing reads the payroll of the whole company.**

> **The effect we're after:** a shock that everyone has already seen in real life. Marketing's role has `AmazonS3ReadOnlyAccess`, a very common "harmless" managed policy. The data lake team doesn't control the IAM of its clients' roles (and won't control at all the IAM of an external partner).
> 💬 *Lesson: the data owner must protect itself **on the resource side**, whatever the IAM of its consumers. That's what we're going to do, without touching a single client role.*

### 2. The bucket only opens through access points (3 min)
Back to your identity: bucket > **Permissions** > **Bucket policy** > Edit > paste `generated/1-bucket-policy.json`.

Two statements to explain:
- `GuardrailNoDirectAccessExceptDataAdmin`: **Deny** every data access that doesn't go through an access point of the account, except for the DataAdmin role.
- `DelegateToAccessPointsOfThisAccount`: the bucket **delegates** the decision to the access points of the account (condition `s3:DataAccessPointAccount`).

Check:
- **Marketing**, link *Bucket, finance/payroll/*: **Access denied**. Its IAM policy hasn't changed: the bucket now refuses.
- **DataAdmin**, link *Bucket*: everything is visible. It's the only direct access.

> 💬 *From now on, even you, administrator of the account, can't read the objects directly any more: the guardrail only spares DataAdmin. This is the "break glass" role of the data lake.*

### 3. One door per internal client (4 min)
S3 > **Access Points** > **Create access point**:
- Name `marketing-ap`, data source: **Choose a bucket in this account** > the data lake bucket, network origin **Internet**, Block Public Access left on.
- **Access point policy**: paste `generated/2-marketing-ap-policy.json` > **Create access point**.

Same thing for `finance-ap` with `3-finance-ap-policy.json`.

Read the Marketing policy on screen:
- 2 **Allow**: Marketing can list and read (and upload) **in `marketing/`**.
- 3 **Deny** guardrails: nobody other than Marketing uses this door; nothing outside `marketing/`, neither objects nor listing.

> 💬 *Why Deny statements? In the same account, an IAM permission alone is enough to get through a door, and Marketing's IAM is broad. The guardrails make the access point policy authoritative, whatever the client's IAM says.*

Check as **Marketing** (links of `demo-links.md`):
- *marketing-ap, marketing/*: the Marketing files, which open normally. ✅
- *marketing-ap, root*: **Access denied**. Marketing doesn't even see that other folders exist. ✅
- *marketing-ap, finance/*: **Access denied**: right door, wrong folder. ✅
- *finance-ap, finance/*: **Access denied**: not its door. ✅
- *(Optional)* Upload a file into `marketing/` through the access point, then show it as **DataAdmin** in the bucket: one bucket, several doors.

### 4. The external client gets its own door (5 min)
**Account 1** (data lake), your identity: replace the bucket policy with `generated/5-bucket-policy-with-transalp.json`. It adds two statements: the access points **of account 2** may read and upload **only in `transalp/`**, and list only that folder.

**Account 2** (partner): S3 > **Access Points** > **Create access point**:
- Name `transalp-ap`, data source **Specify a bucket in another account**: the account 1 ID and the bucket name (both in `demo-links.md`). Same Region as the bucket.
- **Access point policy**: paste `generated/4-transalp-ap-policy.json` > **Create access point**.

Point out how short the partner's policy is: *"the TransAlp team may use our access point, for everything behind it"*. The partner doesn't know how the data lake is organized, and doesn't need to.

Check as **TransAlp** (switch role in account 2):
- *transalp-ap, transalp/*: deliveries and SLA report. ✅
- *transalp-ap, finance/*: **Access denied**, decided by the **bucket policy of account 1**. ✅
- *(Optional)* Upload a delivery report into `transalp/`: as **DataAdmin** in account 1, the file is there and belongs to the data lake account (*Bucket owner enforced*).

> 💬 *Shared responsibility: the partner manages **who, at home,** uses its door (its access point policy, its IAM). The data owner keeps control of **what's behind the door** (its bucket policy). Neither has to trust the other's configuration.*

### 5. Wrap-up (1 min)

| Layer | Owned by | Decides |
|---|---|---|
| IAM policy of the role | the client (internal team or partner) | what the client allows its own people to do |
| Access point policy | the owner of the access point (data lake for internal clients, partner for its own) | who uses this door, for which folder |
| Bucket policy | the data lake | which doors open the bucket, and for an external account, which folder |

- A new internal client = a new access point; the bucket policy doesn't change.
- A new partner = its account in the bucket policy, scoped to its folder; it creates its own access point.
- Each access point has its own name, policy and network origin (an access point can be restricted to a VPC).
- To audit: **IAM Access Analyzer** reports the bucket as shared with an external account.

## Optional Variant: the "Copy the Doc Example" Mistake (+3 min)

In step 4, paste `variant-bucket-policy-with-transalp-too-broad.json` **instead of** `5-...`. Its partner statement is the one from the AWS documentation example: access points of account 2 may read the **whole bucket**.

Then, as **TransAlp**, open *transalp-ap, finance/*: **the partner reads the payroll.**

> **The effect we're after:** students expect the access points to isolate the clients. They do, but the partner's door belongs to the partner. Its access point policy and its IAM allow "everything behind our door", which is their right. The only thing the data owner controls is its bucket policy, and it delegated the whole bucket.
> Ask the class: *"Whose fault is it, and who can fix it?"* Only the data lake can, in its bucket policy.

Fix: replace with `5-bucket-policy-with-transalp.json`, refresh the TransAlp tab: **Access denied**.

> 💬 *With cross-account access points, delegation is not enough: always scope the external account to its folder in the bucket policy.*

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| The bucket policy is refused (*public policy*) | Block Public Access rejects a public policy. The provided policies grant to **accounts**, not to `*`. Check that you pasted the file from `generated/`, not the template |
| A direct link to an access point shows an error page | The console URL format may have changed. Open the access point from S3 > Access Points, then add `&prefix=marketing/` to the address bar |
| An access point opened from S3 > Access Points shows *Access denied*, even with the right role | Expected: the console opens it at the root, and the policy refuses listing outside the client's folder. Use the links of `demo-links.md`, which point to the right folder |
| Every access point shows *Networking error* or *Unknown Error*. In the browser console (F12): CORS request blocked to `...s3-accesspoint...`, status `(null)` | An antivirus filters the web (seen with Norton, Avast WebShield engine) and flags the `*.s3-accesspoint.<region>.amazonaws.com` domains as malicious. For access points, the console calls that domain straight from the browser, while it goes through its own backend for buckets. Turning off the antivirus isn't enough: add an exception for these domains in the web protection, or run the checks in CloudShell |
| Everything is denied for a role, even its own folder | Wrong Region in the console, or the access point policy pasted before replacing the placeholders (paste from `generated/`) |
| *Switch role* fails | The root user can't switch roles; the identity needs `sts:AssumeRole` on the `QuickDemo-*` roles |
| Some console panels show *Insufficient permissions* | Normal: the client roles don't have every read permission used by the console. Only the object list matters |
| Bootstrap: upload refused | The demo bucket policy is already applied (its guardrail blocks you too). Run cleanup, or delete the bucket policy |
| TransAlp sees `finance/` | The variant policy is still applied: paste `5-bucket-policy-with-transalp.json` |
| Cleanup: the stack doesn't delete | An access point or an object is left: run the cleanup script again (it deletes the access points of both accounts first) |

## Rehearsal Checklist

- [ ] Run the whole demo, then `verify.sh` / `verify.ps1`: **18 PASS** (13 without a partner account).
- [ ] The **direct links to the access points** of `demo-links.md` open the right folder (console URL format to confirm).
- [ ] Account 2: the **Specify a bucket in another account** option is there in *Create access point*.
- [ ] The bucket policies are accepted with Block Public Access on.
- [ ] Multi-session support: one tab per persona works with your console identity.
- [ ] Optional uploads through the access points (Marketing, TransAlp) work in the console.
- [ ] Timing: about 17 minutes, 20 with the variant.

## Cost and Cleanup

A few KB in S3 and access points (free): a few cents at most.

```bash
./bootstrap/cleanup.sh --datalake-profile main --partner-profile partner --region eu-west-1
```
```powershell
.\bootstrap\cleanup.ps1 -DataLakeProfile main -PartnerProfile partner -Region eu-west-1
```
The script deletes the access points of **both** accounts, the bucket policy (whose guardrail would block emptying the bucket), the objects, the stacks and `generated/`.
