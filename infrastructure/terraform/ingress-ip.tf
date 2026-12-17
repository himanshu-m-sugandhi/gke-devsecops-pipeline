# Static external IP for the ingress-nginx LoadBalancer (Grafana + landing page).
# Terraform reserves a new static IP; copy it (terraform output ingress_ip) into
# helm-values/nginx-ingress-values.yaml so it survives the Service being recreated.
resource "google_compute_address" "ingress" {
  name         = "${var.cluster_name}-ingress-ip"
  region       = var.region
  address_type = "EXTERNAL"
  network_tier = "PREMIUM"
  description  = "ingress-nginx LoadBalancer (Grafana + landing)"
}

output "ingress_ip" {
  value = google_compute_address.ingress.address
}
