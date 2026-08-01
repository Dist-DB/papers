---
title: "Indexor Improvements Over HashMap Usage in DistDB"
author:
  - "Samuel Colak"
date: "2026-08-01"
keywords:
  - DistDB
  - Indexor
  - HashMap
  - Indexing
  - Query Performance
geometry: margin=1in
fontsize: 11pt
colorlinks: true
linkcolor: blue
urlcolor: blue
---

# Indexor Improvements Over HashMap Usage in DistDB

DistDB (https://www.distdb.com)  
Samuel Colak (sam@distdb.com)

## Change Table

| Date | Version | Scope | Summary |
| --- | --- | --- | --- |
| 2026-08-01 | v0.2-query-subquery-key-eval | Query/subquery performance model | Added platform-wide guidance for key-evaluation processing across query/subquery paths and defined coverage expectations for a common mechanism. |
| 2026-08-01 | v0.1-initial | Full document | Initial paper describing why and how `DatabaseIndexor` improves index behavior compared with plain `HashMap` postings in DistDB runtime paths. |

## Abstract

This paper documents the implemented `DatabaseIndexor` design in DistDB and explains its practical advantages over plain `HashMap` postings for index-like workloads. The central observation is that `HashMap<Vec<u8>, HashSet<u64>>` is adequate for basic equality lookups but does not encode broader index semantics needed in a database runtime: ordered range queries, explicit unique-versus-indexed designation, per-index namespace isolation, and structural snapshot/restore validation. DistDB's `DatabaseIndexor` addresses these requirements with a combined equality and ordered-key model while preserving deterministic row-id output and bounded behavior under replay and recovery paths. The paper also outlines trade-offs and migration guidance for replacing ad hoc map-based index helpers in performance-sensitive or correctness-sensitive execution paths. It further argues that query and subquery performance should be driven by a common key-evaluation processor mechanism so planner and execution paths do not fragment indexability decisions.

## 1. Introduction

In-memory key maps are attractive because they are simple and fast for point lookups. For a database engine, however, not every index path is only a point lookup path. DistDB query execution needs a structure that can consistently support:

1. equality filtering,
2. bounded range filtering,
3. explicit unique-key constraints,
4. stable replay/recovery semantics,
5. isolation of multiple logical indexes.

Historically, plain `HashMap`-style postings solve only part of this set. DistDB therefore introduced and hardened `DatabaseIndexor` as a dedicated runtime indexing primitive.

The purpose of this paper is to describe that shift and make its trade-offs explicit.

## 2. Baseline: Plain HashMap Postings

A common baseline shape is:

1. `HashMap<Vec<u8>, HashSet<u64>>` for postings,
2. helper methods for `insert` and equality lookup,
3. optional custom logic for range checks by scanning all keys.

This pattern remains useful for local, narrow-scope data structures. Its limitations emerge when the map is used as a de facto index subsystem.

### 2.1 Equality path

For exact key lookups, a map baseline is straightforward and efficient.

### 2.2 Range path

Without key ordering, range behavior typically requires scanning all keys and applying bound checks per key. As key volume grows, this becomes a structural bottleneck for range-heavy workloads.

### 2.3 Semantic gaps

A plain baseline map does not intrinsically enforce:

1. unique-index semantics,
2. index-kind designation consistency,
3. index-namespace partitioning,
4. structural snapshot validation.

These concerns can be rebuilt in surrounding code, but that duplicates logic and increases correctness risk.

## 3. DatabaseIndexor Design

`DatabaseIndexor` stores one logical storage per normalized index name and combines two access structures:

1. equality lookup map (`key -> bucket_id`),
2. ordered key directory (`BTreeMap<key, bucket_id>`).

Bucket contents track row ids with set semantics.

### 3.1 Why the two-structure model

The dual structure keeps the common equality path efficient while allowing ordered range traversal without a full key scan.

### 3.2 Designation-aware behavior

Each index storage carries `DatabaseIndexKind`:

1. `Indexed`: multiple row ids per key are accepted,
2. `Unique`: conflicting row-id insert for an existing key returns a typed uniqueness error.

Idempotent reinsert of the same row id for a unique key is accepted, which is useful for replay-safe behavior.

### 3.3 Namespace isolation

Multiple indexes are isolated by index name, preventing cross-index key collisions in shared runtime containers.

### 3.4 Snapshot and recovery integration

`DatabaseIndexor` provides structured snapshot and restore types. Recovery rejects malformed state such as:

1. duplicate index names,
2. duplicate keys per index snapshot entry,
3. multiple row ids for a unique index key,
4. unsupported snapshot format version.

This is stronger than serializing opaque map state with minimal validation.

## 4. Query Semantics and Behavior

### 4.1 Equality queries

`query_eq` resolves the bucket for a key and returns sorted row ids. Missing index or missing key returns an empty set.

### 4.2 Range queries

`query_range` accepts optional lower/upper bounds with explicit inclusive/exclusive flags. The ordered key directory is traversed only for relevant key bounds, and row ids are returned in deterministic sorted order.

### 4.3 Hit detection

`has_hit` provides a low-overhead existence probe on the equality path.

## 5. Evidence From Current Test Surface

Current implementation tests validate the expected improvements and invariants:

1. index namespace isolation (`indexor_keeps_each_index_storage_isolated`),
2. equality hit/miss behavior (`indexor_hit_and_miss_detection_is_constant_path`),
3. inclusive/exclusive range correctness (`indexor_range_query_honors_inclusive_and_exclusive_bounds`),
4. high-volume equality and range behavior (`indexor_supports_high_volume_eq_and_range_queries`),
5. functional parity checks against baseline map implementation (`indexor_load_profile_vs_plain_hashmap`),
6. unique designation enforcement and idempotent reinsertion,
7. designation conflict detection,
8. snapshot roundtrip and invalid snapshot rejection paths.

The range-parity test with a baseline map is especially important: it validates semantic equivalence while exposing structural differences in how range execution work is performed.

## 6. Trade-offs

`DatabaseIndexor` is not universally better for every local map use case. Trade-offs include:

1. additional structure and bookkeeping relative to a single map,
2. explicit index-definition lifecycle management,
3. larger implementation surface to test and maintain.

These costs are justified where runtime behavior needs index semantics rather than generic container semantics.

## 7. Where HashMap Still Fits

Plain `HashMap` postings remain appropriate when all of the following are true:

1. equality-only access,
2. no range requirements,
3. no unique/indexed designation requirements,
4. no snapshot schema validation requirements,
5. short-lived local data structure scope.

For such cases, map simplicity can still be the right choice.

## 8. Migration Guidance

When moving from ad hoc map postings to `DatabaseIndexor` in DistDB runtime paths:

1. define stable normalized index names,
2. assign explicit designation (`Indexed` or `Unique`) per index,
3. centralize key encoding through index-spec logic,
4. replace map-based range scans with `query_range`,
5. preserve deterministic output expectations (sorted row ids),
6. add recovery/snapshot roundtrip tests for durable paths.

This migration should be treated as a semantic upgrade, not only a container swap.

## 9. Query/Subquery Performance and Key Evaluation

Index behavior is not only a storage concern. Most practical performance gains depend on whether query and subquery predicates can be normalized into index-usable key evaluations before execution fan-out.

### 9.1 Why query/subquery paths need shared logic

Without a common mechanism, each execution path tends to implement its own predicate handling. This causes:

1. inconsistent index usage between top-level queries and subqueries,
2. uneven performance across logically equivalent SQL shapes,
3. duplicated key-encoding and bound-evaluation logic,
4. avoidable regressions when one path is optimized and another is not.

### 9.2 Proposed common mechanism

DistDB should converge on a platform-wide key-evaluation processor contract that:

1. classifies predicates into equality, range, and non-indexable forms,
2. builds normalized key bytes and range bounds from expression trees,
3. emits a canonical index-evaluation plan consumable by execution operators,
4. applies uniformly to query roots, joins, correlated and non-correlated subqueries, CTE expansions, and routine-invocation query fragments.

This keeps indexability semantics stable regardless of where a predicate originates.

### 9.3 Integration points

A common mechanism should be wired through:

1. planner-time predicate analysis,
2. execution-time fallback for late-bound values,
3. runtime index access APIs (`query_eq`, `query_range`, and hit probes),
4. instrumentation surfaces so operators can observe key-evaluation hit/miss and fallback rates.

### 9.4 Performance consequence

The primary expected gain is not a single micro-optimization. It is platform consistency: fewer full scans in subquery-heavy workloads and fewer path-specific behavior differences in predicate evaluation.

## 10. Coverage Model for a Platform-Wide Mechanism

If DistDB adopts a shared key-evaluation processor, coverage should include both correctness and performance invariants.

### 10.1 Correctness coverage

1. equivalent predicate forms produce identical normalized key/range plans,
2. top-level query and subquery forms produce equivalent index usage decisions,
3. inclusive/exclusive range handling remains consistent across all execution paths,
4. unique/indexed designation behavior remains unchanged by planner shape,
5. snapshot/replay does not alter key-evaluation outcomes for equivalent expressions.

### 10.2 Performance coverage

1. benchmark pairs: query versus equivalent subquery forms,
2. benchmark pairs: correlated versus decorrelated plan forms,
3. key-evaluation hit-rate metrics per query class,
4. fallback-to-scan rates under representative mixed workloads,
5. end-to-end latency distributions for predicate-heavy and subquery-heavy suites.

### 10.3 Operational observability

At minimum, expose counters for:

1. key-evaluation attempts,
2. successful indexable predicate conversions,
3. range-evaluable predicate conversions,
4. non-indexable predicate fallbacks,
5. path category (root query, join predicate, subquery predicate, CTE-derived predicate).

These counters make it possible to verify that performance behavior remains coherent as SQL surface area expands.

## 11. Conclusion

The DistDB `DatabaseIndexor` improvements over plain `HashMap` usage are best understood as a move from generic key-value storage toward explicit index semantics. Equality lookup remains efficient, while range behavior, designation enforcement, namespace isolation, and validated recovery become first-class properties of the runtime structure.

For sustained performance, these storage-level improvements should be paired with a platform-wide key-evaluation processor that is shared across query and subquery paths. That unification is the most reliable way to keep indexability, correctness, and latency behavior aligned as planner and SQL capability breadth increases.

For a distributed SQL system that relies on deterministic replay and explicit correctness boundaries, this shift reduces duplicated logic and narrows the gap between in-memory runtime behavior and database-level index expectations.

## References (Code Anchors)

1. `serverlib/src/engine/database/indexor.rs`.
2. `serverlib/src/engine/database/indexor_test.rs`.
3. `docs/indexor-vs-hashmap.md`.
4. `papers/platform-overview.md`.
5. `papers/wal-architecture.md`.
