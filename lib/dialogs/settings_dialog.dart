import 'package:material_ui/material_ui.dart';

import '../services/secure_config_store.dart';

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
