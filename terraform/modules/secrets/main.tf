# Bootstrap Secrets, created before Argo CD syncs the apps that read them (plan: Complexity Tracking).
# Values come from the git-ignored secrets.auto.tfvars; they also end up in the local state on the lab host.

terraform {
  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.4"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
  }
}

locals {
  databases = ["listings", "orders", "payments", "notifications"]

  # The environment names are not secret, only the values are; for_each cannot take sensitive keys.
  env_names = nonsensitive(toset(keys(var.environments)))

  # One entry per environment and database, e.g. "dev/orders".
  db_secrets = {
    for pair in setproduct(local.env_names, local.databases) :
    "${pair[0]}/${pair[1]}" => { env = pair[0], db = pair[1] }
  }
}

resource "kubernetes_namespace_v1" "env" {
  for_each = local.env_names

  metadata {
    name = "sv-${each.key}"
  }

  # Deleting a namespace waits for its Postgres, RabbitMQ and other finalizers; it took over 5
  # minutes (the default) in the rebuild drill of 2026-11-20.
  timeouts {
    delete = "15m"
  }
}

# Traefik serves this certificate as its default (research R18).
resource "kubernetes_namespace_v1" "traefik" {
  metadata {
    name = "traefik"
  }

  # As for the env namespaces: deleting waits for finalizers.
  timeouts {
    delete = "15m"
  }
}

resource "kubernetes_secret_v1" "stripe" {
  for_each = local.env_names

  metadata {
    name      = "stripe"
    namespace = kubernetes_namespace_v1.env[each.key].metadata[0].name
  }

  data = {
    "secret-key"      = var.environments[each.key].stripe_secret_key
    "publishable-key" = var.environments[each.key].stripe_publishable_key
    "webhook-secret"  = var.environments[each.key].stripe_webhook_secret
  }
}

# Fixed passwords, so a cluster restored from backup still matches the roles inside the database.
resource "kubernetes_secret_v1" "db" {
  for_each = local.db_secrets

  metadata {
    name      = "pg-${each.value.db}-app"
    namespace = kubernetes_namespace_v1.env[each.value.env].metadata[0].name
  }

  type = "kubernetes.io/basic-auth"

  data = {
    username = each.value.db
    password = var.environments[each.value.env].db_passwords[each.value.db]
  }
}

resource "kubernetes_secret_v1" "tls" {
  metadata {
    name      = "sortedvtg-lan-tls"
    namespace = kubernetes_namespace_v1.traefik.metadata[0].name
  }

  type = "kubernetes.io/tls"

  data = {
    "tls.crt" = var.tls_certificate
    "tls.key" = var.tls_private_key
  }
}

# sv-dev only (T051, Sprint 2 spike "In-cluster sign-in"): the public half of the certificate
# above, so the seed job can reach https://*.sortedvtg.lan through Traefik and trust only this
# certificate (pinned). A certificate is public; the key stays in the traefik namespace.
resource "kubernetes_config_map_v1" "dev_lab_tls_cert" {
  metadata {
    name      = "lab-tls-cert"
    namespace = kubernetes_namespace_v1.env["dev"].metadata[0].name
  }

  data = {
    "tls.crt" = nonsensitive(var.tls_certificate)
  }
}

# Garage per environment (research R19): the server's RPC secret and admin token, and one S3 key
# per consumer. The setup Job imports the keys, so a rebuilt instance keeps the same credentials.
resource "kubernetes_secret_v1" "garage_admin" {
  for_each = local.env_names

  metadata {
    name      = "garage-admin"
    namespace = kubernetes_namespace_v1.env[each.key].metadata[0].name
  }

  data = {
    "rpc-secret"  = var.garage[each.key].rpc_secret
    "admin-token" = var.garage[each.key].admin_token
  }
}

# Listings writes photos with this key.
resource "kubernetes_secret_v1" "s3_photos" {
  for_each = local.env_names

  metadata {
    name      = "s3-photos"
    namespace = kubernetes_namespace_v1.env[each.key].metadata[0].name
  }

  data = {
    "ACCESS_KEY_ID"     = var.garage[each.key].photos_key_id
    "ACCESS_SECRET_KEY" = var.garage[each.key].photos_secret_key
  }
}

# CloudNativePG's Barman Cloud Plugin archives WAL and base backups with this key.
resource "kubernetes_secret_v1" "s3_backups" {
  for_each = local.env_names

  metadata {
    name      = "s3-backups"
    namespace = kubernetes_namespace_v1.env[each.key].metadata[0].name
  }

  data = {
    "ACCESS_KEY_ID"     = var.garage[each.key].backups_key_id
    "ACCESS_SECRET_KEY" = var.garage[each.key].backups_secret_key
  }
}

# Observability (T019): the namespace exists before Argo CD syncs the stack, because Grafana's
# admin Secret has to be in it. The password is generated here and never committed; the chart's
# well-known default is never used. Read it with:
#   kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d
resource "kubernetes_namespace_v1" "monitoring" {
  metadata {
    name = "monitoring"
  }

  # As for the env namespaces: deleting waits for finalizers.
  timeouts {
    delete = "15m"
  }
}

resource "random_password" "grafana_admin" {
  length  = 32
  special = false
}

# Grafana sets the admin password only when it creates its database, and since T207 that database
# survives a rebuild. So the lab fixes the password in secrets.auto.tfvars, as for the databases
# (scripts/secrets/add-grafana-password.sh). Without it (a clean machine), the generated one is used.
locals {
  grafana_admin_password = var.grafana_admin_password != null ? var.grafana_admin_password : random_password.grafana_admin.result
}

resource "kubernetes_secret_v1" "grafana_admin" {
  metadata {
    name      = "grafana-admin"
    namespace = kubernetes_namespace_v1.monitoring.metadata[0].name
  }

  data = {
    "admin-user"     = "admin"
    "admin-password" = local.grafana_admin_password
  }
}

# Keycloak (T025, research R16): one instance with a realm per environment, in its own namespace with
# its own Postgres (keycloak-db). The database password is fixed, so a restored keycloak-db still
# matches it; client secrets are fixed, so the realms and the services that use them always agree.
resource "kubernetes_namespace_v1" "keycloak" {
  metadata {
    name = "keycloak"
  }

  # As for the env namespaces: deleting waits for finalizers.
  timeouts {
    delete = "15m"
  }
}

resource "kubernetes_secret_v1" "keycloak_admin" {
  metadata {
    name      = "keycloak-admin"
    namespace = kubernetes_namespace_v1.keycloak.metadata[0].name
  }

  data = {
    username = "admin"
    password = var.keycloak.admin_password
  }
}

resource "kubernetes_secret_v1" "keycloak_db" {
  metadata {
    name      = "pg-keycloak-app"
    namespace = kubernetes_namespace_v1.keycloak.metadata[0].name
  }

  type = "kubernetes.io/basic-auth"

  data = {
    username = "keycloak"
    password = var.keycloak.db_password
  }
}

# keycloak-db archives to the prod Garage (R16), with prod's backups key.
resource "kubernetes_secret_v1" "keycloak_s3_backups" {
  metadata {
    name      = "s3-backups"
    namespace = kubernetes_namespace_v1.keycloak.metadata[0].name
  }

  data = {
    "ACCESS_KEY_ID"     = var.garage["prod"].backups_key_id
    "ACCESS_SECRET_KEY" = var.garage["prod"].backups_secret_key
  }
}

# The realm import reads these as environment variables (${SV_DEV_BFF_SECRET} and so on).
resource "kubernetes_secret_v1" "keycloak_realm_clients" {
  metadata {
    name      = "keycloak-realm-clients"
    namespace = kubernetes_namespace_v1.keycloak.metadata[0].name
  }

  data = merge(
    merge([
      for env in ["dev", "prod"] : {
        for c in ["bff", "orders", "payments", "listings"] :
        "SV_${upper(env)}_${upper(c)}_SECRET" => var.keycloak.clients[env][c]
      }
    ]...),
    { SV_DEV_SEED_SECRET = random_password.keycloak_dev_seed.result },
    { for env in local.env_names : "SV_${upper(env)}_NOTIFICATIONS_SECRET" => random_password.keycloak_notifications[env].result },
  )
}

# The same client secrets where each environment's services read them.
resource "kubernetes_secret_v1" "keycloak_clients" {
  for_each = local.env_names

  metadata {
    name      = "keycloak-clients"
    namespace = kubernetes_namespace_v1.env[each.key].metadata[0].name
  }

  data = merge(
    { for c in ["bff", "orders", "payments", "listings"] : c => var.keycloak.clients[each.key][c] },
    each.key == "dev" ? { seed = random_password.keycloak_dev_seed.result } : {},
    { notifications = random_password.keycloak_notifications[each.key].result },
  )
}

# Ticket 3.6 (T072, Sprint 3 spikes "Keycloak service client for Notifications"): the
# notifications client in each realm, a service account that may only view users, through which
# Notifications reads buyers' and sellers' email addresses. Generated here like the seed client's,
# so secrets.auto.tfvars does not change; created before the realm files refer to it.
resource "random_password" "keycloak_notifications" {
  for_each = local.env_names

  length  = 32
  special = false
}

# sv-dev only (T120, Sprint 2 spikes "Script token"): the seed client, a service account that may
# only manage users, through which the seed job (T051) creates the demo sellers and the verify
# seller. Generated here like Grafana's admin password, so secrets.auto.tfvars does not change.
resource "random_password" "keycloak_dev_seed" {
  length  = 32
  special = false
}

# The one sv-dev user that verify_sprint2.sh (T115) signs in as, through the BFF login form like a
# browser. The seed job creates the user with this password; the user is never in a realm file.
resource "random_password" "dev_verify_seller" {
  length  = 32
  special = false
}

resource "kubernetes_secret_v1" "dev_verify_seller" {
  metadata {
    name      = "verify-seller"
    namespace = kubernetes_namespace_v1.env["dev"].metadata[0].name
  }

  type = "kubernetes.io/basic-auth"

  data = {
    username = "verify-seller@sortedvtg.lan"
    password = random_password.dev_verify_seller.result
  }
}

# Ticket 3.8 (T075, T058): the sv-dev buyer that verify_sprint3.sh and the double-sell load test
# sign in as, through the BFF login form like a browser. The seed job creates the user with this
# password (no Stripe account: it only buys); the user is never in a realm file.
resource "random_password" "dev_verify_buyer" {
  length  = 32
  special = false
}

resource "kubernetes_secret_v1" "dev_verify_buyer" {
  metadata {
    name      = "verify-buyer"
    namespace = kubernetes_namespace_v1.env["dev"].metadata[0].name
  }

  type = "kubernetes.io/basic-auth"

  data = {
    username = "verify-buyer@sortedvtg.lan"
    password = random_password.dev_verify_buyer.result
  }
}

# sv-dev only (T051, decided 2026-11-11): the demo sellers the seed job creates, and the Stripe
# test account each one is linked to. Stripe will not let the platform accept its terms for a
# seller (Ticket 2.1), so every account was onboarded once by hand and its id is kept in
# secrets.auto.tfvars, out of the public repos. A seller's email is <key>@sortedvtg.lan. Demo
# sellers get a generated password; the verify seller keeps the one in Secret verify-seller.
locals {
  seed_seller_keys = toset(nonsensitive(keys(var.seed_sellers)))
  verify_seller    = "verify-seller"
}

resource "random_password" "seed_seller" {
  for_each = setsubtract(local.seed_seller_keys, [local.verify_seller])

  length  = 32
  special = false
}

resource "kubernetes_secret_v1" "seed_sellers" {
  metadata {
    name      = "seed-sellers"
    namespace = kubernetes_namespace_v1.env["dev"].metadata[0].name
  }

  data = {
    "sellers.json" = jsonencode([
      for key in sort(local.seed_seller_keys) : {
        key               = key
        email             = "${key}@sortedvtg.lan"
        stripe_account_id = var.seed_sellers[key]
        password = (key == local.verify_seller
          ? random_password.dev_verify_seller.result
        : random_password.seed_seller[key].result)
      }
    ])
  }
}

# Ticket 4.2 (T090, decided 2026-11-30): the traffic generator's people in sv-dev. 50 synthetic
# buyers, created by the seed job (buyers only: each Stripe test account is onboarded by hand), and
# the demo sellers' sign-ins, which the generator's restocker uses to keep items for sale. Read by
# the seed job and the traffic Deployment; never in Git or a realm file.
locals {
  traffic_buyers = [for n in range(1, 51) : format("synthetic-buyer-%02d", n)]
}

resource "random_password" "traffic_buyer" {
  for_each = toset(local.traffic_buyers)

  length  = 32
  special = false
}

resource "kubernetes_secret_v1" "traffic_users" {
  metadata {
    name      = "traffic-users"
    namespace = kubernetes_namespace_v1.env["dev"].metadata[0].name
  }

  data = {
    "users.json" = jsonencode({
      buyers = [
        for key in local.traffic_buyers : {
          key      = key
          email    = "${key}@sortedvtg.lan"
          password = random_password.traffic_buyer[key].result
        }
      ]
      sellers = [
        for key in sort(setsubtract(local.seed_seller_keys, [local.verify_seller])) : {
          key      = key
          password = random_password.seed_seller[key].result
        }
      ]
    })
  }
}

# The BFF's cookie key (T047, decided 2026-11-11): the BFF keeps each user's session (Keycloak
# tokens) encrypted in its HTTP-only cookie, so it needs no session store and works across
# replicas. One key per environment, so a dev cookie never opens in prod. Generated here like
# Grafana's admin password, so secrets.auto.tfvars does not change. Replacing it signs everyone out.
resource "random_password" "bff_session" {
  for_each = local.env_names

  length  = 48
  special = false
}

resource "kubernetes_secret_v1" "bff_session" {
  for_each = local.env_names

  metadata {
    name      = "bff-session"
    namespace = kubernetes_namespace_v1.env[each.key].metadata[0].name
  }

  data = {
    "cookie-key" = random_password.bff_session[each.key].result
  }
}

# Project 2 (T237): the one token Alertmanager sends to the correlator's webhook. The same value in
# both namespaces: Alertmanager reads it in monitoring, the correlator checks it in sv-dev.
# Generated here like Grafana's admin password, so secrets.auto.tfvars does not change.
resource "random_password" "correlator_webhook" {
  length  = 48
  special = false
}

resource "kubernetes_secret_v1" "correlator_webhook" {
  for_each = {
    "sv-dev"     = kubernetes_namespace_v1.env["dev"].metadata[0].name
    "monitoring" = kubernetes_namespace_v1.monitoring.metadata[0].name
  }

  metadata {
    name      = "correlator-webhook"
    namespace = each.value
  }

  data = {
    token = random_password.correlator_webhook.result
  }
}

# sv-dev only (T237): the login the correlator writes its verdict annotations to Grafana with. It is
# the admin account, as for Argo CD's notifications (T114): a Grafana service account with fewer
# rights has to be created inside a running Grafana, a manual step on a clean machine (Principle II;
# specs/002-change-correlation/plan.md, Complexity Tracking). Same values as Secret grafana-admin.
resource "kubernetes_secret_v1" "correlator_grafana" {
  metadata {
    name      = "correlator-grafana"
    namespace = kubernetes_namespace_v1.env["dev"].metadata[0].name
  }

  data = {
    username = kubernetes_secret_v1.grafana_admin.data["admin-user"]
    password = kubernetes_secret_v1.grafana_admin.data["admin-password"]
  }
}
