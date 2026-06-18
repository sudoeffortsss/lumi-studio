import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

/// Upload a user's selfie to the `user_uploads` bucket under their own
/// folder (required by RLS). Returns the storage path — pass that to
/// the backend (`/api/generate` or `/api/profile`) to reuse the file
/// without re-uploading.
///
/// Used by both the onboarding SelfieScreen (one-time capture) and
/// GenerationsStore (per-quiz re-capture if we ever re-enable that flow).
Future<String> uploadSelfieToSupabase(File selfie, {String prefix = ''}) async {
  final supabase = Supabase.instance.client;
  final user = supabase.auth.currentUser;
  if (user == null) {
    throw StateError('Not signed in — cannot upload selfie');
  }
  final ext = selfie.path.split('.').last.toLowerCase();
  final safeExt = ['jpg', 'jpeg', 'png', 'heic'].contains(ext) ? ext : 'jpg';
  final ts = DateTime.now().millisecondsSinceEpoch;
  final shortId = user.id.substring(0, 8);
  final filename = prefix.isEmpty
      ? '$ts-$shortId.$safeExt'
      : '$prefix-$ts-$shortId.$safeExt';
  final path = '${user.id}/$filename';

  // Bounded transient-retry: this upload is on the critical path for
  // onboarding selfie, avatar change, and every generation. Retry only
  // flaky network failures (timeout / dropped socket / client error);
  // rethrow StorageException / auth / 4xx immediately — those won't
  // succeed on a re-attempt.
  // upsert:true makes the retry idempotent on `path`: if the first
  // attempt's bytes landed server-side but the response was lost to a
  // timeout/socket drop, the retry OVERWRITES the same (unique, per-call
  // timestamped) path instead of getting a 409 "already exists" that would
  // surface a successful upload as a failure.
  const maxRetries = 2; // 3 tries total
  for (var attempt = 0; ; attempt++) {
    try {
      await supabase.storage.from('user_uploads').upload(
            path,
            selfie,
            fileOptions: FileOptions(
              contentType: 'image/$safeExt',
              upsert: true,
            ),
          );
      return path;
    } on TimeoutException catch (e) {
      if (attempt >= maxRetries) rethrow;
      debugPrint('selfie upload timeout (attempt ${attempt + 1}): $e');
    } on SocketException catch (e) {
      if (attempt >= maxRetries) rethrow;
      debugPrint('selfie upload socket error (attempt ${attempt + 1}): $e');
    } on http.ClientException catch (e) {
      if (attempt >= maxRetries) rethrow;
      debugPrint('selfie upload client error (attempt ${attempt + 1}): $e');
    }
    await Future<void>.delayed(Duration(milliseconds: 300 * (attempt + 1)));
  }
}
