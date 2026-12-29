// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../../theme/theme_context.dart';
import '../../common/mx_avatar.dart';
import '../voice_prefs_state.dart';
import '../../common/emoji_text.dart';

/// Who a call card is about: the picture, the name and the id.
///
/// Shared by the right-click cards on a call tile and on a row in the room
/// list, so the two keep looking the same.
class CallPersonHeader extends StatelessWidget {
  const CallPersonHeader({
    super.key,
    required this.userId,
    required this.displayName,
    required this.avatarMxc,
  });

  final String userId;
  final String displayName;
  final String? avatarMxc;

  @override
  Widget build(BuildContext context) {
    final text = context.text;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          MxAvatar(
            name: displayName,
            seed: userId,
            mxcUri: avatarMxc,
            size: 30,
            borderRadius: BorderRadius.circular(15),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                EmojiText(
                  displayName,
                  style: text.username,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  userId,
                  style: text.timestamp,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// How far a voice can be turned up: past 100%, because a quiet speaker is a
/// real problem. A browser's audio element stops at 100%.
const double kVolumeSliderMax = kIsWeb ? 1.0 : kMaxVolume;

/// Close to 100% is 100%, so the normal volume is easy to get back to.
double snapVolume(double value) => (value - 1).abs() <= 0.03 ? 1 : value;

/// One volume on a call card: its name, the slider and the percentage.
class CallVolumeRow extends StatelessWidget {
  const CallVolumeRow({
    super.key,
    required this.label,
    required this.value,
    required this.enabled,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final String label;
  final double value;
  final bool enabled;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          SizedBox(
            width: 92,
            child: Text(
              label,
              style: context.text.timestamp,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                overlayShape: SliderComponentShape.noOverlay,
              ),
              child: Slider(
                value: value.clamp(0, kVolumeSliderMax),
                max: kVolumeSliderMax,
                activeColor: colors.volumeSliderActive,
                inactiveColor: colors.volumeSliderTrack,
                onChanged: enabled ? (v) => onChanged(snapVolume(v)) : null,
                onChangeEnd: enabled ? (v) => onChangeEnd(snapVolume(v)) : null,
              ),
            ),
          ),
          SizedBox(
            width: 40,
            child: Text(
              '${(value.clamp(0.0, kVolumeSliderMax) * 100).round()}%',
              style: context.text.timestamp,
              textAlign: TextAlign.right,
            ),
          ),
        ],
      ),
    );
  }
}
