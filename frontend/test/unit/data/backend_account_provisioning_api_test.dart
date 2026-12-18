import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('creates account through authenticated tenant-scoped provisioning API',
      () async {
    FlutterSecureStorage.setMockInitialValues({
      'caresync_access_token': 'hospital-admin-access',
    });
    final client = BackendApiClient(
      baseUrl: 'http://localhost:12223',
      client: MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/api/v1/memberships/accounts');
        expect(
            request.headers['Authorization'], 'Bearer hospital-admin-access');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body, {
          'username': 'nurse.one@example.test',
          'password': 'StrongPassword9!',
          'fullName': 'Nurse One',
          'role': 'NURSE',
        });
        expect(body.containsKey('hospitalUuid'), isFalse);
        return http.Response(
          jsonEncode({
            'accountId': 42,
            'username': 'nurse.one@example.test',
            'membershipId': '11111111-1111-4111-8111-111111111111',
            'role': 'NURSE',
            'status': 'ACTIVE',
            'createdAt': '2026-12-09T00:00:00Z',
          }),
          201,
        );
      }),
    );

    final created = await client.createHospitalAccount(
      username: 'nurse.one@example.test',
      password: 'StrongPassword9!',
      fullName: 'Nurse One',
      role: 'NURSE',
    );

    expect(created['role'], 'NURSE');
    expect(created.containsKey('password'), isFalse);
  });
}
