// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';

import 'l10n.dart';

/// The Matrix SDK's own sentences ("Alice joined the chat", "Encryption not
/// enabled"), in the app's language.
///
/// The SDK writes them through a [MatrixLocalizations] it is handed; its
/// `MatrixDefaultLocalizations` is English only. This one reads the same
/// sentences from the ARB files, under keys starting with `mx`, so they are
/// translated with everything else.
class HardlineMatrixLocalizations extends MatrixLocalizations {
  const HardlineMatrixLocalizations();

  @override
  String acceptedTheInvitation(String targetName) =>
      l10n.mxAcceptedTheInvitation(targetName);

  @override
  String activatedEndToEndEncryption(String senderName) =>
      l10n.mxActivatedEndToEndEncryption(senderName);

  @override
  String get anyoneCanJoin => l10n.mxAnyoneCanJoin;

  @override
  String bannedUser(String senderName, String targetName) =>
      l10n.mxBannedUser(senderName, targetName);

  @override
  String changedTheChatAvatar(String senderName) =>
      l10n.mxChangedTheChatAvatar(senderName);

  @override
  String changedTheChatDescriptionTo(String senderName, String content) =>
      l10n.mxChangedTheChatDescriptionTo(senderName, content);

  @override
  String changedTheChatNameTo(String senderName, String content) =>
      l10n.mxChangedTheChatNameTo(senderName, content);

  @override
  String changedTheChatPermissions(String senderName) =>
      l10n.mxChangedTheChatPermissions(senderName);

  @override
  String changedTheDisplaynameTo(String targetName, String newDisplayname) =>
      l10n.mxChangedTheDisplaynameTo(targetName, newDisplayname);

  @override
  String changedTheGuestAccessRules(String senderName) =>
      l10n.mxChangedTheGuestAccessRules(senderName);

  @override
  String changedTheGuestAccessRulesTo(
    String senderName,
    String localizedString,
  ) => l10n.mxChangedTheGuestAccessRulesTo(senderName, localizedString);

  @override
  String changedTheHistoryVisibility(String senderName) =>
      l10n.mxChangedTheHistoryVisibility(senderName);

  @override
  String changedTheHistoryVisibilityTo(
    String senderName,
    String localizedString,
  ) => l10n.mxChangedTheHistoryVisibilityTo(senderName, localizedString);

  @override
  String changedTheJoinRules(String senderName) =>
      l10n.mxChangedTheJoinRules(senderName);

  @override
  String changedTheJoinRulesTo(String senderName, String localizedString) =>
      l10n.mxChangedTheJoinRulesTo(senderName, localizedString);

  @override
  String changedTheProfileAvatar(String targetName) =>
      l10n.mxChangedTheProfileAvatar(targetName);

  @override
  String changedTheRoomAliases(String senderName) =>
      l10n.mxChangedTheRoomAliases(senderName);

  @override
  String changedTheRoomInvitationLink(String senderName) =>
      l10n.mxChangedTheRoomInvitationLink(senderName);

  @override
  String get channelCorruptedDecryptError =>
      l10n.mxChannelCorruptedDecryptError;

  @override
  String couldNotDecryptMessage(String errorText) =>
      l10n.mxCouldNotDecryptMessage(errorText);

  @override
  String createdTheChat(String senderName) => l10n.mxCreatedTheChat(senderName);

  @override
  String get emptyChat => l10n.mxEmptyChat;

  @override
  String get encryptionNotEnabled => l10n.mxEncryptionNotEnabled;

  @override
  String get fromJoining => l10n.mxFromJoining;

  @override
  String get fromTheInvitation => l10n.mxFromTheInvitation;

  @override
  String groupWith(String displayname) => l10n.mxGroupWith(displayname);

  @override
  String get guestsAreForbidden => l10n.mxGuestsAreForbidden;

  @override
  String get guestsCanJoin => l10n.mxGuestsCanJoin;

  @override
  String get cancelledSend => l10n.mxCancelledSend;

  @override
  String hasWithdrawnTheInvitationFor(String senderName, String targetName) =>
      l10n.mxHasWithdrawnTheInvitationFor(senderName, targetName);

  @override
  String invitedUser(String senderName, String targetName) =>
      l10n.mxInvitedUser(senderName, targetName);

  @override
  String get invitedUsersOnly => l10n.mxInvitedUsersOnly;

  @override
  String joinedTheChat(String targetName) => l10n.mxJoinedTheChat(targetName);

  @override
  String kicked(String senderName, String targetName) =>
      l10n.mxKicked(senderName, targetName);

  @override
  String kickedAndBanned(String senderName, String targetName) =>
      l10n.mxKickedAndBanned(senderName, targetName);

  @override
  String get needPantalaimonWarning => l10n.mxNeedPantalaimonWarning;

  @override
  String get noPermission => l10n.mxNoPermission;

  @override
  String rejectedTheInvitation(String targetName) =>
      l10n.mxRejectedTheInvitation(targetName);

  @override
  String get roomHasBeenUpgraded => l10n.mxRoomHasBeenUpgraded;

  @override
  String sentAFile(String senderName) => l10n.mxSentAFile(senderName);

  @override
  String sentAPicture(String senderName) => l10n.mxSentAPicture(senderName);

  @override
  String sentASticker(String senderName) => l10n.mxSentASticker(senderName);

  @override
  String sentAVideo(String senderName) => l10n.mxSentAVideo(senderName);

  @override
  String sentAnAudio(String senderName) => l10n.mxSentAnAudio(senderName);

  @override
  String sharedTheLocation(String senderName) =>
      l10n.mxSharedTheLocation(senderName);

  @override
  String unbannedUser(String senderName, String targetName) =>
      l10n.mxUnbannedUser(senderName, targetName);

  @override
  String get unknownEncryptionAlgorithm => l10n.mxUnknownEncryptionAlgorithm;

  @override
  String unknownEvent(String typeKey) => l10n.mxUnknownEvent(typeKey);

  @override
  String userLeftTheChat(String targetName) =>
      l10n.mxUserLeftTheChat(targetName);

  @override
  String get visibleForAllParticipants => l10n.mxVisibleForAllParticipants;

  @override
  String get visibleForEveryone => l10n.mxVisibleForEveryone;

  @override
  String get you => l10n.mxYou;

  @override
  String answeredTheCall(String senderName) =>
      l10n.mxAnsweredTheCall(senderName);

  @override
  String endedTheCall(String senderName) => l10n.mxEndedTheCall(senderName);

  @override
  String sentCallInformations(String senderName) =>
      l10n.mxSentCallInformations(senderName);

  @override
  String startedACall(String senderName) => l10n.mxStartedACall(senderName);

  @override
  String sentReaction(String senderName, String reactionKey) =>
      l10n.mxSentReaction(senderName, reactionKey);

  @override
  String get youAcceptedTheInvitation => l10n.mxYouAcceptedTheInvitation;

  @override
  String youBannedUser(String targetName) => l10n.mxYouBannedUser(targetName);

  @override
  String youHaveWithdrawnTheInvitationFor(String targetName) =>
      l10n.mxYouHaveWithdrawnTheInvitationFor(targetName);

  @override
  String youInvitedBy(String senderName) => l10n.mxYouInvitedBy(senderName);

  @override
  String invitedBy(String senderName) => l10n.mxInvitedBy(senderName);

  @override
  String youInvitedUser(String targetName) => l10n.mxYouInvitedUser(targetName);

  @override
  String get youJoinedTheChat => l10n.mxYouJoinedTheChat;

  @override
  String youKicked(String targetName) => l10n.mxYouKicked(targetName);

  @override
  String youKickedAndBanned(String targetName) =>
      l10n.mxYouKickedAndBanned(targetName);

  @override
  String get youRejectedTheInvitation => l10n.mxYouRejectedTheInvitation;

  @override
  String youUnbannedUser(String targetName) =>
      l10n.mxYouUnbannedUser(targetName);

  @override
  String wasDirectChatDisplayName(String oldDisplayName) =>
      l10n.mxWasDirectChatDisplayName(oldDisplayName);

  @override
  String get unknownUser => l10n.mxUnknownUser;

  @override
  String hasKnocked(String targetName) => l10n.mxHasKnocked(targetName);

  @override
  String acceptedKeyVerification(String senderName) =>
      l10n.mxAcceptedKeyVerification(senderName);

  @override
  String canceledKeyVerification(String senderName) =>
      l10n.mxCanceledKeyVerification(senderName);

  @override
  String completedKeyVerification(String senderName) =>
      l10n.mxCompletedKeyVerification(senderName);

  @override
  String isReadyForKeyVerification(String senderName) =>
      l10n.mxIsReadyForKeyVerification(senderName);

  @override
  String requestedKeyVerification(String senderName) =>
      l10n.mxRequestedKeyVerification(senderName);

  @override
  String startedKeyVerification(String senderName) =>
      l10n.mxStartedKeyVerification(senderName);

  @override
  String get refreshingLastEvent => l10n.mxRefreshingLastEvent;

  @override
  String startedAPoll(String senderName) => l10n.mxStartedAPoll(senderName);

  @override
  String get pollHasBeenEnded => l10n.mxPollHasBeenEnded;

  @override
  String redactedAnEvent(Event redactedEvent) => l10n.mxRedactedAnEvent(
    redactedEvent.senderFromMemoryOrFallback.calcDisplayname(),
  );

  @override
  String removedBy(Event redactedEvent) => l10n.mxRemovedBy(
    redactedEvent.senderFromMemoryOrFallback.calcDisplayname(),
  );

  @override
  String voiceMessage(String senderName, Duration? duration) {
    if (duration == null) return l10n.mxVoiceMessage(senderName);
    final minutes = duration.inMinutes.toString().padLeft(2, '0');
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return l10n.mxVoiceMessageWithDuration(senderName, '$minutes:$seconds');
  }
}
