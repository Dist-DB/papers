---
title: "DistDB Project and Service Offering Overview"
subtitle: "Benefits, Delivery Status, and Next Steps"
author: "DistDB"
date: "2026-08-07"
---

# DistDB At A Glance

- DistDB is a WAL-first distributed SQL platform with unified OLTP + derived OLAP architecture.
- DistDB Cloud extends this into a managed service model with separated control plane and runtime plane.
- Current posture: Beta Ready within declared scope for core platform, with cloud architecture and commercialization design documented and progressing toward MVP implementation depth.

# Why This Matters

- One durable mutation model (WAL) reduces dual-system complexity and replay ambiguity.
- Derived OLAP from committed OLTP state improves freshness without separate analytical durability pipelines.
- Affinity-scoped replication defines explicit trust boundaries for multi-node synchronization.
- Security layering (TLS, ACL/user controls, OTP-gated control-plane actions) supports managed-service trust requirements.

# Project Scope and Product Shape

- Core engine: SQL runtime, WAL durability/replay, replication scaffolding, security model, OLAP slice capability.
- Managed service: DistDB Cloud as gateway + clover runtime actuation, with DistDB-backed provisioning state.
- Web/control surface: `cloud.distdb.com` API families for auth, account, lifecycle, affinity, billing, and observability.
- Commercial packaging supports shared `n:1`, dedicated `1:1`, and affinity-backed multi-node offerings.

# Service Offering Benefits (Customer View)

- Flexible entry points:
  - Shared plans for developer/pilot adoption.
  - Dedicated plans for isolation and performance-sensitive workloads.
- Consistent governance model:
  - Deterministic lifecycle states and fail-closed routing behavior.
  - Explicit desired-state (API) vs observed-state (runtime) boundary.
- Security-first operations:
  - OTP login and step-up OTP verification for state-changing actions.
  - TLS trust model and route-level policy controls.
- Upgrade path:
  - Same platform identity can scale from pilot to enterprise topology.

# Service Offering Benefits (Business View)

- Commercial ladder aligns directly with topology capabilities.
- Monetization can span low-friction self-serve through premium dedicated environments.
- DistDB-backed provisioning enables product dogfooding and coherent operational model.
- Clear differentiation through unified OLTP/OLAP and explicit trust/replication boundaries.

# Current Delivery Status: Core Platform

| Area | Current Status | Evidence Signal |
| --- | --- | --- |
| Core architecture and crate boundaries | Implemented/integrated | `common`, `serverlib`, `server`, `peerlib` in active use |
| SQL execution on documented scope | Operational | Beta readiness statements and active regression loops |
| WAL durability/replay model | Operational | Commit-gated visibility and replay-centric recovery documented |
| Security baseline | Present | ACL/user paths and TLS posture documented |
| Replication foundation | Functional | Affinity boundary + phased synchronization model |
| OLAP capability | Present | Durable OLAP definitions + derived runtime hypercube model |

# Current Delivery Status: Cloud Service Platform

| Area | Current Status | Delivery Maturity |
| --- | --- | --- |
| Cloud architecture boundary (web/control vs runtime) | Defined | Documented and coherent |
| Control-plane API families | Defined | Route families and host gating documented |
| Instance lifecycle contract | Defined | State machine, transitions, and SLO targets documented |
| Security interaction model | Defined | OTP + commit verification model documented |
| Commercial packaging model | Defined | Topology-to-offering mapping documented |
| MVP implementation depth | In progress | Primary stated gap: DBO/plumbing + API and billing integration |

# Known Gaps and Risks

- SQL compatibility breadth remains partial beyond documented scope.
- Concurrency/isolation and partition behavior need broader adversarial evidence.
- Backup/PITR/rolling-upgrade automation depth remains an explicit hardening target.
- Cloud MVP still requires concrete API, schema, and billing workflow implementation.
- Enterprise launch readiness needs expanded observability, reporting, and operational tooling.

# Intended Next Steps (Based On Known Information)

1. Publish consistency/isolation contract and node-failure matrix.
2. Complete concurrent-writer and partition stress validation with reproducible outcomes.
3. Publish backup, PITR, and rolling-upgrade guarantees/playbooks.
4. Deliver observability baseline (metrics, tracing, diagnostics, dashboard views).
5. Implement control-plane DBO plumbing and lifecycle APIs in `distdb-web`.
6. Integrate billing/payment routes with entitlement updates and reconciliation.
7. Ship signed, versioned releases and complete RC soak/performance publication.

# Near-Term Execution Plan (Suggested Sequencing)

- Phase 1: Assurance publication and hardening evidence (consistency, failures, stress, runbooks).
- Phase 2: Cloud MVP implementation (control-plane APIs, lifecycle execution loop, dashboard baseline).
- Phase 3: Commercial readiness (billing integration, entitlement enforcement, release discipline).
- Phase 4: Enterprise depth (advanced automation, expanded audit/reporting, long-horizon assurance).

# Board/Stakeholder Message

- DistDB has moved beyond concept risk into beta-stage execution for the core platform.
- Managed-service architecture is commercially legible with documented service boundaries and packaging.
- The critical path now is implementation hardening and operational evidence accumulation toward launch confidence.

# Appendix: Source Basis

- `papers/platform-overview.md`
- `papers/current-status-slide.md`
- `papers/alpha-status-statement.md`
- `distdb-cloud/docs/architecture.md`
- `distdb-cloud/docs/control-plane-api.md`
- `distdb-cloud/docs/instance-lifecycle.md`
- `distdb-cloud/docs/commercial-model.md`
- `distdb-cloud/docs/commercialization-assessment.md`
- `distdb-cloud/docs/authentication-model.md`
- `distdb-cloud/docs/observability.md`
