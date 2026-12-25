# Contributing to Levit

Welcome to Levit! This directory is the single source of truth for **both human contributors and AI coding agents** working in this repository.

## Start Here

| What you need | Guide |
| :--- | :--- |
| Fast orientation, imports, everyday idioms, and anti-patterns | [Quick Reference](QUICK_REFERENCE.md) |
| Full monorepo architecture, scopes, stores, reactivity, Flutter, tasks, middleware, and tooling | [Architecture & Patterns](ARCHITECTURE_AND_PATTERNS.md) |
| SDK/FVM/Melos setup, CI & local checks, test naming rules, reports, and release checklist | [Development & Testing](DEVELOPMENT_AND_TESTING.md) |
| DartDoc contracts, `{@category ...}`, SPI/kit boundaries, change-propagation matrix, and doc checks | [Documentation Standards](DOCUMENTATION_STANDARDS.md) |
| Runnable reference applications | [`examples/`](../../examples) |
| User-facing onboarding, AI workflow, recipes, incremental adoption, stability, and SDK compatibility | [`docs/using/`](../using/ONBOARDING.md) |

> **AI coding agents:** Start with [AGENTS.md](../../AGENTS.md) and [Quick Reference](QUICK_REFERENCE.md). Open [Architecture & Patterns](ARCHITECTURE_AND_PATTERNS.md), [Development & Testing](DEVELOPMENT_AND_TESTING.md), or [Documentation Standards](DOCUMENTATION_STANDARDS.md) as needed for the task.

---

## How to Contribute

### Reporting Bugs

- Ensure the bug has not already been reported by searching GitHub [Issues](https://github.com/softilab/levit/issues).
- If none exists, [open a new issue](https://github.com/softilab/levit/issues/new) with a clear title, description, environment details, and a minimal code sample or executable test case.

### Suggesting Enhancements

- Open a new issue with the **enhancement** label.
- Explain the problem clearly and why the change benefits Levit users without bloating the core runtime.

Contributors can also add a Markdown proposal in [`docs/proposals/`](../proposals/).
Describe the problem, show how the change would work, and explain the tradeoffs
and impact on existing applications.

### Pull Request Checklist

1. Fork the repository and create your branch from `main`.
2. Add or update tests following the [Testing & Semantic Naming Rules](DEVELOPMENT_AND_TESTING.md#testing--semantic-naming-rules).
3. Update all affected docs (inline DartDoc, package READMEs, examples, guides, and skills) following the [Change-Propagation Matrix](DOCUMENTATION_STANDARDS.md#change-propagation-matrix).
4. Run formatting, analysis, doc validation, and tests before opening the PR (see [Running Checks](DEVELOPMENT_AND_TESTING.md#running-checks)).

---

## Code of Conduct

By participating in this project, you are expected to uphold our Code of Conduct. Please act professionally and respectfully at all times.

## License

By contributing, you agree that your contributions will be licensed under the repository's [MIT License](../../LICENSE).
