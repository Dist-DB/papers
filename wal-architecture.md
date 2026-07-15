
---
title: "WAL Architecture in DistDB: Design, Correctness, and Operational Trade-offs"
author:
  - "Samuel Colak"
date: "2026-07-15"
keywords:
  - DistDB
  - WAL
  - Durability
  - Replication
  - OLTP
geometry: margin=1in
fontsize: 11pt
colorlinks: true
linkcolor: blue
urlcolor: blue
---

# WAL Architecture in DistDB: Design, Correctness, and Operational Trade-offs

DistDB (https://www.distdb.com)  
Samuel Colak (sam@distdb.com)

## Abstract

This paper presents the implemented Write-Ahead Log (WAL) architecture used by DistDB, with emphasis on correctness, crash recovery, concurrency semantics, and distributed synchronization. DistDB treats WAL streams as the canonical mutation history for both data and catalog state. The implementation combines per-stream serialized writers, frame-based durable storage, transactional write-group visibility control, and replay-driven state reconstruction. The paper shows how WAL record typing, reference chaining, group commit markers, and compaction boundaries establish a deterministic replay model; how payload transforms incorporate compression and encryption at rest; and how affinity replication performs stream-scoped incremental catch-up without relying on a global cursor. The resulting design prioritizes deterministic reconstruction and operational tractability while making explicit the associated trade-offs in latency, compaction granularity, and replay cost.

## 1. Introduction

In DistDB, write-ahead logging is not merely a durability buffer preceding table files; it is the principal source from which live rows, schema state, metadata, and selected security state are reconstructed. This design choice places replay determinism and transaction visibility at the center of the system architecture.

DistDB’s WAL architecture therefore addresses five requirements:

1. Deterministic append and replay across independent entity streams.
2. Durability with bounded corruption behavior under partial writes.
3. Correct transactional visibility for grouped mutations.
4. Recoverability of catalog and runtime indexes after restart or replication import.
5. Replicable, stream-aware catch-up across peers in affinity mode.

## 2. System Model

### 2.1 Stream topology

WAL data is partitioned by stream identifier rather than one global log. In practice, streams include:

1. Catalog-level streams (database identity stream).
2. Table/entity streams (row mutation streams).

The server resolves entity stream identifiers from catalog metadata, allowing stable stream naming across query execution and replay.

### 2.2 Record model

Each WAL entry is a TransactionRecord containing:

1. Monotonic stream-local transaction id.
2. Optional group id for write-group semantics.
3. Optional ref id linking to prior logical row/version.
4. Timestamp and actor identity.
5. Transaction kind.
6. Optional payload bytes.

Implemented transaction kinds include control, row mutation, and catalog mutation classes:

1. Ignore.
2. WriteBegin, WriteCommit, WriteAbort.
3. Insert, Update, Delete, Truncate.
4. TableLifecycle, IndexLifecycle, SchemaChange, MetadataChange, SqlDefinitionChange, SecurityChange.

## 3. Write Path Architecture

### 3.1 Concurrency model

The WAL manager maintains a worker-per-stream execution model. Appends are sent as commands to stream workers over channels, and each append waits on an acknowledgement channel. This provides serialized mutation ordering per stream while allowing inter-stream concurrency.

### 3.2 Durable and ephemeral modes

Each stream can operate as:

1. Durable: backed by on-disk WAL frames.
2. Ephemeral: memory-only, excluded from disk persistence and replication export.

Durable is the default mode. Ephemeral streams are useful for temporary or non-replicated workloads.

### 3.3 Framing and persistence

Records are persisted as framed binary payloads:

1. File-level header with format/version marker.
2. Repeated frames of 8-byte little-endian length + serialized record bytes.

On append, DistDB can sync data to storage immediately. Sync behavior is configurable through runtime environment but defaults to synchronous persistence, favoring durability over write latency.

### 3.4 Out-of-order handling

The implementation accepts out-of-order records during replication/import scenarios. If a record id is older than current stream tail and not an exact duplicate:

1. The record is inserted into sorted in-memory position.
2. The entire stream file is rewritten in canonical order.

This design favors eventual stream convergence and idempotent import behavior over strict rejection of non-tail inserts.

## 4. Payload Transformation Pipeline

DistDB applies payload transforms during write and read to reconcile compression and encryption.

### 4.1 Write pipeline

For payload-bearing records, write transforms proceed conceptually as:

1. Row payload encryption (when encryption context exists).
2. Opaque envelope preservation transform.
3. Compression transform.

Compression is skipped for encrypted row payload envelopes to avoid ineffective or harmful recompression.

### 4.2 Read pipeline

Read resolution applies inverse-style logic:

1. Detect and decompress compressed payloads.
2. Decrypt using transaction payload context when needed.
3. Preserve opaque envelopes where context requires.

This context-aware resolver allows the WAL to store binary payloads while exposing logical payload bytes to higher layers.

## 5. Transactional Visibility Semantics

### 5.1 Write groups

DistDB uses explicit write-group markers:

1. WriteBegin starts a group.
2. Row mutations carry that group id.
3. WriteCommit or WriteAbort finalizes visibility.

### 5.2 Visibility rule

Live-row materialization scans commit/abort markers first, then applies mutation records under the following rule:

1. Grouped records are invisible until their group has WriteCommit.
2. Grouped records are discarded if their group has WriteAbort.
3. Ungrouped records are applied directly.

This yields commit-gated visibility without requiring a separate undo log for read reconstruction.

### 5.3 Version-chain behavior

Insert and Update payload records are materialized as candidate live rows keyed by their own transaction id. Delete removes the referenced prior transaction id via ref id linkage. The resulting row set is ordered by mutation history and then finalized to current live rows.

## 6. Recovery and Replay

### 6.1 Startup replay

At startup, DistDB:

1. Loads catalog files from disk.
2. Replays catalog construction records from WAL (schema, entity lifecycle, metadata, SQL definitions, and compatible security payloads).
3. Replays server-managed security payload classes that are not catalog-entity metadata.
4. Rebuilds runtime indexes from WAL-derived live rows or validated checkpoints/snapshots.

This replay-first strategy means catalog correctness derives from WAL history rather than only persisted catalog snapshots.

### 6.2 Truncation tolerance and decode scaling

WAL file loading validates file headers and scans frames sequentially. If a trailing frame is truncated, replay stops at the last complete frame. For large files, frame decode can execute in parallel once a threshold is exceeded, reducing bootstrap latency on multicore hosts.

## 7. Compaction Strategy

Current compaction is intentionally conservative and metadata-focused. For a stream selected for compaction:

1. Retain latest schema-change record.
2. Retain latest metadata/security-change record.
3. Rewrite other historical records to Ignore and clear payload/ref links.
4. Emit a Truncate marker at the next id.

This mechanism preserves enough state to reconstruct latest structural metadata while signaling a logical truncation boundary.

## 8. Distributed WAL Catch-up

### 8.1 Export model

For affinity replication, export collects frames from:

1. Database-level catalog stream.
2. Table/entity streams for that database.

Only durable/replicable streams are exported.

### 8.2 Cursor model

Catch-up supports per-stream cursors. When provided, each stream uses its own lower bound id instead of a single global cursor. This avoids skipping unseen records on lagging streams and improves correctness for heterogeneous stream progress.

### 8.3 Import model

On import, DistDB:

1. Decodes wire frames into (stream_id, record).
2. Skips exact duplicates already present.
3. Appends or merges out-of-order records into local streams.
4. Replays catalog state from imported WAL.
5. Rebuilds runtime indexes from resulting WAL state.

Replication transport uses encoded frame exchange over secure peer channels, while persisted WAL remains binary framed records.

## 9. Isolation and Conflict Detection Integration

The server’s transaction/isolation control uses WAL write timestamps to detect conflicts. A stream-level high-water timestamp cache tracks latest data-write records (Insert/Update/Delete). Snapshot or serializable checks detect whether writes occurred after a transaction’s snapshot epoch on touched or observed tables.

This produces a lightweight, WAL-backed conflict probe without introducing a separate MVCC version catalog.

## 10. Decision Cadence

The architecture makes different classes of decisions at different cadences rather than at one global coordination point.

### 10.1 Append-time decisions

Ordering, durability, and payload transformation are decided at each append:

1. The per-stream worker establishes the next canonical order for that stream.
2. The write path decides whether the record is durable or ephemeral.
3. Compression and encryption transforms are applied before the append is considered persisted.

This means DistDB pays the cost of ordering and persistence at mutation time, not later during replay.

### 10.2 Commit-time decisions

Transactional visibility is decided at write-group finalization time rather than on each individual row mutation:

1. `WriteBegin` opens the logical group.
2. Row records accumulate as provisional history.
3. `WriteCommit` or `WriteAbort` decides whether that provisional history becomes visible or is discarded.

This commit-gated cadence lets DistDB serialize row mutations eagerly while delaying visibility until one explicit decision record closes the group.

### 10.3 Read-time and conflict-time decisions

Query-time reconstruction makes decisions only when a reader or validator needs the current logical view:

1. Live-row materialization consults commit/abort markers before applying grouped records.
2. Isolation checks compare transaction snapshot state against WAL high-water timestamps.

As a result, the WAL captures history continuously, while visibility and conflict outcomes are resolved at the moment a read or validation path asks for them.

### 10.4 Replay-time decisions

Recovery and replication import make state-reconstruction decisions during replay rounds:

1. Startup replay rebuilds catalog and runtime state from the durable WAL history.
2. Imported records are deduplicated or merged when they arrive.
3. Truncated or partial trailing frames stop replay at the last complete boundary.

This keeps restart and catch-up behavior deterministic: replay decides what the durable history means after a failure or after remote transfer, without depending on hidden side state.

### 10.5 Background maintenance cadence

Compaction and replication progress are intentionally coarser-grained background decisions:

1. Compaction runs per stream when maintenance chooses to rewrite historical state.
2. Replication catch-up advances from per-stream cursors during synchronization rounds, not from a single cluster-wide clock.

These decisions are therefore periodic and stream-scoped, which reduces cross-stream coupling but accepts that history cleanup and remote convergence happen after foreground writes rather than inline with them.

## 11. OLTP and OLAP Alignment

The WAL primarily serves OLTP correctness, but its replay-centric design also defines how DistDB keeps analytical structures aligned with committed transactional state.

### 11.1 OLTP alignment

For OLTP workloads, the WAL is on the direct mutation path:

1. Per-stream serialization establishes a deterministic order for inserts, updates, deletes, and catalog changes.
2. Sync-on-append durability makes commit history the authoritative record before higher-level state is considered durable.
3. Write-group markers delay visibility until commit, which preserves transactional read semantics.
4. WAL timestamps provide a lightweight conflict signal for snapshot and serializable checks.

In other words, OLTP uses the WAL as an active coordination surface for ordering, durability, visibility, and conflict detection.

### 11.2 OLAP alignment

For OLAP workloads, the WAL is not the query-serving structure itself; instead it is the authoritative history from which analytical state can be derived safely:

1. OLAP view definitions are durable because their catalog mutations are WAL-backed.
2. Analytical cubes are rebuilt or refreshed from committed live rows reconstructed from WAL-governed state.
3. Because uncommitted and aborted write-group records never become live rows, derived analytical views naturally align with committed OLTP state.
4. Replay after restart restores the definitions first, then rebuilds the derived runtime state for analytical structures from the resulting current row set.

This keeps analytical structures consistent with transactional truth without introducing a second durable mutation journal for OLAP artifacts.

### 11.3 Architectural impact of the alignment

This OLTP/OLAP split has several concrete consequences:

1. DistDB avoids dual-write durability paths, because base-table WAL history is the only durable mutation log.
2. OLTP commits remain the freshness boundary for OLAP, so analytics observe committed state rather than in-flight row versions.
3. OLAP rebuild cost is paid as derivation or refresh work, not as persistent analytical WAL maintenance on every write.
4. Replication moves base WAL history and catalog state, while the derived runtime state for analytical structures can be rebuilt locally on the receiving node.

The alignment therefore favors a simpler durability model and cleaner correctness story, while accepting that analytical acceleration structures are secondary forms of derived runtime state rather than first-class persisted logs.

## 12. Performance and Operational Considerations

### 12.1 Positive properties

1. Deterministic replay from a single mutation history.
2. Strong per-stream serialization with scalable inter-stream parallelism.
3. Idempotent replication import semantics.
4. Configurable decode/apply parallelism for large WAL workloads.

### 12.2 Trade-offs

1. Sync-on-append durability increases write latency.
2. Replay-heavy startup cost grows with WAL history length.
3. Out-of-order merge may trigger expensive full-file rewrite.
4. Compaction currently targets schema/metadata retention, not full row-history summarization.

## 13. Correctness Invariants

The implementation enforces or assumes the following invariants:

1. Stream-local ids are strictly increasing in normal append path.
2. Duplicate records are idempotent under equality comparison.
3. Grouped row mutations become visible only after commit marker.
4. Aborted group mutations are never materialized as live rows.
5. Replay over complete frames is deterministic.
6. Replication with per-stream cursors does not require a global monotonic cursor.

## 14. Conclusion

DistDB’s WAL architecture is a replay-centric design in which durability, transactional visibility, and distributed convergence are unified through stream-local logs and typed transaction records. The present implementation favors deterministic reconstruction and operational correctness over aggressive mutation compaction. Obvious extensions include richer compaction for data streams, broader checkpoint acceleration, and tighter coupling between replication cursors and adaptive replay and index-bootstrap paths.

## Appendix A: Implementation Anchors

The analysis in this paper corresponds directly to implemented modules in the DistDB codebase, particularly WAL management, row visibility reconstruction, server write-group orchestration, startup replay, and replication synchronization paths in serverlib and server components.

## References (Code Artifacts)

1. Core WAL manager, persistence framing, stream workers, compaction, sync behavior, and transform hooks: serverlib/src/engine/wal.rs.
2. Transaction record schema, payload context, and wire frame encode/decode: serverlib/src/engine/database/transaction/record.rs.
3. Transaction kind taxonomy: serverlib/src/engine/database/transaction/kind.rs.
4. Live row reconstruction and commit-gated write-group visibility: serverlib/src/engine/execution/access.rs.
5. Visibility correctness tests for grouped writes: serverlib/src/engine/execution/access_test.rs.
6. Catalog replay for schema/entity lifecycle/metadata/security/sql definitions: serverlib/src/engine/database/catalog.rs.
7. Server-side WAL write-group orchestration and runtime-index recovery hooks: server/src/core/mappings/query/core/wal_ops.rs.
8. Server startup catalog replay and security payload replay flow: server/src/core/app/lifecycle.rs.
9. WAL export/import for affinity synchronization: server/src/core/app/control/wal.rs.
10. Live replication catch-up orchestration and per-stream cursor propagation: server/src/core/control/replication_sync.rs.
11. Peer request handling for TransactionsSince protocol exchange: server/src/core/control/connector_handler.rs.
12. WAL behavior tests including compaction, stream modes, and persistence round-trips: serverlib/src/engine/wal_test.rs.
