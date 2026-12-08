import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koom/app/appearance.dart';
import 'package:koom/app/home_shell.dart';
import 'package:koom/app/localization.dart';
import 'package:koom/app/theme.dart';
import 'package:koom/data/api_client.dart';
import 'package:koom/data/group_invitation.dart';
import 'package:koom/data/models.dart';
import 'package:koom/data/session_store.dart';
import 'package:koom/features/group_creation/admin_group_creation_requests_screen.dart';
import 'package:koom/features/group_creation/group_creation_requests_screen.dart';
import 'package:koom/features/public_requests/public_requests_screen.dart';
import 'package:koom/services/push_notification_service.dart';
import 'package:koom/services/user_realtime_service.dart';

/// Every payload the server can push, exactly as it leaves the server.
///
/// Kept in step with the Go side by hand: the push bodies live in
/// internal/service/realtime_notifications.go,
/// internal/service/public_request_notifications.go and
/// internal/service/moderation_review_deadline.go, and
/// internal/e2e/notifications_test.go asserts the server really sends these
/// keys. This table is the other half of that contract: it asserts the app
/// turns each one into a screen.
const serverPushPayloads = <String, Map<String, String>>{
  'public_request.created': {
    'type': 'public_request.created',
    'group_id': 'G-1',
    'request_id': 'R-1',
  },
  'invite.created': {
    'type': 'invite.created',
    'invite_id': 'I-1',
    'group_id': 'G-INVITED',
  },
  'group_creation_request.created': {
    'type': 'group_creation_request.created',
    'request_id': 'GR-1',
  },
  'group_creation_request.reviewed': {
    'type': 'group_creation_request.reviewed',
    'request_id': 'GR-1',
    'status': 'approved',
  },
  'content_moderation.pending_review': {
    'type': 'content_moderation.pending_review',
    'group_id': 'G-1',
    'item_id': 'M-1',
    'queue_count': '2',
  },
  'content_moderation.reviewed': {
    'type': 'content_moderation.reviewed',
    'group_id': 'G-1',
    'item_id': 'M-1',
    'status': 'approved',
  },
  'message.updated': {
    'type': 'message.updated',
    'group_id': 'G-1',
    'message_id': 'MSG-1',
  },
  'message.deleted': {
    'type': 'message.deleted',
    'group_id': 'G-1',
    'message_id': 'MSG-1',
  },
};

UserProfile _user({String role = 'user'}) => UserProfile(
      id: 'U-1',
      displayName: 'Айбек',
      createdAt: DateTime.utc(2026, 1, 1),
      role: role,
    );

ChatGroup _group(String id, String title) => ChatGroup.fromJson({
      'id': id,
      'title': title,
      'visibility': 'private',
      'owner_id': 'OWNER',
      'my_role': 'member',
      'member_count': 3,
      'unread_public_request_count': 1,
    });

GroupInvitation _invitation() => GroupInvitation.fromJson({
      'id': 'I-1',
      'group_id': 'G-INVITED',
      'group_title': 'Соседи',
      'inviter_name': 'Нурлан',
      'created_at': DateTime.utc(2026, 1, 1).toIso8601String(),
    });

class _FakeApi extends ApiClient {
  _FakeApi()
      : super(
          baseUrl: 'https://koom.example',
          sessionStore: const SessionStore(),
        );

  final List<String> readGroupIds = <String>[];

  @override
  Future<List<ChatGroup>> fetchGroups() async => [_group('G-1', 'Двор')];

  @override
  Future<List<GroupInvitation>> fetchInvitations() async => [_invitation()];

  @override
  Future<void> markPublicRequestsRead(String groupId) async {
    readGroupIds.add(groupId);
  }

  @override
  Future<String> issueWebSocketToken() async => '';

  @override
  Future<List<GroupCreationRequest>> fetchMyGroupCreationRequests() async =>
      const <GroupCreationRequest>[];

  @override
  Future<List<GroupCreationRequest>> fetchAdminGroupCreationRequests({
    String status = '',
    int limit = 100,
  }) async =>
      const <GroupCreationRequest>[];
}

/// Keeps the shell off the network: its groups tab opens a websocket.
class _NoopUserRealtime extends UserRealtimeService {
  _NoopUserRealtime() : super(api: _FakeApi());

  @override
  Future<void> connect({
    required void Function(UserRealtimeEvent event) onEvent,
    void Function(Object error)? onError,
  }) async {}

  @override
  Future<void> close() async {}
}

Widget _harness(Widget child) => AppAppearanceScope(
      controller: AppAppearanceController(),
      child: AppLanguageScope(
        controller: AppLanguageController(),
        child: MaterialApp(
          theme: KoomTheme.light,
          builder: (context, body) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: body ?? const SizedBox.shrink(),
          ),
          home: child,
        ),
      ),
    );

/// Opens the app from a tapped notification, the way main.dart does: the raw
/// server payload goes through the normalizer first.
Future<KoomHomeShellState> _openFromPush(
  WidgetTester tester,
  Map<String, String> serverPayload, {
  String role = 'user',
  _FakeApi? api,
}) async {
  final shellKey = GlobalKey<KoomHomeShellState>();
  await tester.pumpWidget(_harness(KoomHomeShell(
    key: shellKey,
    api: api ?? _FakeApi(),
    session: AppSession(
      accessToken: 'a',
      refreshToken: 'r',
      user: _user(role: role),
    ),
    onSessionChanged: (_) async {},
    onLogout: () async {},
    onAccountDeleted: () async {},
    // Starting away from the groups tab proves the deep link moves the shell
    // itself, not just the screen that happens to be visible.
    initialTab: KoomHomeTab.profile,
    userRealtime: _NoopUserRealtime(),
    initialPushData: PushNotificationService.normalizeOpenedData(
      Map<String, String>.from(serverPayload),
    ),
  )));
  await tester.pumpAndSettle();
  return shellKey.currentState!;
}

/// What the app put in front of the user, named so a failure says which
/// screen was missing.
String _destination(KoomHomeShellState shell) {
  if (find.byType(AdminGroupCreationRequestsScreen).evaluate().isNotEmpty) {
    return 'admin requests screen';
  }
  if (find.byType(GroupCreationRequestsScreen).evaluate().isNotEmpty) {
    return 'my requests screen';
  }
  if (find.byType(PublicRequestsScreen).evaluate().isNotEmpty) {
    return 'group screen';
  }
  if (shell.tab == KoomHomeTab.notifications) {
    return 'notifications tab';
  }
  if (shell.tab == KoomHomeTab.groups) {
    return 'groups tab only';
  }
  return 'nothing (still on the ${shell.tab.name} tab)';
}

void main() {
  const expectedDestinations = <String, String>{
    'public_request.created': 'group screen',
    'invite.created': 'notifications tab',
    // No group exists yet, so these two have no group screen to open. Before
    // they were routed by type, a tap on either did nothing at all.
    'group_creation_request.created': 'my requests screen',
    'group_creation_request.reviewed': 'my requests screen',
    'content_moderation.pending_review': 'group screen',
    'content_moderation.reviewed': 'group screen',
    'message.updated': 'group screen',
    'message.deleted': 'group screen',
  };

  test('the table covers every push type the server sends', () {
    expect(
      serverPushPayloads.keys.toSet(),
      expectedDestinations.keys.toSet(),
    );
  });

  for (final entry in expectedDestinations.entries) {
    testWidgets('a tapped ${entry.key} notification opens ${entry.value}',
        (tester) async {
      final shell = await _openFromPush(tester, serverPushPayloads[entry.key]!);
      expect(_destination(shell), entry.value);
    });
  }

  testWidgets('a reviewer tapping a new group request opens the review queue',
      (tester) async {
    final shell = await _openFromPush(
      tester,
      serverPushPayloads['group_creation_request.created']!,
      role: 'platform_admin',
    );
    expect(_destination(shell), 'admin requests screen');
  });

  testWidgets('a reviewed group request opens the author their own requests',
      (tester) async {
    // A reviewer can also be an applicant, and the outcome is about their own
    // request, so this one never opens the queue.
    final shell = await _openFromPush(
      tester,
      serverPushPayloads['group_creation_request.reviewed']!,
      role: 'platform_admin',
    );
    expect(_destination(shell), 'my requests screen');
  });

  testWidgets('a new publication opens the list, not one publication',
      (tester) async {
    final api = _FakeApi();
    await _openFromPush(
      tester,
      serverPushPayloads['public_request.created']!,
      api: api,
    );

    final screen = tester.widget<PublicRequestsScreen>(
      find.byType(PublicRequestsScreen),
    );
    expect(screen.group.id, 'G-1');
    // A publication nobody commented on has nothing to show in its comments,
    // so the notification stops at the list.
    expect(screen.initialRequestId, isNull);
    // Opening the group from a notification also clears its unread badge.
    expect(api.readGroupIds, ['G-1']);
  });

  testWidgets('a comment notification opens the publication it belongs to',
      (tester) async {
    // The server has no comment push today; the normalizer keeps handling the
    // older payload shapes, so this asserts the route they take.
    await _openFromPush(tester, const {
      'type': 'public_request.comment_created',
      'group_id': 'G-1',
      'request_id': 'R-7',
    });

    final screen = tester.widget<PublicRequestsScreen>(
      find.byType(PublicRequestsScreen),
    );
    expect(screen.initialRequestId, 'R-7');
  });
}
