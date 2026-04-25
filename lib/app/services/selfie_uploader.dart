import 'dart:io';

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

  await supabase.storage.from('user_uploads').upload(
        path,
        selfie,
        fileOptions: FileOptions(
          contentType: 'image/$safeExt',
          upsert: false,
        ),
      );
  return path;
}
