#!/usr/bin/env bash
# Keeps Grafana's admin password over a rebuild (T226): copies the running lab's password from Secret
# monitoring/grafana-admin to ~/sv-terraform/secrets.auto.tfvars on the lab host, as bot. Grafana's
# database survives a rebuild (T207) with that password in it, so the Secret must keep it too. Prints
# no values, and does nothing if the setting exists. Run it while the lab is up, before the destroy.
# From the workstation (quoted, so ~ is bot's home on the lab host, not yours on the workstation):
#   ssh lab '~/Sorted-Vintage/src/sorted-vintage-infra/scripts/secrets/add-grafana-password.sh'
set -euo pipefail
umask 077
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

OUT="${SV_TF_DIR:-$HOME/sv-terraform}/secrets.auto.tfvars"

[[ "$(id -un)" == "${SV_LAB_USER:-bot}" ]] || { echo "Run this as ${SV_LAB_USER:-bot} on the lab host, not as $(id -un)."; exit 1; }
[[ -f "$OUT" ]] || { echo "$OUT does not exist; run scripts/secrets/new-secrets-tfvars.sh first."; exit 1; }
if grep -q '^grafana_admin_password' "$OUT"; then
  echo "$OUT already has grafana_admin_password; leaving it unchanged."
  exit 0
fi

PW="$(kubectl --context kind-sorted-vintage -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d)"
[[ "$PW" =~ ^[A-Za-z0-9]{20,}$ ]] || { echo "Secret monitoring/grafana-admin holds no usable password; nothing changed."; exit 1; }

TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT
cp "$OUT" "$TMP"
printf '\ngrafana_admin_password = "%s"\n' "$PW" >>"$TMP"

install -m 600 "$TMP" "$OUT"
echo "Added Grafana's admin password to $OUT (mode 600). No value was shown."
