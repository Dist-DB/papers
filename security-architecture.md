---
title: "Security Architecture in DistDB: Runtime/Data Plane, Trust Plane, and Durable Policy State"
author:
  - "Samuel Colak"
date: "2026-07-15"
keywords:
  - DistDB
  - Security
  - TLS
  - Authorization
  - Encryption
geometry: margin=1in
fontsize: 11pt
colorlinks: true
linkcolor: blue
urlcolor: blue
---

# Security Architecture in DistDB: Runtime/Data Plane, Trust Plane, and Durable Policy State

DistDB (https://www.distdb.com)  
Samuel Colak (sam@distdb.com)

## Abstract

This paper presents the current security architecture in DistDB, focusing on transport protection, trust bootstrap, connector session establishment, SQL authorization, WAL-durable security state, and optional encryption at rest for row payloads. DistDB does not yet position itself as a full end-to-end zero-trust policy platform. Instead, the implemented design concentrates on the parts of security most critical to a distributed database service: peer and client transport hardening, practical certificate enrollment, durable replay of authorization state, and controlled protection of persisted row payloads. The paper explains the explicit split between runtime/data-plane enforcement (`server`, `peerlib`, `connector`) and trust-plane certificate issuance (`tlsserver`), how security state is encoded into the same replay model used by the rest of the platform, and where the current model remains intentionally conservative.

## 1. Introduction

Security in a distributed database is not one mechanism but a stack of interacting boundaries. In DistDB, at least five surfaces require explicit protection:

1. inbound client and peer transport,
2. outbound service transport to other nodes,
3. initial trust bootstrap when certificates are not yet pre-provisioned,
4. SQL authorization and credential persistence,
5. confidentiality of persisted row payloads at rest.

The architecture therefore emphasizes layered security rather than a single universal gate. Some layers protect bytes in motion, some protect policy state, and some protect persisted row content. A central theme of the implementation is that security state should recover and replicate coherently with the rest of the system rather than existing in a separate opaque subsystem.

## 2. Security Scope and Layering

DistDB’s current security model spans four main layers:

1. runtime transport enforcement in `server`,
2. connector transport/session behavior in `peerlib`/`connector`/`console`,
3. trust-plane issuance boundary in standalone `tlsserver`,
4. authorization, credential, and encryption state integrated with catalog and WAL behavior in `serverlib`.

This division is deliberate. Runtime services own negotiation, session establishment, and connector/peer control flow, while `tlsserver` owns certificate signing policy and issuer key custody. `serverlib` owns reusable security primitives such as privilege modeling, credential encoding, TLS enrollment helpers, and row-payload encryption logic.

## 3. Transport Security Model

### 3.1 TLS operating policy

DistDB runtime transport policy is TLS-required for server, peer, and connector paths. Runtime `tls=` mode overrides are rejected, and protected paths do not fall back to plaintext.

### 3.2 Outbound peer behavior

Outbound service requests are sent through a transport layer that can establish either:

1. a plaintext TCP stream, or
2. a rustls-backed TLS stream.

Server name derivation is based on the dial target. In runtime execution, missing TLS client configuration or handshake failure is terminal for that outbound attempt.

### 3.3 Why transport is a separate layer

DistDB keeps transport enforcement separate from database semantics. A TLS handshake does not by itself authorize a SQL operation or prove database-level policy rights. Instead, it establishes a safer channel over which higher-layer identity, replication, or connector behavior can proceed.

## 4. Trust Bootstrap and Certificate Lifecycle

### 4.1 CA distribution and enrollment

DistDB supports practical trust bootstrap for peer environments where certificates may not be provisioned manually before first contact. The security tooling in `serverlib` supports:

1. local CSR generation,
2. CA-root signing of enrollment requests,
3. installation of returned node certificates and CA certificates,
4. import of CA public material when absent locally.

Private key ownership remains local to the requesting node.

### 4.2 Node-local CA-root boundary

CSR signing depends on CA material being present in the issuer process. DistDB therefore distinguishes nodes that can issue certificates from nodes that can only request them. In the current architecture, `tlsserver` is the intended issuer boundary and runtime server nodes are certificate consumers by default. This gives a lightweight operational PKI boundary suitable for distributed deployments without forcing a full external PKI before first startup.

### 4.3 Bootstrap wire path

Trust bootstrap does not rely on ad-hoc P2P CA material distribution. Runtime enrollment is performed through the explicit `tls_server` endpoint, with local CSR generation and signed-certificate return. This keeps trust issuance policy on a dedicated control path and avoids coupling peer discovery transport to certificate authority distribution.

### 4.4 TLS fingerprint semantics for first-connect trust

DistDB also defines a TLS fingerprint bootstrap control for connector first-connect paths. The fingerprint is the SHA-256 digest of an expected certificate identity (or issuer anchor) used as a trust pin when an explicit CA file is not yet provisioned.

This mechanism exists for three reasons:

1. first-connect decisions require deterministic trust input before database session state exists,
2. open-source deployments should avoid opportunistic trust-on-first-use behavior that silently accepts unknown peers,
3. bootstrap stages are high-risk for MITM and therefore require fail-closed trust pinning until full CA distribution is available.

This should be interpreted as a bootstrap trust boundary, not as a complete replacement for explicit CA lifecycle and rotation governance.

## 5. Session Establishment and Bootstrap Authentication

### 5.1 Challenge-oriented connector entry

Connector stream handling begins by issuing a password challenge tied to a connection-scoped session identifier. The session state records connection events, current database context, and whether the connector has authenticated.

### 5.2 Bootstrap credential path

The current bootstrap-oriented session path uses a challenge-response token derived from the bootstrap password state and node-local cryptographic context. This is best understood as a service bootstrap mechanism rather than as a final generalized user-authentication protocol for every long-term database identity pattern.

### 5.3 Why this distinction matters

Research accuracy requires stating that transport establishment and bootstrap challenge acceptance are not the whole security story. DistDB still relies on catalog ACL and credential state to control what an authenticated session may do once it begins sending SQL requests.

## 6. SQL Authorization and Credential Model

### 6.1 Privilege model

`serverlib` defines a broad privilege taxonomy through `AccountPrivilege`, including common relational privileges such as `SELECT`, `INSERT`, and `CREATE USER`, as well as replication- and encryption-related administrative privileges. This gives the system a typed privilege vocabulary rather than treating policy as unstructured strings alone.

### 6.2 Request-time authorization

At execution time, DistDB applies request-scoped privilege checks derived from parsed SQL metadata. Object-sensitive operations can require privilege coverage across all referenced objects, not merely a database-level allow bit.

### 6.3 Administrative mutation path

Current runtime policy restricts `CREATE USER`, `GRANT`, and `REVOKE` execution to `root`. The implementation enforces that:

1. `CREATE USER` cannot be mixed with unrelated statements in the same request,
2. `GRANT` and `REVOKE` cannot be mixed with non-ACL statements in the same request,
3. root is the only actor currently allowed to mutate user and ACL state through these SQL paths.

This design is deliberately conservative. It narrows the policy-mutation surface while the broader authorization model continues to mature.

### 6.4 Credential construction

`UserCredential` stores:

1. a user id,
2. an encrypted password,
3. a password nonce.

Credential generation derives the nonce from the normalized database name, the server identifier, and the first schema WAL timestamp. The encrypted password is then derived from a secret built on that nonce and the server identifier. Verification recomputes the same secret context rather than storing plaintext or a naïve static reversible secret.

## 7. WAL-Durable Security State

### 7.1 Security changes as WAL records

Security mutations are not maintained only in volatile catalog memory. DistDB appends them as `SecurityChange` records in the database WAL stream. This includes both:

1. ACL snapshots, and
2. credential snapshots.

Typed payload prefixes distinguish the different security payload classes.

### 7.2 Snapshot-style replay model

ACL and credential WAL payloads store complete snapshots for the affected user rather than delta fragments. During startup replay, the server scans security-change records and applies a latest-record-wins rule per user for each payload class.

This is an important architectural choice. Security recovery is deterministic because it is replayed from durable history rather than reconstructed from side files whose precedence rules differ from the rest of the database.

### 7.3 Operational consequence

By putting authorization and credential state on the WAL path, DistDB aligns security recovery with the same restart logic used for catalog and data recovery. That reduces one entire class of split-brain behavior between “database state” and “security state.”

## 8. At-Rest Encryption Boundary

### 8.1 Scope of encryption at rest

DistDB supports optional database-scoped encryption at rest for row mutation payloads written through the WAL/data-write path. This is not a claim that every persisted byte in the system is encrypted uniformly. It is a focused claim about row-payload confidentiality where encryption context is available.

### 8.2 Row payload cryptography

The current implementation uses AES-256-GCM for row payload encryption and decryption. The provider derives key bytes from:

1. the configured key reference,
2. the key version.

Authenticated additional data binds the encrypted payload to database, table, and stream identity. Nonces are currently random 12-byte values, and encrypted payloads are stored in an explicit envelope containing key version, nonce, auth tag, and ciphertext.

### 8.3 Context-splitting design

The encryption path intentionally depends on platform context rather than only on a self-describing blob. Key resolution and associated data draw from catalog and stream identity, which reduces the value of raw byte inspection outside the surrounding system context.

### 8.4 Replication boundary for encryption

Replication transport remains a separate security concern from at-rest encryption. DistDB expects receiving nodes to encrypt locally at their own write boundaries using their local key configuration rather than sharing all at-rest key material automatically across affinity members.

## 9. Security and Replication Interaction

Security in DistDB intersects replication in two different ways.

1. transport security protects the service-message path used for affinity and WAL exchange,
2. WAL-durable security state allows replicated or restarted nodes to reconstruct database authorization state coherently.

These two concerns are related but not identical. A node may be able to communicate securely over TLS and still need correct replay of ACL and credential state before its SQL authorization behavior matches its peers.

## 10. Trade-offs and Current Limits

### 10.1 Positive properties

The current design offers several immediate strengths:

1. transport policy is explicit and configurable,
2. trust bootstrap is practical for distributed environments,
3. security state recovery is WAL-aligned rather than side-channel based,
4. privilege logic is typed and reusable,
5. at-rest encryption is integrated with the active WAL write/read path for row payloads.

### 10.2 Current limits

The implementation also has clear limits:

1. runtime mode variability is intentionally removed to prevent downgrade and misconfiguration drift,
2. administrative SQL security mutation is currently root-gated rather than fully delegated by grant chains,
3. the bootstrap session model is intentionally narrow and should not be mistaken for the final form of a comprehensive identity protocol,
4. at-rest encryption is database-scoped row-payload protection, not a full platform-wide encryption policy system,
5. key management remains node-local and does not yet provide full external KMS integration.

### 10.3 Architectural trade-off

DistDB deliberately adopts a security model that is integrated with the database’s recovery and replication model, even when that entails an incremental approach to policy sophistication. The immediate priority is coherent transport, replay, and persisted-state semantics before more elaborate federated or delegated control layers are introduced.

## 11. Correctness Invariants

The current security architecture depends on the following invariants:

1. transport mode policy must be enforced consistently on outbound and inbound paths.
2. Enrollment keeps private key ownership on the requesting node and uses explicit issuer trust-plane boundaries.
3. SQL authorization decisions must be derived from catalog ACL and request privilege metadata.
4. ACL and credential state must survive restart through WAL-backed replay.
5. encrypted row payloads are only decryptable when the correct database/table/stream context and key version are available.

## 12. Future Work

Several natural extensions remain:

1. strengthen the user/session identity model beyond the current bootstrap-focused path,
2. expand delegated authorization semantics beyond the present root-gated administrative operations,
3. harden and broaden at-rest encryption coverage across remaining persistence-adjacent surfaces,
4. define a stronger external key-management and rotation story,
5. continue narrowing compatibility fallbacks such as plaintext operation in optional TLS mode.

## 13. Conclusion

DistDB’s current security design is layered and intentionally modular. It does not attempt to collapse transport security, trust bootstrap, authorization, credential durability, and at-rest encryption into one undifferentiated subsystem. Instead, it makes each layer explicit and integrates the durable parts of security with the same WAL and replay machinery used for the rest of the database.

That alignment is the paper’s central claim. Security in DistDB is strongest where it shares the same deterministic recovery and replication assumptions as catalog and data state. The platform’s next evolution can therefore build on a coherent foundation rather than retrofitting policy onto unrelated persistence paths.

## Appendix A: Implementation Anchors

The analysis in this paper maps directly to implemented DistDB components in `serverlib` and `server`, particularly the TLS enrollment helpers, connector session establishment path, privilege and credential model, WAL-backed security mutation handlers, and row-payload encryption providers.

## References (Code Artifacts)

1. TLS enrollment request generation, CSR signing, CA import, and installation helpers: `security/src/tls/p2p_tls.rs` and `serverlib/src/security/tls.rs`.
2. Server TLS runtime configuration: `server/src/core/config.rs`.
3. Outbound transport TLS enforcement and optional fallback behavior: `server/src/core/comms/outbound_transport.rs`.
4. Connector session bootstrap and challenge handling: `server/src/core/control/session.rs` and `server/src/core/control/connector_handler.rs`.
5. Privilege enumeration and credential construction/verification: `serverlib/src/engine/security.rs`.
6. Root-gated `CREATE USER`, `GRANT`, and `REVOKE` handling with session authorization context: `server/src/core/app/control/core.rs`.
7. WAL encoding, decoding, and application of ACL and credential security payloads: `server/src/core/app/control/wal.rs`.
8. Startup replay of durable security state: `server/src/core/app/lifecycle.rs`.
9. Row-payload encryption and decryption providers for at-rest protection: `serverlib/src/engine/database/row_payload.rs`.
10. Supporting security direction and operational boundary notes: `docs/security.md` and `docs/at-rest-encryption.md`.