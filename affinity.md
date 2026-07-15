---
title: "Affinity and Replication in DistDB"
author:
  - "Samuel Colak"
date: "2026-07-15"
keywords:
  - DistDB
  - Affinity
  - Replication
  - WAL
  - Distributed Systems
geometry: margin=1in
fontsize: 11pt
colorlinks: true
linkcolor: blue
urlcolor: blue
---

# Affinity and Replication in DistDB

DistDB (https://www.distdb.com)  
Samuel Colak (sam@distdb.com)

## Abstract

This paper presents the implemented affinity and replication architecture in DistDB, with emphasis on control-plane membership, schema convergence, WAL catch-up, checkpointed recovery, and the boundary between durable replicated state and local derived runtime state. DistDB models distributed synchronization around an affinity document that captures cluster membership, database schema summaries, and replication security metadata. The execution path combines join-time document exchange, phase-based synchronization, schema-definition replay, and stream-aware WAL catch-up using per-stream cursors. The resulting design favors deterministic reconstruction of database state from catalog definitions and WAL history rather than attempting to replicate every form of derived runtime state. The paper examines the implemented control plane, the current live synchronization loop, the recovery and checkpoint mechanisms, and the present limitations, including the intentionally conservative first-pass data snapshot phase.

## 1. Introduction

Replication in DistDB is not modeled as a single monolithic log-following mechanism. Instead, the system addresses several related but distinct problems:

1. identify the peer group that belongs to the same logical affinity,
2. determine which databases and schema generations exist across that group,
3. apply schema intent safely on receiving nodes,
4. converge data through WAL import without losing stream-local ordering,
5. resume synchronization after interruption without treating replicated state as opaque.

The architecture therefore separates a control plane from the data plane. The control plane establishes affinity identity, member discovery, and schema summaries. The data plane applies schema definitions and WAL frames so local catalogs and local streams converge on the same committed state. This split makes replication composable with the rest of the platform architecture, especially the replay-centric WAL model already used for local recovery.

## 2. System Model

### 2.1 Affinity identity

Affinity startup is configured from an `affinity=<id>:<password>` input. The runtime derives a stable affinity key from the supplied id and password. This creates a lightweight shared identity for members that are expected to synchronize under the same replication domain.

The implementation does not treat affinity as a generic mesh broadcast channel. It treats it as a named synchronization domain with explicit membership and database summaries.

### 2.2 Affinity document

The central control-plane artifact is the `AffinityDocument`. It contains:

1. the affinity identifier,
2. a revision number,
3. member descriptors with node ids, addresses, and observed status,
4. database schema summaries,
5. replication security metadata.

This document is durable at the node level through `AffinityStorage`, which persists both the document and phase checkpoints to disk. The document is therefore not merely an in-memory gossip structure; it is a recoverable control-plane checkpoint.

### 2.3 Database schema summary model

Each database included in the affinity is summarized by:

1. the database identifier,
2. a display name,
3. a schema identifier,
4. an optional schema hash.

These summaries are built from the local catalog set and used to determine what schema catalog work must occur before row-level WAL convergence can be trusted.

## 3. Control Plane Architecture

### 3.1 Join and document formation

At startup or refresh time, the server constructs an affinity document snapshot from:

1. the configured affinity identity,
2. the local node descriptor,
3. discovered peers,
4. local database schema summaries.

Peer membership is normalized into `AffinityMember` records. The local node is marked online, while discovered peers may initially remain at an unknown status until synchronization establishes stronger evidence of liveness and compatibility.

### 3.2 Processor state machine

Synchronization is driven through `AffinityProcessor`, whose states include:

1. `Unconfigured`,
2. `JoinRequested`,
3. `Syncing(<phase>)`,
4. `Ready`,
5. `Degraded(<reason>)`.

This distinction is important because DistDB does not treat replication as a background side effect with no visible state. The processor owns the currently applied document, tracks checkpoints, builds synchronization plans, and moves explicitly between phases.

### 3.3 Sync plan construction

Given a valid affinity document, the processor builds a phase plan consisting of:

1. one control-plane step,
2. one schema-catalog step per database,
3. one data-snapshot step per database,
4. one WAL-catchup step per database.

Databases are ordered by descending schema identifier when the plan is built. This gives the synchronization loop a deterministic per-database traversal order.

## 4. Replication Phases

### 4.1 Control-plane phase

The control-plane phase validates that the processor has a usable affinity document. In the current implementation, most join negotiation has already occurred before this phase is marked complete. The phase therefore functions as a state-validation barrier before schema and data work proceed.

### 4.2 Schema-catalog phase

Schema synchronization is handled by remote schema catalog requests followed by local schema-definition application. For each database, the receiving node:

1. requests schema definitions from a peer,
2. ensures a local affinity catalog exists,
3. transitions that catalog into a lock state,
4. applies schema definitions through the normal request handling path,
5. persists the catalog,
6. returns the catalog to ready state.

This is a significant design decision. Schema replication does not bypass the normal DDL execution path with a private serializer. Instead, schema definitions are replayed through the same query-handling machinery that owns ordinary SQL-defined object creation. That keeps replicated schema intent aligned with local semantics.

### 4.3 Data-snapshot phase

The architecture reserves a distinct data-snapshot phase between schema convergence and WAL catch-up. Its intended contract is clear:

1. acquire a consistent database snapshot from peers,
2. apply the initial row set locally,
3. establish a stable base before tailing WAL.

However, the current implementation is intentionally conservative. The `ReplicationPhaseExecutor` marks the phase structurally, but the full multi-node snapshot transfer path remains a follow-up area rather than a complete first-class data mover.

This distinction is important for research accuracy: the phase exists architecturally and in the processor plan, but the present steady-state replication value is driven primarily by schema synchronization and WAL catch-up.

### 4.4 WAL-catchup phase

The WAL-catchup phase imports committed change history from peers through `TransactionsSince` requests. The implementation:

1. discovers remote peer targets,
2. requests frames since the caller’s current cursor state,
3. decodes returned WAL frames,
4. tracks the maximum seen transaction id per stream,
5. imports the resulting frames into the local server application.

This phase is where DistDB’s replication architecture most directly reuses the local WAL model. Convergence is driven by importing canonical transaction history rather than by transmitting arbitrary in-memory row images.

## 5. Stream-Aware Catch-up Model

### 5.1 Why per-stream cursors matter

DistDB’s WAL is stream-local rather than globally linear across all entities. Replication therefore cannot safely rely on one cluster-wide transaction cursor for all streams. The catch-up path supports per-stream lower bounds so lagging streams are not skipped simply because another stream advanced more quickly.

### 5.2 Import behavior

Imported frames are decoded from the wire, grouped by stream identity implicitly through the frame contents, and applied through local WAL import logic. The catch-up caller retains the highest observed transaction id per stream and uses those values in subsequent rounds.

This means continuous replication is incremental without requiring a fictional global monotonic cursor across heterogeneous stream sets.

### 5.3 Continuous synchronization cadence

The current live replication loop operates on explicit cadences:

1. the background affinity task ticks every 500ms,
2. ready-state affinity document refresh runs approximately every 2 seconds,
3. ready-state WAL catch-up per database runs approximately every 5 seconds.

This is a practical compromise. DistDB does not currently attempt fully push-driven replication across every phase. Instead, it uses bounded periodic convergence rounds that are simple to reason about and easy to recover after interruption.

## 6. Recovery and Checkpointing

### 6.1 Checkpoint model

`AffinityProcessor` initializes and updates checkpoint metadata during synchronization. Each completed sync step is recorded, and `AffinityStorage` persists that checkpoint to disk.

This allows a node to resume from a known synchronization boundary instead of re-deriving its place from volatile in-memory state alone.

### 6.2 Persistent control-plane artifacts

Two durable control-plane artifacts exist locally:

1. the affinity document,
2. the synchronization checkpoint.

These are stored independently of the replicated database catalogs themselves. That separation lets DistDB recover both what it is trying to synchronize and how far it got in doing so.

### 6.3 Local catalog preparation for replicated databases

When a replicated database is first observed, the server can create a corresponding local catalog if one does not yet exist. Importantly, the implementation preserves incoming normalized remote database identifiers rather than re-hashing them locally. This avoids cross-node catalog identity drift.

## 7. Relationship to WAL and Catalog Replay

Affinity replication in DistDB is not independent from local recovery; it is layered on top of the same recovery model.

1. schema intent is replayed into the local catalog state,
2. WAL frames are imported into local streams,
3. startup and runtime replay logic reconstructs usable row and catalog state.

This is architecturally valuable because it avoids maintaining one recovery model for local restart and a different one for replicated import. Affinity reuses the same durable primitives the database already trusts.

## 8. Transport and Security Boundary

Affinity traffic is carried over the peer service-message layer. In practice, this includes schema catalog exchange, data snapshot coordination, and `TransactionsSince` WAL catch-up requests and responses.

The transport boundary is intentionally separate from database-state semantics:

1. transport may be protected by TLS depending on runtime mode,
2. affinity identity is tracked in the affinity document and replication security summary,
3. database convergence is still evaluated in terms of schema and WAL state rather than transport metadata alone.

This keeps the replication paper focused on state convergence while leaving detailed transport hardening and trust bootstrap to the security architecture.

## 9. Trade-offs and Current Limits

### 9.1 Positive properties

The current design offers several direct advantages:

1. replication is decomposed into understandable phases,
2. schema synchronization reuses the normal SQL/object application path,
3. WAL convergence reuses the same canonical mutation history used for local recovery,
4. per-stream cursors avoid correctness gaps that a global cursor would create,
5. checkpoints and persisted affinity documents provide restart continuity.

### 9.2 Current limitations

The implementation also has explicit limits:

1. the data-snapshot phase is architecturally present but not yet the primary multi-node transfer mechanism,
2. continuous convergence is periodic rather than event-pushed,
3. replicated readiness depends on local rebuild and replay after import rather than on shipping every form of derived runtime state,
4. control-plane membership quality depends on peer discovery freshness and response quality.

### 9.3 Design trade-off

DistDB intentionally favors deterministic replay and local reconstruction over opaque state shipping. That choice reduces coupling between nodes and aligns replication with the existing storage model, but it accepts some extra rebuild and synchronization work on receiving nodes.

## 10. Correctness Invariants

The affinity and replication design relies on the following invariants:

1. affinity documents are the authoritative control-plane summary for membership and database schema state at a node.
2. schema intent is applied through the normal local execution path rather than a private incompatible serializer.
3. WAL catch-up correctness depends on preserving stream identity and stream-local transaction progress.
4. local recovery and replicated import converge through the same replay-centric durability model.
5. missing or stale derived runtime state does not invalidate the correctness of replicated durable state.

## 11. Future Work

Several natural extensions follow from the current architecture:

1. implement a richer multi-node data-snapshot transfer path for large bootstrap cases,
2. tighten continuous replication from fixed-interval polling toward more adaptive push-or-hint driven execution,
3. enrich control-plane health and quorum interpretation beyond the current member-status model,
4. add more explicit replicated consistency reporting at the database and stream level,
5. further integrate replication progress with local index and analytical rebuild policy.

## 12. Conclusion

DistDB’s affinity and replication model is most accurately characterized as a phased reconstruction protocol rather than as a blind byte-forwarding mechanism. Affinity documents define the control-plane contract, schema synchronization establishes structural compatibility, and WAL catch-up provides the durable mutation history needed for convergence.

By grounding replication in the same catalog and WAL primitives used for local restart, DistDB keeps distributed synchronization aligned with the rest of the platform architecture. The resulting design is restart-aware, structurally coherent, and explicit about where current implementation stops and future work begins.

## Appendix A: Implementation Anchors

The analysis in this paper maps directly to implemented DistDB components in `serverlib` and `server`, particularly the affinity processor and storage model, the replication phase executor, the background replication loop, schema-definition application, and live WAL catch-up paths.

## References (Code Artifacts)

1. Affinity processor state, sync-plan construction, and checkpoint integration: `serverlib/src/engine/affinity/processor.rs`.
2. Affinity state and document types: `serverlib/src/engine/affinity/state.rs`, `serverlib/src/engine/affinity/document.rs`, and `serverlib/src/engine/affinity/sync.rs`.
3. Affinity document and checkpoint persistence: `serverlib/src/engine/affinity/storage.rs`.
4. Replication phase executor and current data-snapshot placeholder behavior: `serverlib/src/engine/replication_executor.rs`.
5. Affinity startup parsing, document snapshot construction, and schema-summary building: `server/src/core/control/affinity.rs`.
6. Local affinity catalog creation, lock management, and schema-definition application flow: `server/src/core/app/control/affinity.rs`.
7. Background replication cadence, schema sync, ready-state refresh, and WAL catch-up loop: `server/src/core/control/replication_sync.rs`.
8. Peer service-message handling for schema catalog, data snapshot, and `TransactionsSince` responses: `server/src/core/control/connector_handler.rs`.
9. WAL import and replay-centric replication boundary: `server/src/core/app/lifecycle.rs` together with WAL import paths in `server` and `serverlib`.
