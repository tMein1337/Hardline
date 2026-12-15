<!--
SPDX-FileCopyrightText: 2026 Mein1337
SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Contributing to Hardline

**By submitting a contribution, you agree that it is licensed under
`AGPL-3.0-or-later`, and you confirm that you have the right to submit it.**
You keep your copyright.

```sh
flutter pub get
flutter run -d windows
```

Before a pull request, these must pass:

```sh
flutter analyze
flutter test
dart run tool/generate_third_party_notices.dart --check
```

Translations: [docs/translating.md](docs/translating.md).

Security problems: not as a public issue, see [`SECURITY.md`](SECURITY.md).

Setup requirements, integration tests, license headers, dependencies and house
style: [docs/development.md](docs/development.md).
