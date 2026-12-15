import 'package:affinidi_tdk_consumer_iam_client/affinidi_tdk_consumer_iam_client.dart'
    as consumer_iam;
import 'package:affinidi_tdk_vault/affinidi_tdk_vault.dart';
import 'package:affinidi_tdk_vault_data_manager/src/services/vault_data_manager_shared_access_api_service.dart';
import 'package:built_collection/built_collection.dart';
import 'package:dio/dio.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

import 'fixtures/iam_api_service_fixtures.dart';
import 'mocks/mock_iam_client.dart';

void main() {
  late MockConsumerAuthzApi mockConsumerAuthzApi;
  late MockAffinidiTdkConsumerIamClient mockConsumerIamClient;
  late VaultDataManagerSharedAccessApiService iamApiService;

  setUpAll(() {
    registerFallbackValue(IamApiServiceFixtures.testPermissions);
    registerFallbackValue(consumer_iam.UpdateAccessInputBuilder().build());
  });

  setUp(() {
    mockConsumerAuthzApi = MockConsumerAuthzApi();
    mockConsumerIamClient = MockAffinidiTdkConsumerIamClient();
    when(
      () => mockConsumerIamClient.getAuthzApi(),
    ).thenReturn(mockConsumerAuthzApi);
    iamApiService = VaultDataManagerSharedAccessApiService(
      affinidiTdkConsumerIamClient: mockConsumerIamClient,
    );
  });

  group('IamApiService', () {
    group('When revoking access from VFS', () {
      test('it should successfully revoke access', () async {
        when(
          () => mockConsumerAuthzApi.deleteAccessVfs(
            granteeDid: any(named: 'granteeDid'),
            cancelToken: any(named: 'cancelToken'),
            headers: any(named: 'headers'),
            extra: any(named: 'extra'),
            validateStatus: any(named: 'validateStatus'),
            onSendProgress: any(named: 'onSendProgress'),
            onReceiveProgress: any(named: 'onReceiveProgress'),
          ),
        ).thenAnswer(
          (_) async => IamApiServiceFixtures.successfulRevokeAccessResponse,
        );

        await iamApiService.revokeAccessVfs(
          granteeDid: IamApiServiceFixtures.testGranteeDid,
        );

        verify(
          () => mockConsumerAuthzApi.deleteAccessVfs(
            granteeDid: IamApiServiceFixtures.testGranteeDid,
            cancelToken: any(named: 'cancelToken'),
            headers: any(named: 'headers'),
            extra: any(named: 'extra'),
            validateStatus: any(named: 'validateStatus'),
            onSendProgress: any(named: 'onSendProgress'),
            onReceiveProgress: any(named: 'onReceiveProgress'),
          ),
        ).called(1);
      });
    });

    group('When granting profile access fails on the server', () {
      DioException errorResponse(int statusCode, String name) => DioException(
        requestOptions: RequestOptions(path: '/v1/authz/vfs/access'),
        response: Response(
          requestOptions: RequestOptions(path: '/v1/authz/vfs/access'),
          statusCode: statusCode,
          data: <String, dynamic>{'name': name},
        ),
      );

      void updateAccessThrows(DioException error) {
        when(
          () => mockConsumerAuthzApi.updateAccessVfs(
            granteeDid: any(named: 'granteeDid'),
            updateAccessInput: any(named: 'updateAccessInput'),
            cancelToken: any(named: 'cancelToken'),
            headers: any(named: 'headers'),
            extra: any(named: 'extra'),
            validateStatus: any(named: 'validateStatus'),
            onSendProgress: any(named: 'onSendProgress'),
            onReceiveProgress: any(named: 'onReceiveProgress'),
          ),
        ).thenThrow(error);
      }

      test('it throws instead of reporting success', () async {
        updateAccessThrows(errorResponse(403, 'ForbiddenError'));

        await expectLater(
          // ignore: deprecated_member_use_from_same_package
          () => iamApiService.grantAccessVfs(
            granteeDid: IamApiServiceFixtures.testGranteeDid,
            permissions: Permissions.read,
          ),
          throwsA(
            isA<TdkException>().having(
              (e) => e.code,
              'code',
              'unable_to_grant_access',
            ),
          ),
        );
      });

      test('it still reports an existing grant as already granted', () async {
        updateAccessThrows(errorResponse(409, 'AlreadyExistsError'));

        await expectLater(
          // ignore: deprecated_member_use_from_same_package
          () => iamApiService.grantAccessVfs(
            granteeDid: IamApiServiceFixtures.testGranteeDid,
            permissions: Permissions.read,
          ),
          throwsA(
            isA<TdkException>().having(
              (e) => e.code,
              'code',
              'unable_to_grant_access_already_granted',
            ),
          ),
        );
      });
    });

    group('When a custom validateStatus lets an error response through', () {
      bool acceptAnyStatus(int? _) => true;

      void updateAccessReturns(int statusCode) {
        when(
          () => mockConsumerAuthzApi.updateAccessVfs(
            granteeDid: any(named: 'granteeDid'),
            updateAccessInput: any(named: 'updateAccessInput'),
            cancelToken: any(named: 'cancelToken'),
            headers: any(named: 'headers'),
            extra: any(named: 'extra'),
            validateStatus: any(named: 'validateStatus'),
            onSendProgress: any(named: 'onSendProgress'),
            onReceiveProgress: any(named: 'onReceiveProgress'),
          ),
        ).thenAnswer(
          (_) async => Response<consumer_iam.UpdateAccessOutput>(
            requestOptions: RequestOptions(path: '/v1/authz/vfs/access'),
            statusCode: statusCode,
          ),
        );
      }

      void deleteAccessReturns(int statusCode) {
        when(
          () => mockConsumerAuthzApi.deleteAccessVfs(
            granteeDid: any(named: 'granteeDid'),
            cancelToken: any(named: 'cancelToken'),
            headers: any(named: 'headers'),
            extra: any(named: 'extra'),
            validateStatus: any(named: 'validateStatus'),
            onSendProgress: any(named: 'onSendProgress'),
            onReceiveProgress: any(named: 'onReceiveProgress'),
          ),
        ).thenAnswer(
          (_) async => Response<dynamic>(
            requestOptions: RequestOptions(path: '/v1/authz/vfs/access'),
            statusCode: statusCode,
          ),
        );
      }

      Matcher throwsCode(String code) =>
          throwsA(isA<TdkException>().having((e) => e.code, 'code', code));

      test('granting profile access throws', () async {
        updateAccessReturns(500);

        await expectLater(
          // ignore: deprecated_member_use_from_same_package
          () => iamApiService.grantAccessVfs(
            granteeDid: IamApiServiceFixtures.testGranteeDid,
            permissions: Permissions.read,
            validateStatus: acceptAnyStatus,
          ),
          throwsCode('unable_to_grant_access'),
        );
      });

      test('setting item access throws', () async {
        updateAccessReturns(403);

        await expectLater(
          () => iamApiService.setItemsAccessVfs(
            granteeDid: IamApiServiceFixtures.testGranteeDid,
            permissionGroups: [
              (
                itemIds: ['node-1'],
                permissions: Permissions.read,
                expiresAt: null,
              ),
            ],
            validateStatus: acceptAnyStatus,
          ),
          throwsCode('unable_to_update_access'),
        );
      });

      test('revoking profile access throws', () async {
        deleteAccessReturns(500);

        await expectLater(
          () => iamApiService.revokeAccessVfs(
            granteeDid: IamApiServiceFixtures.testGranteeDid,
            validateStatus: acceptAnyStatus,
          ),
          throwsCode('unable_to_revoke_access'),
        );
      });

      test('revoking item access throws', () async {
        deleteAccessReturns(404);

        await expectLater(
          () => iamApiService.revokeItemsAccessVfs(
            granteeDid: IamApiServiceFixtures.testGranteeDid,
            itemIds: ['node-1'],
            validateStatus: acceptAnyStatus,
          ),
          throwsCode('unable_to_revoke_access'),
        );
      });
    });

    group('When setting item-level access', () {
      test('it should successfully set items access', () async {
        when(
          () => mockConsumerAuthzApi.updateAccessVfs(
            granteeDid: any(named: 'granteeDid'),
            updateAccessInput: any(named: 'updateAccessInput'),
            cancelToken: any(named: 'cancelToken'),
            headers: any(named: 'headers'),
            extra: any(named: 'extra'),
            validateStatus: any(named: 'validateStatus'),
            onSendProgress: any(named: 'onSendProgress'),
            onReceiveProgress: any(named: 'onReceiveProgress'),
          ),
        ).thenAnswer(
          (_) async => IamApiServiceFixtures.successfulUpdateAccessResponse,
        );

        await iamApiService.setItemsAccessVfs(
          granteeDid: IamApiServiceFixtures.testGranteeDid,
          permissionGroups: [
            (
              itemIds: ['node-1'],
              permissions: Permissions.read,
              expiresAt: null,
            ),
          ],
        );

        verify(
          () => mockConsumerAuthzApi.updateAccessVfs(
            granteeDid: IamApiServiceFixtures.testGranteeDid,
            updateAccessInput: any(named: 'updateAccessInput'),
            cancelToken: any(named: 'cancelToken'),
            headers: any(named: 'headers'),
            extra: any(named: 'extra'),
            validateStatus: any(named: 'validateStatus'),
            onSendProgress: any(named: 'onSendProgress'),
            onReceiveProgress: any(named: 'onReceiveProgress'),
          ),
        ).called(1);
      });
    });

    group('When revoking item-level access', () {
      test('it should successfully revoke items access', () async {
        when(
          () => mockConsumerAuthzApi.deleteAccessVfs(
            granteeDid: any(named: 'granteeDid'),
            cancelToken: any(named: 'cancelToken'),
            headers: any(named: 'headers'),
            extra: any(named: 'extra'),
            validateStatus: any(named: 'validateStatus'),
            onSendProgress: any(named: 'onSendProgress'),
            onReceiveProgress: any(named: 'onReceiveProgress'),
          ),
        ).thenAnswer(
          (_) async => IamApiServiceFixtures.successfulRevokeAccessResponse,
        );

        await iamApiService.revokeItemsAccessVfs(
          granteeDid: IamApiServiceFixtures.testGranteeDid,
          itemIds: ['node-1', 'node-2'],
        );

        verify(
          () => mockConsumerAuthzApi.deleteAccessVfs(
            granteeDid: IamApiServiceFixtures.testGranteeDid,
            cancelToken: any(named: 'cancelToken'),
            headers: any(named: 'headers'),
            extra: any(named: 'extra'),
            validateStatus: any(named: 'validateStatus'),
            onSendProgress: any(named: 'onSendProgress'),
            onReceiveProgress: any(named: 'onReceiveProgress'),
          ),
        ).called(1);
      });
    });

    group('When getting item-level access', () {
      test('it should successfully get items access', () async {
        final expectedResponse = Response<consumer_iam.GetAccessOutput>(
          data: consumer_iam.GetAccessOutput(
            (b) => b.permissions = ListBuilder([
              consumer_iam.Permission(
                (b) => b
                  ..nodeIds = ListBuilder(['node-1'])
                  ..rights = ListBuilder([consumer_iam.RightsEnum.vfsRead]),
              ),
            ]),
          ),
          requestOptions: RequestOptions(path: '/'),
        );

        when(
          () => mockConsumerAuthzApi.getAccessVfs(
            granteeDid: any(named: 'granteeDid'),
            cancelToken: any(named: 'cancelToken'),
            headers: any(named: 'headers'),
            extra: any(named: 'extra'),
            validateStatus: any(named: 'validateStatus'),
            onSendProgress: any(named: 'onSendProgress'),
            onReceiveProgress: any(named: 'onReceiveProgress'),
          ),
        ).thenAnswer((_) async => expectedResponse);

        final result = await iamApiService.getItemsAccessVfs(
          granteeDid: IamApiServiceFixtures.testGranteeDid,
        );

        expect(result.data, isNotNull);
        expect(result.data!.permissions.length, 1);
        verify(
          () => mockConsumerAuthzApi.getAccessVfs(
            granteeDid: IamApiServiceFixtures.testGranteeDid,
            cancelToken: any(named: 'cancelToken'),
            headers: any(named: 'headers'),
            extra: any(named: 'extra'),
            validateStatus: any(named: 'validateStatus'),
            onSendProgress: any(named: 'onSendProgress'),
            onReceiveProgress: any(named: 'onReceiveProgress'),
          ),
        ).called(1);
      });
    });
  });
}
