# HCG Server integration — what is used, what is verified, what is needed

Inspected: **HCG-Server** `main` at `d36efba` (`contracts/v1`, `api/openapi-v1.yaml`, `docs/API.md`,
`docs/DEVICE-LINK.md`, `docs/ADS-STORAGE.md`, `docs/BUILD-HOST.md`, `internal/agent`, `internal/hcgconnect`) and
**HCG--Connect** `main` at `9d53906` (README only). No endpoint below is invented; proposals are marked **proposal**.

## What Animation Studio ⭐ and `hcganim` use today

HCG Server's existing **v1 file contract on the local administration API** — the same path HCG ADS's development
storage adapter uses (`docs/ADS-STORAGE.md`):

| Need | HCG Server v1 (existing) | Client (`HCGServerTransfer`) |
|---|---|---|
| Is it running | `GET /healthz` | `health()` |
| Approved storage | owner-approved roots: `GET /api/v1/devices/{dev}/files/roots`; `GET /api/v1/storage/resolve?logicalName=` | `roots()`, `resolve(logicalName:)` — the Studio panel prefers a root whose logical name starts with `animation` (e.g. `animation/library`); the logical name is set by the server owner |
| Other devices | `{dev}` = a paired device id; the agent relays over mutual TLS with per-folder grants | `HCGServerClient(device:)`, device picker in the panel |
| Browse | `GET …/files/list`, `GET …/files/stat` | `list`, `stat`, `browsePackages` (reads each package's manifest) |
| Download, verified | `GET …/files/content?hash=1` → `X-HCG-SHA256` | `download(expectedSHA256:)`: header, received bytes and manifest hash must agree |
| Upload, verified | `POST …/uploads {root,path,size,sha256}` → `PUT …/uploads/{id}?offset=` with `X-HCG-Chunk-SHA256` (4 MB) → `POST …/commit` (`422 integrity` on mismatch); `409 offset_mismatch` resumes | `upload()`; aborts and deletes the session on failure |
| Folders | `POST …/files/mkdir` (`409 exists` tolerated) | `mkdir`, `mkdirs` |
| Errors | `{"error", "code"}` (`unauthorized`, `root_not_granted`, `allocation_exceeded`, `integrity`, `maintenance`, …) | mapped to plain messages |

Package rules on top of the contract: uploads go to `<folder>/<Name>-<version>.hcganim/`, assets first and
`manifest.json` last (a folder without a manifest is shown as "incomplete" and never downloaded); downloads check the
manifest before any media request, fetch only listed files, verify each, re-fetch the manifest to detect changes
mid-download, validate the complete package in a staging folder and only then move it into the library.

**Verified** against a real `hcg-agent` built from `d36efba` (not a mock): [evidence/hcg-server-e2e-linux.txt](evidence/hcg-server-e2e-linux.txt),
reproducible with `scripts/hcg-server-e2e.sh --server-src <HCG-Server checkout> --hcganim <hcganim>`. Covered:
logical-name resolve, 8 MB multi-chunk verified upload (server activity log: "client hash verified: true"), browse,
byte-identical download, and refusals (re-upload without overwrite, wrong token, non-loopback URL, a file altered on
the server's disk, an incomplete upload). The macOS Studio panel uses the same client code; it has not been run
against an agent in CI because HCG-Server is a private repository the CI token cannot check out.

## Limits of this path (why it is local-only today)

- It authenticates with the agent's **local admin token** on loopback. That token can administer the whole server.
  `docs/ADS-STORAGE.md` already lists "a narrower credential … a storage-client token limited to its one root" as an
  open item; the Studio panel keeps the token in memory or, if asked, in its own Keychain item, and the client
  refuses any non-loopback address.
- "Approved" means **approved by the server owner** (a storage root). There is no ecosystem-level approval of
  individual animation assets (who may publish, review state) anywhere in HCG Server or HCG Connect today.
- **HCG Device Link** (`/peer/v1/link/…`) is the path for companion apps with HCG Connect identity and ERP App
  Access, but it has **no file operations** and no permission for animation assets.

## What is needed from HCG Server (handoff)

1. **Storage-client tokens scoped to one root** (mirroring Build Host client tokens, `hcg-agent build client add`),
   read+write or read-only, so Animation Studio and Animation Center never hold the admin token. No change to the
   wire contract of the file endpoints is needed; only the credential.
2. **(proposal)** Device Link file permissions for companion apps, e.g. `link.files.read` / `link.files.write`
   limited to roots the owner grants to an installation — needed before Animation Studio on another Mac or an iOS
   companion can browse a server without the local admin API.
3. **(proposal)** A server-side asset approval state if "approved animation assets" must mean more than "in an
   approved folder": e.g. a per-file or per-folder flag set only by holders of an ERP permission.

## What is needed from HCG Connect / the ERP (handoff)

Nothing here signs anyone in or makes an App Access decision. Before any multi-user feature:

1. Public OAuth clients (PKCE) for **Animation Studio ⭐** and **Animation Center - macOS** with redirect URIs.
2. ERP App Access **product and feature keys** for the operations that would need them, for example browse library,
   download, upload/publish, approve, request a render. None exist; none are invented here.
3. Their mapping in HCG Server's `hcg-connect.json` `permissions` (the server fails closed with
   `403 permission_not_configured` until they exist).

## Remote rendering

HCG Server has **no render-job contract**. Its Build Host (`hcg.buildhost/1`) runs approved source builds with signed
provenance; it is not a render queue and was not used. Remote rendering is planned as a later capability:

**(proposal)** `hcg.render/1`, modelled on Build Host: a job = {package id + version + manifest SHA-256 (already on the
server through the verified upload path), output spec (resolution, frame range, codec), requester}; the owner approves
render nodes; jobs run in the existing isolation runtime on nodes that contribute compute (`fabric/contribution`);
outputs come back through the same verified file contract with provenance; permissions come from the ERP
(`render.request`, `render.approve`). The renderer needs an offscreen path — `HCGAnimationPlayerView.renderImage`
(SceneKit `SCNRenderer`) already renders frames without a window on macOS; Linux/Windows nodes would need another
renderer adapter.
