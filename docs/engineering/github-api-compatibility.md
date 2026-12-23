---
title: "GitHub CLI and REST API Compatibility"
description: "Review CopyGitHubRepo GitHub CLI capabilities, REST API version selection, endpoint coverage, and deprecation monitoring for supported environments."
---

# GitHub CLI and REST API compatibility

CopyGitHubRepo 0.4.x supports GitHub.com. The [support policy](../user/support-policy.md) defines prerequisite support by capabilities and release validation. GitHub Enterprise Server remains outside this contract.

## Version policy

The adapters currently leave REST API version selection to GitHub CLI and GitHub.com. Continue this default for the current contract. A missing header literal in the module does not establish the wire behavior of every CLI version. GitHub documents that an unversioned request currently defaults to 2022-11-28 and may change to the next oldest supported version when an older version retires.

GitHub currently lists 2022-11-28 for end of support on March 10, 2028, and 2026-03-10 without a scheduled end date. An explicitly retired version returns HTTP 410. The newer version is available for evaluation. Selecting it requires review of breaking changes and validation of all adapter classes before a behavior change.

| Client evidence | REST API evidence | Result |
| --- | --- | --- |
| gh 2.46.0, Debian, local TLS mock | Default request had no version header. An explicit header was transmitted when supplied. | This client lacks --slurp and cannot support paginated adapter calls. |
| gh 2.48.0 source | The CLI defines --paginate with --slurp. | Source-level capability evidence only. |
| gh 2.108.0 source | The CLI defines --paginate with --slurp. | Source-level capability evidence only. |
| gh 2.107.0, macOS runner, local HTTP fixture | The CLI sent 2022-11-28 by default and forwarded an explicit 2026-03-10 header. | Observed on loopback only. |
| Release quality runners | The local HTTP fixture records the installed CLI version and tests pagination and explicit headers. | No historical CLI version matrix is guaranteed. |

The local observation used a loopback TLS proxy with a temporary certificate and synthetic authentication. It exercised gh api against the GitHub.com hostname without contacting GitHub or changing a repository. The response status and selected request header were inspected. The cross-platform `GitHubCliCompatibility` integration test also exercises the installed CLI against a loopback HTTP fixture with synthetic credentials, including pagination and explicit header forwarding. This observation applies to each tested client and request only. It does not establish the headers sent by other CLI versions or the behavior of a live GitHub response.

## Endpoint coverage

| Adapter class | GitHub.com endpoint families |
| --- | --- |
| Required reads | User and repository discovery, repository tags and releases, commits, comparisons, Git refs, branch and contents lookups, Pages, Actions permissions, rulesets and branch protection |
| Optional reads | Pages, branch and contents lookups, and branch protection when absence is meaningful |
| Mutations | User or organization repository creation, Actions permissions, Pages creation and configuration, rulesets, branch protection and required signatures |

Reads use the centralized read adapter, including specialized release and checkpoint reads. Optional reads preserve the distinction between an absent resource and an error. Mutations use the mutation adapter and never automatically replay an ambiguous result. Preserve these distinctions when adding a version header or changing CLI arguments.

## Review and qualification

- Review the [REST API version lifecycle](https://docs.github.com/en/rest/about-the-rest-api/api-versions) and breaking-change notes at release planning and when GitHub announces a version change. Monitor Deprecation and Sunset response headers where available. Record an upgrade decision before a published sunset.
- Review [gh api capabilities](https://cli.github.com/manual/gh_api) and the exact CLI versions used by release validation. Required features include hostname selection, pagination with slurp, JSON selection, request input files and explicit methods. Upgrade gh when a capability is missing.
- Use deterministic adapter tests for required and optional reads, pagination and mutations. If selecting an explicit API version, apply it consistently to all three classes and verify argument construction and failure handling. Use safe read-only or local mocked requests to qualify client behavior. A mutation is never needed to prove the header.
- Revisit the default when GitHub announces a sunset, the CLI changes its header behavior, or an endpoint requires a newer version. Review compatibility and document the decision before changing the adapter contract.

Sources include the [GitHub API version policy](https://docs.github.com/en/rest/about-the-rest-api/api-versions), the [CLI 2.48.0 API command source](https://github.com/cli/cli/blob/v2.48.0/pkg/cmd/api/api.go), and the [CLI 2.108.0 API command source](https://github.com/cli/cli/blob/v2.108.0/pkg/cmd/api/api.go).
