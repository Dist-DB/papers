---
title: "DistDB Technical Architecture Overview"
subtitle: "Current Delivery Status and Next Engineering Steps"
author: "DistDB"
date: "2026-08-07"
---

# Purpose and Scope

- This deck summarizes current DistDB architecture across core engine and cloud-managed surfaces.
- It focuses on implemented foundations, defined contracts, known gaps, and next hardening/implementation milestones.
- Status framing: Beta Ready within declared scope for core platform.

# System Decomposition

- `common`: shared helpers and utility formats.
- `serverlib`: reusable SQL/runtime primitives, catalog models, WAL and security building blocks.
- `server`: orchestration layer for sessions, transactions, query dispatch, replication loops, lifecycle control.
- `peerlib`: discovery and protocol surfaces for distributed coordination.
- Client/operator surfaces: connectors, client libraries, console.

# Core Data Architecture

- Canonical truth: stream-oriented WAL mutation history.
- Visibility model: commit-gated grouped writes (`WriteBegin`, `WriteCommit`, `WriteAbort`).
- Recovery model: replay reconstructs durable state and runtime indices.
- Analytical model:
  - durable OLAP definitions in catalog/WAL,
  - transient OLAP runtime state rebuilt from committed rows.

# OLTP + OLAP Integration Pattern

- OLTP mutation path remains authoritative.
- OLAP views are SQL-visible but runtime materialization is derived/disposable.
- No second durability log for analytical state.
- Key consequence:
  - freshness aligns with commit visibility,
  - restart correctness depends on replaying canonical state.

# Replication and Multi-Node Model

- Discovery and trust are separated.
- Affinity membership defines allowed replication boundaries.
- Synchronization is phase-oriented (control-plane, schema/catalog, snapshot, WAL catch-up).
- Progress is stream-aware (per-stream cursors) rather than single global cursor.

# Security Architecture

- Transport policy supports explicit TLS posture with managed trust boundaries.
- Security state (ACL/credential changes) is WAL-durable and replayed deterministically.
- Runtime transport posture is documented as TLS-required in current platform framing.
- Design intent emphasizes deterministic fail-closed behavior on trust or policy mismatch.

# Cloud Service Architecture

- `distdb-web`:
  - serves `www.distdb.com` and `cloud.distdb.com`,
  - hosts control-plane API surface through `localhttp` routing model.
- `distdb-cloud` runtime plane:
  - gateway role for instance resolution, challenge, policy enforcement, and routing,
  - clover role for privileged lifecycle actuation and topology workflows.
- Contract:
  - APIs persist desired state,
  - clover executes and writes observed state,
  - gateway routes only from committed observed state.

# Control-Plane API and Lifecycle Contracts

- Namespaced API families are defined for auth, account, instances, affinity, billing, health/metrics, and audit.
- Host gating isolates control-plane APIs to `cloud.distdb.com`.
- Lifecycle model specifies states:
  - `Provisioning`, `Running`, `Suspended`, `Stopping`, `Deleted`.
- Transition rules require idempotence, optimistic concurrency, and fail-closed routing semantics.

# Delivery Status Matrix

| Domain | Status | Notes |
| --- | --- | --- |
| Core crate architecture | Implemented | Boundaries in active use |
| SQL execution (documented scope) | Operational | Beta framing with known compatibility bounds |
| WAL durability/replay | Operational | Canonical mutation history and replay model |
| Replication foundation | Functional | Affinity + phased synchronization contracts |
| Security baseline | Present | ACL/user/TLS paths and durable security mutations |
| OLAP slice behavior | Present | Durable definitions + transient runtime cubes |
| Cloud architecture boundary | Defined | control/web and runtime separation documented |
| Control-plane route families | Defined | API namespace and host-domain gating documented |
| Lifecycle and SLO targets | Defined | Contract documented; calibration required via telemetry |
| Cloud implementation depth | In progress | DBO integration, APIs, billing and dashboards pending |

# Known Technical Gaps

- SQL compatibility breadth remains partial beyond current scope.
- Broader adversarial evidence needed for concurrency/isolation and partition behavior.
- Operational automation depth required for backup, PITR, and rolling upgrades.
- Cloud control-plane persistence plumbing and lifecycle handlers require implementation completion.
- Billing and entitlement reconciliation flows require production-hardening.

# Intended Next Engineering Steps

1. Publish consistency/isolation contract and node-failure matrix.
2. Expand concurrent-writer and partition stress testing with reproducible artifacts.
3. Publish backup/PITR/rolling-upgrade guarantees and runbooks.
4. Implement control-plane DBO schema and API handlers in `distdb-web`.
5. Complete clover observed-state publication and gateway consumption path.
6. Deliver observability baseline and dashboards for customer/operator/engineering views.
7. Ship signed, versioned releases and complete RC soak with reproducible performance publication.

# Suggested Engineering Sequence

- Stage A: correctness and assurance publication.
- Stage B: cloud control-plane and lifecycle implementation depth.
- Stage C: operations and observability hardening.
- Stage D: release discipline, migration guarantees, and long-horizon evidence.

# Closing Technical Position

- DistDB demonstrates coherent architecture in durability, replication boundary, security layering, and OLTP/OLAP integration.
- Primary remaining risk is implementation and operational depth, not absence of architectural model.
- The roadmap is concrete and testable through published guarantees and reproducible operational evidence.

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
