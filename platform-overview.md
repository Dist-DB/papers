---
title: "DistDB Platform Overview: Unified OLTP/OLAP Design, Replication, Security, and Forward Direction"
author:
  - "Samuel Colak"
date: "2026-07-17"
keywords:
  - DistDB
  - OLTP
  - OLAP
  - Replication
  - Security
  - Distributed Systems
geometry: margin=1in
fontsize: 11pt
colorlinks: true
linkcolor: blue
urlcolor: blue
---

# DistDB Platform Overview: Unified OLTP/OLAP Design, Replication, Security, and Forward Direction

DistDB (https://www.distdb.com)  
Samuel Colak (sam@distdb.com)

## Change Table

| Date | Version | Scope | Summary |
| --- | --- | --- | --- |
| 2026-08-01 | v0.3-beta-consistency-pass | Maturity wording and references | Removed remaining alpha-stage phrasing, aligned maturity language with beta-stage hardening, and added index-structure design reference. |
| 2026-07-19 | v0.2-beta-ready | Positioning and maturity language | Updated maturity positioning language from alpha-oriented framing to beta-ready-within-declared-scope framing while preserving technical architecture content. |

## Abstract

This paper presents a platform-level research overview of DistDB as currently implemented across `serverlib`, `server`, and `peerlib`. DistDB is designed as a WAL-first distributed SQL system that combines transactional mutation handling, catalog-centric schema durability, affinity-scoped multi-node replication, and memory-resident analytical views derived from committed row state. Rather than splitting operational and analytical concerns into separate persistence engines, DistDB treats OLAP state as a derived runtime structure and keeps durability anchored to one canonical mutation history. To avoid product-centric framing, the paper evaluates DistDB against established enterprise database offering patterns using explicit criteria: OLTP/OLAP integration, replication semantics, multi-server operating model, security posture, and usability characteristics. It concludes with trade-offs and forward platform directions.

## 1. Introduction

Most modern data platforms force teams to choose among competing priorities:

1. strict transactional correctness versus analytical flexibility,
2. centralized single-server simplicity versus distributed replication,
3. operational usability versus security hardening,
4. broad SQL compatibility versus implementation clarity.

DistDB approaches this tension by prioritizing architectural coherence over feature accumulation. The system is currently Beta Ready within declared scope, and its design center is clear:

1. one durable mutation model centered on WAL,
2. explicit separation between reusable behavior (`serverlib`) and runtime orchestration (`server`),
3. affinity-scoped replication rather than implicit trust-by-discovery,
4. OLAP as a first-class SQL surface with derived, rebuildable runtime state.

The goal of this paper is not to claim final-form completeness. It is to document what DistDB does today, why these choices are coherent, how they compare with familiar enterprise design families, and where the platform can move next while preserving architectural consistency.

This framing is intentionally comparative rather than promotional: DistDB is treated as one design point in a broader enterprise systems landscape.

## 2. Comparative Method and Evaluation Criteria

To keep comparison rigorous, this paper evaluates systems by implementation-relevant concerns rather than marketing categories.

1. OLTP/OLAP relationship: whether analytics is externalized to a separate store, tightly integrated, or derived from transactional state.
2. Replication semantics: ordering model, convergence guarantees, and failure/recovery behavior.
3. Multi-server operations: cluster boundary, membership/trust model, and synchronization workflow.
4. Security model: transport policy, identity/bootstrap flow, authorization durability, and at-rest protections.
5. Usability and operations: predictability of failure modes, observability of state, and operator control surfaces.

The objective is not to rank products universally. It is to explain where DistDB's current architecture is strong, where it is intentionally conservative, and where it differs materially from common enterprise patterns.

## 3. Platform Organization and Design Intent

DistDB is organized into coordinated crate surfaces:

1. `common`: low-level shared helpers and utility formats,
2. `serverlib`: reusable database behavior, schema/catalog models, SQL planning/execution primitives, WAL and security building blocks,
3. `server`: runtime orchestration for sessions, query dispatch, transactions, replication loops, and lifecycle control,
4. `peerlib`: peer discovery/protocol and wire-level distributed coordination types,
5. client-facing and operator-facing surfaces (`connector`, `clientlib`, `console`).

This split is not cosmetic. It encodes an ownership boundary: reusable SQL and domain behavior belongs in `serverlib`, while node coordination and lifecycle concerns belong in `server`. That boundary improves testability and reduces semantic drift between core behavior and runtime integration.

## 4. WAL-First System Model

### 4.1 Canonical durable history

DistDB treats WAL streams as canonical durable mutation history for data, catalog, and selected security state. Streams are entity-scoped rather than globally linear, and transaction records carry stream-local identifiers, optional write-group markers, and typed mutation intent.

### 4.2 Commit-gated visibility

Grouped mutation visibility is governed by explicit markers (`WriteBegin`, `WriteCommit`, `WriteAbort`). This allows DistDB to append mutation intent while preserving commit-gated read correctness:

1. grouped writes remain invisible until commit,
2. aborted grouped writes are excluded from live reconstruction,
3. replay and runtime visibility share one contract.

This mechanism should be interpreted precisely: WAL ordering and write-group gating provide durable mutation ordering and visibility control, but concurrent-writer correctness also depends on isolation checks, conflict detection, and lock/state coordination in the execution path.

### 4.3 Replay as a platform primitive

Startup and import paths reconstruct platform state by replaying durable history and rebuilding runtime structures. This replay-centric model is reused for ordinary recovery and for replicated convergence, reducing the number of independent correctness models operators must trust.

## 5. Unified OLTP and OLAP Approach

### 5.1 OLTP authority and analytical derivation

DistDB keeps OLTP mutation flow authoritative. OLAP views are defined as schema entities (`CREATE OLAPVIEW`) and queried through analytical inspection commands (`SHOW SLICES`), but analytical runtime state is derived from committed live rows and is intentionally disposable.

### 5.2 Durable definitions, transient hypercubes

The design separates:

1. durable analytical intent (catalog + WAL-backed SQL definition),
2. transient analytical runtime state (`Hypercube`, `HypercubeCache`) rebuilt from current committed rows.

This removes the need for a second persistent OLAP log and avoids dual-write complexity between transactional and analytical layers.

### 5.3 OLTP/OLAP implications

This alignment yields practical outcomes:

1. analytical freshness aligns with commit visibility rather than external batch windows,
2. restart correctness depends on replaying canonical truth, not reviving stale cube files,
3. replication transfers canonical schema/data intent while each node rebuilds local derived analytical state.

The current trade-off is also explicit: some analytical acceleration remains first-pass and on-demand, with richer materialization policies still evolving.

## 6. Multi-Server and Replication Model

### 6.1 Affinity as trust and replication boundary

DistDB separates peer discovery from replication trust. Swarm visibility helps find peers, while affinity membership defines who may exchange replicated state. This is a key multi-server safety decision.

### 6.2 Phase-oriented synchronization

The replication path uses explicit processor states and synchronization phases, including control-plane, schema-catalog, snapshot, and WAL catch-up steps. Even where phases are conservative in the current beta-stage implementation, the phased contract clarifies ordering requirements and operational failure handling.

### 6.3 Stream-aware incremental catch-up

Because WAL progress is stream-local, catch-up uses per-stream cursors instead of one global cursor. This avoids correctness gaps where fast streams could mask lagging streams.

### 6.4 Design consequence

DistDB's multi-server model favors deterministic convergence through schema replay and WAL import over opaque state shipping. This keeps correctness rooted in canonical durable state while allowing each node to rebuild derived runtime structures locally.

## 7. Security Architecture in Platform Context

### 7.1 Layered security scope

Current security design spans:

1. transport hardening (TLS modes `off|optional|required`),
2. practical trust bootstrap (CA distribution and enrollment flows),
3. SQL authorization and ACL/credential durability,
4. optional database-scoped at-rest row payload encryption.

### 7.2 Durable security state

Security mutations are WAL-persisted as `SecurityChange` records. Replay reconstructs ACL and credential state with deterministic precedence. This is architecturally important because security durability follows the same restart and convergence discipline as core database state.

### 7.3 Current security surface

DistDB presents a positive but candid posture:

1. transport and bootstrap paths are integrated and explicit,
2. authorization is typed and enforced with request/object scope,
3. administrative mutation paths remain intentionally conservative,
4. optional compatibility modes still permit plaintext fallback when configured.

The platform therefore has a coherent security foundation while retaining clear hardening opportunities for future iterations.

## 8. Usability and Operational Posture

DistDB's usability philosophy is visible in several implementation decisions:

1. explicit state machines (for replication and object lifecycle) instead of implicit background behavior,
2. SQL-first administrative surfaces (`CREATE USER`, `GRANT`, `REVOKE`) rather than hidden side channels,
3. deterministic failure and rejection paths for unsupported/partial features,
4. documentation that distinguishes current behavior from planned expansion.

This posture improves operator predictability, especially during beta-stage hardening, because users can reason about the system's accepted and rejected paths without relying on undocumented fallback behavior.

## 9. Comparative Analysis Across Enterprise Offerings

DistDB does not map exactly onto one legacy category. It combines elements from several families while making distinct trade-offs.

### 9.1 Representative enterprise offering patterns

In enterprise practice, the most common patterns can be grouped as follows:

1. OLTP-first relational systems with replica topologies (for example, MySQL/PostgreSQL primary-replica deployments).
2. Distributed SQL systems with strongly coordinated replication/control planes (for example, globally distributed relational offerings).
3. Warehouse/lakehouse analytics stacks with ingestion and transformation boundaries between operational and analytical stores.
4. OLAP-specialized columnar or cube-oriented platforms optimized primarily for analytical throughput.

DistDB should be read relative to these families, not as a direct one-to-one replacement claim for every workload profile.

### 9.1.1 Comparative matrix (criteria x offering family)

| Evaluation criterion | OLTP-first relational replicas | Coordinated distributed SQL | Warehouse/lakehouse stack | OLAP-specialized engines | DistDB (current posture) |
| --- | --- | --- | --- | --- | --- |
| OLTP and OLAP relationship | OLTP primary; analytics often externalized | Usually OLTP-centric with analytical extensions varying by vendor | Explicit separation between operational and analytical tiers | Analytics-first design; OLTP often secondary or external | Unified model: OLTP is canonical; OLAP views are durable definitions with derived runtime state |
| Replication semantics | Primary-replica patterns; failover and lag managed operationally | Strong coordination and consistency protocols with higher control-plane complexity | Data movement via ingestion, batch/stream pipelines, and refresh contracts | Replication varies; often focused on analytical dataset distribution | Affinity-scoped sync with phase model and per-stream WAL catch-up |
| Multi-server trust and scope | Cluster boundary usually deployment-defined | Cluster membership tightly managed by system control plane | Platform/service boundary managed outside transactional engine | Often workload/domain scoped rather than full transactional cluster semantics | Discovery separated from trust; affinity defines who may replicate state |
| Security layering | Mature transport/auth patterns, typically operationally integrated | Strong transport and identity controls, often with centralized policy tooling | Security often split across ingest, storage, query, and governance layers | Strong analytical access controls; transactional auth model may be separate | Layered transport/bootstrap/authorization with WAL-durable ACL and credential state |
| Usability and operability | Broad ecosystem maturity; operational playbooks are well established | Strong automation with non-trivial operational abstraction cost | Powerful analytics operations with significant pipeline/governance overhead | High analytical ergonomics for target use cases | Explicit state machines, deterministic failure surfaces, and documented compatibility boundaries |
| Primary trade-off profile | Simplicity and familiarity versus scale/consistency boundaries | Consistency and global semantics versus operational and architectural complexity | Analytical scale and flexibility versus freshness and dual-system complexity | Peak analytics specialization versus unified transactional-analytical behavior | Coherent unified durability/derivation model versus beta-stage breadth and optimization depth |

### 9.1.2 Findings from the matrix

The matrix suggests five cross-cutting observations relevant to enterprise evaluation.

1. System families optimize different centers of gravity: transactional continuity, globally coordinated consistency, analytical throughput, or unified derivation coherence.
2. DistDB's strongest current position is architectural coherence across durability, replay, OLTP visibility, and derived OLAP behavior, rather than maximal specialization in a single axis.
3. Enterprise incumbents typically lead in operational depth and ecosystem maturity, while DistDB currently emphasizes explicit state models and deterministic behavior boundaries.
4. DistDB's affinity-scoped trust boundary and per-stream replication semantics are structurally differentiated from both simple replica topologies and globally linear coordination approaches.
5. The principal comparative risk for DistDB is not conceptual inconsistency but maturity depth: optimization breadth, automation scope, and long-horizon operational tooling are still expanding.

These observations frame the detailed comparisons in the next subsections and explain why DistDB should be interpreted as a coherent but still-evolving enterprise architecture.

### 9.2 Versus single-primary OLTP engines with read replicas

Compared with classic single-primary plus replica designs, DistDB's affinity model and stream-aware replay emphasize distributed convergence semantics more directly. The benefit is clearer multi-node recovery and sync intent. The trade-off is higher architectural surface area in control-plane and phase coordination.

### 9.3 Versus distributed SQL systems focused on globally linear replication

Some distributed SQL platforms optimize around global ordering abstractions. DistDB instead keeps stream-local WAL identity and per-stream catch-up progress. The benefit is natural alignment with entity-scoped history and import idempotency. The trade-off is increased need for robust stream progress tracking and careful synchronization planning.

### 9.4 Versus warehouse/lakehouse analytical stacks

Warehouse-oriented systems typically treat analytics as a separate storage and processing tier with ingestion and refresh boundaries. DistDB's OLAP view strategy keeps analytical definitions inside database schema intent and derives cubes from committed operational rows. The benefit is reduced split-brain between OLTP truth and analytical visibility. The trade-off is that deep warehouse-style optimization breadth is not the immediate design target.

### 9.5 Versus OLAP-native cube or columnar engines

OLAP-native products often prioritize highly specialized analytical execution and storage formats. DistDB currently prioritizes unified durability and live-derivation correctness over a separate persisted analytical engine. The benefit is architectural coherence and lower dual-persistence complexity. The trade-off is that peak analytical specialization depends on future runtime optimization and cache policy maturity.

### 9.6 OLAP industry leaders and affordability lens

In current enterprise practice, OLAP leadership is often associated with cloud warehouse and analytics platforms such as Snowflake, Google BigQuery, Amazon Redshift, Databricks SQL, and high-performance analytical engines such as ClickHouse-based offerings. These systems are mature, operationally rich, and widely adopted for large-scale analytical workloads.

From a research standpoint, affordability should be evaluated across total cost of ownership dimensions, not only license price.

1. Compute and storage pricing model: on-demand elasticity is powerful but can become expensive under continuous high-throughput workloads.
2. Data movement and duplication cost: separate OLTP/OLAP stacks can increase ETL, synchronization, and governance overhead.
3. Operational burden distribution: managed services reduce platform operations labor; self-managed open source reduces vendor charges but increases internal engineering responsibility.
4. Vendor lock-in and egress friction: platform-specific optimizations may improve performance but can increase migration and interoperability costs.

At enterprise scale, data volume becomes a first-order economic variable. As data gravity increases, the practical probability of switching vendors often declines because transfer, revalidation, downtime risk, and contract transition costs increase non-linearly with dataset size and system coupling.

This makes model standardization strategically important. A standardized platform model helps preserve portability of operational and analytical semantics, enabling in-house management and high availability planning without hard dependency on closed-source platform internals.

An open-source-oriented approach, including DistDB's current architecture direction, is often most cost-effective when organizations value:

1. architectural control and portability over proprietary service dependencies,
2. reduction of dual-system data pipelines by keeping OLTP and OLAP closer in one durability model,
3. predictable infrastructure budgeting over variable consumption billing,
4. the ability to tune platform behavior directly for workload-specific constraints.

The trade-off is clear: affordability via open-source control typically exchanges managed-service convenience for internal ownership of operations, reliability engineering, and performance optimization. Therefore, DistDB's economic argument should be read as a control-plus-coherence model rather than as a universal lowest-cost claim.

### 9.7 Quadrant-style positioning proxy (research use)

It is feasible to construct a quadrant-style comparative view from the criteria in this paper. However, this should be treated as an independent research artifact, not as an official Gartner Magic Quadrant assessment.

For analytical relevance in this context, the two axes can be defined as:

1. Horizontal axis: architectural coherence and portability (left = fragmented or tightly coupled ecosystems, right = coherent and portable design).
2. Vertical axis: enterprise execution maturity (bottom = emerging operational maturity, top = highly mature operational depth and ecosystem support).

Using those axes, current offering families can be interpreted as follows:

1. Upper-left tendency: mature managed analytical ecosystems with strong execution depth but higher proprietary coupling.
2. Upper-center to upper-right tendency: mature platforms that combine strong operations with varying degrees of openness/portability.
3. Lower-right tendency: open, coherent, and portable emerging platforms with strong architectural direction but earlier-stage execution maturity.

Under this paper's evidence base, DistDB is best placed in the lower-right trajectory region: high architectural coherence and portability direction, with execution maturity still developing relative to long-established enterprise leaders.

This placement should be interpreted as directional and revisable as platform maturity, benchmark evidence, and production-scale operational data expand.

### 9.7.1 Visual quadrant map

```mermaid
quadrantChart
  title Enterprise Database Positioning Proxy (Research View)
  x-axis Fragmented / Coupled --> Coherent / Portable
  y-axis Emerging Execution Maturity --> High Execution Maturity
  quadrant-1 Mature but More Coupled
  quadrant-2 Mature and More Portable
  quadrant-3 Emerging and More Coupled
  quadrant-4 Emerging but Coherent
  "Managed analytical ecosystems": [0.30, 0.86]
  "Coordinated distributed SQL": [0.66, 0.84]
  "Warehouse / lakehouse stacks": [0.46, 0.79]
  "OLAP-specialized engines": [0.60, 0.72]
  "DistDB (current trajectory)": [0.82, 0.38]
```

Coordinates are illustrative and derived from the qualitative criteria used in this paper; they are intended for comparative interpretation, not as absolute rankings.

### 9.7.2 Criteria score profile (radar-style proxy)

```mermaid
xychart-beta
  title "Comparative Criteria Profile (0-10)"
  x-axis ["OLTP/OLAP Integration","Replication Semantics","Multi-server Model","Security Layering","Usability/Operations","Portability/Openness"]
  y-axis "Score" 0 --> 10
  line [8.5, 7.5, 7.0, 7.0, 6.0, 8.5]
```

Scoring reflects the current DistDB trajectory based on the criteria in Section 2 and is intended for directional comparison; it is not a benchmark-derived or vendor-certified rating.

### 9.7.3 Scoring rubric (0-10)

The following rubric defines how each criterion score should be assigned for repeatable updates.

1. `0-3`: minimal capability, highly experimental, or largely externalized to other systems.
2. `4-5`: partial capability with clear gaps in correctness, coverage, or operations.
3. `6-7`: solid first-pass capability with known maturity limits.
4. `8-9`: strong capability with broad operational confidence and ecosystem readiness.
5. `10`: category-leading maturity with strong portability, operational depth, and evidence at scale.

Use the anchor table below when assigning criterion-specific values.

| Criterion | Score 4 anchor | Score 6 anchor | Score 8 anchor | Score 10 anchor |
| --- | --- | --- | --- | --- |
| OLTP/OLAP integration | OLAP mostly externalized; weak semantic alignment | OLAP integrated for core use cases; some manual refresh/rebuild boundaries | Strong unified semantics with durable definitions and predictable freshness behavior | Near-seamless transactional-analytical model with mature optimization at scale |
| Replication semantics | Basic replication flow with notable correctness/visibility caveats | Reliable first-pass convergence model with bounded edge-case complexity | Mature convergence semantics with strong recovery and observability tooling | Proven, large-scale, low-drift replication with deep operational automation |
| Multi-server model | Membership/trust model exists but with limited operational sophistication | Clear cluster boundary and synchronization phases with known maturity limits | Robust multi-server operation with strong failure handling and lifecycle tooling | Highly mature multi-region orchestration and autonomous recovery capabilities |
| Security layering | Core controls present but incomplete transport/authorization integration | Layered controls implemented with conservative policy boundaries | Strong transport, authorization durability, and operational security controls | Comprehensive, deeply integrated security posture with advanced governance at scale |
| Usability/operations | Core workflows available but operator friction is high | Predictable workflows and deterministic errors; observability still developing | Strong operator UX, diagnostics, and runbook maturity | Best-in-class operational simplicity, automation, and support ecosystem |
| Portability/openness | Significant dependence on proprietary/runtime-specific constraints | Moderate portability with some ecosystem coupling | Strong portability and open operational control surfaces | High portability with low migration friction and broad ecosystem interoperability |

Scoring process guidance:

1. assign a provisional score per criterion using the nearest anchor,
2. adjust by +/-1 only when supported by explicit implementation evidence,
3. document any score changes with the release date and rationale,
4. avoid cross-vendor normalization claims unless benchmark methodology is published.

## 10. Comparative Position Summary

### 10.1 Where DistDB is currently differentiated

Under the criteria above, DistDB's current platform demonstrates clear differentiation in:

1. coherent WAL-first durability and replay model,
2. explicit OLTP/OLAP integration with durable analytical intent,
3. affinity-scoped replication trust and phase-oriented synchronization,
4. stream-aware WAL catch-up semantics,
5. layered security with durable authorization state,
6. modular architecture with clear crate ownership boundaries.

### 10.2 Current constraints in enterprise comparison context

Within the current beta-ready declared scope, DistDB also presents bounded constraints when compared with mature enterprise offerings:

1. some replication phases are architecturally established but intentionally conservative in transfer depth,
2. analytical acceleration strategy is correct-by-derivation first, optimization breadth second,
3. compatibility modes remain available for staged deployments,
4. SQL coverage is substantial but explicitly not full dialect parity,
5. consistency/isolation guarantees and concurrent-writer behavior need broader publication and stress validation (including partition and contention scenarios).

These are not contradictions; they are explicit sequencing decisions in how platform maturity is being built.

## 11. Forward Direction

A coherent forward path for DistDB should preserve existing architectural strengths while expanding operational depth.

### 11.1 OLTP/OLAP evolution

1. enrich hypercube lifecycle policies (lazy/eager/incremental refresh controls),
2. expand analytical function and slice semantics while preserving commit-aligned correctness,
3. improve multi-dimensional optimization for high-cardinality workloads.

### 11.2 Replication evolution

1. deepen data-snapshot transfer mechanics for large bootstrap scenarios,
2. augment periodic catch-up with adaptive event or hint-driven synchronization,
3. expose richer per-stream convergence visibility for operators,
4. publish and continuously execute a failure/partition and concurrent-writer validation matrix.

### 11.3 Security evolution

1. continue tightening transport toward hardened TLS-only operational defaults,
2. broaden delegated authorization semantics beyond conservative admin gates,
3. expand key-management and encryption lifecycle capabilities.

### 11.4 Usability evolution

1. increase observability of phase progression, replay status, and analytical cache health,
2. continue explicit compatibility documentation and deterministic error behavior,
3. maintain architecture boundaries that keep reusable logic testable and predictable.

## 12. Conclusion

DistDB's platform direction is defined by one central principle: durable truth should be singular, replayable, and shared across operational and distributed concerns. Around that principle, the platform integrates OLTP mutation correctness, OLAP derivation, affinity-scoped replication, and layered security in a way that is technically coherent and operationally transparent.

The current design surface remains intentionally bounded, as appropriate for beta-stage hardening. In comparative enterprise terms, DistDB is best interpreted as a unified architecture with strong durability/derivation coherence and explicit replication/security boundaries, while still expanding depth in optimization breadth, delegated controls, and large-scale operational automation.

This position is meaningful because it is justified by implementation behavior rather than branding claims.

## References (Code and Documentation Anchors)

1. Platform and architectural overview: `docs/readme.md`.
2. OLAP model and syntax: `docs/olap.md`.
3. Replication model and affinity boundary: `docs/replication.md`.
4. Security model and runtime controls: `docs/security.md`.
5. WAL architecture and trade-offs: `papers/wal-architecture.md`.
6. Affinity replication deep dive: `papers/affinity.md`.
7. OLAP integration deep dive: `papers/olap-improvements.md`.
8. Security architecture deep dive: `papers/security-architecture.md`.
9. Affinity processor states and sync phases: `serverlib/src/engine/affinity/state.rs`, `serverlib/src/engine/affinity/processor.rs`.
10. Replication synchronization loop and transactions-since path: `server/src/core/control/replication_sync.rs`, `server/src/core/control/connector_handler.rs`.
11. OLAP entities and runtime hypercube/cache model: `serverlib/src/engine/database/olap_view.rs`, `serverlib/src/engine/olap/hypercube.rs`, `serverlib/src/engine/olap/cache.rs`, `server/src/core/mappings/query/core/ddl_ops.rs`.
12. WAL transaction kinds and write-group handling: `serverlib/src/engine/database/transaction/kind.rs`, `server/src/core/mappings/query/core/wal_ops.rs`.
13. Security mutation and replay anchors: `server/src/core/app/control/core.rs`, `server/src/core/app/control/wal.rs`, `server/src/core/app/lifecycle.rs`, `serverlib/src/engine/security.rs`.
14. SQL compatibility boundary posture: `docs/sql-compliance.md`.
15. Index structure selection guidance: `docs/indexor-vs-hashmap.md`.
16. Indexor design and map-comparison deep dive: `papers/indexor-improvements.md`.
