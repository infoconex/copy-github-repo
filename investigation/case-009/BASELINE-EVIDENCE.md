# CASE-009 Phase 0 — baseline evidence ledger

Recorded from the GitHub Actions job logs and artifact metadata on December 20, 2026 (Pacific time; December 21 UTC). This ledger is a derived engineering review, not the original NUnit XML, JSON, or artifact archive. No production changes or release qualification are authorized by this record.

- Production baseline: `abf580a4bb6afcb08079505362d251b8b994a668` (0.4.2).
- First investigation commit: `fdb6366cab01e24aaca40d605aa93af4e09732c6`; [run 50701694982](https://github.com/infoconex/copy-github-repo/actions/runs/50701694982), Linux, Pester 6.2.0: 8 failed at intended assertions, 0 passed, no other outcomes.
- Expanded investigation commit: `d81ceed09a7702484af70750d795ea0779c17896`; [run 50712689461](https://github.com/infoconex/copy-github-repo/actions/runs/50712689461), attempt 1; success means evidence collection completed, not product success.
- All three expanded jobs completed successfully; each ran 11 probes, 0 passed, 11 failed, 0 skipped, inconclusive or not run. Logs reviewed independently for intended assertion signatures.

## Retained run and artifact identifiers

| Platform | Job ID | Artifact ID | Artifact SHA-256 |
| --- | --- | --- | --- |
| Linux (first run) | 156451833336 | [17397010738](https://github.com/infoconex/copy-github-repo/actions/runs/50701694982/artifacts/17397010738) | `661f07219b0d3e431a268262a159953aca4ff78263c4f1de03d66447cd42fdc0` |
| Linux (expanded) | 156486555403 | [17401410040](https://github.com/infoconex/copy-github-repo/actions/runs/50712689461/artifacts/17401410040) | `9369266418564b18815b7423fd3379d962541d1678e1d5ed1e08b9574f9be3bf` |
| Windows | 156486555018 | [17400109430](https://github.com/infoconex/copy-github-repo/actions/runs/50712689461/artifacts/17400109430) | `de133de0dc9b34806769789f5cdcb83aad821093eea81bf222c1ad33f1b5730d` |
| macOS | 156486555379 | [17401510028](https://github.com/infoconex/copy-github-repo/actions/runs/50712689461/artifacts/17401510028) | `7d75e98e07e4799cb234ed571f90119a641fc212159d3156b5a394d825a338c2` |

Expanded archives contain summary.json, pester-results.xml, run-context.json and structure.json. GitHub metadata reports expiration January 20, 2027 UTC (January 19 Pacific). Archive bytes were not independently retrieved or hash-verified in this review; preserve original ZIPs separately before expiration. The ledger preserves reviewed observations, not a substitute for originals.

## Finding dispositions

| Finding | Evidence and classification | Residual limitation |
| --- | --- | --- |
| CGR-001 | All three platforms: rename mock invoked once rather than zero, with substituted repository identity 2002. Reproduced identity-binding defect. | Does not prove atomic identity-safe name-addressed mutation. |
| CGR-002 | Missing enabled property accepted, no exception. Reproduced fail-closed verification defect in the existing opt-in guard. | General workflow activation requires product policy; no real workflow run tested. |
| CGR-003 | Wizard message 'Repository copy complete' invoked despite requested Pages failure and intentional settings skip. Reproduced reporting defect. | Full result schema and all modes still require review. |
| CGR-004 | Premature-retry Boolean true; mock read repeated before proposed minimum for secondary limit without server timing. Reproduced conflict with GitHub rate-limit guidance; repository retry document describes current behavior. | Real headers, primary resets and CLI behavior not exercised. |
| CGR-005 | Read and mutation each invoked native command once but zero invocations matched finite positive Timeout; Git wrapper lacked Timeout and CancellationToken parameters. All three proposed-policy assertions failed on all platforms. | Existing non-functional requirements explicitly accept InfiniteTimeSpan default. Operational limitation confirmed; not a violation of approved timeout contract. Actual hang, cancellation propagation and cleanup need later tests. |
| CGR-006 | Creation success/readback failure fixture: recovery writer expected once, called zero times. Reproduced gap. | Real ambiguous mutation and durable evidence failure require later qualification. |
| CGR-007 | Installer replacement fixture: previous manifest expected present, absent. Reproduced loss of valid installation after copy failure. | Same-version custom installer only; no real installed module affected. |
| CGR-008 | Prior reviewed Monitor Dependencies runs 47853314038 and 49321698104 deliberately failed on unreviewed Pester 6.3.0 vs pinned/reviewed 6.2.0. Maintenance required; monitor failure is intentional. | Dependency upgrade/retention disposition not approved. |
| CGR-009 | AST structural baseline below. CGR-003 and CGR-012 provide concrete examples of inconsistent semantics and provenance. Maintainability concern supported, not a complexity-based defect proof. | No validated cyclomatic/cognitive complexity, duplication metric, coverage or dynamic call graph. |
| CGR-010 | Synthetic credential containment Boolean true in recovery JSON. Reproduced redaction defect. | No real token used or actual historical leak established. |
| CGR-011 | No X-GitHub-Api-Version literal in four inspected adapters on all platforms. Compatibility-policy gap observed; no wire-level API failure demonstrated. | CLI may supply a header; absent wire header currently defaults to 2022-11-28 per GitHub docs. Establish supported CLI/API versions before prescribing a pin. |
| CGR-012 | Expected-tree populated DestinationTreeSha with independent destination evidence unavailable. Reproduced provenance defect. | Fixture intentionally exercises missing evidence; normal verifier typically supplies destination tree. |

## Structural characterization

Identical on Windows, Linux and macOS: 97 module script files, 96 function definitions, 11,783 physical lines, 10,570 nonblank lines (including comments), 140 static call sites to six selected Git/native/API boundaries. Scope is src/CopyGitHubRepo .ps1/.psm1 only. Extents include documentation and blank lines; explicit static parameter names omit dynamic/splatted arguments.

| Function | Physical extent lines | Parameters |
| --- | ---: | ---: |
| Invoke-CgrRepositoryCopyWizard | 621 | 2 |
| Test-GitHubRepositoryMigration | 414 | 12 |
| New-CgrMigrationPlan | 394 | 18 |
| Copy-GitHubRepository | 386 | 24 |
| Test-CgrGitHubReleaseMigration | 355 | 11 |
| Copy-CgrApprovedGitHubRelease | 352 | 5 |
| Copy-CgrRepositorySnapshot | 347 | 7 |
| Restore-CgrGitHubPagesConfiguration | 320 | 6 |

API adapter header literal absent in Get-CgrGitHubApi.ps1, Get-CgrGitHubApiOptional.ps1, Invoke-CgrGitHubApiReadRequest.ps1 and Invoke-CgrGitHubApiMutation.ps1. Reference: [GitHub REST API versions](https://docs.github.com/en/rest/about-the-rest-api/api-versions). Reference for CGR-004: [GitHub REST rate limits](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api). These are external platform docs, not repository evidence.

## Boundaries and recommendations

Eight concerns reproduced across three platforms; one operational limitation demonstrated against a proposed policy; one structural characterization; one dependency-maintenance interpretation corrected; one compatibility-policy gap observed. No live migrations, no full project regression or coverage run in this investigation, no production changes, no release preflight. Do not merge the deliberately failing investigation suite. Adopt approved regression invariants in focused issue branches with remediation, exact-candidate qualification and retained red-to-green evidence. Resolve general workflow activation, operation-specific deadlines/cancellation and REST compatibility policies before dependent production work. Prioritize destination identity, recovery, provenance, then activation. Open PR #195 remains a release-preflight blocker.
