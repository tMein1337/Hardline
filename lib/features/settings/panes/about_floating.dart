// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

part of 'about_pane.dart';

/// What the aside shows for each row of Legal.
enum _AboutDoc { notice, license, source, thirdParty, privacy, security }

/// The floating layouts' About page, after the design board: the rows under
/// Legal select, and the aside shows a short card for the selected one with
/// a way to read it in full.
///
/// The copyright and no-warranty notice are the first Legal row. The AGPL's
/// "Appropriate Legal Notices" are met by a prominent item in a list of
/// options, which this is.
class _FloatingAbout extends StatefulWidget {
  const _FloatingAbout();

  @override
  State<_FloatingAbout> createState() => _FloatingAboutState();
}

class _FloatingAboutState extends State<_FloatingAbout> {
  _AboutDoc _doc = _AboutDoc.privacy;

  static String get _shortCommit =>
      kBuildCommit.length >= 7 ? kBuildCommit.substring(0, 7) : kBuildCommit;

  static String get _sourceLine => kHasExactSource
      ? [
          if (kBuildTag != 'unknown') 'Tag $kBuildTag',
          'commit $_shortCommit on GitHub',
        ].join(' · ')
      : 'Development build: opens the repository';

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final note = text.timestamp.copyWith(color: colors.textMuted, height: 1.6);

    Widget row(_AboutDoc doc, String badge, String title, String sub) =>
        _LegalRow(
          key: Key('about_${doc.name}'),
          badge: badge,
          title: title,
          subtitle: sub,
          selected: _doc == doc,
          onTap: () => setState(() => _doc = doc),
        );

    return SettingsPane(
      title: 'About',
      description: 'Version, licences and where to find the source.',
      aside: _DocAside(doc: _doc),
      children: [
        SettingsAsideCard(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              const HardlineMark(),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      kAppName,
                      style: text.title.copyWith(
                        fontSize: text.sized(17),
                        color: colors.textHeader,
                      ),
                    ),
                    const SizedBox(height: 2),
                    SelectableText(
                      'Version $kVersionLine · $kLicenseSpdx',
                      style: text.timestamp.copyWith(
                        fontSize: text.sized(12.5),
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        const SettingsLabel('Legal'),
        row(
          _AboutDoc.notice,
          '©',
          'Copyright and warranty',
          'No warranty, free to share under the AGPL',
        ),
        row(
          _AboutDoc.license,
          'GPL',
          'View GNU AGPLv3 License',
          'The full licence text, bundled with this build',
        ),
        row(
          _AboutDoc.source,
          '</>',
          'Source code for this version',
          _sourceLine,
        ),
        row(
          _AboutDoc.thirdParty,
          'OSS',
          'Open-source / third-party licenses',
          'Every component in this build, with its own licence',
        ),
        row(
          _AboutDoc.privacy,
          'P',
          'Privacy information',
          'What is stored locally, and what is sent where',
        ),
        row(
          _AboutDoc.security,
          '!',
          'Report a security issue',
          'Private disclosure, not a public issue',
        ),
        const SizedBox(height: 22),
        const SettingsLabel('Help'),
        _LegalRow(
          key: const Key('about_report_problem'),
          badge: '?',
          title: 'Report a problem',
          subtitle: 'Opens a GitHub issue, with the app log if you want',
          selected: false,
          onTap: () => showBugReport(context),
        ),
        const SizedBox(height: 22),
        const SettingsLabel('Build'),
        SettingsAsideCard(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (label, value) in [
                ('Version', kAppVersion),
                ('Commit', kHasExactSource ? _shortCommit : kBuildCommit),
                ('Tag', kBuildTag),
                ('Built', buildTimestamp),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 122,
                        child: Text(
                          label,
                          style: text.timestamp.copyWith(
                            fontSize: text.sized(12.5),
                            color: colors.textMuted,
                          ),
                        ),
                      ),
                      Expanded(
                        child: SelectableText(
                          value,
                          style: text.timestamp.copyWith(
                            fontSize: text.sized(12.5),
                            color: colors.textHeader,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            key: const Key('about_copy_build'),
            onPressed: () => _copyBuildInfo(context),
            child: const Text('Copy build info'),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Independent project. Not affiliated with the Matrix.org Foundation '
          'or any other organisation.',
          style: note,
        ),
      ],
    );
  }

  static Future<void> _copyBuildInfo(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await Clipboard.setData(
      ClipboardData(
        text:
            '$kAppName $kAppVersion\n'
            'Commit: $kBuildCommit\n'
            'Tag: $kBuildTag\n'
            'Built: $buildTimestamp',
      ),
    );
    messenger?.showSnackBar(
      const SnackBar(content: Text('Build info copied.')),
    );
  }
}

class _LegalRow extends StatefulWidget {
  const _LegalRow({
    super.key,
    required this.badge,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final String badge;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_LegalRow> createState() => _LegalRowState();
}

class _LegalRowState extends State<_LegalRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final fill = widget.selected
        ? 0.06
        : _hovered
        ? 0.035
        : 0.0;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: ShapeDecoration(
            color: colors.textHeader.withValues(alpha: fill),
            shape: context.shapes.rounded(10),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  color: colors.textHeader.withValues(alpha: 0.1),
                  shape: context.shapes.rounded(10),
                ),
                child: Text(
                  widget.badge,
                  style: text.buttonLabel.copyWith(
                    fontSize: text.sized(11.5),
                    fontWeight: FontWeight.w700,
                    color: colors.textHeader,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: text.messageBody.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colors.textHeader,
                      ),
                    ),
                    Text(
                      widget.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.timestamp.copyWith(color: colors.textMuted),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, size: 18, color: colors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// The aside: a short card for the selected document, and the way to all of
/// it.
class _DocAside extends StatelessWidget {
  const _DocAside({required this.doc});

  final _AboutDoc doc;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final note = text.timestamp.copyWith(color: colors.textMuted, height: 1.6);
    final short = _FloatingAboutState._shortCommit;

    final (String title, String file, List<String> lines) = switch (doc) {
      _AboutDoc.notice => (
        'Copyright and warranty',
        kLicenseSpdx,
        const [kCopyright, kWarrantyNotice],
      ),
      _AboutDoc.license => (
        'GNU AGPLv3 License',
        'LICENSE',
        const [
          'GNU Affero General Public License, version 3 or later.',
          'The full text comes with this build.',
        ],
      ),
      _AboutDoc.source => (
        'Source code for this version',
        kHasExactSource
            ? [if (kBuildTag != 'unknown') kBuildTag, short].join(' · ')
            : 'Development build',
        [
          if (kHasExactSource)
            kBuildTag != 'unknown'
                ? 'This build was made from tag $kBuildTag, commit $short.'
                : 'This build was made from commit $short.'
          else
            'This build does not say which commit it was made from.',
          'git clone $kRepositoryUrl',
          if (kHasExactSource) 'git checkout $kBuildCommit',
          'Build steps: README.md in the repository.',
        ],
      ),
      _AboutDoc.thirdParty => (
        'Open-source / third-party licenses',
        'Every component',
        const [
          'Hardline is built from many open-source components.',
          'Each keeps its own licence.',
        ],
      ),
      _AboutDoc.privacy => (
        'Privacy information',
        'PRIVACY.md',
        const [
          'What is stored on this computer',
          'Everything Hardline keeps stays in your own user profile.',
          'What is sent where',
          'Your homeserver and its call server, and GitHub for update '
              'checks. The developer receives nothing.',
        ],
      ),
      _AboutDoc.security => (
        'Report a security issue',
        'SECURITY.md',
        const [
          'Please report privately, not as a public issue.',
          'Use GitHub’s private vulnerability reporting on the repository.',
        ],
      ),
    };

    final buttons = switch (doc) {
      _AboutDoc.source => [
        if (kHasExactSource)
          TextButton(
            key: const Key('about_copy_commit'),
            onPressed: () => _copy(context, kBuildCommit, 'Commit copied.'),
            child: const Text('Copy commit'),
          ),
        FilledButton(
          key: const Key('about_open_source'),
          onPressed: () => AboutPane._open(context, kSourceUrlForThisBuild),
          child: const Text('Open on GitHub ↗'),
        ),
      ],
      _AboutDoc.security => [
        TextButton(
          onPressed: () => AboutPane._copy(context, kSecurityUrl),
          child: const Text('Copy link'),
        ),
        FilledButton(
          key: const Key('about_open_security'),
          onPressed: () => AboutPane._open(context, kSecurityUrl),
          child: const Text('Open on GitHub ↗'),
        ),
      ],
      _AboutDoc.thirdParty => [
        FilledButton(
          key: const Key('about_read_full'),
          onPressed: () => showLicensePage(
            context: context,
            applicationName: kAppName,
            applicationVersion: kVersionLine,
            applicationLegalese: '$kCopyright\n\n$kThirdPartyNotice',
          ),
          child: const Text('Read in full'),
        ),
      ],
      _AboutDoc.notice => [
        FilledButton(
          onPressed: () => DocumentViewer.open(
            context,
            title: 'GNU Affero General Public License v3',
            assetPath: 'LICENSE',
            externalUrl: kLicenseUrl,
            stopAfter: 'END OF TERMS AND CONDITIONS',
          ),
          child: const Text('Read the licence'),
        ),
      ],
      _AboutDoc.license => [
        TextButton(
          onPressed: () => AboutPane._open(context, kLicenseUrl),
          child: const Text('Open on gnu.org ↗'),
        ),
        FilledButton(
          key: const Key('about_read_full'),
          onPressed: () => DocumentViewer.open(
            context,
            title: 'GNU Affero General Public License v3',
            assetPath: 'LICENSE',
            externalUrl: kLicenseUrl,
            stopAfter: 'END OF TERMS AND CONDITIONS',
          ),
          child: const Text('Read in full'),
        ),
      ],
      _AboutDoc.privacy => [
        TextButton(
          onPressed: () => AboutPane._open(context, kPrivacyUrl),
          child: const Text('Open on GitHub ↗'),
        ),
        FilledButton(
          key: const Key('about_read_full'),
          onPressed: () => DocumentViewer.open(
            context,
            title: 'Privacy information',
            assetPath: 'PRIVACY.md',
            externalUrl: kPrivacyUrl,
          ),
          child: const Text('Read in full'),
        ),
      ],
    };

    return Column(
      key: const Key('about_aside'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsLabel(title),
        SettingsAsideCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: text.messageBody.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.textHeader,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    file,
                    style: text.timestamp.copyWith(color: colors.textMuted),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              for (final line in lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: SelectableText(
                    line,
                    style: line.startsWith('git ')
                        ? text.timestamp.copyWith(
                            fontFamily: AppTypography.monoFamily,
                            fontFamilyFallback:
                                AppTypography.monoFamilyFallback,
                            color: colors.textHeader,
                          )
                        : text.messageBody.copyWith(color: colors.textPrimary),
                  ),
                ),
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: buttons,
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(switch (doc) {
          _AboutDoc.source =>
            '• Opens this exact commit on GitHub, so the code matches this '
                'build.',
          _AboutDoc.security =>
            '• Include the version from Build below and steps to reproduce.',
          _AboutDoc.notice =>
            '• The licence says what you may do with Hardline and its source.',
          _ => '• Read in full shows the text from this build, with search.',
        }, style: note),
      ],
    );
  }

  static Future<void> _copy(
    BuildContext context,
    String value,
    String done,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await Clipboard.setData(ClipboardData(text: value));
    messenger?.showSnackBar(SnackBar(content: Text(done)));
  }
}
