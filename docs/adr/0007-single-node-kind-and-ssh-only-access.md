# ADR-0007: One Kind node, and SSH as the only way in until Tailscale

- **Status:** Accepted. The SSH part is temporary: it ends when Tailscale is installed (see "Ending the temporary part").
- **Date:** 2026-12-13 (decided 2026-10-29 in research R1 and R2; proven in Sprints 1–4; written up in Sprint 5, T101)
- **Amends:** ADR-0001, which planned one control plane and two workers.

## Context

ADR-0001 put the platform on Kind on the lab host and planned three nodes, so node failure could be practised. Two requirements made that plan wrong before Sprint 1 started:

- **The lab runs in sessions.** It is stopped between sessions and must come back with its data (FR-024): healthy within 10 minutes of `make up`, nothing lost (SC-008). `make down` and `make up` stop and start Kind's node containers. Kind's maintainers describe that as working for a single-node cluster and failing for a multi-node one, because Docker can give the nodes new IP addresses on restart ([kind#2715](https://github.com/kubernetes-sigs/kind/issues/2715)). The workarounds patch kubeadm's configuration by hand, which Principle II forbids.
- **The lab must be private.** Principle VI says the lab is reachable only over the private Tailscale network, with no router ports opened. Tailscale was deferred in Sprint 0 because its client misbehaved during setup (Sprint 0 retro). Ingress bound to every interface would have put the marketplace, Grafana, Argo CD and Keycloak on the whole home network.

## Decision

- **One Kind node,** `sorted-vintage-control-plane`, which is the control plane and also runs every workload (research R1). Dev and prod stay namespaces in it (ADR-0004).
- **Ingress binds to the lab host's loopback address.** Kind maps ports 80 and 443 with `listenAddress: 127.0.0.1` (`terraform/modules/kind-cluster`, variable `ingress_listen_address`). Nothing in the cluster answers on the local network (research R2).
- **SSH with keys is the only way in.** The workstation reaches `*.sortedvtg.lan` through an SSH local forward to the lab host (`ssh -N -L 8443:127.0.0.1:443 lab`) and `/etc/hosts` entries pointing those names at 127.0.0.1. TLS uses a mkcert wildcard certificate whose root is trusted on the workstation only. The Jenkins agent reaches the lab host over SSH with a restricted key; Jenkins itself listens on the workstation's loopback (ADR-0008).

## Consequences

- **Restarts work.** The Sprint 1 spike (T008) stopped and started a one-node cluster: the API server was back in 4 s, the pod in 5 s, its volume's data unchanged. With the whole platform, `make up` was healthy in 74 s with every order, listing, user and dashboard kept (T079, SC-008, target 10 minutes). A rebuild from an empty host reached a working purchase in 24 min 2 s (T098, SC-004).
- **No real fault isolation is lost.** Extra Kind nodes on one physical host share its kernel, disk and Docker VM. They would have shown pods moving between nodes, not survival of a host failure. One node also saves about 0.3 GB, which matters at 9.6 of 11.9 GiB in use (2026-12-13, 62 pods).
- **Node-failure scenarios can't run here.** Draining or losing a node, pod anti-affinity and topology spread are untestable. Prod's replicas run on the same node as each other, so they protect against a crashed container, not a lost node.
- **Nothing on the network can reach the lab,** so nothing on the network can attack it. The cost is that every session starts with an SSH tunnel, and a browser that isn't on the workstation (a phone) can't reach the lab at all.
- **The issuer carries the tunnel's port.** Keycloak's issuer is `https://auth.sortedvtg.lan:8443/...`, and the services check it. Changing how the lab is reached changes the issuer, and every overlay's `JWT_ISSUER` with it.

## Ending the temporary part

SSH-only access is a recorded deviation from Principle VI (plan.md, "Complexity Tracking"), not a replacement for it. It ends when:

1. Tailscale is installed on the lab host and the workstation, with the lab host's key expiry off (Sprint 0 retro follow-up);
2. `ingress_listen_address` becomes the lab host's Tailscale address, by a reviewed Terraform change;
3. `KC_HOSTNAME` and every overlay's `JWT_ISSUER` move to the new address in one gitops pull request;
4. the SSH tunnel is retired from the runbooks.

Until then, the lab host's SSH accepts keys only, and no router port is opened. If Tailscale is dropped for good, Principle VI is amended by a new ADR instead of this deviation staying open.

## Revisit when

- A Failure Lab scenario needs node failure. Re-test multi-node restart on the Kind version in use then; k3d, or k3s across machines, are the fallbacks.
- The lab must be reached from somewhere other than the workstation.

## Alternatives considered

| Option | Why not |
| --- | --- |
| Three Kind nodes, with a script that rewrites node addresses after each start | Hand repair of kubeadm state on every start: fragile, and against Principle II |
| Three Kind nodes, recreated every session | Loses volume-backed data unless every volume is an extra mount, and can't meet SC-008's 10 minutes |
| k3d (multi-node, restart-safe) | Replaces the tool ADR-0001 chose, for node isolation one host can't really give |
| Ingress on every interface | Puts the marketplace and every admin UI on the home network (Principle VI) |
| Wait for Tailscale before Sprint 1 | Blocked Sprint 1 on a client problem unrelated to the platform |
