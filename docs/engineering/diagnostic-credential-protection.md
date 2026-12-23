---
title: "Diagnostic Credential Protection"
description: "Learn how CopyGitHubRepo protects credentials in diagnostic messages and recovery reports, including supported patterns and known limitations."
---

# Diagnostic credential protection

CopyGitHubRepo applies `Protect-CgrDiagnosticText` to messages before they
leave Git, GitHub CLI, migration, verification, activity, and wizard error
boundaries. Nested exception messages are included when constructing protected
diagnostics. Error identifiers and recovery stages remain available for
troubleshooting.

Native command results and successful GitHub API responses remain intact for
internal processing. On timeout or cancellation, diagnostic copies of captured
stdout and stderr in the exception are protected. Recovery report writers
protect string values in the serialized JSON, including nested completed-step
and provenance diagnostics. They preserve ordinary repository identities,
status values, numbers, booleans, and JSON structure. The original plan and
source repository content remain unchanged. Future journal or intent writers
must apply equivalent protection before persisting diagnostic copies.

## Supported patterns

- GitHub personal access tokens beginning with `github_pat_` or the
  `ghp_`, `gho_`, `ghu_`, `ghs_`, and `ghr_` prefixes, followed by
  at least 20 token characters.
- Bearer credentials in diagnostic text and Authorization header values,
  including Basic credentials.
- User information in URLs, including percent-encoded credentials. The
  scheme, host, and path remain visible.

## Limits

Redaction is pattern based. Arbitrary passwords, unrecognized token formats,
encoded or split secrets, multiline header continuations, and secrets in JSON
property names are not reliably detected. Query parameters without a recognized
credential pattern are also outside this protection. Avoid placing secrets in
URLs, names, or free-form diagnostic fields. Review reports before sharing
them and rotate credentials if exposure is suspected.

The regression suites use synthetic values and assert their absence without
printing the values. They exercise API errors, native timeout and cancellation,
activity messages, nested exceptions, and all three recovery writers. Successful
API data is explicitly tested for preservation.
