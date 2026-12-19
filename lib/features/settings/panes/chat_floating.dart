// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../theme/theme_context.dart';
import '../../chat/attachments/media_prefs.dart';
import '../../chat/link_previews/link_preview_prefs.dart';
import '../../chat/link_previews/site_groups.dart';
import '../widgets/settings_layout.dart';
import 'link_preview_settings.dart';
import 'preview_template_settings.dart';
import '../../../l10n/l10n.dart';

/// Settings › Chat › Media and files, as on the design board: file previews
/// and how large a file may be to load on its own.
class MediaSettings extends ConsumerStatefulWidget {
  const MediaSettings({super.key});

  @override
  ConsumerState<MediaSettings> createState() => _MediaSettingsState();
}

class _MediaSettingsState extends ConsumerState<MediaSettings> {
  late final _field = TextEditingController(
    text: '${ref.read(mediaPrefsProvider).autoLoadMb}',
  );

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(mediaPrefsProvider);
    final controller = ref.read(mediaPrefsProvider.notifier);
    final colors = context.colors;
    final note = context.text.timestamp.copyWith(
      color: colors.textMuted,
      height: 1.6,
    );
    final shown = '${prefs.autoLoadMb}';
    if (_field.text != shown && !_field.selection.isValid) {
      _field.text = shown;
    }

    void set(int mb, {bool commit = true}) {
      controller.update((p) => p.copyWith(autoLoadMb: mb), commit: commit);
      if (_field.text != '$mb') _field.text = '$mb';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsToggleRow(
          key: const Key('media_file_previews'),
          value: prefs.filePreviews,
          title: l10n.showFilePreviews,
          inline: l10n.imagesVideosFirstLines,
          onChanged: (value) =>
              controller.update((p) => p.copyWith(filePreviews: value)),
        ),
        Opacity(
          opacity: prefs.filePreviews ? 1 : 0.5,
          child: IgnorePointer(
            ignoring: !prefs.filePreviews,
            child: SizedBox(
              height: 40,
              child: Row(
                children: [
                  Text(
                    l10n.loadAutomaticallyUp,
                    maxLines: 1,
                    style: context.text.messageBody.copyWith(
                      color: colors.textHeader,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Slider(
                      key: const Key('media_auto_load'),
                      value: prefs.autoLoadMb.toDouble(),
                      max: kMaxAutoLoadMb.toDouble(),
                      divisions: kMaxAutoLoadMb,
                      onChanged: (v) => set(v.round(), commit: false),
                      onChangeEnd: (v) => set(v.round()),
                    ),
                  ),
                  SizedBox(
                    width: 86,
                    height: 32,
                    child: TextField(
                      key: const Key('media_auto_load_field'),
                      controller: _field,
                      textAlign: TextAlign.right,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(3),
                      ],
                      style: context.text.messageBody,
                      decoration: const InputDecoration(
                        isDense: true,
                        suffixText: 'MB',
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                      ),
                      onSubmitted: (text) => set(
                        (int.tryParse(text) ?? 0).clamp(0, kMaxAutoLoadMb),
                      ),
                      onTapOutside: (_) {
                        FocusManager.instance.primaryFocus?.unfocus();
                        set(
                          (int.tryParse(_field.text) ?? prefs.autoLoadMb).clamp(
                            0,
                            kMaxAutoLoadMb,
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(l10n.largerFilesShowCard, style: note),
        const SizedBox(height: 4),
        Text(l10n.filesSendEncryptedRooms, style: note),
      ],
    );
  }
}

/// Where "Open with default app" puts its files, if anywhere. Under Chat ›
/// Messages' "more" row. Not built in a browser, which has no default app to
/// open with.
class KeepOpenedFilesSetting extends ConsumerWidget {
  const KeepOpenedFilesSetting({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(mediaPrefsProvider);
    final controller = ref.read(mediaPrefsProvider.notifier);
    final note = context.text.timestamp.copyWith(
      color: context.colors.textMuted,
      height: 1.6,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsToggleRow(
          key: const Key('media_keep_opened'),
          value: prefs.keepOpenedIn != null,
          title: l10n.keepOpenedFiles,
          inline: l10n.keepOpenedFilesInline,
          onChanged: (value) async {
            final folder = value ? await _defaultKeepFolder() : null;
            await controller.update(
              (p) => p.copyWith(keepOpenedIn: () => folder),
            );
          },
        ),
        if (prefs.keepOpenedIn case final folder?)
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    folder,
                    key: const Key('media_keep_opened_folder'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: note,
                  ),
                ),
                TextButton(
                  onPressed: () async {
                    final chosen = await getDirectoryPath(
                      initialDirectory: folder,
                    );
                    if (chosen == null) return;
                    await controller.update(
                      (p) => p.copyWith(keepOpenedIn: () => chosen),
                    );
                  },
                  child: Text(l10n.change),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Downloads › Hardline, or Documents › Hardline where there is no
/// downloads folder.
Future<String> _defaultKeepFolder() async {
  Directory? base;
  try {
    base = await getDownloadsDirectory();
  } catch (_) {}
  base ??= await getApplicationDocumentsDirectory();
  return p.join(base.path, 'Hardline');
}

/// What lies behind Chat's "more" row: the sites Hardline may contact
/// itself, and the preview templates.
class ChatMore extends StatelessWidget {
  const ChatMore({super.key});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SettingsLabel(l10n.sitesSelfLoadedPreviews),
      LinkPreviewSettings(sites: true),
      SizedBox(height: 18),
      SettingsLabel(l10n.previewTemplates),
      PreviewTemplateSettings(),
    ],
  );
}

/// Two messages with the same link, in a normal and an encrypted room, as
/// the current link preview settings would show them.
class ChatPreviewAside extends ConsumerWidget {
  const ChatPreviewAside({super.key});

  static const _link = 'github.com/tMein1337/Hardline/pull/27';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(linkPreviewPrefsProvider);
    final colors = context.colors;
    final allowed = decideSite(
      'github.com',
      prefs.groups,
      allowUnlisted: prefs.allowUnlisted,
    ).allowed;

    // The preview assumes the server has previews off, as Synapse does by
    // default: "via homeserver" alone then shows nothing.
    bool shows(PreviewSource source) => switch (source) {
      PreviewSource.loadMyself => allowed,
      PreviewSource.homeserver => prefs.fallback && allowed,
      PreviewSource.off => false,
    };

    Widget message(String room, bool preview) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: ShapeDecoration(
              color: colors.avatarColorAwayFromAccent('Mara'),
              shape: context.shapes.avatar(30),
            ),
            child: Text(
              'M',
              style: context.text.buttonLabel.copyWith(
                color: colors.textOnAccent,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: 'Mara ',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: colors.textHeader,
                        ),
                      ),
                      TextSpan(text: room),
                    ],
                  ),
                  style: context.text.timestamp.copyWith(
                    fontSize: context.text.sized(12),
                    color: colors.textMuted,
                  ),
                ),
                Text(
                  _link,
                  style: context.text.messageBody.copyWith(
                    fontSize: context.text.sized(13),
                    color: colors.textLink,
                  ),
                ),
                if (preview) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: ShapeDecoration(
                      color: colors.attachmentCard,
                      shape: context.shapes.rounded(
                        10,
                        BorderSide(color: colors.attachmentCardBorder),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'GitHub · tMein1337/Hardline',
                          style: context.text.timestamp.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                        Text(
                          l10n.pullRequest,
                          style: context.text.messageBody.copyWith(
                            fontWeight: FontWeight.w600,
                            color: colors.textHeader,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );

    return Column(
      key: const Key('chat_preview_aside'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsLabel(l10n.preview),
        SettingsAsideCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              message('#general', shows(prefs.normalRooms)),
              message(
                '#windows-builds · encrypted',
                shows(prefs.encryptedRooms),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          l10n.assumesServerHasLink,
          style: context.text.timestamp.copyWith(
            color: colors.textMuted,
            height: 1.6,
          ),
        ),
      ],
    );
  }
}
