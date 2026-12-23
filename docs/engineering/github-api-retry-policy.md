---
title: "GitHub API Retry and Throttling Policy | CopyGitHubRepo"
description: "Understand bounded GitHub API read retries, Retry-After handling, fail-fast errors, and why mutations are never automatically retried."
---

# GitHub API throttling and transient retry policy

See [GitHub CLI and REST API compatibility](github-api-compatibility.md) for version selection and adapter coverage.

This document defines the retry contract used by CopyGitHubRepo for GitHub API calls made through the GitHub CLI. It is intentionally conservative: bounded automatic retries are allowed only for read-only API requests where repeating the request cannot duplicate repository mutations.

## Policy summary

| Request class | Automatic retry | Rationale |
| --- | --- | --- |
| Read-only API discovery and state reads | Yes, for recognized transient failures only | Repeating a read does not create duplicate repository state. |
| Optional read-only API probes | Yes, for recognized transient failures only | The same read safety applies; ordinary `404 Not Found` remains an absent-resource result rather than a retry condition. |
| Repository mutations | No | A failed response does not prove the mutation did not occur, so automatic retry could duplicate or obscure a partial change. |
| Git/Git LFS publication operations | Governed by their own execution/recovery behavior | These are not treated as generic GitHub API reads and must preserve partial-mutation evidence. |

## Retryable read failures

The read adapter uses gh api response status and headers. It recognizes HTTP 502, 503 and 504 and a narrow set of connection resets, timeouts, temporary network failures, TLS handshake timeouts, disconnects and unexpected EOF conditions. Ordinary authentication, authorization, validation and not-found failures stop immediately. Optional reads treat an actual 404 as an absent resource.

GitHub can return 403 or 429 for primary and secondary rate limits. A 403 requires rate-limit evidence before retrying. The adapter reads Retry-After and the primary remaining/reset headers from the response. Invalid timing or a primary limit without a valid reset stops automatic retry. When both timing hints apply, the later time governs. A secondary limit without timing waits at least one minute, increasing the minimum on subsequent attempts. A 429 without more specific timing uses the same conservative fallback.

## Bounded retry behavior

Read requests use at most three attempts by default. Transient network and service failures use exponential backoff with jitter, starting at 250 milliseconds and capped at 2 seconds. Rate-limit delays never fall below the applicable server guidance. The total automatic wait budget is 60 seconds by default. If a required delay exceeds the remaining budget, the read stops with a diagnostic. No retry occurs earlier to fit the budget.

Paginated failures discard all partial output. A retry starts the read again, and an incomplete response never becomes a successful result. Diagnostics pass through the repository's diagnostic-protection path before being shown to operators.

See [GitHub's rate-limit guidance](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api#exceeding-the-rate-limit) for the authoritative response-header rules.

## Mutation safety boundary

`Invoke-CgrGitHubApiMutation` deliberately does **not** use the read retry adapter. Even when a mutation receives a transient-looking error such as HTTP `503`, the tool does not automatically repeat it.

This distinction is required because a network or service failure after a mutation request is sent does not establish whether GitHub applied the change. Automatically replaying the request could create duplicate, conflicting, or misleading state. The caller must instead preserve the failure and recovery evidence, inspect the current repository state, and choose a deliberate next action.

This rule applies even when a specific mutation appears likely to be idempotent. Automatic mutation retry must not be added unless the operation's idempotency and response ambiguity are explicitly proven and covered by a separate product contract and tests.

## Operator guidance

When a read-only GitHub API operation fails after retry exhaustion:

1. Read the final error for the number of attempts and any server-provided retry guidance.
2. Check GitHub service availability and local network connectivity if the failure is transient.
3. For rate limiting, allow the GitHub-provided delay or reset window to pass before starting a new operation.
4. Re-authenticate only when the diagnostic indicates an authentication or permission problem; ordinary `401`/`403` failures are not transient retries.
5. If the failure happened before any mutation stage, correct the external condition and create/review a fresh plan when source state may have changed.

When a GitHub API mutation reports a failure:

1. Do **not** assume the mutation failed just because the response failed.
2. Do **not** blindly rerun the same mutation command.
3. Inspect the relevant source, destination, and archive repository identities and current state.
4. Preserve console output, structured recovery evidence, and the recorded failure stage.
5. Follow [`troubleshooting-recovery.md`](../user/troubleshooting-recovery.md) before deciding whether a fresh planned invocation or manual recovery is safest.

## Maintainer guidance

When adding or changing GitHub API calls:

- Route side-effect-free reads through the bounded read adapter unless there is a documented reason not to.
- Keep mutations on the non-retrying mutation adapter by default.
- Do not broaden the transient-error matcher merely to hide flaky failures; add a condition only when it is demonstrably transient and safe to retry.
- Keep retry counts and waits bounded so CI and interactive use cannot hang indefinitely.
- Honor server retry guidance rather than retrying earlier than requested.
- Add deterministic tests for any newly recognized retry condition and for the corresponding fail-fast boundary.
- Preserve protected, actionable diagnostics without exposing credentials or private values.
- Treat retries as resilience behavior, not as a substitute for recovery-state reporting after mutation.

## Verification evidence

The retry contract is exercised by `tests/unit/GitHubApiAdapters.Tests.ps1` and `tests/unit/GitHubApiThrottle.Tests.ps1`. Coverage includes:

- one transient read failure followed by success;
- numeric `Retry-After` handling;
- refusal to retry earlier than excessive server guidance;
- fail-fast behavior for ordinary authorization failures;
- bounded retry exhaustion diagnostics;
- optional `404` absent-resource behavior; and
- the invariant that mutation failures are never automatically retried.

The implementation lives in `src/CopyGitHubRepo/Private/GitHub/Invoke-CgrGitHubApiReadRequest.ps1` and its response and retry-decision helpers. The standard and optional read adapters route through it. The mutation adapter remains intentionally separate.

## Related documentation

- Recovery and partial-mutation handling: [`troubleshooting-recovery.md`](../user/troubleshooting-recovery.md)
- Product safety contract: [`product-contract.md`](../product/product-contract.md)
- Architecture and external-tool boundaries: [`architecture.md`](../product/architecture.md)
- Non-functional requirements: [`non-functional-requirements.md`](../product/non-functional-requirements.md)
