class CloudFile {
  const CloudFile({
    required this.id,
    required this.name,
    required this.isFolder,
    this.size,
    this.modified,
    this.mimeType,
  });

  final String id;
  final String name;
  final bool isFolder;
  final int? size;
  final DateTime? modified;
  final String? mimeType;

  String get downloadName {
    if (mimeType?.startsWith('application/vnd.google-apps.') ?? false) {
      return name.toLowerCase().endsWith('.pdf') ? name : '$name.pdf';
    }
    return name;
  }
}
