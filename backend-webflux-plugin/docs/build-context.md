# Build context

History and rationale that would otherwise end up inside skill or agent instructions. Instructions keep
the rule and a one-line reason; the story behind the rule goes here.

## 2026-11-06 — 0.3.0 design (multi-module extension)

Fit test on 2026-10-19 (ELS-4167): headless, plugin at `9c11175`, a multi-module Gradle target on
Spring Boot 3.2 with the MyBatis 3.0.x starter. Two runs, 9 + 20 turns, $1.84 + $2.59, no Gradle task
run. The stops were in `be-init` (no module setting, versions only in the root build file, unprefixed
Gradle commands, a question on a mixed web layer), `be-crud` (a dependency set that requires Boot 4) and
`be-plan` (reads a planning-plugin spec, not ticket text). The fit table and survey are kept on
ELS-4416, not in this repository.

A real ticket in the same weeks ran `be-code` → `be-verify` → `be-review` → `be-fix` on that stack with the config
corrected by hand (ELS-3869). Decisions 9–15 follow from these two runs.

Steps 1 and 2 in `docs/design/multi-module-extension.md` §5 append their two runs here.

## 2026-12-24 — step 1, module scope (Decisions 10, 11, 13, 14; ELS-4418)

What ran, with no Claude session in it:

- `examples/employee-service`, a copy with no `module`: the five gate rows of `be-verify` run by hand,
  all exit 0; 22 of 22 tests; 96.3% lines; the tree hash was the same before and after the rows.
- `source-tree-hash.sh` and `gradle-projects.sh` on small generated builds, 28 cases, all as expected:
  dependency and transitive dependency, unrelated module, root `project(':x') {}` block, relocated
  directory, nested path in the Kotlin DSL, included build (source, version catalog, build output, a
  source package named `build`, outside the repository), type-safe accessor, non-literal argument,
  `buildSrc/` and `gradle/` scripts, unknown module, staged form, no git repository. A build with no
  `module`, no `libs/` and no included build keeps the hash 0.2.4 gave it.
- A scratch clone of a multi-module target with 18 subprojects: the module's closure is the module and
  the 7 projects it depends on, all declared in the root build file. An edit in a dependency, in the root
  `libs/` and in the module changes the hash; an edit in an unrelated module does not.

What the target showed: it declares its project dependencies in root `project(':x') {}` blocks and has
external dependencies in the root `subprojects {}` block. Decision 13 as first written would have missed
the first and forced the full hash on the second; see its amendment.

Still to run before this step closes: the two headless runs of design section 5 step 1 (`be-verify` on the
sample; `be-init --module` then `be-verify` on the scratch clone). Add their turns and cost here.
