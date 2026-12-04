import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'models/cloud_file.dart';
import 'services/google_drive_service.dart';
import 'services/secure_config_store.dart';
import 'services/s3_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const CloudStorageApp());
}

String? _validateEndpoint(String? value) {
  if (value == null || value.trim().isEmpty) return null;
  final endpoint = Uri.tryParse(value.trim());
  if (endpoint == null ||
      !endpoint.hasAuthority ||
      endpoint.host.isEmpty ||
      !const {'http', 'https'}.contains(endpoint.scheme) ||
      endpoint.userInfo.isNotEmpty ||
      endpoint.hasQuery ||
      endpoint.hasFragment) {
    return 'Enter an HTTP or HTTPS endpoint URL without credentials, query, or fragment';
  }
  return null;
}

class CloudStorageApp extends StatelessWidget {
  const CloudStorageApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seedColor = Color(0xFF3157D5);
    return MaterialApp(
      title: 'CloudShelf',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seedColor,
          brightness: Brightness.light,
          surface: const Color(0xFFF8F9FC),
        ),
        scaffoldBackgroundColor: const Color(0xFFF8F9FC),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0xFFE7EAF1)),
          ),
        ),
      ),
      home: const StorageHomePage(),
    );
  }
}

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
  String _s3Prefix = '';
  final List<_DriveFolder> _driveFolders = [];
  bool _ready = false;
  bool _loading = false;
  bool _working = false;
  int _loadGeneration = 0;
  String? _error;
  String? _notice;
  String _filter = '';

  String get _driveFolderId =>
      _driveFolders.isEmpty ? 'root' : _driveFolders.last.id;

  String? get _driveFolderResourceKey =>
      _driveFolders.isEmpty ? null : _driveFolders.last.resourceKey;

  String get _location {
    if (_provider == CloudProvider.s3) {
      return _s3Prefix.isEmpty ? '/' : '/$_s3Prefix';
    }
    return _driveFolders.isEmpty
        ? 'My Drive'
        : _driveFolders.map((folder) => folder.name).join(' / ');
  }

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
        _error = null;
        _loading = false;
      });
      return;
    }

    setState(() {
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
        await _store.clearAllGoogleSessions();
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

  Future<void> _disconnectGoogleDrive() async {
    final account = _store.activeGoogleAccountSync;
    if (account == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove Google account?'),
        content: Text(
          'Remove ${account.label} from CloudShelf? '
          'This only removes its saved session from this device.',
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
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _friendlyError(error));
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
      width: 250,
      padding: const EdgeInsets.fromLTRB(20, 24, 16, 20),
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
          const SizedBox(height: 34),
          const _SectionLabel('STORAGE'),
          const SizedBox(height: 10),
          _ProviderTile(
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
          _ProviderTile(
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
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _working
                ? null
                : () => _openSettings(
                    googleDriveOnly: _provider == CloudProvider.googleDrive,
                  ),
            icon: const Icon(Icons.settings_outlined, size: 18),
            label: const Text('Provider settings'),
          ),
          const SizedBox(height: 8),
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
    builder: (context) => const _HelpDialog(),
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
                Text(
                  isConnected ? _location : 'Cloud storage workspace',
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
      child: Row(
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
          if (isError)
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(() => _error = null),
              icon: Icon(Icons.close, size: 17, color: foreground),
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
                const SizedBox(height: 23),
                if (isGoogle)
                  FilledButton.icon(
                    onPressed: _working ? null : _connectGoogleDrive,
                    icon: const Icon(Icons.login),
                    label: const Text('Continue with Google'),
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
                const Expanded(flex: 5, child: _ColumnLabel('NAME')),
                const Expanded(flex: 2, child: _ColumnLabel('SIZE')),
                const Expanded(flex: 3, child: _ColumnLabel('MODIFIED')),
                const SizedBox(width: 94),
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
                return _FileRow(
                  file: file,
                  onOpen: file.isFolder && !_working
                      ? () => _openFolder(file)
                      : null,
                  onDownload: file.isFolder || _working
                      ? null
                      : () => _download(file),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _HelpDialog extends StatelessWidget {
  const _HelpDialog();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.help_outline, color: Color(0xFF3157D5)),
          SizedBox(width: 10),
          Text('CloudShelf help'),
        ],
      ),
      content: SizedBox(
        width: 580,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.65,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                _HelpSection(
                  title: 'Google Drive',
                  icon: Icons.add_to_drive_rounded,
                  children: [
                    _HelpStep(
                      number: '1',
                      text:
                          'In Google Cloud Console, enable the Google Drive API, '
                          'configure the OAuth consent screen, and create an OAuth '
                          'client with application type Desktop app.',
                    ),
                    _HelpStep(
                      number: '2',
                      text:
                          'Enter that OAuth client ID once in Provider settings. '
                          'The same client ID works for every Google account; '
                          'you do not need a separate ID per account.',
                    ),
                    _HelpStep(
                      number: '3',
                      text:
                          'Select Google Drive, choose Continue with Google, then '
                          'sign in and approve access in your browser. If the '
                          'consent screen is in Testing, add each account as a '
                          'test user in Google Cloud Console.',
                    ),
                    _HelpStep(
                      number: '4',
                      text:
                          'Use the account dropdown to switch drives. Select '
                          'Add Google Drive account to connect another account. '
                          'Removing an account clears its saved session from this '
                          'device only.',
                    ),
                  ],
                ),
                SizedBox(height: 20),
                _HelpSection(
                  title: 'S3-compatible storage',
                  icon: Icons.cloud_queue_rounded,
                  children: [
                    _HelpStep(
                      number: '1',
                      text:
                          'Open Provider settings and enter an account name, '
                          'region, bucket, access key ID, and secret access key. '
                          'Leave the custom endpoint blank for Amazon S3, or '
                          'enter an S3-compatible provider endpoint. Enter a '
                          'session token when using temporary credentials.',
                    ),
                    _HelpStep(
                      number: '2',
                      text:
                          'The IAM identity needs s3:ListBucket on the bucket and '
                          's3:GetObject / s3:PutObject on its objects. Prefer '
                          'least-privilege credentials.',
                    ),
                    _HelpStep(
                      number: '3',
                      text:
                          'After saving, use the account dropdown to switch S3 '
                          'profiles. Select Add S3 account to add another profile. '
                          'Removing one deletes its saved credentials from this '
                          'device.',
                    ),
                  ],
                ),
                SizedBox(height: 20),
                _HelpSection(
                  title: 'Browse and transfer files',
                  icon: Icons.folder_open_outlined,
                  children: [
                    _HelpStep(
                      number: '1',
                      text:
                          'Choose a connected provider. Open a folder to browse '
                          'inside it, use the back arrow to go up, or search the '
                          'current folder. Google Drive shortcuts open their '
                          'target files or folders.',
                    ),
                    _HelpStep(
                      number: '2',
                      text:
                          'Choose Upload file to send a file to the open folder. '
                          'Choose the download icon on a file and select a local '
                          'folder to save it.',
                    ),
                  ],
                ),
                SizedBox(height: 16),
                Text(
                  'AWS credentials and Google sign-in sessions are stored in '
                  'Windows secure storage on this device.',
                  style: TextStyle(
                    color: Color(0xFF52617A),
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _HelpSection extends StatelessWidget {
  const _HelpSection({
    required this.title,
    required this.icon,
    required this.children,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 19, color: const Color(0xFF3157D5)),
            const SizedBox(width: 8),
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
        const SizedBox(height: 10),
        ...children,
      ],
    );
  }
}

class _HelpStep extends StatelessWidget {
  const _HelpStep({required this.number, required this.text});

  final String number;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 21,
            height: 21,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: Color(0xFFE8EDFF),
              shape: BoxShape.circle,
            ),
            child: Text(
              number,
              style: const TextStyle(
                color: Color(0xFF3157D5),
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                color: Color(0xFF3E4A5E),
                fontSize: 13,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class SettingsDialog extends StatefulWidget {
  const SettingsDialog({
    required this.config,
    this.addingS3Profile = false,
    this.googleDriveOnly = false,
    super.key,
  });

  final AppConfig config;
  final bool addingS3Profile;
  final bool googleDriveOnly;

  @override
  State<SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<SettingsDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _regionController = TextEditingController(
    text: widget.config.region.isEmpty && widget.addingS3Profile
        ? 'us-east-1'
        : widget.config.region,
  );
  late final _s3AccountNameController = TextEditingController(
    text: widget.config.s3AccountName,
  );
  late final _bucketController = TextEditingController(
    text: widget.config.bucket,
  );
  late final _endpointController = TextEditingController(
    text: widget.config.endpoint,
  );
  late final _accessKeyController = TextEditingController(
    text: widget.config.accessKey,
  );
  late final _secretController = TextEditingController(
    text: widget.config.secretKey,
  );
  late final _sessionTokenController = TextEditingController(
    text: widget.config.sessionToken,
  );
  late final _googleClientIdController = TextEditingController(
    text: widget.config.googleClientId,
  );
  late final _googleClientSecretController = TextEditingController(
    text: widget.config.googleClientSecret,
  );
  bool _showSecret = false;
  bool _showGoogleClientSecret = false;

  bool get _requiresS3 {
    if (widget.googleDriveOnly) return false;
    return widget.addingS3Profile ||
        widget.config.s3AccountId != null ||
        [
          _regionController.text,
          _bucketController.text,
          _accessKeyController.text,
          _secretController.text,
        ].any((value) => value.trim().isNotEmpty);
  }

  String? _validateS3Field(String? value) {
    if (_requiresS3 && (value == null || value.trim().isEmpty)) {
      return 'Required for S3';
    }
    return null;
  }

  @override
  void dispose() {
    _regionController.dispose();
    _s3AccountNameController.dispose();
    _bucketController.dispose();
    _endpointController.dispose();
    _accessKeyController.dispose();
    _secretController.dispose();
    _sessionTokenController.dispose();
    _googleClientIdController.dispose();
    _googleClientSecretController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.addingS3Profile
            ? 'Add S3 account'
            : widget.googleDriveOnly
            ? 'Google Drive settings'
            : 'S3 settings',
      ),
      content: SizedBox(
        width: 520,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!widget.googleDriveOnly) ...[
                  const _SettingsSectionTitle(
                    icon: Icons.cloud_queue_rounded,
                    title: 'S3-compatible storage',
                  ),
                  const SizedBox(height: 12),
                  _SettingsField(
                    controller: _s3AccountNameController,
                    label: 'Account name',
                    hint: 'Production',
                    validator: _validateS3Field,
                  ),
                  const SizedBox(height: 12),
                  _SettingsField(
                    controller: _endpointController,
                    label: 'Custom endpoint URL (optional)',
                    hint: 'https://storage.example.com',
                    validator: _validateEndpoint,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _SettingsField(
                          controller: _regionController,
                          label: 'Region',
                          hint: 'us-east-1',
                          validator: _validateS3Field,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _SettingsField(
                          controller: _bucketController,
                          label: 'Bucket name',
                          hint: 'my-bucket',
                          validator: _validateS3Field,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _SettingsField(
                    controller: _accessKeyController,
                    label: 'Access key ID',
                    hint: 'AKIA…',
                    validator: _validateS3Field,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _secretController,
                    obscureText: !_showSecret,
                    validator: _validateS3Field,
                    decoration: InputDecoration(
                      labelText: 'Secret access key',
                      suffixIcon: IconButton(
                        tooltip: _showSecret ? 'Hide key' : 'Show key',
                        onPressed: () =>
                            setState(() => _showSecret = !_showSecret),
                        icon: Icon(
                          _showSecret ? Icons.visibility_off : Icons.visibility,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _SettingsField(
                    controller: _sessionTokenController,
                    label: 'Session token (optional)',
                    hint: 'For temporary AWS credentials',
                  ),
                  const Padding(
                    padding: EdgeInsets.only(top: 9, bottom: 22),
                    child: Text(
                      'Credentials are stored in Windows secure storage on this device.',
                      style: TextStyle(fontSize: 12, color: Colors.blueGrey),
                    ),
                  ),
                ],
                if (widget.googleDriveOnly) ...[
                  const _SettingsSectionTitle(
                    icon: Icons.add_to_drive_rounded,
                    title: 'Google Drive',
                  ),
                  const SizedBox(height: 12),
                  _SettingsField(
                    controller: _googleClientIdController,
                    label: 'OAuth 2.0 Desktop client ID',
                    hint: '…apps.googleusercontent.com',
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _googleClientSecretController,
                    obscureText: !_showGoogleClientSecret,
                    decoration: InputDecoration(
                      labelText: 'OAuth 2.0 Desktop client secret',
                      suffixIcon: IconButton(
                        tooltip: _showGoogleClientSecret
                            ? 'Hide secret'
                            : 'Show secret',
                        onPressed: () => setState(
                          () => _showGoogleClientSecret =
                              !_showGoogleClientSecret,
                        ),
                        icon: Icon(
                          _showGoogleClientSecret
                              ? Icons.visibility_off
                              : Icons.visibility,
                        ),
                      ),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.only(top: 9),
                    child: Text(
                      'Create a Desktop app OAuth client in Google Cloud and enable the Google Drive API. Enter both values from its downloaded JSON file.',
                      style: TextStyle(fontSize: 12, color: Colors.blueGrey),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save settings')),
      ],
    );
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop(
      context,
      AppConfig(
        region: widget.googleDriveOnly
            ? widget.config.region
            : _regionController.text.trim(),
        bucket: widget.googleDriveOnly
            ? widget.config.bucket
            : _bucketController.text.trim(),
        accessKey: widget.googleDriveOnly
            ? widget.config.accessKey
            : _accessKeyController.text.trim(),
        secretKey: widget.googleDriveOnly
            ? widget.config.secretKey
            : _secretController.text,
        sessionToken: widget.googleDriveOnly
            ? widget.config.sessionToken
            : _sessionTokenController.text.trim(),
        googleClientId: widget.googleDriveOnly
            ? _googleClientIdController.text.trim()
            : widget.config.googleClientId,
        googleClientSecret: widget.googleDriveOnly
            ? _googleClientSecretController.text.trim()
            : widget.config.googleClientSecret,
        endpoint: widget.googleDriveOnly
            ? widget.config.endpoint
            : _endpointController.text.trim(),
        s3AccountId: widget.config.s3AccountId,
        s3AccountName: _s3AccountNameController.text.trim(),
      ),
    );
  }
}

class _SettingsField extends StatelessWidget {
  const _SettingsField({
    required this.controller,
    required this.label,
    required this.hint,
    this.validator,
  });

  final TextEditingController controller;
  final String label;
  final String hint;
  final String? Function(String?)? validator;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      validator: validator,
      decoration: InputDecoration(labelText: label, hintText: hint),
    );
  }
}

class _SettingsSectionTitle extends StatelessWidget {
  const _SettingsSectionTitle({required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 19, color: const Color(0xFF3157D5)),
        const SizedBox(width: 8),
        Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.title);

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

class _ColumnLabel extends StatelessWidget {
  const _ColumnLabel(this.title);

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

class _ProviderTile extends StatelessWidget {
  const _ProviderTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.connected,
    required this.onTap,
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

class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.file,
    required this.onOpen,
    required this.onDownload,
  });

  final CloudFile file;
  final VoidCallback? onOpen;
  final VoidCallback? onDownload;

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
                width: 94,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: file.isFolder
                      ? Icon(
                          Icons.chevron_right,
                          size: 20,
                          color: Colors.blueGrey.shade400,
                        )
                      : IconButton(
                          tooltip: 'Download ${file.name}',
                          onPressed: onDownload,
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.download_outlined, size: 19),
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

class _DriveFolder {
  const _DriveFolder(this.id, this.name, this.resourceKey);

  final String id;
  final String name;
  final String? resourceKey;
}

enum CloudProvider { s3, googleDrive }
