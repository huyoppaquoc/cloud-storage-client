class CloudFile {
  const CloudFile({
    required this.id,
    required this.name,
    required this.isFolder,
    this.size,
    this.modified,
    this.mimeType,
    this.isShortcut = false,
    this.resourceKey,
  });

  final String id;
  final String name;
  final bool isFolder;
  final int? size;
  final DateTime? modified;
  final String? mimeType;
  final bool isShortcut;
  final String? resourceKey;

  factory CloudFile.fromGoogleDriveJson(Map<String, dynamic> json) {
    final shortcut = json['mimeType'] == 'application/vnd.google-apps.shortcut';
    final shortcutDetails = json['shortcutDetails'] as Map<String, dynamic>?;
    final targetId = shortcutDetails?['targetId'] as String?;
    final targetMimeType = shortcutDetails?['targetMimeType'] as String?;
    final targetResourceKey = shortcutDetails?['targetResourceKey'] as String?;
    final originalId = json['id'] as String?;
    final id = shortcut ? targetId ?? originalId : originalId;
    final mimeType = shortcut ? targetMimeType : json['mimeType'] as String?;
    final name = json['name'] as String?;
    if (id == null || id.isEmpty || name == null) {
      throw const FormatException(
        'Google Drive returned a file without an ID or name.',
      );
    }

    return CloudFile(
      id: id,
      name: name,
      isFolder: mimeType == 'application/vnd.google-apps.folder',
      size: int.tryParse(json['size']?.toString() ?? ''),
      modified: DateTime.tryParse(json['modifiedTime'] as String? ?? ''),
      mimeType: mimeType,
      isShortcut: shortcut,
      resourceKey: shortcut
          ? targetResourceKey
          : json['resourceKey'] as String?,
    );
  }

  String get downloadName {
    if (mimeType?.startsWith('application/vnd.google-apps.') ?? false) {
      return name.toLowerCase().endsWith('.pdf') ? name : '$name.pdf';
    }
    return name;
  }
}
