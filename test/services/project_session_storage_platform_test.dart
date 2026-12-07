import 'dart:convert';

import 'package:coffee_timer/services/auth/project_session_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'the real SDK restores a direct session when started on the proxy',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      // Use SDK storage here. It writes raw browser localStorage on web and
      // SharedPreferences on the phone, with different key namespaces.
      final old = SharedPreferencesLocalStorage(
        persistSessionKey: 'sb-libraryqa-auth-token',
      );
      await old.initialize();
      const uid = '00000000-0000-4000-8000-000000000001';
      final expiry = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
      final claims = base64Url
          .encode(utf8.encode(jsonEncode({'sub': uid, 'exp': expiry})))
          .replaceAll('=', '');
      await old.persistSession(
        jsonEncode({
          'access_token': 'test.$claims.signature',
          'refresh_token': 'synthetic-refresh',
          'token_type': 'bearer',
          'expires_in': 3600,
          'expires_at': expiry,
          'user': {
            'id': uid,
            'aud': 'authenticated',
            'created_at': '2026-01-01T00:00:00Z',
            'app_metadata': {'provider': 'apple'},
            'user_metadata': {},
            'is_anonymous': false,
          },
        }),
      );
      final storage = await ProjectSessionStorage.prepare(
        directUrl: 'https://libraryqa.example.test',
        proxyUrl: 'https://proxyqa.example.test',
        prefs: prefs,
      );
      final sdk = await Supabase.initialize(
        url: 'https://proxyqa.example.test',
        anonKey: 'synthetic',
        debug: false,
        authOptions: FlutterAuthClientOptions(
          localStorage: storage,
          autoRefreshToken: false,
          detectSessionInUri: false,
        ),
      );
      addTearDown(() async {
        await sdk.dispose();
        await storage.removePersistedSession();
      });
      expect(sdk.client.auth.currentUser?.id, uid);
      expect(await old.hasAccessToken(), isFalse);
    },
  );
}
