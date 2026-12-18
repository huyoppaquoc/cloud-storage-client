import 'package:material_ui/material_ui.dart';

import '../models/cloud_file.dart';

class StorageSectionLabel extends StatelessWidget {
  const StorageSectionLabel(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: TextStyle(
        color: Colors.blueGrey.shade500,
        fontSize: 10,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.1,
      ),
    );
  }
}

class StorageColumnLabel extends StatelessWidget {
  const StorageColumnLabel(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: TextStyle(
        color: Colors.blueGrey.shade500,
        fontSize: 10,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.8,
      ),
    );
  }
}

class StorageProviderTile extends StatelessWidget {
  const StorageProviderTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.connected,
    required this.onTap,
    super.key,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final bool connected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? const Color(0xFFEFF2FF) : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: selected
                    ? const Color(0xFF3157D5)
                    : Colors.blueGrey.shade600,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: selected
                            ? const Color(0xFF203EA1)
                            : Colors.black87,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.blueGrey.shade600,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              if (connected)
                const Icon(Icons.circle, size: 7, color: Color(0xFF21875A)),
            ],
          ),
        ),
      ),
    );
  }
}

class StorageFileRow extends StatelessWidget {
  const StorageFileRow({
    required this.file,
    required this.onOpen,
    required this.onDownload,
    required this.onProxy,
    required this.playlistSelected,
    required this.onPlaylistSelectionChanged,
    super.key,
  });

  final CloudFile file;
  final VoidCallback? onOpen;
  final VoidCallback? onDownload;
  final VoidCallback? onProxy;
  final bool playlistSelected;
  final VoidCallback? onPlaylistSelectionChanged;

  @override
  Widget build(BuildContext context) {
    final icon = file.isFolder
        ? file.isShortcut
              ? Icons.folder_copy_outlined
              : Icons.folder_rounded
        : _fileIcon(file.name, file.mimeType, file.isShortcut);
    final iconColor = file.isFolder
        ? const Color(0xFFE3A928)
        : const Color(0xFF6077C8);

    return InkWell(
      onDoubleTap: onOpen,
      onTap: onOpen,
      child: SizedBox(
        height: 62,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(
            children: [
              Expanded(
                flex: 5,
                child: Row(
                  children: [
                    Icon(icon, size: 20, color: iconColor),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Text(
                        file.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: file.isFolder
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  file.isFolder ? '—' : _formatSize(file.size),
                  style: TextStyle(
                    color: Colors.blueGrey.shade700,
                    fontSize: 12,
                  ),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  file.modified == null ? '—' : _formatDate(file.modified!),
                  style: TextStyle(
                    color: Colors.blueGrey.shade700,
                    fontSize: 12,
                  ),
                ),
              ),
              SizedBox(
                width: 168,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: file.isFolder
                      ? Icon(
                          Icons.chevron_right,
                          size: 20,
                          color: Colors.blueGrey.shade400,
                        )
                      : Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (onPlaylistSelectionChanged != null)
                              IconButton(
                                tooltip: playlistSelected
                                    ? 'Remove ${file.name} from playlist'
                                    : 'Select ${file.name} for playlist',
                                onPressed: onPlaylistSelectionChanged,
                                visualDensity: VisualDensity.compact,
                                icon: Icon(
                                  playlistSelected
                                      ? Icons.playlist_add_check_outlined
                                      : Icons.playlist_add_outlined,
                                  size: 19,
                                ),
                              ),
                            IconButton(
                              tooltip: 'Serve ${file.name} over HTTP',
                              onPressed: onProxy,
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.link, size: 19),
                            ),
                            IconButton(
                              tooltip: 'Download ${file.name}',
                              onPressed: onDownload,
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(
                                Icons.download_outlined,
                                size: 19,
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  IconData _fileIcon(String name, String? mimeType, bool isShortcut) {
    if (isShortcut) return Icons.shortcut;
    if (mimeType?.startsWith('image/') ?? false) {
      return Icons.image_outlined;
    }
    if (mimeType?.startsWith('video/') ?? false) {
      return Icons.movie_outlined;
    }
    if (mimeType?.startsWith('audio/') ?? false) {
      return Icons.audio_file_outlined;
    }
    final extension = name.split('.').last.toLowerCase();
    if (['pdf', 'doc', 'docx', 'txt', 'rtf'].contains(extension)) {
      return Icons.description_outlined;
    }
    if (['zip', '7z', 'rar', 'gz'].contains(extension)) {
      return Icons.archive_outlined;
    }
    return Icons.insert_drive_file_outlined;
  }

  String _formatSize(int? size) {
    if (size == null || size < 0) return '—';
    if (size < 1024) return '$size B';
    if (size < 1024 * 1024) return '${(size / 1024).toStringAsFixed(1)} KB';
    if (size < 1024 * 1024 * 1024) {
      return '${(size / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(size / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  String _formatDate(DateTime date) {
    final local = date.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '$month/$day/${local.year}';
  }
}
