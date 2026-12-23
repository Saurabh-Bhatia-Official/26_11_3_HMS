import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'new offline password hashes use PBKDF2 and legacy hashes remain readable',
    () {
      const password = 'StrongOfflinePassword9!';
      final modernHash = createPasswordHash(password);

      expect(modernHash, startsWith('pbkdf2-sha256\$'));
      expect(verifyPassword(password, modernHash), isTrue);
      expect(verifyPassword('incorrect-password', modernHash), isFalse);
      expect(
        verifyPassword(password, 'pbkdf2-sha256\$1\$bad\$bad'),
        isFalse,
      );

      final legacyHash = hashPassword(password, 'legacy-salt');
      expect(verifyPassword(password, legacyHash), isTrue);
    },
  );

  late AppDatabase db;
  late SessionNotifier sessionNotifier;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.open();
    sessionNotifier = SessionNotifier(
      db,
      BackendApiClient(baseUrl: ''),
    );
  });

  tearDown(() async {
    await db.close();
  });

  group('Authentication & Demo Login Verification', () {
    test('1. Admin demo login succeeds with Admin@1234', () async {
      final error = await sessionNotifier.login('admin', 'Admin@1234');

      expect(error, isNull);
      expect(sessionNotifier.state.isAuthenticated, isTrue);
      expect(sessionNotifier.state.user?.username, equals('admin'));
      expect(sessionNotifier.state.user?.role, equals('Admin'));
    });

    test('2. Doctor demo login succeeds with Doctor@1234', () async {
      final error = await sessionNotifier.login('doctor', 'Doctor@1234');

      expect(error, isNull);
      expect(sessionNotifier.state.isAuthenticated, isTrue);
      expect(sessionNotifier.state.user?.role, equals('Doctor'));
    });

    test('3. Nurse demo login succeeds with Nurse@1234', () async {
      final error = await sessionNotifier.login('nurse', 'Nurse@1234');

      expect(error, isNull);
      expect(sessionNotifier.state.isAuthenticated, isTrue);
      expect(sessionNotifier.state.user?.role, equals('Nurse'));
    });

    test('4. Reception demo login succeeds with Reception@1234', () async {
      final error = await sessionNotifier.login(
        'reception',
        'Reception@1234',
      );

      expect(error, isNull);
      expect(sessionNotifier.state.isAuthenticated, isTrue);
      expect(sessionNotifier.state.user?.role, equals('Receptionist'));
    });

    test('5. Invalid password returns clear error without locking account',
        () async {
      final error = await sessionNotifier.login('admin', 'WrongPassword!');

      expect(error, equals('Invalid username or password.'));
      expect(sessionNotifier.state.isAuthenticated, isFalse);
    });

    test(
      '6. Non-existent username returns clear error without locking account',
      () async {
        final error = await sessionNotifier.login(
          'unknown_user',
          'SomePassword123',
        );

        expect(
          error,
          equals('Invalid username or password for the selected hospital.'),
        );
        expect(sessionNotifier.state.isAuthenticated, isFalse);
      },
    );

    test('7. Multiple consecutive failed attempts do not lock account',
        () async {
      for (int i = 0; i < 10; i++) {
        final error = await sessionNotifier.login(
          'admin',
          'BadPassword_$i',
        );

        expect(error, equals('Invalid username or password.'));
        expect(sessionNotifier.state.isAuthenticated, isFalse);
      }

      final success = await sessionNotifier.login('admin', 'Admin@1234');

      expect(success, isNull);
      expect(sessionNotifier.state.isAuthenticated, isTrue);
      expect(sessionNotifier.state.user?.username, equals('admin'));
    });

    test(
      '8. Regular user accounts can be registered and authenticate successfully',
      () async {
        const username = 'testdoctor';
        const plainPassword = 'CustomSecurePassword!2026';
        const salt = 'salt_${username}_reg';

        final hash = hashPassword(plainPassword, salt);

        await db.createRegularUser(
          username: username,
          passwordHash: hash,
          fullName: 'Dr. Test User',
          role: 'Doctor',
          email: 'testdoctor@hospital.local',
        );

        final badResult = await sessionNotifier.login(
          username,
          'WrongPassword',
        );

        expect(badResult, equals('Invalid username or password.'));

        final goodResult = await sessionNotifier.login(
          username,
          plainPassword,
        );

        expect(goodResult, isNull);
        expect(sessionNotifier.state.isAuthenticated, isTrue);
        expect(sessionNotifier.state.user?.username, equals(username));
        expect(
          sessionNotifier.state.user?.fullName,
          equals('Dr. Test User'),
        );
      },
    );

    test(
      '9. Repeated consecutive logins do not throw UNIQUE constraint or unexpected error',
      () async {
        for (int i = 0; i < 5; i++) {
          final error = await sessionNotifier.login(
            'admin',
            'Admin@1234',
          );

          expect(error, isNull, reason: 'Failed on iteration $i');
          expect(sessionNotifier.state.isAuthenticated, isTrue);

          sessionNotifier.logout();

          expect(sessionNotifier.state.isAuthenticated, isFalse);
        }
      },
    );

    test(
      '10. All demo accounts authenticate cleanly without unexpected error',
      () async {
        final demoCredentials = {
          'admin': 'Admin@1234',
          'doctor': 'Doctor@1234',
          'nurse': 'Nurse@1234',
          'reception': 'Reception@1234',
          'pharmacy': 'Pharmacy@1234',
          'lab': 'Lab@1234',
          'accounts': 'Accounts@1234',
          'staff': 'Staff@1234',
        };

        for (final entry in demoCredentials.entries) {
          final error = await sessionNotifier.login(
            entry.key,
            entry.value,
          );

          expect(
            error,
            isNull,
            reason: 'Login failed for demo user ${entry.key}',
          );
          expect(sessionNotifier.state.isAuthenticated, isTrue);

          sessionNotifier.logout();
        }
      },
    );

    test(
      '11. registerUser creates new account with hospital selection and logs in automatically',
      () async {
        final regError = await sessionNotifier.registerUser(
          fullName: 'Dr. Sarah Jenkins',
          username: 'sjenkins',
          email: 'sjenkins@caresync.health',
          password: 'Password@1234',
          role: 'Doctor',
          hospitalId: 1,
          hospitalName: 'CareSync Central Hospital',
        );

        expect(regError, isNull);
        expect(sessionNotifier.state.isAuthenticated, isTrue);
        expect(sessionNotifier.state.user?.username, equals('sjenkins'));
        expect(
          sessionNotifier.state.user?.fullName,
          equals('Dr. Sarah Jenkins'),
        );
        expect(sessionNotifier.state.user?.role, equals('Doctor'));
        expect(sessionNotifier.state.user?.hospitalId, equals(1));
        expect(
          sessionNotifier.state.user?.hospitalName,
          equals('CareSync Central Hospital'),
        );
      },
    );

    test('12. registerUser rejects already taken usernames', () async {
      final regError = await sessionNotifier.registerUser(
        fullName: 'Duplicate Admin',
        username: 'admin',
        email: 'duplicate@test.com',
        password: 'Password@1234',
        role: 'Doctor',
      );

      expect(regError, contains('already taken'));
    });

    test(
      '13. login rejects selecting a hospital outside the account scope',
      () async {
        final error = await sessionNotifier.login(
          'doctor',
          'Doctor@1234',
          selectedHospitalId: 2,
          selectedHospitalName: 'CareSync North Clinic',
        );

        expect(
          error,
          equals('Invalid username or password for the selected hospital.'),
        );
        expect(sessionNotifier.state.isAuthenticated, isFalse);
      },
    );

    test(
      'accounts can authenticate into their assigned hospital',
      () async {
        await db.createRegularUser(
          username: 'northdoctor',
          passwordHash: createPasswordHash('NorthDoctor@1234'),
          fullName: 'North Doctor',
          role: 'Doctor',
          email: 'northdoctor@hospital.local',
          hospitalId: 2,
          hospitalName: 'CareSync North Clinic',
        );

        final error = await sessionNotifier.login(
          'northdoctor',
          'NorthDoctor@1234',
          selectedHospitalId: 2,
          selectedHospitalName: 'CareSync North Clinic',
        );

        expect(error, isNull);
        expect(sessionNotifier.state.user?.hospitalId, equals(2));
        expect(
          sessionNotifier.state.user?.hospitalName,
          equals('CareSync North Clinic'),
        );
      },
    );

    test(
      '14. Offline demo Super Admin can sign in with a selected hospital branch',
      () async {
        final error = await sessionNotifier.login(
          'superadmin',
          'superadmin@1234',
          selectedHospitalId: 1,
          selectedHospitalName: 'CareSync Central Hospital',
        );

        expect(error, isNull);
        expect(sessionNotifier.state.isAuthenticated, isTrue);
        expect(sessionNotifier.state.user?.username, equals('superadmin'));
        expect(sessionNotifier.state.user?.role, equals('Super Admin'));
        expect(sessionNotifier.state.user?.hospitalId, equals(1));
      },
    );

    test(
      '15. Platform Super Admin and Hospital Super Admin authenticate with distinct identities',
      () async {
        FlutterSecureStorage.setMockInitialValues({});

        final mockClient = MockClient((request) async {
          final path = request.url.path;

          if (path == '/api/auth/login' ||
              path == '/api/auth/hospital-id-login') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final loginType = body['loginType']?.toString();

            if (body['username'] == 'platform_super' &&
                body['password'] == 'StrongSuperPass12!') {
              if (path == '/api/auth/hospital-id-login' &&
                  loginType != 'SUPER_ADMIN') {
                return http.Response(
                  '{"error":"Use Platform Super Admin login"}',
                  403,
                );
              }

              return http.Response(
                jsonEncode({
                  'accessToken': 'access-sa',
                  'refreshToken': 'refresh-sa',
                  'tokenType': 'Bearer',
                  'expiresIn': 900,
                  'user': {
                    'id': 1,
                    'username': 'platform_super',
                    'fullName': 'Platform Super Admin',
                    'role': 'SUPER_ADMIN',
                    'hospitalId': null,
                  },
                }),
                200,
              );
            }

            if (body['username'] == 'hosp_super' &&
                body['password'] == 'HospitalPass12!') {
              if (path == '/api/auth/hospital-id-login' &&
                  loginType == 'SUPER_ADMIN') {
                return http.Response(
                  '{"error":"Platform Super Admin credentials are required."}',
                  403,
                );
              }

              if (path == '/api/auth/hospital-id-login' &&
                  body['hospitalId'] != '123456789012') {
                return http.Response(
                  '{"error":"Invalid hospital ID, username, or password"}',
                  401,
                );
              }

              return http.Response(
                jsonEncode({
                  'accessToken': 'access-hsa',
                  'refreshToken': 'refresh-hsa',
                  'tokenType': 'Bearer',
                  'expiresIn': 900,
                  'user': {
                    'id': 2,
                    'username': 'hosp_super',
                    'fullName': 'Hospital Super Admin',
                    'role': 'HOSPITAL_SUPER_ADMIN',
                    'hospitalId': 123456789012,
                  },
                }),
                200,
              );
            }

            return http.Response(
              '{"error":"Invalid username or password"}',
              401,
            );
          }

          if (path == '/api/v1/hospitals/me') {
            return http.Response(
              jsonEncode({
                'hospitalId': '123456789012',
                'hospitalUuid': '11111111-1111-4111-8111-111111111111',
                'name': 'City General Hospital',
                'code': 'CGH',
                'type': 'General Hospital',
              }),
              200,
            );
          }

          return http.Response('[]', 200);
        });

        final remoteClient = BackendApiClient(
          baseUrl: 'http://localhost:12223',
          client: mockClient,
        );

        final remoteSession = SessionNotifier(db, remoteClient);

        addTearDown(() async {
          remoteSession.logout();
        });

        // Platform Super Admin must remain platform-scoped.
        final platformError = await remoteSession.login(
          'platform_super',
          'StrongSuperPass12!',
          selectedHospitalId: 1,
          selectedHospitalName: 'CareSync Central Hospital',
        );

        expect(platformError, isNull);
        expect(remoteSession.state.isAuthenticated, isTrue);
        expect(
          remoteSession.state.user?.backendRole,
          equals('SUPER_ADMIN'),
        );
        expect(
          remoteSession.state.user?.isPlatformSuperAdmin,
          isTrue,
        );
        expect(
          remoteSession.state.user?.isHospitalScopedRemote,
          isFalse,
        );
        expect(
          remoteSession.state.user?.hospitalId,
          isNull,
        );
        expect(
          remoteSession.state.user?.role,
          equals('Platform Super Admin'),
        );

        remoteSession.logout();

        // Hospital Super Admin must remain scoped to its own hospital.
        final hospitalError = await remoteSession.loginWithHospitalId(
          hospitalId: '123456789012',
          username: 'hosp_super',
          password: 'HospitalPass12!',
          loginType: 'USER',
        );

        expect(hospitalError, isNull);
        expect(remoteSession.state.isAuthenticated, isTrue);
        expect(
          remoteSession.state.user?.backendRole,
          equals('HOSPITAL_SUPER_ADMIN'),
        );
        expect(
          remoteSession.state.user?.isHospitalScopedRemote,
          isTrue,
        );
        expect(
          remoteSession.state.user?.isPlatformSuperAdmin,
          isFalse,
        );
        expect(
          remoteSession.state.user?.role,
          equals('Hospital Super Admin'),
        );
        expect(
          remoteSession.state.user?.hospitalId,
          equals(123456789012),
        );
        expect(
          remoteSession.state.user?.hospitalName,
          equals('City General Hospital'),
        );

        remoteSession.logout();

        // Hospital Super Admin credentials must not authenticate as Platform Super Admin.
        final hospitalAsPlatformError = await remoteSession.loginWithHospitalId(
          username: 'hosp_super',
          password: 'HospitalPass12!',
          loginType: 'SUPER_ADMIN',
        );

        expect(
          hospitalAsPlatformError,
          equals('Platform Super Admin credentials are required.'),
        );
        expect(remoteSession.state.isAuthenticated, isFalse);
      },
    );

    test(
      '16. Session unlock works for accounts persisted in app_users',
      () async {
        final loginError = await sessionNotifier.login(
          'superadmin',
          'superadmin@1234',
          selectedHospitalId: 1,
        );

        expect(loginError, isNull);

        sessionNotifier.lock();

        expect(sessionNotifier.state.isLocked, isTrue);

        final badUnlock = await sessionNotifier.unlock('WrongPass');

        expect(badUnlock, isNotNull);
        expect(sessionNotifier.state.isLocked, isTrue);

        final goodUnlock = await sessionNotifier.unlock(
          'superadmin@1234',
        );

        expect(goodUnlock, isNull);
        expect(sessionNotifier.state.isLocked, isFalse);
      },
    );
  });
}
