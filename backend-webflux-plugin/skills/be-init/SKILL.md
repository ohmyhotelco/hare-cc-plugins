---
name: be-init
description: Initialize Backend WebFlux Plugin configuration for the current project.
argument-hint: "[--module <:gradle-project-path>]"
user-invocable: true
allowed-tools: Read, Write, Glob, Bash
---

# Initialize Backend WebFlux Plugin

Set up the Backend WebFlux Plugin configuration for this project.

## Instructions

### Step 1: Check Existing Configuration

1. Check if `.claude/backend-webflux-plugin.json` already exists in the current project directory
2. If it exists, read the current configuration and show it to the user:
   > "Backend WebFlux Plugin is already configured:"
   > ```json
   > { current config contents }
   > ```
   > "Do you want to reconfigure? This will overwrite the existing settings."
3. When the new `module` (Step 1.5) differs from the configured one, the same question also lists the progress records in `{workDocDir}/.progress/*.json` whose `module` is not the new one (a record without the field belongs to the module configured until now) and says: "These records stop counting as current until the config names their module again." One config holds one module; a developer who works in two runs `be-init` when switching
4. If the user declines, stop here

### Step 1.5: Choose the Module

A multi-module build needs to know which subproject the gates build and count (`docs/decisions.md` Decision 10).

1. `--module <path>` given: use it. The value is the Gradle project path (`:orders-api`, `:services:orders`), not a directory; add the leading colon when it is missing
2. Not given: run `bash ${CLAUDE_PLUGIN_ROOT}/scripts/gradle-projects.sh list`. When it prints projects, show them and ask which one this config is for, or none (the whole build, as in a single-module project). When it fails because there is no settings file, or prints nothing, there is no module: do not ask
3. With a module, `moduleDir` is the output of `bash ${CLAUDE_PLUGIN_ROOT}/scripts/gradle-projects.sh dir <path>`. A non-zero exit means settings does not include that project or its directory cannot be read: **stop, write no config**, and show the script's message with the list from item 2
4. `taskPrefix` is `module` + `:` (`:services:orders:`). Without a module, `moduleDir` and `taskPrefix` are empty and `module` is left out of the config

Run these from the Gradle root. In the steps below `{moduleDir}/` is nothing when `moduleDir` is empty.

### Step 2: Auto-Detect Project Settings

Scan the project to detect settings automatically. "The build file" is `{moduleDir}/build.gradle(.kts)`; with a module, a value it does not declare is looked up in the root build file too (`buildscript {}`, `ext`, `subprojects {}`, `allprojects {}`, and the `project('<module>') {}` block), because a multi-module build often sets versions, plugins and shared dependencies there:

1. **Build tool**: Look for `build.gradle.kts` (gradle-kotlin) or `build.gradle` (gradle-groovy), in the module and then at the root. A `pom.xml` with neither → **stop, write no config**: every gate row in this plugin is a Gradle task (`classes`, `checkstyleMain`, `jacocoTestReport`, `--tests`), so a Maven project would be configured "successfully" and fail every gate — say so and stop.
2. **Java version**: Parse whichever build file was detected in item 1:
   - `build.gradle.kts` (gradle-kotlin): `java.toolchain.languageVersion` or `sourceCompatibility`
   - `build.gradle` (gradle-groovy): same keys, Groovy syntax (`sourceCompatibility = '21'` or `languageVersion = JavaLanguageVersion.of(21)`)
   - `java { sourceCompatibility = JavaVersion.VERSION_21 }` counts, in the module file or a root `subprojects {}` / `allprojects {}` block
   - If neither file declares it, leave it undetected — do not guess a version from an unrelated file.
3. **Spring Boot version**: Parse whichever build file was detected in item 1:
   - `build.gradle.kts` / `build.gradle`: the `org.springframework.boot` entry in the plugins block, or in the root file the version of `spring-boot-gradle-plugin` on the `buildscript` classpath (a variable such as `springBootVersion` in `ext` is followed to its value)
   - If neither file declares it, leave it undetected — do not guess a version from an unrelated file.
4. **Base package**: Find the first directory level under `{moduleDir}/src/main/java/` that contains `.java` files
5. **Data profile**: Check dependencies for `spring-boot-starter-data-r2dbc` (→ `r2dbc` present) and `mybatis-spring-boot-starter` (→ `mybatis` present; on Boot 4 it must be the `4.x` line — a `3.0.x` starter is a Boot 3 artifact, so warn in Step 3 when the versions disagree). Both present → `"both"`. Only one present → that profile. Neither present → default `"both"` (plugin default, see `docs/decisions.md` Decision 1)
6. **Web layer**: Check for `RouterFunction` bean definitions vs `@RestController` usage in existing source.
   - Project is empty (no source found yet) → default `"functional"`, no warning needed.
   - One style clearly dominates → that style wins, no warning needed.
   - Both styles are present in meaningful numbers → `"functional"`, and say why with the detected values: the setting governs new domains, and a new file in an existing domain keeps the style that domain already uses (`docs/decisions.md` Decision 11). No extra question.
7. **Database**: Check dependencies for `mysql-connector-j` / `io.asyncer:r2dbc-mysql` (mysql, default) or `h2` (the sample's stand-in). An `io.asyncer:r2dbc-mysql` below `1.4.2` is a Boot-3 line — warn in Step 3 (the same way item 5 warns on a 3.0.x MyBatis starter); `be-crud` Step 3 stops on it. Any other vendor's driver (PostgreSQL, MariaDB, …) → **stop, write no config**: `be-crud` emits MySQL DDL and requires the MySQL drivers, so the project would be configured and then given SQL its database rejects
8. **Migration**: Check for a `{moduleDir}/src/main/resources/migration/` directory (manual-sql, default) or a migration-runner dependency (only if the project has explicitly opted into one). A runner changes nothing about generation — `be-crud` always writes plain SQL under `{moduleDir}/src/main/resources/migration/` and never registers it — so warn in Step 3: a Flyway project points its runner there (`spring.flyway.locations=classpath:migration`), a Liquibase project includes each file in its changelog itself
9. **Checkstyle**: `true` when the `checkstyle` plugin is applied in the build file. The file is `config/checkstyle/checkstyle.xml` at the Gradle root for every subproject, unless the module's build sets `configDirectory`, `config` or `configFile`. If the plugin is applied but that file is missing, offer to write the file from `${CLAUDE_PLUGIN_ROOT}/templates/checkstyle-config.md` (that is the only place it is scaffolded; without it `checkstyleMain` fails on a missing config). A project that has its own file keeps it — the reviewer judges by the project's file
10. **Coverage**: `true` only when the `jacoco` plugin is applied in the build file. Nothing in this plugin adds it, and with `coverage: true` on a project without it `be-verify`'s Coverage row fails (`jacocoTestReport` not found) and so does `Overall` — on every run. Absent → `false`, and tell the user in Step 3 how to enable it: the Gradle block in `${CLAUDE_PLUGIN_ROOT}/templates/coverage-gate.md`, then re-run `be-init`
11. **Lombok**: Check if `lombok` is in dependencies
12. **Gradle command**: `./gradlew` when the wrapper exists, else `gradle` — the invocation every task-level gate row (`classes`, `checkstyleMain`, `jacocoTestReport`, `--tests`) is built on. **No build file at all** (fresh repository): `./gradlew` — Spring Initializr ships the wrapper, and a `gradle` baked in now would run the system Gradle (absent, or a different version) against the project created next. Appending a task to the *build* command would run the full `build` every time and misattribute one failure to every row
13. **Build command**: `{gradleCommand} {taskPrefix}build` (`./gradlew :orders-api:build`; `./gradlew build` without a module)
14. **Test command**: `{gradleCommand} {taskPrefix}test`

### Step 3: Confirm with User

Present detected values and ask the user to confirm or override:

> "Detected project settings:"
> ```
> Module:            {module and its directory; the line is left out without a module}
> Java Version:      {detected or "21"}
> Spring Boot:       {detected or "unknown"}
> Build Tool:        {detected}
> Base Package:      {detected or "com.example"}
> Data Profile:      {detected or "both"}   (r2dbc | mybatis | both — see docs/decisions.md)
> Web Layer:         {detected or "functional"}   (functional | annotated)
> Database:          {detected or "mysql"}
> Migration:         {detected or "manual-sql"}
> Checkstyle:        {detected or false}
> Coverage:          {detected or false}   (report-only JaCoco gate — see docs/decisions.md Decision 6)
> Lombok:            {detected or false}
> Architecture:      cqrs (default)
> Work Doc Dir:      work/features (default)
> Working Language:  en (default)
> ```
> "Would you like to change any of these values?"

If the user wants changes, ask for specific values. Accept the following for architecture: `cqrs` (default).

For working language, accept: `en` (English), `ko` (Korean), `vi` (Vietnamese).

#### Worked example — clean detection

A project with `build.gradle.kts`, `spring-boot-starter-data-r2dbc` only, no
`@RestController` usage, and `io.asyncer:r2dbc-mysql` in dependencies produces:

> "Detected project settings:"
> ```
> Java Version:      21
> Spring Boot:       4.0.2
> Build Tool:        gradle-kotlin
> Base Package:      com.example.demo
> Data Profile:      r2dbc   (r2dbc | mybatis | both — see docs/decisions.md)
> Web Layer:         functional   (functional | annotated)
> Database:          mysql
> Migration:         manual-sql
> Checkstyle:        true
> Coverage:          true   (report-only JaCoco gate — see docs/decisions.md Decision 6)
> Lombok:            true
> Architecture:      cqrs (default)
> Work Doc Dir:      work/features (default)
> Working Language:  en (default)
> ```
> "Would you like to change any of these values?"

The user replies "looks good" → proceed to Step 4 with these values as-is.

#### Worked example — edge cases

**No build file present** (fresh/empty repository): every build-file-derived field
(`javaVersion`, `springBootVersion`, `buildTool`, `buildCommand`, `testCommand`) has
no detected value. Present the plugin defaults explicitly instead of leaving fields
blank, and say so:

> "No `build.gradle.kts` or `build.gradle` found — this looks like a new project. Using
> plugin defaults below; correct any that don't match your plan. Note: `be-crud` scaffolds
> **into** an existing Spring Boot WebFlux project — it writes sources and a migration, not
> a build file, wrapper or application class. Create the project first (Spring Initializr:
> WebFlux + the starters for your data profile — `spring-boot-starter-data-r2dbc` +
> `io.asyncer:r2dbc-mysql:1.4.3`, and/or `mybatis-spring-boot-starter:4.x` + `mysql-connector-j` —
> plus `com.github.f4b6a3:uuid-creator`, and the test starters the generated tests compile against:
> `spring-boot-starter-test`, `spring-boot-starter-webflux-test`, `reactor-test`, and
> `spring-boot-starter-data-r2dbc-test` / `mybatis-spring-boot-starter-test`), then run `be-crud`:"
> ```
> Java Version:      21 (default, undetected)
> Spring Boot:       4.0.2 (default, undetected)
> Build Tool:        gradle-kotlin (default, undetected)
> Gradle Command:    ./gradlew (Initializr ships the wrapper)
> ...
> ```

**Mixed web-layer usage** (per Step 2 item 6): the confirmation table shows
`Web Layer: functional`, with one line under it:

> "Both `RouterFunction` and `@RestController` classes exist here. New domains will use
> `functional`; a new file in an existing domain follows that domain's style."

### Step 4: Write Configuration

Write `.claude/backend-webflux-plugin.json`:

```json
{
  "javaVersion": "{value}",
  "springBootVersion": "{value}",
  "buildTool": "{value}",
  "gradleCommand": "{value}",
  "buildCommand": "{value}",
  "testCommand": "{value}",
  "basePackage": "{value}",
  "module": "{value}",
  "moduleDir": "{value}",
  "taskPrefix": "{value}",
  "sourceDir": "{moduleDir}/src/main/java",
  "testDir": "{moduleDir}/src/test/java",
  "architecture": "{value}",
  "dataProfile": "{value}",
  "webLayer": "{value}",
  "database": "{value}",
  "migration": "{value}",
  "checkstyle": {value},
  "coverage": {value},
  "lombokEnabled": {value},
  "workDocDir": "{value}",
  "workingLanguage": "{value}"
}
```

Without a module, leave the `module` line out, write `moduleDir` and `taskPrefix` as `""`, and write `sourceDir` and `testDir` as `src/main/java` and `src/test/java`.

After the Write tool call returns, read `.claude/backend-webflux-plugin.json` back and
confirm its contents match what was just written. This is the evidence Step 7's
success message relies on — do not skip it. If the write failed or the read-back
doesn't match, stop and report the error instead of proceeding to Step 5.

### Step 5: Set Up Work Document Directory

1. If `{workDocDir}` does not exist, create it

### Step 6: Add Gradle Permission

Check `.claude/settings.json` for Bash permissions. If `{gradleCommand} *` is not in the allow list, inform the user (`./gradlew *` for a wrapper project, `gradle *` when `gradleCommand` is `gradle` — an entry for the wrong one covers none of the gate commands):

> "To enable Gradle commands, add this to your `.claude/settings.json` permissions.allow:"
> ```
> "Bash({gradleCommand} *)"
> ```

### Step 7: Confirmation

Only reached if the Step 4 read-back succeeded. Display final configuration summary:

> "Backend WebFlux Plugin initialized successfully."
> "Configuration saved to `.claude/backend-webflux-plugin.json`."
> "Data profile: {dataProfile}. Web layer: {webLayer}. See `docs/decisions.md` if you want the rationale behind these defaults before changing them."
>
> "Available skills:"
>
> Core pipeline:
> - `/backend-webflux-plugin:be-plan` — Spec → backend plan.json
> - `/backend-webflux-plugin:be-crud` — CQRS CRUD scaffold
> - `/backend-webflux-plugin:be-code` — TDD feature implementation
> - `/backend-webflux-plugin:be-verify` — Verification gate (build + checkstyle + tests + coverage)
> - `/backend-webflux-plugin:be-review` — Multi-dimension code review
> - `/backend-webflux-plugin:be-fix` — TDD-disciplined review fix
> - `/backend-webflux-plugin:be-commit` — Smart commit
>
> Utility:
> - `/backend-webflux-plugin:be-build` — Build + auto-fix
> - `/backend-webflux-plugin:be-debug` — Systematic debugging
> - `/backend-webflux-plugin:be-recall` — Rules reference
> - `/backend-webflux-plugin:be-progress` — Progress dashboard
>
> Standalone audits:
> - `/backend-webflux-plugin:be-data` — R2DBC / MyBatis data-layer audit
> - `/backend-webflux-plugin:be-api-review` — API contract audit
> - `/backend-webflux-plugin:be-clean-code` — Clean code audit
> - `/backend-webflux-plugin:be-logging` — Logging audit
> - `/backend-webflux-plugin:be-test-review` — Test quality audit
> - `/backend-webflux-plugin:be-security` — Security audit
> - `/backend-webflux-plugin:be-integrate-review` — Vendor/outbound-integration audit
