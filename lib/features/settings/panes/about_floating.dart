// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

part of 'about_pane.dart';

/// What the aside shows for each row of Legal.
enum _AboutDoc { notice, license, source, thirdParty, privacy, security }

/// The floating layouts' About page, after the design board: the rows under
/// Legal select, and the aside shows a short card for the selected one with
/// a way to read it in full. Without room for an aside the same text opens
/// right under its row instead, on one surface with it, where the click that
/// opened it can be seen to have done something.
///
/// The copyright and no-warranty notice are the first Legal row. The AGPL's
/// "Appropriate Legal Notices" are met by a prominent item in a list of
/// options, which this is.
class _FloatingAbout extends StatefulWidget {
  const _FloatingAbout({required this.releaseUrl});

  /// The page of the release this build was made from, or null for no link.
  final String? releaseUrl;

  @override
  State<_FloatingAbout> createState() => _FloatingAboutState();
}

class _FloatingAboutState extends State<_FloatingAbout> {
  /// The row that was picked, or null for none: the aside then shows
  /// [_AboutDoc.privacy], and without an aside every row is closed.
  _AboutDoc? _picked;

  /// Around each row and the text open under it, to scroll both into view.
  final _rowKeys = {for (final doc in _AboutDoc.values) doc: GlobalKey()};

  void _pick(_AboutDoc doc, {required bool side}) {
    // Next to the page there is always a card; under its row the text can be closed.
    setState(() => _picked = !side && _picked == doc ? null : doc);
    if (side || _picked == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(doc));
  }

  /// Kept free above and below what [_reveal] scrolls to. Above, the settings
  /// screen's Esc pill reaches 48 px down over the pane, and in a narrow window
  /// over the row's arrow; a phone has no pill.
  static const _revealMargin = 12.0;
  static const _revealBelowEsc = 56.0;

  /// Scrolls just far enough to show the open text, but never so far that its
  /// row leaves the top.
  void _reveal(_AboutDoc doc) {
    final open = _rowKeys[doc]!.currentContext;
    final box = open?.findRenderObject();
    if (open == null || box == null) return;
    final position = Scrollable.of(open).position;
    final viewport = RenderAbstractViewport.of(box);
    final top =
        viewport.getOffsetToReveal(box, 0).offset -
        (isPhoneLayout(context) ? _revealMargin : _revealBelowEsc);
    final bottom = viewport.getOffsetToReveal(box, 1).offset + _revealMargin;
    final target = math
        .min(math.max(position.pixels, bottom), top)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    if (target == position.pixels) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      position.jumpTo(target);
    } else {
      position.animateTo(
        target,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    }
  }

  static String get _shortCommit =>
      kBuildCommit.length >= 7 ? kBuildCommit.substring(0, 7) : kBuildCommit;

  static String get _sourceLine => kHasExactSource
      ? [
          if (kBuildTag != 'unknown') l10n.tagBuildTag(kBuildTag),
          l10n.commitShortCommitGitHub(_shortCommit),
        ].join(' · ')
      : l10n.developmentBuildOpensRepository;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) =>
          _page(context, side: SettingsPane.fitsAside(constraints.maxWidth)),
    );
  }

  Widget _page(BuildContext context, {required bool side}) {
    final colors = context.colors;
    final text = context.text;
    final note = text.timestamp.copyWith(color: colors.textMuted, height: 1.6);

    final shown = side ? _picked ?? _AboutDoc.privacy : _picked;

    Widget row(_AboutDoc doc, String badge, String title, String sub) {
      final open = !side && shown == doc;
      return Padding(
        key: _rowKeys[doc],
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: colors.textHeader.withValues(alpha: open ? 0.06 : 0),
            shape: context.shapes.rounded(open ? 14 : 10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _LegalRow(
                key: Key('about_${doc.name}'),
                badge: badge,
                title: title,
                subtitle: sub,
                selected: side && shown == doc,
                expanded: side ? null : open,
                margin: EdgeInsets.zero,
                onTap: () => _pick(doc, side: side),
              ),
              if (open)
                Padding(
                  // In line with the row's title; a phone needs the width.
                  padding: EdgeInsets.fromLTRB(
                    isPhoneLayout(context) ? 14 : 54,
                    4,
                    14,
                    14,
                  ),
                  child: _DocCard(doc: doc, underRow: true),
                ),
            ],
          ),
        ),
      );
    }

    return SettingsPane(
      title: l10n.about,
      description: l10n.versionLicencesWhereFind,
      aside: side ? _DocCard(doc: shown!) : null,
      children: [
        _VersionCard(releaseUrl: widget.releaseUrl),
        const SizedBox(height: 22),
        SettingsLabel(l10n.legal),
        row(
          _AboutDoc.notice,
          '©',
          l10n.copyrightWarranty,
          l10n.noWarrantyFreeShare,
        ),
        row(
          _AboutDoc.license,
          'GPL',
          l10n.viewGNUAGPLv3License,
          l10n.fullLicenceTextBundled,
        ),
        row(_AboutDoc.source, '</>', l10n.sourceCodeVersion, _sourceLine),
        row(
          _AboutDoc.thirdParty,
          'OSS',
          l10n.openSourceThirdParty,
          l10n.everyComponentBuildOwn,
        ),
        row(
          _AboutDoc.privacy,
          'P',
          l10n.privacyInformation,
          l10n.whatStoredLocallyWhat,
        ),
        row(
          _AboutDoc.security,
          '!',
          l10n.reportSecurityIssue,
          l10n.privateDisclosureNotPublic,
        ),
        const SizedBox(height: 22),
        SettingsLabel(l10n.help),
        _LegalRow(
          key: const Key('about_report_problem'),
          badge: '?',
          title: l10n.reportProblem,
          subtitle: l10n.opensGitHubIssueApp,
          selected: false,
          onTap: () => showBugReport(context),
        ),
        // The phone layout has no tour: its cards are not where it points.
        // Nor has a chat window: the tour would run in the main window,
        // behind this one.
        if (!isPhoneLayout(context) && !ChatWindowScope.of(context))
          _LegalRow(
            key: const Key('about_take_tour'),
            badge: '→',
            title: l10n.takeTheTour,
            subtitle: l10n.takeTheTourSubtitle,
            selected: false,
            onTap: () {
              final tour = ProviderScope.containerOf(
                context,
                listen: false,
              ).read(tourProvider.notifier);
              Navigator.of(context).maybePop();
              tour.start();
            },
          ),
        const SizedBox(height: 22),
        SettingsLabel(l10n.build),
        SettingsAsideCard(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (label, value) in [
                (l10n.version, kAppVersion),
                (l10n.commit, kHasExactSource ? _shortCommit : kBuildCommit),
                (l10n.tag, kBuildTag),
                (l10n.built, buildTimestamp),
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
            child: Text(l10n.copyBuildInfo),
          ),
        ),
        const SizedBox(height: 10),
        Text(l10n.independentProjectNotAffiliated, style: note),
      ],
    );
  }

  static Future<void> _copyBuildInfo(BuildContext context) async {
    final notices = Notices.maybeOf(context);
    await Clipboard.setData(
      ClipboardData(
        text:
            '$kAppName $kAppVersion\n'
            'Commit: $kBuildCommit\n'
            'Tag: $kBuildTag\n'
            'Built: $buildTimestamp',
      ),
    );
    notices?.done(l10n.buildInfoCopied);
  }
}

/// The app's name and version, and next to them the way to its release.
class _VersionCard extends StatelessWidget {
  const _VersionCard({required this.releaseUrl});

  final String? releaseUrl;

  /// From this width the button fits beside the version without wrapping it.
  static const _besideWidth = 540.0;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final url = releaseUrl;

    final version = Row(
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
                l10n.versionVersionLineLicenseSpdx(kVersionLine, kLicenseSpdx),
                style: text.timestamp.copyWith(
                  fontSize: text.sized(12.5),
                  color: colors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    return SettingsAsideCard(
      padding: const EdgeInsets.all(14),
      child: url == null
          ? version
          : LayoutBuilder(
              builder: (context, constraints) {
                final release = TextButton.icon(
                  key: const Key('about_open_release'),
                  style: isPhoneLayout(context)
                      ? TextButton.styleFrom(
                          minimumSize: const Size(0, kPhoneTouchTarget),
                        )
                      : null,
                  onPressed: () => AboutPane._open(context, url),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: Text(l10n.openReleasePage),
                );
                if (constraints.maxWidth >= _besideWidth) {
                  return Row(
                    children: [
                      Expanded(child: version),
                      const SizedBox(width: 16),
                      release,
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [version, const SizedBox(height: 14), release],
                );
              },
            ),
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
    this.expanded,
    this.margin = const EdgeInsets.symmetric(vertical: 2),
    required this.onTap,
  });

  final String badge;
  final String title;
  final String subtitle;
  final bool selected;

  /// Whether the row's text is open under it, or null for a row whose content
  /// opens elsewhere.
  final bool? expanded;
  final EdgeInsets margin;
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
          margin: widget.margin,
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
              Icon(
                switch (widget.expanded) {
                  null => Icons.chevron_right,
                  true => Icons.expand_less,
                  false => Icons.expand_more,
                },
                size: 18,
                color: colors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A short text for the selected document, and the way to all of it: a card in
/// the aside, or what opens under the document's row.
class _DocCard extends StatelessWidget {
  const _DocCard({required this.doc, this.underRow = false});

  final _AboutDoc doc;

  /// Right under the row, which already says the title and draws the surface.
  final bool underRow;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final note = text.timestamp.copyWith(color: colors.textMuted, height: 1.6);
    final short = _FloatingAboutState._shortCommit;

    final (String title, String file, List<String> lines) = switch (doc) {
      _AboutDoc.notice => (
        l10n.copyrightWarranty,
        kLicenseSpdx,
        [kCopyright, kWarrantyNotice],
      ),
      _AboutDoc.license => (
        l10n.gnuAGPLv3License,
        'LICENSE',
        [l10n.gnuAfferoGeneralPublicLicense, l10n.fullTextComesBuild],
      ),
      _AboutDoc.source => (
        l10n.sourceCodeVersion,
        kHasExactSource
            ? [if (kBuildTag != 'unknown') kBuildTag, short].join(' · ')
            : l10n.developmentBuild,
        [
          if (kHasExactSource)
            kBuildTag != 'unknown'
                ? l10n.buildMadeTagBuildTag(kBuildTag, short)
                : l10n.buildMadeCommitShort(short)
          else
            l10n.buildDoesNotSay,
          'git clone $kRepositoryUrl',
          if (kHasExactSource) 'git checkout $kBuildCommit',
          l10n.buildStepsContributingMd,
        ],
      ),
      _AboutDoc.thirdParty => (
        l10n.openSourceThirdParty,
        l10n.everyComponent,
        [l10n.hardlineBuiltManyOpen, l10n.eachKeepsOwnLicence],
      ),
      _AboutDoc.privacy => (
        l10n.privacyInformation,
        'PRIVACY.md',
        [
          if (!underRow) l10n.whatStoredComputer,
          l10n.everythingHardlineKeepsStays,
          if (!underRow) l10n.whatSentWhere,
          l10n.homeserverCallServerGitHub,
        ],
      ),
      _AboutDoc.security => (
        l10n.reportSecurityIssue,
        'SECURITY.md',
        [l10n.pleaseReportPrivatelyNot, l10n.useGitHubSPrivate],
      ),
    };

    final buttons = switch (doc) {
      _AboutDoc.source => [
        if (kHasExactSource)
          TextButton(
            key: const Key('about_copy_commit'),
            onPressed: () => _copy(context, kBuildCommit, l10n.commitCopied),
            child: Text(l10n.copyCommit),
          ),
        FilledButton.icon(
          key: const Key('about_open_source'),
          onPressed: () => AboutPane._open(context, kSourceUrlForThisBuild),
          icon: const Icon(Icons.open_in_new, size: 16),
          label: Text(l10n.openGitHub),
        ),
      ],
      _AboutDoc.security => [
        TextButton(
          onPressed: () => AboutPane._copy(context, kSecurityUrl),
          child: Text(l10n.copyLink),
        ),
        FilledButton.icon(
          key: const Key('about_open_security'),
          onPressed: () => AboutPane._open(context, kSecurityUrl),
          icon: const Icon(Icons.open_in_new, size: 16),
          label: Text(l10n.openGitHub),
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
          child: Text(l10n.readFull),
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
          child: Text(l10n.readLicence),
        ),
      ],
      _AboutDoc.license => [
        TextButton.icon(
          onPressed: () => AboutPane._open(context, kLicenseUrl),
          icon: const Icon(Icons.open_in_new, size: 16),
          label: Text(l10n.openGnuOrg),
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
          child: Text(l10n.readFull),
        ),
      ],
      _AboutDoc.privacy => [
        TextButton.icon(
          onPressed: () => AboutPane._open(context, kPrivacyUrl),
          icon: const Icon(Icons.open_in_new, size: 16),
          label: Text(l10n.openGitHub),
        ),
        FilledButton(
          key: const Key('about_read_full'),
          onPressed: () => DocumentViewer.open(
            context,
            title: l10n.privacyInformation,
            assetPath: 'docs/privacy.md',
            externalUrl: kPrivacyDetailsUrl,
          ),
          child: Text(l10n.readFull),
        ),
      ],
    };

    final body = [
      for (final line in lines)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: SelectableText(
            line,
            style: line.startsWith('git ')
                ? text.timestamp.copyWith(
                    fontFamily: AppTypography.monoFamily,
                    fontFamilyFallback: AppTypography.monoFamilyFallback,
                    color: colors.textHeader,
                  )
                : text.messageBody.copyWith(color: colors.textPrimary),
          ),
        ),
    ];
    final actions = Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      runSpacing: 8,
      children: buttons,
    );
    final hint = switch (doc) {
      _AboutDoc.source => l10n.opensExactCommitGitHub,
      _AboutDoc.security => l10n.includeVersionBuildBelow,
      _AboutDoc.notice => l10n.licenceSaysWhatMay,
      _ => l10n.readFullShowsText,
    };

    if (underRow) {
      return Column(
        key: const Key('about_open_text'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...body,
          const SizedBox(height: 3),
          // Set apart by its place here, so without the aside's bullet.
          Text(hint.replaceFirst('• ', ''), style: note),
          const SizedBox(height: 12),
          actions,
        ],
      );
    }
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
              ...body,
              const SizedBox(height: 10),
              actions,
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(hint, style: note),
      ],
    );
  }

  static Future<void> _copy(
    BuildContext context,
    String value,
    String done,
  ) async {
    final notices = Notices.maybeOf(context);
    await Clipboard.setData(ClipboardData(text: value));
    notices?.done(done);
  }
}
