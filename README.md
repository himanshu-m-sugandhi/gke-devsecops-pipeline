# GKE DevSecOps Pipeline

Infrastructure as code and a CI/CD pipeline that build a small security-monitored
Kubernetes environment on Google Kubernetes Engine (GKE).

## What it builds

| Part | What it does |
|------|--------------|
| **Terraform** (`infrastructure/terraform/`) | VPC, private GKE cluster, node pool, Cloud NAT, static ingress IP, GCS bucket for logs, Artifact Registry, service accounts |
| **ingress-nginx** | Entry point for all web traffic |
| **Cloudflare Tunnel** (`cloudflared`) | Publishes the site through Cloudflare |
| **CrowdSec** (LAPI, agent, bouncer) | Reads NGINX logs, detects attacks and blocks attacker IPs at the ingress |
| **Loki + Promtail + Grafana** | Collects and shows logs |
| **Tetragon** | eBPF runtime security with tracing policies |
| **GitHub Actions** | Validate (Trivy + dry-run), Deploy, OWASP ZAP scan, Site publish |

Traffic flow: `Internet → Cloudflare Tunnel → ingress-nginx → CrowdSec bouncer check → app`

## Repository layout

```
infrastructure/terraform/   GCP infrastructure (Terraform)
manifests/                  Kubernetes manifests (CrowdSec, cloudflared, ingresses, Tetragon policies)
helm-values/                Values for the Helm charts
.github/workflows/          validate.yml, deploy.yml, site.yml
site/                       Static web page served by the cluster (replace with your own)
```

## What you need

- A GCP project with billing on
- `gcloud`, `terraform` (>= 1.6), `kubectl`, `helm`
- A domain on Cloudflare (for the tunnel)
- A free CrowdSec console account (app.crowdsec.net) for the enrollment key (optional)

## Step 1: Fill in the placeholders

Every value you must change starts with `YOUR_`. List them all with:

```bash
grep -rn "YOUR_" .
```

| Placeholder | Where | Put in |
|-------------|-------|--------|
| `YOUR_TFSTATE_BUCKET` | `infrastructure/terraform/main.tf` | Name of a GCS bucket for Terraform state. Create it first (Step 2). |
| `YOUR_PROJECT_ID` | `helm-values/loki-values.yaml` | Your GCP project ID |
| `YOUR_STATIC_INGRESS_IP` | `helm-values/nginx-ingress-values.yaml` | The IP from `terraform output ingress_ip` (after Step 3) |
| `YOUR_DOMAIN` | `manifests/landing-ingress.yaml`, `.github/workflows/deploy.yml`, `.github/workflows/site.yml` | Your domain, e.g. `example.com` |

If you change `cluster_name` from its default `security-lab`, also change the
service account name `security-lab-loki@...` in `helm-values/loki-values.yaml`.

## Step 2: Create the Terraform state bucket

```bash
gcloud storage buckets create gs://YOUR_TFSTATE_BUCKET --location=us-central1
```

## Step 3: Build the infrastructure

```bash
cd infrastructure/terraform
cp example.tfvars terraform.tfvars    # then edit terraform.tfvars
terraform init
terraform plan
terraform apply
terraform output ingress_ip           # copy into helm-values/nginx-ingress-values.yaml
```

`terraform.tfvars` holds your project settings. It is in `.gitignore`: keep it out of git.
Passwords and keys are not Terraform variables: they are GitHub secrets (Step 5).

## Step 4: Let GitHub Actions reach your cluster

The workflows log in to GCP with **Workload Identity Federation** (no JSON keys).
Set up a workload identity pool and provider for your GitHub repository and a
service account the workflows can impersonate, with permission to deploy to the
cluster. See the `google-github-actions/auth` documentation for the steps.

## Step 5: Add GitHub repository secrets

Settings → Secrets and variables → Actions → New repository secret:

| Secret | Value |
|--------|-------|
| `GCP_PROJECT_ID` | Your GCP project ID |
| `GCP_WORKLOAD_IDENTITY_PROVIDER` | Full provider name from Step 4 |
| `GCP_SERVICE_ACCOUNT` | Email of the deploy service account from Step 4 |
| `GKE_CLUSTER_NAME` | Cluster name (default `security-lab`) |
| `GKE_CLUSTER_LOCATION` | Cluster zone (default `us-central1-a`) |
| `GRAFANA_ADMIN_PASSWORD` | A strong password for Grafana's `admin` user |
| `CLOUDFLARE_TUNNEL_TOKEN` | Token of a tunnel you create in Cloudflare Zero Trust |
| `CROWDSEC_ENROLLMENT_KEY` | Enrollment key from app.crowdsec.net |
| `CROWDSEC_BOUNCER_KEY` | Any long random string (e.g. `openssl rand -hex 32`) |
| `CROWDSEC_AGENT_PASSWORD` | Any random string, at least 24 characters (the deploy fails if shorter) |

In Cloudflare, give the tunnel a public hostname for your domain that routes to
the cluster's ingress-nginx controller.

## Step 6: Deploy

Push to `main`. The **Deploy** workflow runs when files under `manifests/`,
`helm-values/` or `.github/workflows/` change. It:

1. Checks the secrets exist
2. Creates the Kubernetes Secrets from your GitHub secrets
3. Applies the manifests and installs the Helm charts
4. Registers the CrowdSec bouncer
5. Runs an OWASP ZAP baseline scan against `https://YOUR_DOMAIN`

Pull requests run **Validate**: a Trivy config scan and server-side dry runs.

## Cleaning up

GKE clusters made with Google provider v5 have deletion protection on by
default, so `terraform destroy` is refused at first. To remove everything:

1. In `infrastructure/terraform/gke.tf`, add `deletion_protection = false`
   inside the `google_container_cluster "primary"` block.
2. Run `terraform apply` (this only changes the setting), then `terraform destroy`.
3. Delete the Terraform state bucket yourself:
   `gcloud storage rm --recursive gs://YOUR_TFSTATE_BUCKET`
4. Delete the tunnel in Cloudflare and the workload identity pool, if you made them.

The Loki log bucket is deleted by `terraform destroy` along with its logs.

## Running on AWS instead of GCP

This repository targets GKE, but most of it is cloud-neutral. CrowdSec,
Cloudflare Tunnel, Tetragon, Grafana, Promtail, ingress-nginx and the site run
on any Kubernetes cluster. To use AWS (EKS), replace only the GCP-specific parts:

1. **Terraform** (`infrastructure/terraform/`): rewrite with the AWS provider.
   The community modules `terraform-aws-modules/vpc/aws` and
   `terraform-aws-modules/eks/aws` cover the VPC, NAT Gateway, EKS cluster and
   node group. Keep the private-node design: nodes in private subnets, outbound
   through the NAT Gateway.
2. **Terraform state** (`main.tf`): use an `s3` backend instead of `gcs`.
3. **Loki storage** (`helm-values/loki-values.yaml`): set `storage.type: s3`
   with an S3 bucket, and give Loki access with IRSA or EKS Pod Identity
   (the AWS equivalent of GKE Workload Identity). Replace the
   `iam.gke.io/gcp-service-account` annotation with
   `eks.amazonaws.com/role-arn: <IAM role ARN>` if you use IRSA.
4. **Disks** (`grafana-values.yaml`, `loki-values.yaml`, `manifests/crowdsec-lapi.yaml`):
   change the storage class `standard-rwo` to `gp3`, and install the
   Amazon EBS CSI driver add-on.
5. **Static ingress IP** (`helm-values/nginx-ingress-values.yaml`): remove
   `loadBalancerIP`. Use a Network Load Balancer instead, through Service
   annotations, and attach Elastic IPs if you need fixed addresses. Keep
   `externalTrafficPolicy: Local` so CrowdSec sees real client IPs.
6. **Pod network range**: the value `10.4.0.0/14` in `nginx-ingress-values.yaml`
   (`proxy-real-ip-cidr`) and `manifests/crowdsec-bouncer.yaml` (`TRUSTED_PROXIES`)
   is the GKE pod range. On EKS, pods get IPs from the VPC subnets, so use your
   VPC CIDR instead.
7. **GitHub Actions login** (`.github/workflows/*.yml`): replace
   `google-github-actions/auth` and `get-gke-credentials` with
   `aws-actions/configure-aws-credentials` (GitHub OIDC, no access keys) and
   `aws eks update-kubeconfig`. Replace the `GCP_*` and `GKE_*` secrets with
   `AWS_ROLE_ARN`, `AWS_REGION` and `EKS_CLUSTER_NAME`.
8. **Image registry** (optional): Amazon ECR instead of Artifact Registry. The
   pipeline does not push images today.

The AWS path has not been tested in this repository. Treat it as a guide.

## Security notes

- No secrets are stored in this repository. They come from GitHub secrets at deploy time.
- GKE nodes are private; outbound traffic goes through Cloud NAT.
- Loki reaches GCS through Workload Identity, not keys.
- Turn on GitHub secret scanning and push protection on your copy.
