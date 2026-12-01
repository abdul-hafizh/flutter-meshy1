class TrackingEvent {
  final String note;
  final String status;
  final DateTime? updatedAt;

  /// The courier's photos for this step (proof of pickup / delivery), if any.
  final List<String> images;

  const TrackingEvent({required this.note, required this.status, this.updatedAt, this.images = const []});

  factory TrackingEvent.fromJson(Map<String, dynamic> json) {
    return TrackingEvent(
      note: json['note']?.toString() ?? '',
      status: json['status']?.toString() ?? '',
      updatedAt: DateTime.tryParse(json['updated_at']?.toString() ?? ''),
      images: (json['images'] as List<dynamic>? ?? []).map((e) => e.toString()).where((u) => u.startsWith('https://')).toList(),
    );
  }
}
