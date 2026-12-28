// OidcLoginUseCase:认证、换票任何一步抛错都转成 Left(UnexpectedFailure),
// 正常结果原样透传。2026-12-28 补:换票那一步的 Future 要等,否则它异步抛出的
// 错误会越过用例里的 catch(Dart 3.14 的 unawaited_return_in_try_block 指出)。
import 'package:dartz/dartz.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:yucai_client/auth/data/oidc_authenticator.dart';
import 'package:yucai_client/auth/domain/entities/oidc_provider.dart';
import 'package:yucai_client/auth/domain/entities/user_entity.dart';
import 'package:yucai_client/auth/domain/repositories/auth_repository.dart';
import 'package:yucai_client/auth/domain/usecases/oidc_login_usecase.dart';
import 'package:yucai_client/core/error/failures.dart';

class _MockRepo extends Mock implements AuthRepository {}

/// 认证器的替身:不开浏览器、不起回环服务,直接给一组授权结果或抛错。
class _FakeAuthenticator extends OIDCAuthenticator {
  _FakeAuthenticator({this.error});

  final Object? error;

  @override
  Future<OidcAuthResult> authenticate(
    OidcProviderConfig config, {
    Duration timeout = const Duration(minutes: 3),
  }) async {
    final e = error;
    if (e != null) throw e;
    return const OidcAuthResult(
      code: 'code-1',
      verifier: 'verifier-1',
      redirectUri: 'http://127.0.0.1:49152/callback',
    );
  }
}

void main() {
  late _MockRepo repo;

  const config = OidcProviderConfig(
    name: 'github',
    displayName: 'GitHub',
    issuer: 'https://example.com',
    authorizationEndpoint: 'https://example.com/authorize',
    clientId: 'client-1',
    scopes: <String>['openid'],
  );

  final user = User(
      id: 'u1',
      tenantId: 't1',
      email: 'a@b.com',
      displayName: 'A',
      avatarUrl: '',
      createdAt: DateTime(2026));

  setUp(() {
    repo = _MockRepo();
    when(() => repo.getOIDCConfig())
        .thenAnswer((_) async => const Right(<OidcProviderConfig>[config]));
  });

  test('换票那一步异步抛错:返回 Left(UnexpectedFailure),不把异常抛出去', () async {
    when(() => repo.oidcExchange(
          provider: any(named: 'provider'),
          code: any(named: 'code'),
          codeVerifier: any(named: 'codeVerifier'),
          redirectUri: any(named: 'redirectUri'),
        )).thenAnswer((_) async => throw StateError('exchange blew up'));

    final result = await OidcLoginUseCase(repo, _FakeAuthenticator()).call('github');

    expect(result.isLeft(), isTrue);
    final failure = (result as Left).value as Failure;
    expect(failure, isA<UnexpectedFailure>());
    expect(failure.message, contains('exchange blew up'));
  });

  test('仓库正常返回:认证结果的四项原样转给换票,用户原样透传', () async {
    when(() => repo.oidcExchange(
          provider: any(named: 'provider'),
          code: any(named: 'code'),
          codeVerifier: any(named: 'codeVerifier'),
          redirectUri: any(named: 'redirectUri'),
        )).thenAnswer((_) async => Right(user));

    final result = await OidcLoginUseCase(repo, _FakeAuthenticator()).call('github');

    expect(result, Right<Failure, User>(user));
    verify(() => repo.oidcExchange(
          provider: 'github',
          code: 'code-1',
          codeVerifier: 'verifier-1',
          redirectUri: 'http://127.0.0.1:49152/callback',
        )).called(1);
  });

  test('认证器抛错:Left(UnexpectedFailure),不去换票', () async {
    final result = await OidcLoginUseCase(
      repo,
      _FakeAuthenticator(error: StateError('user cancelled')),
    ).call('github');

    expect(result.isLeft(), isTrue);
    expect(((result as Left).value as Failure).message, contains('user cancelled'));
    verifyNever(() => repo.oidcExchange(
          provider: any(named: 'provider'),
          code: any(named: 'code'),
          codeVerifier: any(named: 'codeVerifier'),
          redirectUri: any(named: 'redirectUri'),
        ));
  });

  test('不认识的 provider:Left(UnexpectedFailure),不动认证器', () async {
    final result = await OidcLoginUseCase(repo, _FakeAuthenticator()).call('nope');

    expect(result.isLeft(), isTrue);
    expect(((result as Left).value as Failure).message, contains('unknown OIDC provider: nope'));
  });
}
