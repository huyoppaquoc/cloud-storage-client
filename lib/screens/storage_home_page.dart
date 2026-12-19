import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../dialogs/help_dialog.dart';
import '../dialogs/settings_dialog.dart';
import '../models/cloud_file.dart';
import '../services/file_proxy_server.dart';
import '../services/google_drive_service.dart';
import '../services/secure_config_store.dart';
import '../services/s3_service.dart';
import '../widgets/storage_widgets.dart';

class StorageHomePage extends StatefulWidget {
  const StorageHomePage({
    this.store,
    this.drive,
    this.s3ServiceBuilder,
    super.key,
  });

  final SecureConfigStore? store;
  final GoogleDriveService? drive;
  final S3Service Function(AppConfig config)? s3ServiceBuilder;

  @override
  State<StorageHomePage> createState() => _StorageHomePageState();
}

class _StorageHomePageState extends State<StorageHomePage> {
  late final _store = widget.store ?? SecureConfigStore();
  late final _drive = widget.drive ?? GoogleDriveService(_store);
  late final _s3ServiceBuilder = widget.s3ServiceBuilder ?? S3Service.new;
  AppConfig _config = AppConfig.empty;
  List<S3Profile> _s3Profiles = [];
  List<GoogleSession> _googleAccounts = [];
  CloudProvider _provider = CloudProvider.s3;
  List<CloudFile> _files = [];
  final Set<String> _playlistSelection = {};
  String _s3Prefix = '';
  final List<_DriveFolder> _driveFolders = [];
  bool _ready = false;
  bool _loading = false;
  bool _working = false;
  FileProxyServer? _fileProxyServer;
  int _loadGeneration = 0;
  String? _error;
  String? _copyableError;
  String? _errorDetailsToCopy;
  String? _notice;
  String _filter = '';

  String get _driveFolderId =>
      _driveFolders.isEmpty ? 'root' : _driveFolders.last.id;

  String? get _driveFolderResourceKey =>
      _driveFolders.isEmpty ? null : _driveFolders.last.resourceKey;

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _initialize() async {
    try {
      final config = await _store.readConfig();
      final s3Profiles = _store.s3ProfilesSync;
      final googleAccounts = await _store.readGoogleAccounts();
      if (!mounted) return;
      setState(() {
        _config = config;
        _s3Profiles = s3Profiles;
        _googleAccounts = googleAccounts;
        _ready = true;
      });
      if (config.s3Ready) {
        await _loadFiles();
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _ready = true;
        _error = _friendlyError(error);
      });
    }
  }

  @override
  void dispose() {
    _drive.close();
    final proxy = _fileProxyServer;
    if (proxy != null) unawaited(proxy.close());
    super.dispose();
  }

  Future<void> _loadFiles() async {
    if (!_ready) return;
    final generation = ++_loadGeneration;
    final provider = _provider;
    final config = _config;
    final s3Prefix = _s3Prefix;
    final driveFolderId = _driveFolderId;
    final driveFolderResourceKey = _driveFolderResourceKey;
    if (provider == CloudProvider.s3 && !config.s3Ready) {
      setState(() {
        _files = [];
        _playlistSelection.clear();
        _error = null;
        _loading = false;
      });
      return;
    }

    setState(() {
      _playlistSelection.clear();
      _loading = true;
      _error = null;
      _notice = null;
    });
    try {
      if (provider == CloudProvider.googleDrive &&
          !await _store.hasGoogleSession()) {
        if (!mounted || generation != _loadGeneration) return;
        setState(() => _files = []);
        return;
      }
      final files = provider == CloudProvider.s3
          ? await _s3ServiceBuilder(config).list(s3Prefix)
          : await _drive.list(
              driveFolderId,
              resourceKey: driveFolderResourceKey,
            );
      if (!mounted || generation != _loadGeneration) return;
      setState(() => _files = files);
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _openSettings({
    bool addS3Profile = false,
    bool googleDriveOnly = false,
  }) async {
    final settingsConfig = addS3Profile
        ? AppConfig(
            region: '',
            bucket: '',
            accessKey: '',
            secretKey: '',
            sessionToken: '',
            googleClientId: _config.googleClientId,
            googleClientSecret: _config.googleClientSecret,
          )
        : _config;
    final updated = await showDialog<AppConfig>(
      context: context,
      builder: (context) => SettingsDialog(
        config: settingsConfig,
        addingS3Profile: addS3Profile,
        googleDriveOnly: googleDriveOnly,
      ),
    );
    if (updated == null) return;

    try {
      final previousClientId = _config.googleClientId;
      final savedConfig = await _store.writeConfig(updated);
      if (previousClientId != updated.googleClientId) {
        final accounts = await _store.readGoogleAccounts();
        for (final account in accounts) {
          if (!account.isServiceAccount) {
            await _store.clearGoogleSession(account.accountId);
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _config = savedConfig;
        _s3Profiles = _store.s3ProfilesSync;
        _googleAccounts = _store.googleAccountsSync;
        _error = null;
      });
      await _loadFiles();
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    }
  }

  Future<void> _exportSettings() async {
    if (_working) return;
    setState(() {
      _working = true;
      _error = null;
      _notice = null;
    });
    try {
      final settings = await _store.exportSettings();
      final savedFile = await FilePicker.saveFile(
        dialogTitle: 'Export CloudShelf settings',
        fileName: 'cloudshelf-settings.json',
        mimeType: 'application/json',
        bytes: Uint8List.fromList(utf8.encode(settings)),
      );
      if (!mounted || savedFile == null) return;
      setState(
        () => _notice =
            'Settings exported. The file contains storage credentials; keep it secure.',
      );
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _importSettings() async {
    if (_working) return;
    PlatformFile? selectedFile;
    try {
      selectedFile = await FilePicker.pickFile(
        dialogTitle: 'Import CloudShelf settings',
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
      return;
    }
    if (!mounted || selectedFile == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Replace provider settings?'),
        content: const Text(
          'This replaces all saved S3 profiles and Google Drive setup '
          'credentials. Connected Google accounts are not imported. '
          'Only import a settings file you trust.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Replace settings'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;

    setState(() {
      _working = true;
      _error = null;
      _notice = null;
    });
    try {
      final previousClientId = _config.googleClientId;
      await _store.importSettings(await selectedFile.xFile.readAsString());
      final config = await _store.readConfig();
      if (previousClientId != config.googleClientId) {
        final accounts = await _store.readGoogleAccounts();
        for (final account in accounts) {
          if (!account.isServiceAccount) {
            await _store.clearGoogleSession(account.accountId);
          }
        }
      }
      final googleAccounts = await _store.readGoogleAccounts();
      if (!mounted) return;
      setState(() {
        _config = config;
        _s3Profiles = _store.s3ProfilesSync;
        _googleAccounts = googleAccounts;
        _s3Prefix = '';
        _filter = '';
      });
      await _loadFiles();
      if (mounted) setState(() => _notice = 'Settings imported.');
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _selectS3Profile(String profileId) async {
    if (_working || profileId == _store.activeS3ProfileIdSync) return;
    setState(() {
      _working = true;
      _error = null;
      _notice = null;
    });
    try {
      await _store.setActiveS3Profile(profileId);
      final config = await _store.readConfig();
      if (!mounted) return;
      setState(() {
        _config = config;
        _s3Profiles = _store.s3ProfilesSync;
        _s3Prefix = '';
        _filter = '';
      });
      await _loadFiles();
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _removeS3Profile() async {
    final profile = _store.activeS3ProfileSync;
    if (_working || profile == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove S3 account?'),
        content: Text(
          'Remove ${profile.name} (${profile.bucket}) from CloudShelf? '
          'Its saved credentials will be deleted from this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove account'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await _store.clearS3Profile(profile.id);
      final config = await _store.readConfig();
      if (!mounted) return;
      setState(() {
        _config = config;
        _s3Profiles = _store.s3ProfilesSync;
        _s3Prefix = '';
        _notice = '${profile.name} removed from CloudShelf.';
      });
      await _loadFiles();
      if (mounted) {
        setState(() => _notice = '${profile.name} removed from CloudShelf.');
      }
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _connectGoogleDrive() async {
    if (_config.googleClientId.trim().isEmpty ||
        _config.googleClientSecret.trim().isEmpty) {
      await _openSettings(googleDriveOnly: true);
      if (_config.googleClientId.trim().isEmpty ||
          _config.googleClientSecret.trim().isEmpty) {
        return;
      }
    }
    setState(() {
      _working = true;
      _error = null;
      _notice = 'Waiting for Google sign-in in your browser…';
    });
    try {
      await _drive.connect(
        _config.googleClientId.trim(),
        clientSecret: _config.googleClientSecret.trim(),
      );
      if (!mounted) return;
      setState(() => _googleAccounts = _store.googleAccountsSync);
      await _loadFiles();
      if (mounted) setState(() => _notice = 'Google Drive account connected.');
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _connectGoogleServiceAccount() async {
    PlatformFile? selectedFile;
    try {
      selectedFile = await FilePicker.pickFile(
        dialogTitle: 'Choose a Google service account JSON key',
      );
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
      return;
    }
    if (!mounted || selectedFile == null) return;

    setState(() {
      _working = true;
      _error = null;
      _notice = 'Connecting Google service account…';
    });
    try {
      final credentialJson = await selectedFile.xFile.readAsString();
      await _drive.connectServiceAccount(credentialJson);
      if (!mounted) return;
      setState(() => _googleAccounts = _store.googleAccountsSync);
      await _loadFiles();
      if (mounted) {
        setState(
          () => _notice =
              'Google service account connected with read-only access.',
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _disconnectGoogleDrive() async {
    final account = _store.activeGoogleAccountSync;
    if (account == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove Google account?'),
        content: Text(
          'Remove ${account.label} from CloudShelf? '
          'This removes its saved credentials from this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove account'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _store.clearGoogleSession(account.accountId);
      if (account.isServiceAccount) {
        _drive.forgetServiceAccount(account.accountId);
      }
      if (!mounted) return;
      final accounts = await _store.readGoogleAccounts();
      setState(() {
        _googleAccounts = accounts;
        _driveFolders.clear();
        _notice = '${account.label} removed from CloudShelf.';
      });
      await _loadFiles();
      if (mounted) {
        setState(() => _notice = '${account.label} removed from CloudShelf.');
      }
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    }
  }

  Future<void> _selectGoogleAccount(String accountId) async {
    if (_working || accountId == _store.activeGoogleAccountIdSync) return;
    setState(() {
      _working = true;
      _error = null;
      _notice = null;
    });
    try {
      await _store.setActiveGoogleAccount(accountId);
      if (!mounted) return;
      setState(() {
        _googleAccounts = _store.googleAccountsSync;
        _driveFolders.clear();
        _filter = '';
      });
      await _loadFiles();
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _upload() async {
    if (_working) return;
    if (_provider == CloudProvider.googleDrive &&
        _store.activeGoogleAccountSync?.isServiceAccount == true) {
      setState(
        () => _error =
            'Google service accounts can only browse and download files.',
      );
      return;
    }
    final provider = _provider;
    final config = _config;
    final s3Prefix = _s3Prefix;
    final driveFolderId = _driveFolderId;
    final driveFolderResourceKey = _driveFolderResourceKey;
    PlatformFile? result;
    try {
      result = await FilePicker.pickFile(
        dialogTitle: 'Choose a file to upload',
      );
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
      return;
    }
    if (!mounted) return;
    final selectedFile = result;
    if (selectedFile == null) return;
    final path = selectedFile.path;
    if (path == null) {
      setState(() => _error = 'The selected file could not be opened.');
      return;
    }
    final file = File(path);
    _copyableError = null;
    _errorDetailsToCopy = null;
    setState(() {
      _working = true;
      _error = null;
      _notice = 'Uploading ${selectedFile.name}…';
    });
    try {
      if (provider == CloudProvider.s3) {
        await _s3ServiceBuilder(config).upload(file, s3Prefix);
      } else {
        await _drive.upload(
          file,
          driveFolderId,
          folderResourceKey: driveFolderResourceKey,
        );
      }
      if (!mounted) return;
      await _loadFiles();
      if (mounted) {
        final destination = provider == CloudProvider.s3
            ? 'S3-compatible storage'
            : 'Google Drive';
        setState(
          () => _notice = '${selectedFile.name} uploaded to $destination.',
        );
      }
    } catch (error, stackTrace) {
      if (!mounted) return;
      final message = _friendlyError(error);
      _copyableError = message;
      _errorDetailsToCopy = '$error\n$stackTrace';
      setState(() => _error = message);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _download(CloudFile file) async {
    if (_working) return;
    final provider = _provider;
    final config = _config;
    final s3ServiceBuilder = _s3ServiceBuilder;
    Uri? directoryUri;
    try {
      directoryUri = await FilePicker.pickDirectory(
        dialogTitle: 'Choose a folder for the download',
      );
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
      return;
    }
    if (!mounted) return;
    if (directoryUri == null) return;
    final directory = directoryUri.toFilePath();

    setState(() {
      _working = true;
      _error = null;
      _notice = 'Downloading ${file.name}…';
    });
    try {
      final bytes = provider == CloudProvider.s3
          ? await s3ServiceBuilder(config).download(file.id)
          : await _drive.download(file);
      final destination = await _newDownloadFile(directory, file.downloadName);
      await destination.writeAsBytes(bytes, flush: true);
      if (!mounted) return;
      setState(() => _notice = 'Downloaded to ${destination.path}');
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _serveFile(CloudFile file) =>
      _serveFiles([file], asPlaylist: false);

  Future<void> _serveSelectedPlaylist() {
    final selectedFiles = _files
        .where(
          (file) =>
              _playlistSelection.contains(file.id) &&
              !file.isFolder &&
              _isMp4(file),
        )
        .toList();
    return _serveFiles(selectedFiles, asPlaylist: true);
  }

  Future<void> _serveFiles(
    List<CloudFile> files, {
    required bool asPlaylist,
  }) async {
    if (_working || files.isEmpty) return;
    final unknownSizeFiles = files.where((file) => file.size == null).toList();
    if (unknownSizeFiles.isNotEmpty) {
      final downloadNames = unknownSizeFiles
          .map((file) => '"${file.downloadName}"')
          .join(', ');
      final shouldContinue = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            unknownSizeFiles.length == 1
                ? 'File size is unknown'
                : 'Some file sizes are unknown',
          ),
          content: Text(
            'To support byte-range requests, the proxy must download the '
            'entire $downloadNames file${unknownSizeFiles.length == 1 ? '' : 's'} '
            'into memory on its first request '
            'and keep it cached '
            'until the proxy stops. Continue?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Continue'),
            ),
          ],
        ),
      );
      if (!mounted || shouldContinue != true || _working) return;
    }

    final provider = _provider;
    final config = _config;
    final file = files.first;
    final s3Service = provider == CloudProvider.s3
        ? _s3ServiceBuilder(config)
        : null;
    setState(() {
      _working = true;
      _error = null;
      _notice = asPlaylist
          ? 'Building M3U8 playlist for ${files.length} file${files.length == 1 ? '' : 's'}…'
          : 'Starting HTTP proxy for ${file.name}…';
    });

    try {
      ProxyFileReader fileReader(CloudFile selectedFile) {
        return ({int? start, int? end}) {
          if (start == null || end == null) {
            return provider == CloudProvider.s3
                ? s3Service!.download(selectedFile.id)
                : _drive.download(selectedFile);
          }
          return provider == CloudProvider.s3
              ? s3Service!.downloadRange(
                  selectedFile.id,
                  start: start,
                  end: end,
                )
              : _drive.downloadRange(selectedFile, start: start, end: end);
        };
      }

      final proxy = await FileProxyServer.start(
        fileName: file.downloadName,
        size: file.size,
        contentType:
            file.mimeType?.startsWith('application/vnd.google-apps.') == true
            ? 'application/pdf'
            : file.mimeType ?? 'application/octet-stream',
        read: fileReader(file),
        playlistName: asPlaylist ? _playlistName(file.name) : null,
        playlistEntries: asPlaylist
            ? [
                for (final selectedFile in files)
                  ProxyPlaylistEntry(
                    fileName: selectedFile.downloadName,
                    size: selectedFile.size,
                    contentType:
                        selectedFile.mimeType?.startsWith(
                              'application/vnd.google-apps.',
                            ) ==
                            true
                        ? 'application/pdf'
                        : selectedFile.mimeType ?? 'application/octet-stream',
                    read: fileReader(selectedFile),
                  ),
              ]
            : null,
      );
      if (!mounted) {
        await proxy.close();
        return;
      }
      final previousProxy = _fileProxyServer;
      setState(() {
        _fileProxyServer = proxy;
        _working = false;
        _notice = asPlaylist
            ? 'Serving playlist for ${files.length} file${files.length == 1 ? '' : 's'} at ${proxy.playlistUri}'
            : 'Serving ${file.name} at ${proxy.uri}';
      });
      if (previousProxy != null) await previousProxy.close();
      await _showProxyDialog(
        proxy,
        files.map((selectedFile) => selectedFile.name).join(', '),
        asPlaylist: asPlaylist,
        playlistFileCount: files.length,
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          _working = false;
          _error = _friendlyError(error);
        });
      }
    }
  }

  Future<void> _showProxyDialog(
    FileProxyServer proxy,
    String fileName, {
    bool asPlaylist = false,
    int playlistFileCount = 1,
  }) {
    final proxyUri = proxy.playlistUri ?? proxy.uri;
    final playlistCountText =
        '$playlistFileCount MP4 file${playlistFileCount == 1 ? '' : 's'}';
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          asPlaylist ? 'M3U8 playlist is running' : 'File proxy is running',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              asPlaylist
                  ? 'Serving an M3U8 playlist for $playlistCountText. The '
                        'playlist references the selected MP4 files; it does '
                        'not convert them to HLS segments.'
                  : 'Serving $fileName with HTTP byte-range support.',
            ),
            const SizedBox(height: 12),
            SelectableText(proxyUri.toString()),
            const SizedBox(height: 12),
            const Text(
              'Anyone who can reach this computer and port can access this file '
              'while the proxy is running. For another device, replace '
              '127.0.0.1 with this computer’s network address.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: proxyUri.toString()));
              if (!dialogContext.mounted) return;
              ScaffoldMessenger.of(dialogContext).showSnackBar(
                const SnackBar(content: Text('Proxy URL copied.')),
              );
            },
            child: const Text('Copy URL'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.of(dialogContext).pop();
              await _stopFileProxy(proxy);
            },
            child: const Text('Stop serving'),
          ),
        ],
      ),
    );
  }

  Future<void> _stopFileProxy(FileProxyServer proxy) async {
    if (mounted && identical(_fileProxyServer, proxy)) {
      setState(() {
        _fileProxyServer = null;
        _notice = 'HTTP proxy stopped.';
      });
    }
    await proxy.close();
  }

  Widget _buildLocationBreadcrumb() {
    final links = <Widget>[];

    if (_provider == CloudProvider.s3) {
      links.add(_buildBreadcrumbLink('/', () => _navigateS3Prefix('')));
      final normalizedPrefix = _s3Prefix.replaceAll(RegExp(r'^/+|/+$'), '');
      if (normalizedPrefix.isNotEmpty) {
        final segments = normalizedPrefix.split('/');
        var prefix = '';
        for (final segment in segments) {
          if (segment.isEmpty) continue;
          prefix += '$segment/';
          final targetPrefix = prefix;
          links.add(_buildBreadcrumbSeparator());
          links.add(
            _buildBreadcrumbLink(
              segment,
              () => _navigateS3Prefix(targetPrefix),
            ),
          );
        }
      }
    } else {
      links.add(
        _buildBreadcrumbLink('My Drive', () => _navigateDriveFolder(-1)),
      );
      for (var index = 0; index < _driveFolders.length; index++) {
        final folder = _driveFolders[index];
        links.add(_buildBreadcrumbSeparator());
        links.add(
          _buildBreadcrumbLink(folder.name, () => _navigateDriveFolder(index)),
        );
      }
    }

    return SizedBox(
      height: 18,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(mainAxisSize: MainAxisSize.min, children: links),
      ),
    );
  }

  Widget _buildBreadcrumbSeparator() {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        '/',
        style: TextStyle(color: Color(0xFF90A4AE), fontSize: 12),
      ),
    );
  }

  Widget _buildBreadcrumbLink(String label, VoidCallback onPressed) {
    return TextButton(
      onPressed: _working ? null : onPressed,
      style: TextButton.styleFrom(
        foregroundColor: const Color(0xFF3157D5),
        padding: EdgeInsets.zero,
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
      child: Text(label),
    );
  }

  void _openFolder(CloudFile folder) {
    setState(() {
      if (_provider == CloudProvider.s3) {
        _s3Prefix = folder.id;
      } else {
        _driveFolders.add(
          _DriveFolder(folder.id, folder.name, folder.resourceKey),
        );
      }
    });
    _loadFiles();
  }

  void _goUp() {
    setState(() {
      if (_provider == CloudProvider.s3) {
        if (_s3Prefix.isNotEmpty) {
          final withoutTrailingSlash = _s3Prefix.substring(
            0,
            _s3Prefix.length - 1,
          );
          final separator = withoutTrailingSlash.lastIndexOf('/');
          _s3Prefix = separator < 0
              ? ''
              : withoutTrailingSlash.substring(0, separator + 1);
        }
      } else if (_driveFolders.isNotEmpty) {
        _driveFolders.removeLast();
      }
    });
    _loadFiles();
  }

  void _navigateS3Prefix(String prefix) {
    if (_working || prefix == _s3Prefix) return;
    setState(() => _s3Prefix = prefix);
    _loadFiles();
  }

  void _navigateDriveFolder(int folderIndex) {
    if (_working) return;
    setState(() {
      if (folderIndex < 0) {
        _driveFolders.clear();
      } else {
        _driveFolders.removeRange(folderIndex + 1, _driveFolders.length);
      }
    });
    _loadFiles();
  }

  Future<void> _switchProvider(CloudProvider provider) async {
    if (_working || _provider == provider) return;
    setState(() {
      _provider = provider;
      _s3Prefix = '';
      _driveFolders.clear();
      _filter = '';
    });
    await _loadFiles();
  }

  String _friendlyError(Object error) {
    final message = error.toString().replaceFirst('Exception: ', '');
    return message.length > 300 ? '${message.substring(0, 300)}…' : message;
  }

  String _safeFileName(String name) {
    final sanitized = name.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_');
    return sanitized.isEmpty ? 'download' : sanitized;
  }

  String _playlistName(String fileName) {
    final extensionStart = fileName.lastIndexOf('.');
    final stem = extensionStart > 0
        ? fileName.substring(0, extensionStart)
        : fileName;
    return '${stem.isEmpty ? 'playlist' : stem}.m3u8';
  }

  bool _isMp4(CloudFile file) =>
      file.name.toLowerCase().endsWith('.mp4') ||
      file.mimeType?.toLowerCase() == 'video/mp4';

  void _togglePlaylistSelection(CloudFile file) {
    setState(() {
      if (!_playlistSelection.add(file.id)) {
        _playlistSelection.remove(file.id);
      }
    });
  }

  Future<File> _newDownloadFile(String directory, String name) async {
    final safeName = _safeFileName(name);
    File candidate(String fileName) =>
        File('$directory${Platform.pathSeparator}$fileName');
    var destination = candidate(safeName);
    if (!await destination.exists()) return destination;

    final extensionStart = safeName.lastIndexOf('.');
    final stem = extensionStart > 0
        ? safeName.substring(0, extensionStart)
        : safeName;
    final extension = extensionStart > 0
        ? safeName.substring(extensionStart)
        : '';
    var suffix = 1;
    do {
      destination = candidate('$stem ($suffix)$extension');
      suffix++;
    } while (await destination.exists());
    return destination;
  }

  @override
  Widget build(BuildContext context) {
    final isConnected = _provider == CloudProvider.s3
        ? _config.s3Ready
        : _googleAccounts.isNotEmpty;
    final visibleFiles = _files
        .where(
          (file) => file.name.toLowerCase().contains(_filter.toLowerCase()),
        )
        .toList();

    return Scaffold(
      body: SafeArea(
        child: Row(
          children: [
            _buildSidebar(isConnected),
            Expanded(
              child: Column(
                children: [
                  _buildHeader(isConnected),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(28, 12, 28, 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildToolbar(),
                          if (_error != null) _buildMessage(_error!, true),
                          if (_notice != null && _error == null)
                            _buildMessage(_notice!, false),
                          const SizedBox(height: 16),
                          Expanded(
                            child: _loading
                                ? const Center(
                                    child: CircularProgressIndicator(),
                                  )
                                : !isConnected
                                ? _buildWelcome()
                                : _buildFileList(visibleFiles),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSidebar(bool isConnected) {
    return Container(
      width: 270,
      padding: const EdgeInsets.fromLTRB(20, 16, 16, 12),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(right: BorderSide(color: Color(0xFFE7EAF1))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFFE8EDFF),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.cloud_outlined,
                  color: Color(0xFF3157D5),
                ),
              ),
              const SizedBox(width: 11),
              const Expanded(
                child: Text(
                  'CloudShelf',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          const StorageSectionLabel('STORAGE'),
          const SizedBox(height: 10),
          StorageProviderTile(
            title: 'S3-compatible storage',
            subtitle: _s3Profiles.isEmpty
                ? 'Not configured'
                : _s3Profiles.length == 1
                ? _s3Profiles.first.name
                : '${_s3Profiles.length} accounts connected',
            icon: Icons.cloud_queue_rounded,
            selected: _provider == CloudProvider.s3,
            connected: _s3Profiles.isNotEmpty,
            onTap: _working ? null : () => _switchProvider(CloudProvider.s3),
          ),
          const SizedBox(height: 6),
          StorageProviderTile(
            title: 'Google Drive',
            subtitle: _googleAccounts.isEmpty
                ? 'Sign in to connect'
                : _googleAccounts.length == 1
                ? '1 account connected'
                : '${_googleAccounts.length} accounts connected',
            icon: Icons.add_to_drive_rounded,
            selected: _provider == CloudProvider.googleDrive,
            connected: _googleAccounts.isNotEmpty,
            onTap: _working
                ? null
                : () => _switchProvider(CloudProvider.googleDrive),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFF7F8FC),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      isConnected ? Icons.check_circle : Icons.info_outline,
                      size: 17,
                      color: isConnected
                          ? const Color(0xFF21875A)
                          : Colors.blueGrey,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isConnected ? 'Ready to use' : 'Setup required',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                Text(
                  isConnected
                      ? 'Browse and transfer your files.'
                      : 'Add your provider credentials to get started.',
                  style: TextStyle(
                    color: Colors.blueGrey.shade700,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _working
                ? null
                : () => _openSettings(
                    googleDriveOnly: _provider == CloudProvider.googleDrive,
                  ),
            icon: const Icon(Icons.settings_outlined, size: 18),
            label: const Text('Provider settings'),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _working ? null : _importSettings,
                  icon: const Icon(Icons.file_upload_outlined, size: 18),
                  label: const Text('Import', maxLines: 1, softWrap: false),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _working ? null : _exportSettings,
                  icon: const Icon(Icons.file_download_outlined, size: 18),
                  label: const Text('Export', maxLines: 1, softWrap: false),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          OutlinedButton.icon(
            onPressed: _showHelp,
            icon: const Icon(Icons.help_outline, size: 18),
            label: const Text('Help & setup'),
          ),
        ],
      ),
    );
  }

  Future<void> _showHelp() => showDialog<void>(
    context: context,
    builder: (context) => const HelpDialog(),
  );

  Widget _buildHeader(bool isConnected) {
    final activeS3Profile = _store.activeS3ProfileSync;
    final activeGoogleAccount = _store.activeGoogleAccountSync;
    return Container(
      height: 82,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE7EAF1))),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _provider == CloudProvider.s3
                      ? 'S3-compatible storage'
                      : 'Google Drive',
                  maxLines: 1,
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                if (isConnected)
                  _buildLocationBreadcrumb()
                else
                  Text(
                    'Cloud storage workspace',
                    style: TextStyle(
                      color: Colors.blueGrey.shade600,
                      fontSize: 12,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          if (_provider == CloudProvider.s3 && _s3Profiles.isNotEmpty) ...[
            Tooltip(
              message: 'Switch S3 account',
              child: SizedBox(
                width: MediaQuery.sizeOf(context).width < 900 ? 96 : 170,
                child: DropdownButton<String>(
                  isExpanded: true,
                  value: activeS3Profile?.id,
                  underline: const SizedBox.shrink(),
                  icon: const Icon(Icons.expand_more),
                  onChanged: _working
                      ? null
                      : (profileId) {
                          if (profileId != null) {
                            _selectS3Profile(profileId);
                          }
                        },
                  items: [
                    for (final profile in _s3Profiles)
                      DropdownMenuItem(
                        value: profile.id,
                        child: Text(
                          profile.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: 'Add S3 account',
              onPressed: _working
                  ? null
                  : () => _openSettings(addS3Profile: true),
              icon: const Icon(Icons.add_circle_outline),
            ),
            IconButton(
              tooltip: 'Remove current S3 account',
              onPressed: _working ? null : _removeS3Profile,
              icon: const Icon(Icons.delete_outline),
            ),
            const SizedBox(width: 8),
          ],
          if (_provider == CloudProvider.googleDrive &&
              _googleAccounts.isNotEmpty) ...[
            Tooltip(
              message: 'Switch Google Drive account',
              child: SizedBox(
                width: MediaQuery.sizeOf(context).width < 900 ? 96 : 170,
                child: DropdownButton<String>(
                  isExpanded: true,
                  value: activeGoogleAccount?.accountId,
                  underline: const SizedBox.shrink(),
                  icon: const Icon(Icons.expand_more),
                  onChanged: _working
                      ? null
                      : (accountId) {
                          if (accountId != null) {
                            _selectGoogleAccount(accountId);
                          }
                        },
                  items: [
                    for (final account in _googleAccounts)
                      DropdownMenuItem(
                        value: account.accountId,
                        child: Text(
                          account.email.isEmpty ? account.label : account.email,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: 'Add Google Drive account',
              onPressed: _working ? null : _connectGoogleDrive,
              icon: const Icon(Icons.person_add_alt_1_outlined),
            ),
            IconButton(
              tooltip: 'Add Google service account',
              onPressed: _working ? null : _connectGoogleServiceAccount,
              icon: const Icon(Icons.key_outlined),
            ),
            IconButton(
              tooltip: 'Remove current Google account',
              onPressed: _working ? null : _disconnectGoogleDrive,
              icon: const Icon(Icons.logout),
            ),
            const SizedBox(width: 8),
          ],
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            decoration: BoxDecoration(
              color: isConnected
                  ? const Color(0xFFE9F7EF)
                  : const Color(0xFFFFF5E5),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.circle,
                  size: 8,
                  color: isConnected
                      ? const Color(0xFF21875A)
                      : const Color(0xFFD58A19),
                ),
                const SizedBox(width: 7),
                Text(
                  isConnected ? 'Connected' : 'Not connected',
                  style: TextStyle(
                    color: isConnected
                        ? const Color(0xFF176B46)
                        : const Color(0xFF91600D),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar() {
    final isGoogle = _provider == CloudProvider.googleDrive;
    final isConnected = isGoogle ? _googleAccounts.isNotEmpty : _config.s3Ready;
    final isReadOnly =
        isGoogle && _store.activeGoogleAccountSync?.isServiceAccount == true;
    return Row(
      children: [
        if ((_provider == CloudProvider.s3 && _s3Prefix.isNotEmpty) ||
            (_provider == CloudProvider.googleDrive &&
                _driveFolders.isNotEmpty))
          IconButton(
            tooltip: 'Go to parent folder',
            onPressed: _working ? null : _goUp,
            icon: const Icon(Icons.arrow_back),
          ),
        Expanded(
          child: TextField(
            onChanged: (value) => setState(() => _filter = value),
            decoration: InputDecoration(
              hintText: 'Search this folder',
              prefixIcon: const Icon(Icons.search, size: 19),
              isDense: true,
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: Color(0xFFE7EAF1)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: Color(0xFFE7EAF1)),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        IconButton(
          tooltip: 'Refresh',
          onPressed: _loading || _working || !isConnected ? null : _loadFiles,
          icon: const Icon(Icons.refresh),
        ),
        const SizedBox(width: 8),
        if (isGoogle && !isConnected)
          FilledButton.icon(
            onPressed: _working ? null : _connectGoogleDrive,
            icon: const Icon(Icons.login, size: 18),
            label: const Text('Connect Google'),
          )
        else if (_playlistSelection.isNotEmpty)
          FilledButton.icon(
            onPressed: _working ? null : _serveSelectedPlaylist,
            icon: const Icon(Icons.playlist_play_outlined, size: 18),
            label: Text('Create playlist (${_playlistSelection.length})'),
          )
        else if (isReadOnly)
          OutlinedButton.icon(
            onPressed: null,
            icon: const Icon(Icons.lock_outline, size: 18),
            label: const Text('Read-only access'),
          )
        else
          FilledButton.icon(
            onPressed: _working || !isConnected ? null : _upload,
            icon: const Icon(Icons.upload_rounded, size: 18),
            label: const Text('Upload file'),
          ),
      ],
    );
  }

  Widget _buildMessage(String message, bool isError) {
    final color = isError ? const Color(0xFFFFF0EF) : const Color(0xFFEAF5FF);
    final foreground = isError
        ? const Color(0xFF9A332B)
        : const Color(0xFF225B8C);
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                isError ? Icons.error_outline : Icons.info_outline,
                size: 18,
                color: foreground,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(color: foreground, fontSize: 13),
                ),
              ),
              if (isError && message == _copyableError)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Copy error details',
                  onPressed: () async {
                    final details = _errorDetailsToCopy;
                    if (details == null) return;
                    await Clipboard.setData(ClipboardData(text: details));
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Error details copied.')),
                    );
                  },
                  icon: Icon(Icons.copy, size: 17, color: foreground),
                ),
              if (isError)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() => _error = null),
                  icon: Icon(Icons.close, size: 17, color: foreground),
                ),
            ],
          ),
          if (isError && message == GoogleReauthenticationRequired.message)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _working ? null : _connectGoogleDrive,
                icon: const Icon(Icons.login, size: 18),
                label: const Text('Reconnect Google'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildWelcome() {
    final isGoogle = _provider == CloudProvider.googleDrive;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(36),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE8EDFF),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Icon(
                    isGoogle
                        ? Icons.add_to_drive_rounded
                        : Icons.cloud_outlined,
                    size: 31,
                    color: const Color(0xFF3157D5),
                  ),
                ),
                const SizedBox(height: 19),
                Text(
                  isGoogle
                      ? 'Connect your Google Drive'
                      : 'Connect S3-compatible storage',
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  isGoogle
                      ? 'Sign in securely with Google to browse, upload, and download your Drive files.'
                      : 'Add a region, bucket, and access credentials. Optionally enter a custom endpoint for S3-compatible providers.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.blueGrey.shade700,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 12),
                if (isGoogle)
                  Column(
                    children: [
                      FilledButton.icon(
                        onPressed: _working ? null : _connectGoogleDrive,
                        icon: const Icon(Icons.login),
                        label: const Text('Continue with Google'),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _working
                            ? null
                            : _connectGoogleServiceAccount,
                        icon: const Icon(Icons.key_outlined),
                        label: const Text('Use service account'),
                      ),
                    ],
                  )
                else
                  FilledButton.icon(
                    onPressed: () => _openSettings(),
                    icon: const Icon(Icons.tune),
                    label: const Text('Configure S3'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFileList(List<CloudFile> files) {
    if (files.isEmpty) {
      return Card(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.folder_open_outlined,
                size: 42,
                color: Colors.blueGrey.shade300,
              ),
              const SizedBox(height: 12),
              Text(
                _filter.isEmpty ? 'This folder is empty' : 'No matching files',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (_filter.isEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  'Upload a file to get started.',
                  style: TextStyle(color: Colors.blueGrey.shade600),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            color: const Color(0xFFFBFCFE),
            child: Row(
              children: [
                const Expanded(flex: 5, child: StorageColumnLabel('NAME')),
                const Expanded(flex: 2, child: StorageColumnLabel('SIZE')),
                const Expanded(flex: 3, child: StorageColumnLabel('MODIFIED')),
                const SizedBox(width: 168),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFE7EAF1)),
          Expanded(
            child: ListView.separated(
              itemCount: files.length,
              separatorBuilder: (_, _) =>
                  const Divider(height: 1, color: Color(0xFFF0F1F5)),
              itemBuilder: (context, index) {
                final file = files[index];
                return StorageFileRow(
                  file: file,
                  onOpen: file.isFolder && !_working
                      ? () => _openFolder(file)
                      : null,
                  onDownload: file.isFolder || _working
                      ? null
                      : () => _download(file),
                  onProxy: file.isFolder || _working
                      ? null
                      : () => _serveFile(file),
                  playlistSelected: _playlistSelection.contains(file.id),
                  onPlaylistSelectionChanged:
                      file.isFolder || _working || !_isMp4(file)
                      ? null
                      : () => _togglePlaylistSelection(file),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _DriveFolder {
  const _DriveFolder(this.id, this.name, this.resourceKey);

  final String id;
  final String name;
  final String? resourceKey;
}

enum CloudProvider { s3, googleDrive }
