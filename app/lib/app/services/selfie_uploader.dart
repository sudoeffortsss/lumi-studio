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
  // A network that takes the photo and never answers ends a try after 30
  // seconds, and only twice, because the user may be looking at a spinner.
  const maxRetries = 3; // 4 tries total
  for (var attempt = 0; ; attempt++) {
    try {
      await supabase.storage
          .from('user_uploads')
          .upload(
            path,
            selfie,
            fileOptions: FileOptions(
              contentType: 'image/$safeExt',
              upsert: true,
            ),
          )
          .timeout(const Duration(seconds: 30));
      return path;
    } on TimeoutException catch (e) {
      if (attempt >= 1) rethrow;
      debugPrint('selfie upload timeout (attempt ${attempt + 1}): $e');
    } on SocketException catch (e) {
      if (attempt >= maxRetries) rethrow;
      debugPrint('selfie upload socket error (attempt ${attempt + 1}): $e');
    } on http.ClientException catch (e) {
      if (attempt >= maxRetries) rethrow;
      debugPrint('selfie upload client error (attempt ${attempt + 1}): $e');
    } on StorageException catch (e) {
      // Transient edge/origin errors from Storage's Cloudflare front —
      // 520 ("origin returned an unknown response"), 502/503/504, 500,
      // and 429 (rate limit) — are worth a retry; the fixed upsert path
      // makes it idempotent. A single transient 520 was failing the whole
      // onboarding generation (real device, 2026-07-02) because these were
      // uncaught here and bubbled straight up as a hard failure.
      // Non-transient storage errors (400/401/403/404/413) rethrow now —
      // a retry can't fix a bad request, missing auth, or oversize file.
      final code = int.tryParse(e.statusCode ?? '');
      const retryable = {500, 502, 503, 504, 520, 429};
      if (code == null || !retryable.contains(code) || attempt >= maxRetries) {
        rethrow;
      }
      debugPrint(
        'selfie upload storage $code (attempt ${attempt + 1}): ${e.message}',
      );
    }
    await Future<void>.delayed(Duration(milliseconds: 400 * (attempt + 1)));
  }
}
