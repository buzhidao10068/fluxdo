import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/services/discourse/discourse_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('NodeLoc 话题列表将作者头像映射到原始发帖人', () async {
    final service = DiscourseService();
    final interceptor = InterceptorsWrapper(
      onRequest: (request, handler) {
        handler.resolve(
          Response(
            requestOptions: request,
            data: {
              'topics': [
                {
                  'id': 119850,
                  'title': '话题标题',
                  'author': 'lilei2798',
                  'author_id': 13482,
                  'author_avatar':
                      'https://static.nodeloc.com/original/avatar.png',
                },
              ],
              'next_cursor': null,
            },
          ),
        );
      },
    );
    service.dio.interceptors.insert(0, interceptor);
    addTearDown(() => service.dio.interceptors.remove(interceptor));

    final result = await service.getLatestTopics();
    final author = result.topics.single.posters.single.user;

    expect(author?.id, 13482);
    expect(author?.username, 'lilei2798');
    expect(
      author?.avatarTemplate,
      'https://static.nodeloc.com/original/avatar.png',
    );
  });
}
