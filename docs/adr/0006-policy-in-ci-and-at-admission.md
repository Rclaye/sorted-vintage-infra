# ADR-0006: Policy runs in CI and at admission, and admission fails closed

- **Status:** Accepted
- **Date:** 2026-12-13 (policies in CI and at admission since Sprint 1, T026; image signatures in Audit 2026-12-08, Deny 2026-12-13; written up in Sprint 5, T101)
- **Related:** ADR-0002 (Git is the only path to the cluster), Constitution Principles III and VI, FR-027, SC-010, T122.

## Context

Principle III says the same policies run twice: in CI on every pull request, and as admission control in the cluster, "so a manifest that violates policy is rejected even if it is merged." FR-027 names the rules: no workloads running as root, every container with resource requests and limits, and app images in `sv-dev` and `sv-prod` only from `ghcr.io/rclaye/`. T122 added a fourth kind of rule in Sprint 4: an app image must be signed by the app repo's build workflow on `main`.

Two questions had to be answered:

- **Where each rule can run.** The first rules only read the manifest, so they can run anywhere. The signature rule has to fetch signatures from GHCR and Sigstore's trust root (TUF) and transparency log (Rekor). An offline check of rendered manifests in CI has none of those.
- **What happens when the check itself can't run.** Kyverno can be down or slow, and Sigstore or GHCR can be unreachable. Admission then either lets the pod in unchecked (fail open) or refuses it (fail closed).

## Decision

- **One set of policies, in `gitops/policies/`, used by both layers.** Kyverno `ValidatingPolicy` objects for the manifest rules (`require-non-root`, `require-resources`, `restrict-image-registry`, `restrict-host-path-volumes`) and one `ImageValidatingPolicy` (`verify-image-signatures`). Argo CD applies them to the cluster like everything else (ADR-0002).
- **CI runs the manifest rules on every pull request** (`scripts/policy-check.sh`, checks workflow, job `policy`, pinned and checksum-verified tools):
  1. `kyverno test`: every manifest in `tests/policy/bad` fails its rule, every one in `tests/policy/good` passes.
  2. Every overlay under `services/` and `platform/` is rendered, and must set `namespace: sv-<env>`.
  3. `kubeconform` checks the rendered overlays and the test manifests.
  4. `kyverno apply` runs every `ValidatingPolicy` against every rendered overlay, changed or not, so a policy change that breaks an untouched manifest fails too.
- **The signature rule runs at admission only.** CI can't reach the registry and Sigstore from an offline check, and an image's signature is made by the build after the gitops change is written. Its proof is at admission and in `verify_sprint5.sh`, which dry-runs every running app image against the live policy.
- **Admission fails closed, for every policy.** All Kyverno webhooks use `failurePolicy: Fail`: the four `ValidatingPolicy` webhooks by Kyverno's default (10 s timeout), `verify-image-signatures` set explicitly (15 s timeout). For the signature rule, a verification error is also a refusal: if Sigstore or GHCR can't be reached, a new app pod is refused. Richard chose this on 2026-12-13 over failing open.
- **The way out is a pull request.** If an outage blocks something that must ship, a pull request sets the policy's `validationActions` back to `[Audit]` (and, for the signature rule, `failurePolicy` back to `Ignore`). No change by hand in the cluster.

## Consequences

- **A rule is only as strong as its weakest layer, and neither layer is trusted alone.** A manifest that slips past CI (a change pushed around the checks, or a rule CI doesn't run) is still refused at admission. A pod created without Git (`kubectl run`) meets the same rules.
- **An unsigned image never starts in dev or prod.** Tested on 2026-12-13: in throwaway namespaces a signed image was admitted, an unsigned one refused, and a signed one refused while TUF pointed at a host that doesn't exist. After the switch (gitops #137) an unsigned `sv-orders` pod built from dev Orders' own spec was refused in `sv-dev`, with the signature rule the only reason, and the same pod with the signed image was admitted.
- **A Sigstore, GHCR or Kyverno outage stops new app pods.** Deploys, rollbacks and pods rescheduled after a restart wait until the outage ends or the escape-hatch pull request merges. Pods already running aren't checked again. That cost was accepted: failing open would let any image in whenever the check is unavailable, which is the moment it can't be proved signed.
- **The refusal message can mislead during an outage.** It reads "not signed by the app repo's build workflow on main" even when the cause is an unreachable trust root. The cause is in the Kyverno admission controller's log in Loki (`{namespace="kyverno"} |= "image verification failed"`, then for example "tuf refresh failed").
- **Admission costs about 2 s per new image digest** for the signature check, and needs Kyverno to reach GHCR and Sigstore from the cluster.
- **Images must be signed before they run.** Prod's Orders and Notifications still point at builds from before signing, at 0 replicas: a promotion on a signed build has to come before they are scaled up.
- **The rules are scoped to the app.** They match `sv-dev` and `sv-prod` only. Platform namespaces (Argo CD, monitoring, Keycloak, the operators) are outside them, and data-store images in the app namespaces (CloudNativePG, RabbitMQ, Garage, Mailpit) are bound to their upstream images by label and image together rather than signed. The mirrored `ghcr.io/rclaye/stripe-cli` is the one unsigned image under our registry, excluded by name.
- **Not covered by CI's prod-gate:** a change under `policies/` doesn't need prod approval (gitops #118 covers rendered prod overlays only). A policy change goes through the normal pull request and the policy check.

## Alternatives considered

- **Fail open (`failurePolicy: Ignore`, verification errors allowed).** Keeps deploys moving during an outage, but an unverifiable image is admitted exactly when nobody can tell whether it is signed. Rejected.
- **Verify signatures in CI too**, by resolving each image tag to a digest and calling cosign in the policy job. It would catch an unsigned tag before merge, but it makes CI depend on the network and Sigstore, and still can't stop a pod created outside Git. Possible later as an extra check; admission stays the rule that counts.
- **OPA Gatekeeper or the API server's ValidatingAdmissionPolicy instead of Kyverno.** Neither verifies image signatures without another component, and Kyverno's CLI runs the same policy files offline in CI.
