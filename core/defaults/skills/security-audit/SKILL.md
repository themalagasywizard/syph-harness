---
name: security-audit
description: Perform repository-grounded threat modeling and audit code for auth bypasses, injection sinks, SSRF, path traversal, and secret exposure.
---

# Security Audit & Threat Model

Conduct pragmatic, evidence-backed security reviews grounded in the repository's actual entry points and deployment model rather than generic checklists.

## Workflow

1. **Map architecture & trust boundaries first:**
   - Identify external attacker-controlled inputs: HTTP routes, webhook handlers, WebSocket/IPC listeners, CLI flags, uploaded files/ZIPs, connector payloads, and untrusted LLM/tool outputs.
   - Identify crown-jewel assets: API keys/tokens, `.env`/secret stores, filesystem read/write roots, shell execution, database mutations, and billing/admin endpoints.

2. **Trace high-risk vulnerability classes end-to-end (`search_files` + `read_file`):**
   - **AuthN / AuthZ & CSRF/Origin:** Routes missing auth middleware, IDOR/cross-tenant object lookups, permissive CORS or missing `Origin`/host validation on local servers.
   - **Command, Code & SQL Injection:** Unsanitized interpolation into `exec`/`spawn` shells, `eval`/`new Function`, raw SQL queries, or template engines.
   - **Filesystem & Archive Traversal:** Path resolution without canonical boundary checks, symlink escapes, or Zip-Slip extraction.
   - **SSRF & Open Redirects:** Fetching user-supplied URLs without scheme/private-IP guards or leaking Authorization headers across redirects.
   - **Secrets & Cryptography:** Hardcoded tokens, secrets logged in traces/errors, weak comparison on auth MACs/tokens, or `.gitignore` gaps.

3. **Verify exploitability before reporting:**
   - Trace from untrusted source -> sanitizer/guard -> sink. Drop theoretical findings where an upstream schema or sandbox check already blocks the input.

4. **Deliver a prioritized remediation report:**
   - List confirmed findings ordered by severity (`Critical`, `High`, `Medium`, `Hardening`), each with: **Location** (`file:line`), **Attack Path** (source -> sink), **Impact**, and **Minimal Code Fix**.
