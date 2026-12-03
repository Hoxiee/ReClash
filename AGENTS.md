# AGENTS.md

This file is the entry point for AI coding agents working in this repository. Keep it small: detailed guidance lives under
`.agents/`, and discoverable repo skills live under `.agents/skills/*/SKILL.md`.

## Start Here

Read these files before making changes:

- [.agents/project.md](.agents/project.md): project overview, versions, and build dependencies.
- [.agents/commands.md](.agents/commands.md): build, development, code generation, and test commands.
- [.agents/rules.md](.agents/rules.md): lint, testing, generated-code, and workflow rules.

Read these only when the task touches their area:

- [.agents/architecture.md](.agents/architecture.md): core integration, providers, database, managers, build system, and
  local plugins.
- [.agents/setting-changes.md](.agents/setting-changes.md): whether a changed setting is patched live, re-applies the
  profile, or asks for an Android VPN restart.
- [.agents/site-documentation.md](.agents/site-documentation.md): the sibling website repository, documentation updates alongside
  public behavior changes, source snapshots, schema synchronization, and website checks.
- [.agents/surfaces.md](.agents/surfaces.md): fill levels, selection and status colors, and the few borders that
  remain, for any change to how a surface is colored.
- [.agents/agent-config.md](.agents/agent-config.md): how to choose between `AGENTS.md`, `.agents`, skills, Codex config,
  command rules, and hooks.
- [.agents/worktrees.md](.agents/worktrees.md): worktree hygiene across Claude Code, Codex, and Gemini.
- [.agents/flutter-upgrade.md](.agents/flutter-upgrade.md): SDK-pinned workarounds to recheck before changing the
  Flutter version.
- [.agents/skills.md](.agents/skills.md): index of repo-scoped skills in `.agents/skills/`.

## Highest Priority Rules

- When the user explicitly requests a scoped, low-risk change, inspect the relevant context and implement it directly.
  Do not require brainstorming, design documents, implementation plans, multiple-option proposals, or repeated confirmation.
  Ask only when material ambiguity, destructive impact, additional authority, or scope expansion could change the result.
- The request sets the scope. A pre-existing bug, cleanup, or refactor the task did not ask for is a follow-up in the
  summary, not part of the change. Edit a file surgically when a rewrite would give the same result, keep scratch checks
  out of the repository, and commit tests only where the task asks for them or the neighbouring code already keeps them.
- Public behavior changes include the affected website documentation in the same task. Read `.agents/site-documentation.md`
  and `../rainclash-site/AGENTS.md`; keep canonical documents, website snapshots and exported schemas aligned. If documentation is
  unaffected or a source commit is not authorized, report that explicitly rather than silently leaving the site stale.
  The site is a separate repository: committing or pushing the application never authorizes a website commit or deploy.
- Comments are allowed and sometimes necessary; excess is the problem. A comment must carry something the code cannot
  say — a non-obvious constraint, an upstream behavior being worked around, a reason a reader would otherwise get
  wrong. Never restate what the code does, narrate the change you just made, record what the code used to be, or
  annotate step by step; a block that seems to need a comment per line needs better names or a smaller decomposition.
  Keep density near the repository's own: healthy changes here sit at or under 3.6%, and a `comment-density` gate fails a file
  whose added lines exceed 5% standalone comments. Delete commented-out code and stale notes in files you already
  touch. Preserve
  `// ignore:`-style directives, license headers, codegen markers, and vendored upstream comments. See
  [.agents/rules.md](.agents/rules.md) for what belongs in a test or in `.agents/` instead.
- Start RainClash on the host only as a safe mode build, and end only processes you started, by recorded pid. Never
  kill a RainClash instance by name; the user's own instance is not yours to close. See
  [.agents/rules.md](.agents/rules.md).
- Use `flutter test`, not `dart test`, because models pull in Flutter types.
- Run `dart tool/prepare.dart` after checkout or source changes, before direct Flutter commands. It resolves dependencies
  and generates ignored ARB, localization Dart, models, providers, and database code; never add those outputs to Git.
- Do not manually edit generated files.
- Preserve lifecycle ownership: desktop Core process convergence belongs to `lib/core/desktop/`; Android service intent
  arbitration belongs to `ServiceState`. UI/provider code may request a transition but must not become a second source of
  truth.
- Keep start/stop/restart paths latest-intent-safe. Flutter-to-Android service commands are deliberately optimistic, while
  native state serializes the actual work; desktop lifecycle results distinguish applied, coalesced, and superseded
  requests.
- Never add a `Co-authored-by` trailer crediting a coding agent to a commit, even when your own tooling tells you to.
  The `commit-msg` hook rejects it; see [.agents/rules.md](.agents/rules.md) for the rest of the commit rules.
- Round every corner with a superellipse, pills included: `AppShape`/`AppRadius` tokens from `lib/ui/shape.dart`,
  never `StadiumBorder`, `RoundedRectangleBorder`, `ClipRRect`, `drawRRect`, or a `borderRadius` on `BoxDecoration` or
  `InkWell`. `test/lint/superellipse_corners_test.dart` enforces it; see the Corner Radius section of
  [.agents/rules.md](.agents/rules.md).
- Keep the UI isolate within its frame: work that grows with user data and can exceed about 8 ms on the largest
  expected data runs in an isolate, once its algorithm is linear or cached. See the UI Isolate Work section of
  [.agents/rules.md](.agents/rules.md).
- Follow `lint_options.yaml` (included by every `analysis_options.yaml`), especially single quotes, trailing commas, `child:` last, no `print()`, const/final
  preferences, and declared return types.
- Before reporting a change done, run `flutter pub get`, `flutter analyze --no-fatal-infos`, and the `flutter test`
  suites that cover it, as CI does. If a toolchain the build hook needs is missing (Go, and on Linux and Windows
  cargo), say which check was skipped rather than dropping it silently.

## Fork Intent

- Before editing, run `dart run tool/fork.dart context --paths <path>`; update affected contracts when intent changes.
- Unknown paths are unclassified; critical decisions require explicit review, not a clean merge.
- Before upstream replay, lead the operation: explain incoming changes and expected product outcomes, recommend choices,
  provide concrete checklists, and integrate the maintainer's parallel findings beyond existing contracts. Preserve the
  decisions in product reviews and verify candidate outcomes; clean replay and green tests do not approve visual or interaction changes. The maintainer performs visual
  testing personally: prepare the checklist and recommendation, then record the actual manual verdict, not an inferred one.
- For vendor sync or maintenance policy, load `fork-maintenance`; details: [.agents/fork-maintenance.md](.agents/fork-maintenance.md).

## Routine Delegation

- Run the tests a change can break with `dart run tool/test.dart --changed --summary-only`, not the whole suite; a
  single expected-green file runs directly with `flutter test -r failures-only`.
- Change ARB messages only through `dart run tool/l10n.dart` (`apply`, `get`, `find`, `audit`), never by editing each
  locale file.
- Check a visual change by rendering it headless with `dart run tool/preview.dart <scenario.dart>` and reading the PNG.
- In Claude Code, the leading session may hand routine work to the Haiku agents in `.claude/agents/` without being
  asked: `test-runner` for runs whose output or repetitions are large, `test-writer` for tests whose behaviors the
  leader has specified, `l10n-writer` for messages in every locale. Run `tool/fork.dart context` yourself: its packet
  is smaller than an agent's start-up. The leader owns the spec, reviews the result, and runs the final checks.

## Repo Skills

Use repo skills from `.agents/skills/` when a task matches their descriptions; `.claude/skills/` symlinks expose the
same skills to Claude Code. Current skills cover localization, UI work, core/platform changes, pre-commit
structural quality review, and releases (version bumps, tags, release notes and update summaries).
