import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/app_state.dart';
import 'package:qingying/data/library_store.dart';
import 'package:qingying/data/original_catalog.dart';
import 'package:qingying/domain/social.dart';
import 'package:qingying/ui/comments_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'original_catalog_test.dart' show FixtureAdapter, plainRequest;

class _UnusedDatabase implements Database {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<AppState> _signedInApp(Dio dio) async {
  SharedPreferences.setMockInitialValues({
    'source': jsonEncode(originalSource.toJson()),
  });
  final prefs = await SharedPreferences.getInstance();
  final app = AppState(prefs, LibraryStore(_UnusedDatabase()));
  app.source = originalSource;
  app.provider = OriginalProvider(originalSource, dio, () => 'fixture-token');
  app.session = AccountSession(app.sourceId, 'fixture-token', const {
    'user_id': '7',
    'user_nick_name': '测试影友',
  });
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('发送评论期间退出页面不会访问已销毁的控制器或触发 setState 异常', (tester) async {
    final publishGate = Completer<Map<String, dynamic>>();
    var listCalls = 0;
    final dio = Dio()
      ..httpClientAdapter = FixtureAdapter((options) async {
        final req = plainRequest(options);
        if (req['method'] == 'comment_list') {
          listCalls++;
          return {'code': 1, 'data': [], 'total': 0, 'limit': 20};
        }
        if (req['method'] == 'save_comment') {
          return publishGate.future;
        }
        return {'code': 1, 'data': {}};
      });
    final app = await _signedInApp(dio);

    await tester.pumpWidget(
      MaterialApp(
        home: CommentsPage(app: app, filmId: '55', title: '测试影片'),
      ),
    );
    await tester.pumpAndSettle();
    expect(listCalls, 1);

    await tester.enterText(find.byType(TextField), '发送后立即离开页面');
    await tester.tap(find.text('发送'));
    await tester.pump();

    // Unmount the page while publishComment is still in flight.
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pump();

    publishGate.complete({'code': 1, 'data': {}});
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(listCalls, 1);
  });

  testWidgets('删除评论期间退出页面不会继续刷新或触发异常', (tester) async {
    final deleteGate = Completer<Map<String, dynamic>>();
    var listCalls = 0;
    final dio = Dio()
      ..httpClientAdapter = FixtureAdapter((options) async {
        final req = plainRequest(options);
        if (req['method'] == 'comment_list') {
          listCalls++;
          return {
            'code': 1,
            'data': [
              {
                'comment_id': '101',
                'user_id': '7',
                'user_nick_name': '测试影友',
                'comment_content': '待删除评论',
              },
            ],
            'total': 1,
            'limit': 20,
          };
        }
        if (req['method'] == 'delete_comment') {
          return deleteGate.future;
        }
        return {'code': 1, 'data': {}};
      });
    final app = await _signedInApp(dio);

    await tester.pumpWidget(
      MaterialApp(
        home: CommentsPage(app: app, filmId: '55', title: '测试影片'),
      ),
    );
    await tester.pumpAndSettle();
    expect(listCalls, 1);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认'));
    await tester.pump();

    // Unmount while deleteComment is still pending.
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pump();

    deleteGate.complete({'code': 1, 'data': {}});
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(listCalls, 1);
  });

  testWidgets('加载评论列表慢返回期间退出页面不触发异常', (tester) async {
    final listGate = Completer<Map<String, dynamic>>();
    final dio = Dio()
      ..httpClientAdapter = FixtureAdapter((options) async {
        final req = plainRequest(options);
        if (req['method'] == 'comment_list') {
          return listGate.future;
        }
        return {'code': 1, 'data': {}};
      });
    final app = await _signedInApp(dio);

    await tester.pumpWidget(
      MaterialApp(
        home: CommentsPage(app: app, filmId: '55', title: '测试影片'),
      ),
    );
    await tester.pump();

    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pump();

    listGate.complete({
      'code': 1,
      'data': [
        {
          'comment_id': '202',
          'user_id': '8',
          'user_nick_name': '影友',
          'comment_content': '延迟返回的评论',
        },
      ],
      'total': 1,
      'limit': 20,
    });
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
