---
title: "DistDB Investor Overview"
subtitle: "Service Offering, Delivery Status, and Value Creation Path"
author: "DistDB"
date: "2026-08-07"
---

# DistDB: Investment Snapshot

- DistDB is a WAL-first distributed SQL platform with unified OLTP + derived OLAP behavior.
- Core platform status: Beta Ready within declared scope.
- DistDB Cloud extends the engine into a managed-service business model.

# Investment Thesis

- Technical coherence is the lead signal:
  - One canonical durability model.
  - Replay-centric recovery discipline.
  - Explicit trust and replication boundaries.
- Commercial leverage is the second signal:
  - One platform supports shared, dedicated, and affinity-backed premium offerings.

# What Is Already De-risked

- Core engine surfaces are implemented and integrated.
- WAL durability/replay is operational.
- Security baseline exists (ACL/user controls and TLS posture).
- Affinity and replication foundation is functional.
- OLAP capability exists as durable definitions + derived runtime state.

# Service Offering Shape

- Shared `n:1` managed instances:
  - lower-cost entry, developer and pilot plans.
- Dedicated `1:1` managed instances:
  - premium isolation and performance tiers.
- Affinity-backed multi-node managed deployments:
  - higher-value enterprise and availability-sensitive workloads.

# Why Customers Buy

- Faster adoption path from pilot to production topology.
- Deterministic lifecycle and routing behavior.
- Security-oriented control plane with OTP and fail-closed principles.
- Unified data model that avoids dual-system operational drag.

# Why The Business Wins

- Clear commercialization ladder from low-friction to premium plans.
- Ability to monetize both managed convenience and dedicated capability.
- DistDB-backed provisioning dogfoods the core product in a revenue path.
- Product differentiation is architecture-based, not only packaging-based.

# Current Delivery Status

| Stream | Status | Signal |
| --- | --- | --- |
| Core platform | Beta Ready (declared scope) | Integrated multi-crate runtime, durability, replication, security, OLAP |
| Cloud architecture | Defined | Control plane, runtime plane, lifecycle, and API boundaries documented |
| Commercial model | Defined | Topology-to-offering mapping and commercialization assessment documented |
| MVP implementation depth | In progress | DBO/API plumbing, billing integration, dashboard implementation pending |

# Remaining Execution Risk (Near Term)

- SQL compatibility breadth expansion beyond current scope.
- Broader adversarial validation for consistency and partition behavior.
- Deeper automation for backup, PITR, and rolling upgrades.
- Cloud MVP implementation depth and billing/reconciliation integration.

# Next 2-3 Milestone Gates

1. Publish consistency/isolation contract and node-failure matrix.
2. Complete concurrent-writer and partition stress evidence.
3. Implement control-plane lifecycle APIs + DistDB DBO plumbing.
4. Ship observability baseline and initial operational dashboard.
5. Deliver signed release discipline and RC soak evidence.

# 12-Month Value-Creation Direction

- Move from beta confidence gates to launch-ready operational posture.
- Convert architecture definition into managed-service MVP and first production cohorts.
- Scale packaging from shared plans to dedicated and affinity-backed enterprise tiers.
- Accumulate external assurance and reproducible performance evidence.

# Board Message

- DistDB is past concept risk and into execution risk.
- The architecture supports a credible managed-service business.
- The focus now is proving operational depth, repeatability, and commercial conversion.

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
