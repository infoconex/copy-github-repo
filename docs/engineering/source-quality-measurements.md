---
title: "Source Quality Measurements | CopyGitHubRepo"
description: "Measure PowerShell source structure reproducibly and record actual Pester test counts and existing coverage evidence by scope and commit."
---

# Source quality measurements

The measurement tool records structural observations for a clean, exact Git commit. It does not establish defects, code quality scores, or coverage from source size.

## Run the measurement

Run `./build/Measure-SourceQuality.ps1 -OutputPath TestResults/source-quality.json` from a clean checkout. To include existing categorized test evidence, first run the Unit, Integration and Contract categories using `build/Test-Project.ps1`, then supply `-TestResultsDirectory TestResults -EvidenceCommit <full-commit-sha>`. On Windows, use `-CollectCoverage` for each category and `-CoverageOnly` afterwards, then add `-RequireCoverage` to the measurement. The caller must associate the reports with that exact checkout. Fresh CI workspaces provide this association for the existing quality workflow.

The report records the commit, operating system, PowerShell version, and the pinned Pester version when test evidence is supplied. Categorized Pester NUnit XML supplies passed, failed, skipped and inconclusive counts. Windows CI supplies the existing aggregate instruction coverage summary and its command counts. Other CI platforms report test counts and leave coverage absent. The existing 65% floor remains controlled by `build/Test-Project.ps1`.

## Definitions and scope

| Measure | Definition |
| --- | --- |
| Physical lines | Lines separated by CRLF, LF or CR, with a final terminator excluded as an extra line. |
| Nonblank lines | Physical lines containing a non-whitespace character. |
| Code lines | Distinct lines containing non-comment PowerShell parser tokens with non-whitespace text. Syntax and string literals count. |
| Comment lines | Distinct lines containing non-whitespace comment token text. |
| Comment-only and mixed lines | Comment-only lines contain no code token. Mixed lines contain both and count in both totals. |
| Function extent and parameters | Each AST function definition, including nested definitions, with inclusive start/end lines and declared parameter count. |
| Boundary calls | Static command AST sites whose names match the six listed boundary commands. Dynamic invocations and runtime dispatch are excluded. |

Tracked `.ps1` and `.psm1` files are grouped into module source, the module bootstrap and root scripts, build scripts, and test scripts. Test fixtures and E2E scripts remain in the test group. Manifests, data files, investigation material, generated files and external dependencies are excluded. The report includes per-file results so later comparisons can use the same scopes and definitions.

Cyclomatic complexity, normalized duplication and executable lines of code are omitted. Parser token counts and function extents do not validate those metrics. Compare reports using the same schema, scope and tool versions, and examine version or platform differences before interpreting changes. The quality workflow uploads reports for successful platform runs without adding a coverage or complexity threshold.

## Wizard activity state

At `242a069cc22507d64c201dc6e1cadc608ca6875d`, the activity helpers stored the active sink and the renderer's timing state in module script scope. Creating a second renderer replaced the first renderer's timing table. Two renderers using the same activity name could therefore report incorrect elapsed times. The active sink now follows the invocation scope, and each renderer owns its timing state. The approved migration plan remains separate from this presentation state.

Run `./build/Compare-CgrActivityState.ps1 | ConvertTo-Json -Depth 10` from a checkout. The script compares the same four files using the PowerShell parser and the source measurement helper. The [baseline source](../../investigation/case-009/activity-state-baseline.json) records the exact commit and file contents as data. The candidate is read from the checkout.

The baseline contains seven static script-scoped variable references and variable commands across these files. The refactor removes those seven references. The report also records physical lines, code lines, function definitions, and parameters for each file. These observations describe source structure. They do not establish cyclomatic complexity, runtime concurrency, or a quality score. The isolation tests exercise nested failure and overlapping activity names. The [initial quality run](https://github.com/infoconex/copy-github-repo/actions/runs/51268788733) reproduced both failures before the fix.
