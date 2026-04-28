/// One in-flight or completed Gemini generation. Exposed by
/// GenerationsStore so any screen (FullLookScreen, a global banner,
/// Home) can render the same state. Jobs persist across screen pops
/// so the user can walk away while Gemini bakes.
enum GenerationStatus {
  uploading,   // selfie is being pushed to Supabase Storage
  generating,  // /api/generate is in flight
  complete,    // signed_url is ready to render
  failed,      // network / API / quota error — see [errorMessage]
}

class GenerationJob {
  GenerationJob({
    required this.archetypeId,
    required this.startedAt,
    this.status = GenerationStatus.uploading,
    this.storagePath,
    this.signedUrl,
    this.generationId,
    this.errorMessage,
    this.isFavorite = false,
  });

  final String archetypeId;
  final DateTime startedAt;

  GenerationStatus status;
  String? storagePath;   // the selfie path in user_uploads, filled after upload
  String? signedUrl;     // the after-image signed URL, filled on complete
  String? generationId;  // DB row id, filled on complete
  String? errorMessage;  // human-readable, filled on failed
  bool isFavorite;       // mirrors generations.is_favorite, toggled via API

  bool get isInFlight =>
      status == GenerationStatus.uploading || status == GenerationStatus.generating;
  bool get isComplete => status == GenerationStatus.complete;
  bool get isFailed => status == GenerationStatus.failed;
}
