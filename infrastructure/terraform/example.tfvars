# Copy to terraform.tfvars and fill in. terraform.tfvars is git-ignored: never commit it.
project_id              = "YOUR_PROJECT_ID"
region                  = "us-central1"
zone                    = "us-central1-a"
cluster_name            = "security-lab"
node_machine_type       = "e2-standard-2"
grafana_admin_password  = "CHANGE_ME_STRONG_PASSWORD"
crowdsec_enrollment_key = ""
