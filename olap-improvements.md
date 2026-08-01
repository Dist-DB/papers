---
title: "OLAP Improvements and Integration in DistDB"
author:
  - "Samuel Colak"
date: "2026-07-15"
keywords:
  - DistDB
  - OLAP
  - WAL
  - Replication
  - Gentia
geometry: margin=1in
fontsize: 11pt
colorlinks: true
linkcolor: blue
urlcolor: blue
---

# OLAP Improvements and Integration in DistDB

DistDB (https://www.distdb.com)  
Samuel Colak (sam@distdb.com)

## Abstract

This paper presents the current OLAP architecture in DistDB and the design trajectory it establishes across WAL, catalog persistence, SQL extensions, runtime view dynamics, affinity replication, and ephemeral memory-resident objects. DistDB treats analytical state as derived runtime state rather than as a second durable storage system. OLAP view definitions are persisted as catalog entities and WAL-backed SQL definitions, while analytical slice state is reconstructed from committed live rows and may be materialized in memory without requiring a distinct OLAP transaction log. The design draws on the enduring strengths of Gentia-style multidimensional analysis while addressing the stale-batch separation that constrained many earlier OLAP systems. The paper examines the implemented `CREATE OLAPVIEW` and `SHOW SLICES` flow, the separation between durable analytical definitions and transient analytical runtime state, the relationship between OLAP freshness and OLTP commit visibility, and the replication boundary that preserves analytical correctness across peers without transferring derived runtime state between them.

## 1. Introduction

Traditional OLAP products often separated analytical structures from transactional truth. Data had to be exported, transformed, loaded into cubes, and refreshed on a periodic schedule. The result was useful analytical acceleration, but at the cost of stale views, additional operational machinery, and a second consistency model for decision support.

DistDB adopts a different approach. Instead of introducing a separate analytical persistence tier, it extends the database catalog and SQL surface so analytical structures can be declared natively, persisted as first-class definitions, and reconstructed from committed row state already governed by the WAL. The objective is not to reproduce a legacy cube server within a relational engine, but to align analytical derivation with the same durability, replay, and replication model that already governs base data.

The design therefore centers on five requirements:

1. Analytical definitions must be durable and survive restart.
2. Analytical results must align with committed OLTP state rather than with an external refresh schedule.
3. The SQL surface must expose OLAP constructs directly rather than requiring an external modeling tool.
4. Replication must preserve analytical intent without forcing replication of derived runtime state.
5. Runtime analytical structures must remain disposable, rebuildable, and compatible with ephemeral execution paths.

## 2. Historical Context and Gentia Perspective

Gentia demonstrated that multidimensional navigation, slice-oriented analysis, and pre-aggregated cube structures could make analytical workloads far more usable for business users. Its core insight remains relevant: users reason naturally in dimensions and measures, not only in joins and raw row scans.

At the same time, the historical OLAP stack typically imposed a batch boundary between operational truth and analytical availability:

1. Source rows were managed in one system.
2. Cube structures were generated in another process or product tier.
3. Refresh cadence determined analytical freshness.
4. Operational change and analytical visibility drifted unless rebuild jobs ran continuously.

DistDB preserves the dimensional insight while rejecting the externalized refresh boundary. The key improvement is architectural, not merely syntactic: analytical definitions live inside the same database catalog, and their runtime state is derived from the same committed row history used for normal query execution.

## 3. System Model

### 3.1 OLAP view as a catalog entity

An OLAP view in DistDB is a named database object declared through:

1. An object identifier.
2. A source `SELECT` statement.
3. A list of z-dimension columns declared by `USING`.
4. Dependency metadata naming the source relation set.

The corresponding catalog entity is `DatabaseOlapView`. It is persisted as part of the database catalog and participates in the same object model as tables, views, triggers, and other SQL-defined entities.

### 3.2 Durable definition, transient runtime state

DistDB intentionally separates two concerns:

1. The OLAP definition is durable.
2. The analytical runtime structure is transient.

The durable part includes the OLAP view identifier, source SQL, dimension list, dependency metadata, and the entity state needed to reconstruct the analytical definition on restart. The transient part includes any in-memory hypercube, grouped slice state, or other derived runtime state built from current committed rows. This split is fundamental to the design: the catalog remembers *what* analytical structure exists, while runtime derives *how* it is currently materialized.

### 3.3 Dimensions and measures

The current design treats z-dimension columns as coordinate axes in a multidimensional structure. Measure fields are inferred from projected numeric columns that are not primary keys and are not themselves nominated as dimensions. This yields a pragmatic first-pass analytical model:

1. dimensions define coordinate identity,
2. measures define per-cell aggregates,
3. source row ids remain the bridge back to transactional data.

## 4. SQL Surface and Language Extensions

### 4.1 `CREATE OLAPVIEW`

DistDB introduces `CREATE OLAPVIEW <name> USING <col1>, <col2>, ... AS <select_sql>` as a first-class SQL extension. The server-side DDL path parses this syntax, normalizes the identifier and dimension list, derives dependencies from the enclosed `SELECT`, registers the entity in the catalog, appends the SQL definition through the WAL-backed definition path, and persists the entity snapshot.

This matters for publication because the extension is not only parser sugar. It defines a contract between SQL, catalog state, and WAL history:

1. the SQL declaration is durable,
2. the catalog object is addressable like other schema entities,
3. the definition can be replayed or reapplied during recovery and replication.

### 4.2 `SHOW SLICES`

DistDB also introduces `SHOW SLICES FROM <olapview>` as an analytical inspection surface. The classifier recognizes this syntax through the fallback SQL classification path, and the execution layer supports a first-pass post-processing model over the generated slice rows, including:

1. emitted dimension coordinates,
2. `row_count`,
3. per-measure `sum_*`, `min_*`, `max_*`, and `avg_*` fields,
4. optional `WHERE`,
5. single-column `ORDER BY`,
6. `LIMIT`.

This extension is important because it makes multidimensional output a native database result form instead of requiring client-side regrouping logic.

### 4.3 Why SQL extensions belong in the database

DistDB places these constructs in the database surface rather than in an external orchestration layer because analytical intent is part of the schema contract. Once OLAP view definitions are treated as catalog-owned SQL objects, they inherit the system’s durability, replay, replication, and lifecycle rules. That is a cleaner model than keeping analytical modeling in a separate pipeline description language.

## 5. Integration with WAL and Catalog Replay

### 5.1 WAL-backed analytical definitions

The OLAP view definition path uses the same SQL-definition mutation channel that persists other SQL-defined objects. In practice, this means:

1. the OLAP object is registered in the catalog,
2. metadata is written through the object WAL path,
3. the SQL definition is appended as a `SqlDefinitionChange`,
4. an entity snapshot is persisted for restart-time reconstruction.

As a result, OLAP intent is part of the durable mutation history of the database.

### 5.2 No separate OLAP WAL

DistDB does not maintain a second write-ahead log for analytical cells, slice aggregates, or hypercube state. That omission is deliberate.

The system’s architectural claim is that one durable mutation history is sufficient:

1. base rows and schema changes enter the WAL,
2. committed live rows are reconstructed from that history,
3. analytical state is derived from the reconstructed committed view.

This avoids dual-write coordination, divergent failure modes, and replication of data that is not canonical.

### 5.3 Replay implications

Because analytical definitions are WAL-backed catalog objects, restart and replication replay can restore *definitions* before any analytical runtime state exists. That derived runtime state can then be rebuilt from live committed rows. This is a stronger contract than restoring a stale serialized cube image because it derives analytical state from the same post-recovery truth used by ordinary table access.

## 6. Runtime View Dynamics

### 6.1 Current implemented execution path

The current first-pass `SHOW SLICES` implementation computes slice output directly from committed live rows loaded from the source table’s WAL-governed state. The execution path:

1. resolves the OLAP view from the catalog,
2. resolves the source table dependency,
3. loads committed live rows for that source table,
4. groups rows by the configured z-dimension coordinates,
5. computes numeric aggregates for non-dimension projected fields,
6. returns a deterministic slice result set.

This is important to state plainly: DistDB already exposes OLAP semantics in the SQL surface, but the current query path is still derived on demand rather than being fully served from a persistent or always-hot cube cache.

### 6.2 Hypercube abstraction in the architecture

The serverlib architecture already contains an explicit hypercube model, including:

1. `Hypercube` and `HypercubeCell` structures,
2. a `HypercubeBuilder` that groups committed live rows into coordinate-addressed cells,
3. a `HypercubeCache` with `Current`, `Stale`, and `Invalidated` states.

These types capture the intended steady-state design direction: analytical runtime state is memory-resident, keyed by view identity, and freshness-aware relative to the source table snapshot transaction id.

### 6.3 Freshness model

The freshness contract is intentionally aligned to OLTP commit visibility rather than to an independent batch clock:

1. uncommitted row mutations are not analytically visible,
2. aborted mutations do not enter the live row set,
3. analytical results reflect the committed state the runtime reconstructs,
4. stale analytical state can be identified explicitly rather than implicitly guessed from refresh schedules.

In the current code, this model is realized primarily through on-demand recomputation from committed live rows. The cache abstractions provide the basis for future lazy or eager materialization policies without changing the correctness contract.

## 7. OLTP and OLAP Alignment

### 7.1 OLTP remains authoritative

DistDB is not an OLAP-only engine. OLTP mutation flow remains authoritative, and OLAP rides on top of it. The WAL serializes base data mutations, governs commit visibility, and supplies the replay model from which live rows are reconstructed.

Analytical correctness therefore depends on OLTP correctness first:

1. if commit visibility is wrong, analytical visibility is wrong,
2. if replay is nondeterministic, analytical rebuilds are nondeterministic,
3. if replication misses committed rows, analytical convergence drifts.

### 7.2 OLAP as derived committed truth

The key alignment principle is simple: OLAP reads the committed projection of OLTP history. DistDB does not ask analytical users to choose between stale batch cubes and operational truth. Instead, it derives analytical state from the same current row set that ordinary table access would expose after replay and visibility filtering.

### 7.3 Consequences of the alignment

This alignment yields several concrete properties:

1. no analytical dual-write path is required,
2. analytical freshness is bounded by commit visibility,
3. restart correctness comes from replaying definitions and rows, not from reviving a stale cube file,
4. operational and analytical reads share one canonical durability model.

The trade-off is that analytical acceleration must be rebuilt or maintained as derived runtime state rather than treated as canonical persisted data.

## 8. Affinity Replication Boundary

### 8.1 What replicates

In affinity mode, DistDB replicates schema definitions and WAL-derived database state across peers. Because OLAP views are catalog objects backed by SQL definitions, they move through the schema-definition channel just like other SQL-defined entities.

This means a peer can learn:

1. that an OLAP view exists,
2. what SQL defines it,
3. which dependencies it relies on,
4. how to rebuild its runtime analytical state locally.

### 8.2 What does not replicate

The analytical runtime structure itself does not need to replicate:

1. no hypercube image is required on the wire,
2. no slice-cache WAL frames are transferred,
3. no analytical memory object is treated as canonical remote state.

This is a desirable boundary. Replication should transport canonical data and schema intent, not every form of derived runtime state. The receiving node can reconstruct analytical structures from its own replayed committed state.

### 8.3 Why this matters operationally

This boundary keeps affinity replication simpler and more predictable:

1. replication convergence is judged on base WAL and schema state,
2. analytical readiness is a local rebuild concern,
3. nodes can optimize analytical materialization independently after they converge on committed truth.

## 9. Ephemeral Objects and Memory-Resident Analytics

### 9.1 Ephemeral WAL stream precedent

DistDB already distinguishes between durable and ephemeral WAL stream modes. Ephemeral streams remain memory-only and are suitable for temporary or non-persistent runtime state. The platform also supports scoped ephemeral tables whose lifecycle now performs full teardown at release time (catalog table drop plus associated ephemeral stream cleanup).

This is architecturally relevant to OLAP even where the current OLAP query path does not yet persist or route through such objects. It demonstrates a broader system principle:

1. durable objects capture business truth and schema intent,
2. ephemeral objects capture runtime convenience and local execution state.

### 9.2 Analytical runtime state as disposable infrastructure

Memory-resident hypercubes fit naturally into this principle. They are useful because they accelerate multidimensional analysis, but they do not need to become durable truth. If lost, they can be rebuilt. If stale, they can be refreshed. If a node is restarted or replicated into existence, the durable catalog and WAL history remain enough to reconstruct them.

### 9.3 Why not persist everything

Persisting every analytical runtime artifact would make the system heavier without improving canonical correctness. DistDB instead uses a tiered model:

1. persist declarations,
2. replay rows,
3. derive analytics,
4. discard and rebuild runtime state when appropriate.

That is a better fit for a database that wants OLAP integration without inheriting the operational burden of a second durable analytical store.

## 10. Performance and Trade-offs

### 10.1 Positive properties

The current and intended design has several favorable properties:

1. analytical definitions are restart-safe because they are catalog and WAL backed,
2. analytical results stay aligned to committed row visibility,
3. replication does not ship derived cube artifacts,
4. the hypercube abstraction supports future caching without changing SQL semantics,
5. derived runtime state can be localized per node and per workload.

### 10.2 Current limitations

The implementation also has clear limits that should be stated directly:

1. the current `SHOW SLICES` path derives slices from live rows on demand rather than serving from a fully integrated always-hot cache,
2. measure inference is intentionally simple and based on projected numeric non-dimension fields,
3. dependency handling currently assumes a primary source relation path suitable for the first-pass implementation,
4. richer drill-through, hierarchy, and incremental maintenance semantics remain follow-up work.

### 10.3 Design trade-offs

DistDB intentionally trades some analytical precomputation for architectural simplicity:

1. commit latency stays focused on transactional durability, not cube maintenance,
2. analytical freshness follows commit visibility instead of scheduled refresh,
3. analytical acceleration remains rebuildable rather than canonical,
4. future caching policies can evolve independently from persistence semantics.

This choice prioritizes correctness, operational clarity, and architectural integration over prematurely fixing one materialization strategy as canonical.

## 11. Correctness Invariants

The OLAP design in DistDB relies on the following invariants:

1. OLAP view definitions are durable catalog objects whose SQL intent survives restart and replication.
2. Analytical results are derived only from committed live rows, not from uncommitted or aborted history.
3. The system does not require a second durable OLAP WAL for correctness.
4. Replicated nodes can reconstruct equivalent analytical runtime state from replicated schema definitions and converged base WAL history.
5. Memory-resident analytical structures may be stale, invalidated, or absent without threatening the durability of the underlying analytical definition.

## 12. Future Work

The architecture already suggests a clear set of next steps:

1. integrate `HypercubeCache` into the serving path so `SHOW SLICES` can choose between current, stale-with-watermark, and rebuild behavior,
2. support incremental maintenance for selected workloads where per-commit analytical freshness justifies the added complexity,
3. broaden dependency handling beyond the first source dependency and enrich multi-relation analytical definitions,
4. add explicit measure declarations and richer rollup semantics,
5. expose drill-through paths that reuse cached source row ids when materialized hypercubes are present.

## 13. Conclusion

DistDB’s OLAP integration is most accurately characterized not as an isolated feature, but as an architectural consequence of the platform’s broader design. WAL-backed durability, replay-centric reconstruction, catalog-owned SQL definitions, affinity replication, and memory-resident runtime objects combine to make analytical views native without turning them into a second storage system.

The resulting design carries the central multidimensional insight of Gentia forward while removing the historical batch boundary between operational data and analytical modeling. DistDB keeps analytical intent durable, analytical runtime state disposable, and analytical correctness anchored to the same committed truth that governs the rest of the database.

## Appendix A: Implementation Anchors

The analysis in this paper maps directly to implemented DistDB components in `serverlib` and `server`, particularly the OLAP view catalog entity, SQL DDL/dispatch paths, `SHOW SLICES` execution, WAL-backed SQL definition persistence, affinity schema replication flow, and ephemeral stream infrastructure.

## References (Code Artifacts)

1. OLAP view catalog entity, normalization, schema/dependency state, and durability comments: `serverlib/src/engine/database/olap_view.rs`.
2. Catalog registration and lookup of OLAP views: `serverlib/src/engine/database/catalog.rs`.
3. Hypercube abstraction and source-row-id based analytical cell model: `serverlib/src/engine/olap/hypercube.rs`.
4. Hypercube construction from committed live rows: `serverlib/src/engine/olap/builder.rs`.
5. Hypercube cache lifecycle and freshness states: `serverlib/src/engine/olap/cache.rs`.
6. SQL classification for `CREATE OLAPVIEW` and `SHOW SLICES`: `serverlib/src/engine/sql/classify.rs` and `serverlib/src/engine/sql/requests_test.rs`.
7. Server-side `CREATE OLAPVIEW` registration, SQL-definition persistence, and entity snapshot flow: `server/src/core/mappings/query/core/ddl_ops.rs`.
8. Server-side `SHOW SLICES` execution and first-pass slice post-processing behavior: `server/src/core/mappings/query/core/select_ops.rs`.
9. Query dispatch routing for OLAP operations: `server/src/core/mappings/query/core/dispatch_ops.rs`.
10. Affinity schema-definition application path used to reconstruct SQL-defined objects on peers: `server/src/core/app/control/affinity.rs`.
11. WAL stream modes, including durable versus ephemeral execution paths: `serverlib/src/engine/wal.rs`.
12. Scoped ephemeral table lifecycle over ephemeral WAL streams: `serverlib/src/engine/execution/commands/scoped_table.rs`.
13. Integration coverage for `SHOW SLICES` and OLAP DDL behavior: `server/src/core/mappings/query/mod_test.rs`.