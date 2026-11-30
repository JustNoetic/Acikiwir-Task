/// Where a course or task came from.
enum ItemSource {
  manual,
  moodle;

  static ItemSource parse(String? raw) =>
      raw == 'moodle' ? ItemSource.moodle : ItemSource.manual;
}

/// A subject ("matkul"). Created by hand or imported from Moodle; both kinds
/// live side by side and are told apart by [source].
class Course {
  const Course({
    required this.id,
    required this.name,
    this.shortName = '',
    this.source = ItemSource.manual,
    this.externalId,
    this.url,
    this.isActive = true,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final String shortName;
  final ItemSource source;

  /// Moodle course id for imported courses.
  final String? externalId;

  /// Page to open in the browser (Moodle course page).
  final String? url;

  /// Moodle courses that are no longer "in progress" become inactive.
  final bool isActive;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isMoodle => source == ItemSource.moodle;

  Course copyWith({
    String? name,
    String? shortName,
    String? url,
    bool? isActive,
    DateTime? updatedAt,
  }) {
    return Course(
      id: id,
      name: name ?? this.name,
      shortName: shortName ?? this.shortName,
      source: source,
      externalId: externalId,
      url: url ?? this.url,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'short_name': shortName,
        'source': source.name,
        'external_id': externalId,
        'url': url,
        'is_active': isActive ? 1 : 0,
        'created_at': createdAt.toUtc().toIso8601String(),
        'updated_at': updatedAt.toUtc().toIso8601String(),
      };

  factory Course.fromMap(Map<String, dynamic> map) => Course(
        id: map['id'] as String,
        name: map['name'] as String,
        shortName: (map['short_name'] as String?) ?? '',
        source: ItemSource.parse(map['source'] as String?),
        externalId: map['external_id'] as String?,
        url: map['url'] as String?,
        isActive: (map['is_active'] as int? ?? 1) == 1,
        createdAt: DateTime.parse(map['created_at'] as String).toLocal(),
        updatedAt: DateTime.parse(map['updated_at'] as String).toLocal(),
      );
}
